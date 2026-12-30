//
//  SmallFile.swift
//  Trident
//

import Foundation

/// Reads a file that is needed whole: an app's Info.plist or its provisioning profile. Real ones
/// are far below 1 MB; the size is checked on the open file, before anything is read into memory.
nonisolated enum SmallFile {
    static let limit = 4 << 20

    struct TooLarge: Error {}

    static func read(_ url: URL, followsLinks: Bool = true) throws -> Data {
        // O_NONBLOCK: opening a named pipe would wait for a writer.
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC | (followsLinks ? 0 : O_NOFOLLOW))
        guard fd >= 0 else { throw CocoaError(errno == ENOENT ? .fileReadNoSuchFile : .fileReadUnknown) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { throw CocoaError(.fileReadUnknown) }
        guard info.st_size <= limit else { throw TooLarge() }
        return try file.read(upToCount: limit) ?? Data()
    }
}
