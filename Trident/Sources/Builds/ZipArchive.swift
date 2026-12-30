//
//  ZipArchive.swift
//  Trident
//

import Foundation
import zlib

/// Reads the entries of a zip file. Own code instead of `unzip` or `ditto`, so that what
/// `IPAUnpacker` checks is exactly what it writes: no second program reads the file its own way.
/// Nothing in the file is trusted: every offset and length is checked, and an entry can never
/// give more bytes than its directory says.
nonisolated final class ZipArchive {
    struct Entry: Equatable, Sendable {
        /// As stored in the file, not checked for safety here.
        var path: String
        /// Unix mode with the file type bits; nil when the zip was not made on a Unix system.
        var mode: UInt16?
        var modified: Date?
        /// Unpacked size.
        var size: UInt64
        fileprivate var rawPath: [UInt8]
        fileprivate var method: UInt16
        fileprivate var compressedSize: UInt64
        fileprivate var crc: UInt32
        fileprivate var headerOffset: UInt64
    }

    private(set) var entries: [Entry] = []
    let fileSize: UInt64
    private let fd: Int32
    /// Where the central directory starts; entry data must end before it.
    private var directoryOffset: UInt64 = 0

    private static let maxDirectorySize: UInt64 = 64 << 20
    private static let chunkSize = 256 << 10

    /// - Parameter maxEntries: more entries than this are refused before they are read.
    init(url: URL, maxEntries: Int) throws {
        // O_NONBLOCK: opening a named pipe would wait for a writer.
        fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw IPAError.unreadable }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else {
            close(fd)
            throw IPAError.unreadable
        }
        fileSize = UInt64(info.st_size)
        // From here on every stored property is set, so deinit closes the file when this throws.
        try readDirectory(maxEntries: maxEntries)
    }

    deinit { close(fd) }

    // MARK: Directory

    private func readDirectory(maxEntries: Int) throws {
        // The end record is the last thing in the file, followed only by its comment.
        let tailSize = min(fileSize, 22 + 65_535)
        let tail = try read(at: fileSize - tailSize, count: Int(tailSize))
        guard tail.count >= 22 else { throw IPAError.damaged }
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail.le32($0) == 0x0605_4b50 && $0 + 22 + Int(tail.le16($0 + 20)) == tail.count
        }) else { throw IPAError.damaged }

        let endOffset = fileSize - tailSize + UInt64(end)
        var count = UInt64(tail.le16(end + 10))
        var size = UInt64(tail.le32(end + 12))
        var offset = UInt64(tail.le32(end + 16))
        var directoryEnd = endOffset
        if count == 0xFFFF || size == 0xFFFF_FFFF || offset == 0xFFFF_FFFF, endOffset >= 20 {
            let locator = try read(at: endOffset - 20, count: 20)
            if locator.le32(0) == 0x0706_4b50 {
                let recordOffset = locator.le64(8)
                guard recordOffset < endOffset, endOffset - recordOffset >= 56 + 20 else { throw IPAError.damaged }
                let record = try read(at: recordOffset, count: 56)
                guard record.le32(0) == 0x0606_4b50 else { throw IPAError.damaged }
                (count, size, offset) = (record.le64(32), record.le64(40), record.le64(48))
                directoryEnd = recordOffset
            }
        }
        guard count <= UInt64(maxEntries), size <= Self.maxDirectorySize else { throw IPAError.tooLarge }
        guard offset <= directoryEnd, size <= directoryEnd - offset else { throw IPAError.damaged }
        directoryOffset = offset

        let bytes = try read(at: offset, count: Int(size))
        var p = 0
        entries.reserveCapacity(Int(count))
        for _ in 0..<count {
            guard bytes.count - p >= 46, bytes.le32(p) == 0x0201_4b50 else { throw IPAError.damaged }
            let nameLength = Int(bytes.le16(p + 28)), extraLength = Int(bytes.le16(p + 30))
            let next = p + 46 + nameLength + extraLength + Int(bytes.le16(p + 32))
            guard next <= bytes.count else { throw IPAError.damaged }
            // Bit 0: encrypted; 6: strong encryption; 13: hidden header values.
            guard bytes.le16(p + 8) & 0b10_0000_0100_0001 == 0 else { throw IPAError.encrypted }

            let rawPath = Array(bytes[(p + 46)..<(p + 46 + nameLength)])
            guard let path = String(validating: rawPath, as: UTF8.self) else { throw IPAError.damaged }
            // 3: Unix, 19: macOS.
            let madeOnUnix = [3, 19].contains(bytes[p + 5])
            let mode = UInt16(truncatingIfNeeded: bytes.le32(p + 38) >> 16)
            var entry = Entry(path: path, mode: madeOnUnix && mode != 0 ? mode : nil,
                              modified: Self.dosDate(date: bytes.le16(p + 14), time: bytes.le16(p + 12)),
                              size: UInt64(bytes.le32(p + 24)), rawPath: rawPath, method: bytes.le16(p + 10),
                              compressedSize: UInt64(bytes.le32(p + 20)), crc: bytes.le32(p + 16),
                              headerOffset: UInt64(bytes.le32(p + 42)))
            try Self.readExtra(Array(bytes[(p + 46 + nameLength)..<(p + 46 + nameLength + extraLength)]), into: &entry)
            entries.append(entry)
            p = next
        }
    }

    /// The zip64 sizes and the Unix time of an entry. Unknown fields are skipped.
    private static func readExtra(_ extra: [UInt8], into entry: inout Entry) throws {
        var p = 0
        while extra.count - p >= 4 {
            let id = extra.le16(p), length = Int(extra.le16(p + 2))
            let start = p + 4
            guard length <= extra.count - start else { return }   // padding some tools write
            switch id {
            case 0x0001:
                // Only the values that did not fit are here, in this order.
                var q = start
                func next() throws -> UInt64 {
                    guard start + length - q >= 8 else { throw IPAError.damaged }
                    defer { q += 8 }
                    return extra.le64(q)
                }
                if entry.size == 0xFFFF_FFFF { entry.size = try next() }
                if entry.compressedSize == 0xFFFF_FFFF { entry.compressedSize = try next() }
                if entry.headerOffset == 0xFFFF_FFFF { entry.headerOffset = try next() }
            case 0x5455 where length >= 5 && extra[start] & 1 == 1:   // flags, then the change time
                entry.modified = Date(timeIntervalSince1970: TimeInterval(Int32(bitPattern: extra.le32(start + 1))))
            case 0x5855 where length >= 8:                            // access time, change time (ditto)
                entry.modified = Date(timeIntervalSince1970: TimeInterval(Int32(bitPattern: extra.le32(start + 4))))
            default:
                break
            }
            p = start + length
        }
    }

    /// The zip format's own time: local time in steps of 2 seconds.
    private static func dosDate(date: UInt16, time: UInt16) -> Date? {
        let parts = DateComponents(year: 1980 + Int(date >> 9), month: Int(date >> 5 & 15), day: Int(date & 31),
                                   hour: Int(time >> 11), minute: Int(time >> 5 & 63), second: Int(time & 31) * 2)
        return Calendar(identifier: .gregorian).date(from: parts)
    }

    // MARK: Data

    /// Unpacks one entry in pieces. Throws when it gives more or fewer bytes than its size, when
    /// the checksum is wrong, or when the task is cancelled.
    func unpack(_ entry: Entry, to sink: (UnsafeRawBufferPointer) throws -> Void) throws {
        let header = try read(at: entry.headerOffset, count: 30)
        guard header.le32(0) == 0x0403_4b50, header.le16(8) == entry.method,
              Int(header.le16(26)) == entry.rawPath.count else { throw IPAError.damaged }
        // The name is written twice in a zip; two different names are a known way to fool a check.
        guard try read(at: entry.headerOffset + 30, count: entry.rawPath.count) == entry.rawPath else { throw IPAError.damaged }
        let start = entry.headerOffset + 30 + UInt64(header.le16(26)) + UInt64(header.le16(28))
        guard start <= directoryOffset, entry.compressedSize <= directoryOffset - start else { throw IPAError.damaged }

        var written: UInt64 = 0
        var checksum = crc32(0, nil, 0)
        func emit(_ bytes: UnsafeRawBufferPointer) throws {
            guard !bytes.isEmpty else { return }
            written += UInt64(bytes.count)
            guard written <= entry.size else { throw IPAError.damaged }
            checksum = crc32(checksum, bytes.bindMemory(to: UInt8.self).baseAddress, uInt(bytes.count))
            try sink(bytes)
        }
        switch entry.method {
        case 0: try eachChunk(at: start, count: entry.compressedSize) { try $0.withUnsafeBytes(emit); return true }
        case 8: try inflate(at: start, count: entry.compressedSize, to: emit)
        default: throw IPAError.unsupported
        }
        guard written == entry.size, UInt32(truncatingIfNeeded: checksum) == entry.crc else { throw IPAError.damaged }
    }

    private func inflate(at start: UInt64, count: UInt64, to emit: (UnsafeRawBufferPointer) throws -> Void) throws {
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw IPAError.damaged }
        defer { inflateEnd(&stream) }
        var output = [UInt8](repeating: 0, count: Self.chunkSize)
        var finished = false
        try eachChunk(at: start, count: count) { chunk in
            var input = chunk
            try input.withUnsafeMutableBufferPointer { source in
                stream.next_in = source.baseAddress
                stream.avail_in = uInt(source.count)
                var isFull = false
                repeat {
                    try Task.checkCancellation()
                    let made = try output.withUnsafeMutableBufferPointer { target -> Int in
                        stream.next_out = target.baseAddress
                        stream.avail_out = uInt(target.count)
                        let status = zlib.inflate(&stream, Z_NO_FLUSH)
                        // Z_BUF_ERROR: nothing left to do with this chunk.
                        guard [Z_OK, Z_STREAM_END, Z_BUF_ERROR].contains(status) else { throw IPAError.damaged }
                        finished = status == Z_STREAM_END
                        return target.count - Int(stream.avail_out)
                    }
                    try output.withUnsafeBytes { try emit(UnsafeRawBufferPointer(rebasing: $0[..<made])) }
                    isFull = made == output.count
                } while !finished && (stream.avail_in > 0 || isFull)
            }
            return !finished
        }
        guard finished else { throw IPAError.damaged }
    }

    /// - Parameter body: returns false to stop early.
    private func eachChunk(at start: UInt64, count: UInt64, _ body: ([UInt8]) throws -> Bool) throws {
        var done: UInt64 = 0
        while done < count {
            try Task.checkCancellation()
            let n = min(count - done, UInt64(Self.chunkSize))
            guard try body(read(at: start + done, count: Int(n))) else { return }
            done += n
        }
    }

    /// Exactly `count` bytes; a file that ends before is damaged.
    private func read(at offset: UInt64, count: Int) throws -> [UInt8] {
        guard count > 0 else { return [] }
        guard offset <= fileSize, UInt64(count) <= fileSize - offset else { throw IPAError.damaged }
        var bytes = [UInt8](repeating: 0, count: count)
        var done = 0
        while done < count {
            let n = bytes.withUnsafeMutableBytes { pread(fd, $0.baseAddress! + done, count - done, off_t(offset) + off_t(done)) }
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw IPAError.damaged }
            done += n
        }
        return bytes
    }
}

/// Little-endian numbers. The caller checks the bounds.
private nonisolated extension [UInt8] {
    func le16(_ i: Int) -> UInt16 { UInt16(self[i]) | UInt16(self[i + 1]) << 8 }
    func le32(_ i: Int) -> UInt32 { UInt32(le16(i)) | UInt32(le16(i + 2)) << 16 }
    func le64(_ i: Int) -> UInt64 { UInt64(le32(i)) | UInt64(le32(i + 4)) << 32 }
}
