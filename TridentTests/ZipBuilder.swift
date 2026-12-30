import Foundation
import zlib
@testable import Trident

/// Writes zip files by hand, also broken and hostile ones no normal tool makes.
struct ZipBuilder {
    struct Entry {
        var name: String
        var data = Data()
        /// Unix mode with file type bits.
        var mode: UInt32 = 0o100644
        var compress = false
        var modified = Date(timeIntervalSince1970: 1_700_000_000)
        /// Lies, for hostile files; nil writes the truth.
        var declaredSize: UInt32?
        var crc: UInt32?
        var localName: String?
        var method: UInt16?
        var flags: UInt16 = 0
        /// Points at the data of an earlier entry (overlapping entries).
        var sameDataAs: Int?

        static func file(_ name: String, _ text: String = "x", mode: UInt32 = 0o100644) -> Entry {
            Entry(name: name, data: Data(text.utf8), mode: mode)
        }
        static func folder(_ name: String) -> Entry { Entry(name: name + "/", mode: 0o040755) }
        static func link(_ name: String, to target: String) -> Entry { Entry(name: name, data: Data(target.utf8), mode: 0o120755) }
    }

    static func zip(_ entries: [Entry]) -> Data {
        var out = Data(), directory = Data(), offsets: [UInt32] = []
        for e in entries {
            let packed = e.compress ? deflate(e.data) : e.data
            let method = e.method ?? (e.compress ? 8 : 0)
            let crc = e.crc ?? UInt32(e.data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt($0.count)) })
            let size = e.declaredSize ?? UInt32(e.data.count)
            let name = Data(e.name.utf8), local = Data((e.localName ?? e.name).utf8)
            // Extended timestamp: flags 1, change time in UTC.
            var extra = Data()
            extra.le(UInt16(0x5455)); extra.le(UInt16(5)); extra.append(1)
            extra.le(UInt32(bitPattern: Int32(e.modified.timeIntervalSince1970)))

            if let same = e.sameDataAs {
                offsets.append(offsets[same])
            } else {
                offsets.append(UInt32(out.count))
                out.le(UInt32(0x0403_4b50)); out.le(UInt16(20)); out.le(e.flags); out.le(method); out.le(UInt32(0))
                out.le(crc); out.le(UInt32(packed.count)); out.le(size)
                out.le(UInt16(local.count)); out.le(UInt16(extra.count))
                out += local + extra + packed
            }
            directory.le(UInt32(0x0201_4b50)); directory.le(UInt16(3 << 8 | 20)); directory.le(UInt16(20)); directory.le(e.flags)
            directory.le(method); directory.le(UInt32(0)); directory.le(crc); directory.le(UInt32(packed.count)); directory.le(size)
            directory.le(UInt16(name.count)); directory.le(UInt16(extra.count)); directory.le(UInt16(0)); directory.le(UInt16(0)); directory.le(UInt16(0))
            directory.le(e.mode << 16); directory.le(offsets.last!)
            directory += name + extra
        }
        let start = UInt32(out.count)
        out += directory
        out.le(UInt32(0x0605_4b50)); out.le(UInt32(0)); out.le(UInt16(entries.count)); out.le(UInt16(entries.count))
        out.le(UInt32(directory.count)); out.le(start); out.le(UInt16(0))
        return out
    }

    private static func deflate(_ data: Data) -> Data {
        var stream = z_stream()
        deflateInit2_(&stream, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var input = [UInt8](data), output = [UInt8](repeating: 0, count: data.count + 1024)
        let made = input.withUnsafeMutableBufferPointer { source in
            output.withUnsafeMutableBufferPointer { target -> Int in
                stream.next_in = source.baseAddress; stream.avail_in = uInt(source.count)
                stream.next_out = target.baseAddress; stream.avail_out = uInt(target.count)
                zlib.deflate(&stream, Z_FINISH)
                return target.count - Int(stream.avail_out)
            }
        }
        return Data(output[..<made])
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) { Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) } }
}

/// Fake .ipa files of made-up apps.
enum FakeIPA {
    static func plist(id: String = "com.example.lumen", name: String = "Lumen", build: String = "318", platform: String? = "iphoneos") -> Data {
        var dict: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleExecutable": name,
                                   "CFBundleShortVersionString": "4.2.0", "CFBundleVersion": build]
        dict["DTPlatformName"] = platform
        return try! PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
    }

    /// Like a real profile: a plist between bytes that are not text. No devices: for the App Store.
    static func profile(devices: [String]?) -> Data {
        var dict: [String: Any] = ["Name": "Test"]
        dict["ProvisionedDevices"] = devices
        let plist = try! PropertyListSerialization.data(fromPropertyList: dict, format: .xml, options: 0)
        return Data([0x30, 0x82, 0xFF, 0x04, 0xD8, 0x80]) + plist + Data([0xA0, 0x82, 0x0C, 0xFE])
    }

    /// A complete little app: Info.plist, program, signature, profile.
    static func app(id: String = "com.example.lumen", name: String = "Lumen", build: String = "318", platform: String? = "iphoneos",
                    signed: Bool = true, profile: Bool = true) -> [ZipBuilder.Entry] {
        let root = "Payload/\(name).app"
        var entries: [ZipBuilder.Entry] = [.folder("Payload"), .folder(root),
            .init(name: root + "/Info.plist", data: plist(id: id, name: name, build: build, platform: platform)),
            .file(root + "/\(name)", "program", mode: 0o100755)]
        if signed { entries += [.folder(root + "/_CodeSignature"), .file(root + "/_CodeSignature/CodeResources")] }
        if profile { entries.append(.file(root + "/embedded.mobileprovision")) }
        return entries
    }

    /// Writes an .ipa that was finished `age` seconds ago.
    @discardableResult
    static func write(_ entries: [ZipBuilder.Entry], to url: URL, age: TimeInterval = 60) throws -> URL {
        try write(ZipBuilder.zip(entries), to: url, age: age)
    }

    @discardableResult
    static func write(_ data: Data, to url: URL, age: TimeInterval = 60) throws -> URL {
        try data.write(to: url)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }
}

/// A new folder in the temporary folder, by its real path.
func makeTestFolder(_ name: String) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    let real = realpath(url.path, nil)!
    defer { free(real) }
    return URL(fileURLWithPath: String(cString: real), isDirectory: true)
}
