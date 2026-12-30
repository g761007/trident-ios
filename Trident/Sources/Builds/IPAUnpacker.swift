//
//  IPAUnpacker.swift
//  Trident
//

import CryptoKit
import Foundation

/// Why an .ipa can't be opened, in words for the user.
nonisolated enum IPAError: Error, Equatable, Sendable {
    case unreadable
    case damaged
    case changedWhileReading
    case encrypted
    /// A compression method or a kind of file that has no place in an app.
    case unsupported
    case unsafePath(String)
    case unsafeLink(String)
    case tooLarge
    case notEnoughSpace
    case noApp
    case severalApps(Int)
    case notAnIOSApp
    case simulatorApp
    case badBundleID(String)
    case notSigned
    case noProfile
    /// The .ipa an app in the list points to now holds a different app.
    case otherApp(String)

    var message: String {
        switch self {
        case .unreadable: String(localized: "The file can't be read.")
        case .damaged: String(localized: "The file is damaged or incomplete. Export it again.")
        case .changedWhileReading: String(localized: "The file changed while Trident was reading it. Try again when the export is done.")
        case .encrypted: String(localized: "The file is protected with a password.")
        case .unsupported: String(localized: "The file uses a format Trident can't unpack. Export it again with Xcode or fastlane.")
        case .unsafePath(let path): String(localized: "Not opened for safety: it holds a file that would land outside its folder (\(Self.short(path))).")
        case .unsafeLink(let path): String(localized: "Not opened for safety: it holds a link that points outside the app (\(Self.short(path))).")
        case .tooLarge: String(localized: "Not opened for safety: unpacked, it would be far too large for an iOS app.")
        case .notEnoughSpace: String(localized: "There is not enough free space on this Mac to unpack it.")
        case .noApp: String(localized: "There is no app in it (nothing ending in .app in its Payload folder).")
        case .severalApps(let count): String(localized: "It holds \(count) apps; an .ipa must hold exactly one.")
        case .notAnIOSApp: String(localized: "It does not hold an iOS app.")
        case .simulatorApp: String(localized: "It holds a simulator build. Trident opens .ipa files for devices only; to install on a simulator, drop the .app of the simulator build instead.")
        case .badBundleID(let id): String(localized: "Its bundle identifier (\(AppBundleInfo.cleaned(id) ?? "")) is not valid: only letters, digits, hyphens, underscores and periods are allowed, and it can't start with a hyphen.")
        case .notSigned: String(localized: "The app in it is not signed. Export it again with signing.")
        case .noProfile: String(localized: "The app in it has no provisioning profile, as in an App Store download, so it can't be installed directly. Export it for Release Testing (Ad Hoc) or Debugging (Development).")
        case .otherApp(let name): String(localized: "It now holds another app (\(name)). Drop it on the window to use it.")
        }
    }

    /// The end of a path, by Unicode scalars: one character can hold thousands of them.
    private static func short(_ path: String) -> String {
        let scalars = AppBundleInfo.visible(path).unicodeScalars
        return (scalars.count > 60 ? "…" : "") + String(String.UnicodeScalarView(scalars.suffix(60)))
    }
}

/// One version of an .ipa on disk: a new export to the same path is another stamp.
nonisolated struct IPAStamp: Equatable, Sendable {
    let path: String
    let modified: Date
    let size: UInt64

    init?(_ url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let modified = attributes[.modificationDate] as? Date, let size = attributes[.size] as? NSNumber else { return nil }
        path = url.standardizedFileURL.path
        self.modified = modified
        self.size = size.uint64Value
    }

    /// The name of its folder in the store. The same .ipa always unpacks to the same path, so
    /// unpacking it again gives the same `BuildIdentity` (Retry, Install Anyway).
    var key: String {
        SHA256.hash(data: Data("\(path)\n\(modified.timeIntervalSinceReferenceDate)\n\(size)".utf8))
            .prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}

/// Unpacks the one app of an .ipa into a new, empty folder and checks it. Never runs anything in it.
///
/// Every entry is checked before the first byte is written. Files are only created, never opened
/// if they exist (`O_EXCL`), and links are made after all files, so no file can be written through
/// a link; then each link must really end inside the app.
nonisolated enum IPAUnpacker {
    struct Limits: Sendable {
        /// Apple's limit for an uncompressed app is 4 GB.
        var totalSize: UInt64 = 4 << 30
        var entries = 100_000
        /// Unpacked size against the size of the .ipa. Real apps are around 2 to 5; checked only
        /// above `ratioFloor`, because a small file can shrink a lot.
        var ratio: UInt64 = 100
        var ratioFloor: UInt64 = 100 << 20
    }

    private enum Kind { case folder, file, link }
    private struct Item {
        var entry: ZipArchive.Entry
        var kind: Kind
        var path: String
    }

    /// - Parameters:
    ///   - folder: an existing, empty folder; on an error the caller deletes it.
    ///   - now: files dated later than this (another time zone, a wrong clock) get this date, so
    ///     the build does not look unfinished.
    ///   - progress: 0...1, called on the calling thread.
    /// - Returns: `<folder>/Payload/<App>.app`.
    static func unpack(_ ipa: URL, into folder: URL, limits: Limits = Limits(), now: Date = Date(),
                       progress: (Double) -> Void = { _ in }) throws -> URL {
        let zip = try ZipArchive(url: ipa, maxEntries: limits.entries)
        let (appName, items) = try plan(zip.entries, limits: limits)
        let total = try totalSize(of: items, archiveSize: zip.fileSize, limits: limits)
        let capacity = try? folder.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        if let capacity, capacity >= 0, UInt64(capacity) < total + 100 << 20 { throw IPAError.notEnoughSpace }

        let app = folder.appendingPathComponent("Payload/\(appName)")
        try write(items, of: zip, to: folder, total: total, now: now, progress: progress)
        try checkLinks(items, in: folder, app: app)
        try checkApp(app)
        return app
    }

    // MARK: Checks before writing

    /// Checks every path and picks the entries of the one app. The rest (Symbols, SwiftSupport…)
    /// is not needed to install and is not written.
    private static func plan(_ entries: [ZipArchive.Entry], limits: Limits) throws -> (app: String, items: [Item]) {
        var items: [Item] = []
        for entry in entries {
            try Task.checkCancellation()
            // No system call takes a longer path. The checks below split at the byte "/", like the
            // system. Swift and Foundation work with characters, and a combining character next to
            // a "/" makes one character of both: a name no app has, and one the two sides would
            // read differently.
            guard entry.path.utf8.count < Int(PATH_MAX),
                  entry.path.utf8.count(where: { $0 == slash }) == entry.path.count(where: { $0 == "/" }) else {
                throw IPAError.unsafePath(entry.path)
            }
            var path = entry.path
            var kind = Kind.file
            if path.hasSuffix("/") {
                path.removeLast()
                kind = .folder
            }
            let parts = components(path)
            guard !path.isEmpty, !path.utf8.contains(0), !parts.contains(where: { ["", ".", ".."].contains($0) }) else {
                throw IPAError.unsafePath(entry.path)
            }
            switch entry.mode.map({ mode_t($0) & S_IFMT }) {
            case nil, 0, S_IFREG: break
            case S_IFDIR: kind = .folder
            case S_IFLNK where kind == .file: kind = .link
            default: throw IPAError.unsupported   // a device, a socket…
            }
            items.append(Item(entry: entry, kind: kind, path: path))
        }

        // Hidden names are leftovers of the Mac that made the zip ("._Lumen.app").
        let apps = Set(items.compactMap { item -> Substring? in
            let parts = components(item.path)
            guard parts.count >= 2, parts[0] == "Payload", parts[1].lowercased().hasSuffix(".app"), !parts[1].hasPrefix(".") else { return nil }
            return parts[1]
        })
        guard let app = apps.first else { throw IPAError.noApp }
        guard apps.count == 1 else { throw IPAError.severalApps(apps.count) }

        let root = "Payload/\(app)"
        items = items.filter { $0.path == root || $0.path.hasPrefix(root + "/") }

        // The app itself must be a real folder: a link here would make all later checks look elsewhere.
        if let itself = items.first(where: { $0.path == root }), itself.kind != .folder {
            throw itself.kind == .link ? IPAError.unsafeLink(root) : IPAError.notAnIOSApp
        }

        // One name, one entry, and nothing inside a file or a link. Compared the way a Mac disk
        // does: "Data" and "data" are the same name.
        var kinds: [String: Kind] = [:]
        for item in items {
            guard kinds.updateValue(item.kind, forKey: diskKey(item.path)) == nil else { throw IPAError.damaged }
        }
        // Folders that are only named in a path are made as well, so they count as entries.
        var parents: Set<String> = []
        var count = items.count
        for item in items {
            try Task.checkCancellation()
            var parent = diskKey(item.path)
            while let end = parent.utf8.lastIndex(of: slash) {
                parent = String(parent[..<end])
                guard parents.insert(parent).inserted else { break }    // seen, and all above it
                if let kind = kinds[parent] {
                    guard kind == .folder else { throw kind == .link ? IPAError.unsafeLink(item.path) : IPAError.damaged }
                } else {
                    count += 1
                    guard count <= limits.entries else { throw IPAError.tooLarge }
                }
            }
        }
        return (String(app), items)
    }

    private static let slash = UInt8(ascii: "/")

    /// The parts of a path the way the system sees them.
    private static func components(_ path: String) -> [Substring] {
        path.utf8.split(separator: slash, omittingEmptySubsequences: false).map { Substring($0) }
    }

    private static func diskKey(_ path: String) -> String {
        path.decomposedStringWithCanonicalMapping.lowercased()
    }

    /// The declared total, refused when it makes no sense for an app. `ZipArchive` stops an entry
    /// that gives more than it declared, so the real total can't be larger than this one.
    private static func totalSize(of items: [Item], archiveSize: UInt64, limits: Limits) throws -> UInt64 {
        var total: UInt64 = 0
        for item in items {
            let (sum, overflow) = total.addingReportingOverflow(item.entry.size)
            guard !overflow, sum <= limits.totalSize else { throw IPAError.tooLarge }
            total = sum
        }
        if total > limits.ratioFloor, total / max(archiveSize, 1) >= limits.ratio { throw IPAError.tooLarge }
        return total
    }

    // MARK: Writing

    private static func write(_ items: [Item], of zip: ZipArchive, to folder: URL, total: UInt64, now: Date,
                              progress: (Double) -> Void) throws {
        var made: Set<String> = []
        func makeFolder(_ path: String) throws {
            guard !path.isEmpty, !made.contains(path) else { return }
            try Task.checkCancellation()
            try makeFolder((path as NSString).deletingLastPathComponent)
            guard mkdir(folder.appendingPathComponent(path).path, 0o700) == 0 else { throw failure(path) }
            made.insert(path)
        }

        var written: UInt64 = 0
        for item in items where item.kind != .link {
            try Task.checkCancellation()
            if item.kind == .folder {
                try makeFolder(item.path)
                continue
            }
            try makeFolder((item.path as NSString).deletingLastPathComponent)
            let fd = open(folder.appendingPathComponent(item.path).path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw failure(item.path) }
            defer { close(fd) }
            try zip.unpack(item.entry) { bytes in
                var rest = bytes
                while !rest.isEmpty {
                    let n = Darwin.write(fd, rest.baseAddress, rest.count)
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else { throw failure(item.path) }
                    rest = UnsafeRawBufferPointer(rebasing: rest[n...])
                }
                written += UInt64(bytes.count)
                if total > 0 { progress(Double(written) / Double(total)) }
            }
            // Never set-user-ID and the like; a zip without modes gets the usual ones for a program.
            fchmod(fd, item.entry.mode.map { mode_t($0) & 0o777 | 0o400 } ?? 0o755)
            setTime(fd, item.entry.modified, now: now)
        }
        try removeAppleDoubles(items, in: folder)

        for item in items where item.kind == .link {
            var target: [UInt8] = []
            guard item.entry.size < UInt64(PATH_MAX) else { throw IPAError.unsafeLink(item.path) }
            try zip.unpack(item.entry) { target += $0 }
            guard let text = String(validating: target, as: UTF8.self), !text.isEmpty, !text.utf8.contains(0),
                  !text.hasPrefix("/") else { throw IPAError.unsafeLink(item.path) }
            try makeFolder((item.path as NSString).deletingLastPathComponent)
            guard symlink(text, folder.appendingPathComponent(item.path).path) == 0 else { throw failure(item.path) }
        }

        // Last, and from the inside out: writing into a folder changes its date.
        // Folders the zip does not list too, or the app would look as if it were still being written.
        let listed = Dictionary(items.filter { $0.kind == .folder }.map { ($0.path, $0.entry) }, uniquingKeysWith: { first, _ in first })
        for path in made.sorted(by: { $0.utf8.count > $1.utf8.count }) {
            let fd = open(folder.appendingPathComponent(path).path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { throw failure(path) }
            defer { close(fd) }
            // Always open to the user, or the folder could not be deleted later.
            fchmod(fd, listed[path]?.mode.map { mode_t($0) & 0o777 | 0o700 } ?? 0o755)
            setTime(fd, listed[path]?.modified, now: now)
        }
    }

    /// `ditto` stores a file's extended attributes as a second file, "._name", and puts them back
    /// when it unpacks. They were never files of the app, and as files they would break its signature.
    private static func removeAppleDoubles(_ items: [Item], in folder: URL) throws {
        let paths = Set(items.map(\.path))
        for item in items where item.kind == .file {
            let name = (item.path as NSString).lastPathComponent
            guard name.hasPrefix("._"),
                  paths.contains((item.path as NSString).deletingLastPathComponent + "/" + name.dropFirst(2)) else { continue }
            let url = folder.appendingPathComponent(item.path)
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            if try file.read(upToCount: 4) == Data([0x00, 0x05, 0x16, 0x07]) { unlink(url.path) }
        }
    }

    private static func setTime(_ fd: Int32, _ date: Date?, now: Date) {
        let time = timeval(tv_sec: Int(min(date ?? now, now).timeIntervalSince1970.rounded(.down)), tv_usec: 0)
        futimes(fd, [time, time])
    }

    private static func failure(_ path: String) -> IPAError {
        switch errno {
        case ENOSPC, EDQUOT: .notEnoughSpace
        case EEXIST, ELOOP: .damaged
        case ENAMETOOLONG: .unsafePath(path)
        default: .unreadable
        }
    }

    // MARK: Checks after writing

    /// Follows each link the way the system does: it must end at something inside the app.
    private static func checkLinks(_ items: [Item], in folder: URL, app: URL) throws {
        let links = items.filter { $0.kind == .link }
        guard !links.isEmpty else { return }
        guard let root = realPath(folder).map({ $0 + "/Payload/" + app.lastPathComponent }) else { throw IPAError.damaged }
        for link in links {
            guard let end = realPath(folder.appendingPathComponent(link.path)), end == root || end.hasPrefix(root + "/") else {
                throw IPAError.unsafeLink(link.path)
            }
        }
    }

    private static func realPath(_ url: URL) -> String? {
        guard let real = realpath(url.path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    private static func checkApp(_ app: URL) throws {
        let info: AppBundleInfo
        do {
            info = try AppBundleInfo.read(appURL: app)
        } catch let error as BadBundleID {
            throw IPAError.badBundleID(error.id)
        } catch is SmallFile.TooLarge {
            throw IPAError.tooLarge
        } catch {
            throw IPAError.notAnIOSApp
        }
        // A simulator app runs on this Mac as the user, without the check macOS makes for a download.
        guard info.platform != .simulator else { throw IPAError.simulatorApp }
        // An app that names no platform is refused too: it would be allowed on simulators.
        guard info.platform == .device,
              let data = try? SmallFile.read(app.appendingPathComponent("Info.plist")),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let executable = plist["CFBundleExecutable"] as? String, !executable.isEmpty, !executable.contains("/"),
              (try? app.appendingPathComponent(executable).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
            throw IPAError.notAnIOSApp
        }
        guard info.buildDate != nil else { throw IPAError.notSigned }
        do {
            _ = try SmallFile.read(app.appendingPathComponent(ProfileReader.fileName), followsLinks: false)
        } catch is SmallFile.TooLarge {
            throw IPAError.tooLarge
        } catch CocoaError.fileReadNoSuchFile {
            throw IPAError.noProfile
        } catch {
            throw IPAError.unsupported     // a link
        }
    }
}
