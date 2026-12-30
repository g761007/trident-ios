//
//  BuildWatcher.swift
//  Trident
//

import Foundation
import CoreServices

/// Watches the build search folders with FSEvents and calls `onChange` (on the main queue)
/// when something under a device or simulator build product, or an Xcode archive, changes. It only triggers a rescan;
/// nothing is ever installed automatically.
final class BuildWatcher {
    private var stream: FSEventStreamRef?
    private let box: Box

    /// Retained by the stream's context; forwards events to the main actor.
    private final class Box {
        let onChange: () -> Void
        /// Real paths of the archive folders being watched.
        var archiveRoots: [String] = []
        init(onChange: @escaping () -> Void) { self.onChange = onChange }
    }

    init(onChange: @escaping () -> Void) {
        box = Box(onChange: onChange)
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }

    /// (Re)starts watching existing folders among `paths` and `archiveRoots`.
    func start(paths: [String], archiveRoots: [String] = []) {
        stop()
        let existing = (paths + archiveRoots).filter { FileManager.default.fileExists(atPath: $0) }
        // FSEvents reports real paths.
        box.archiveRoots = archiveRoots.compactMap { path in
            realpath(path, nil).map { real in defer { free(real) }; return String(cString: real) }
        }
        guard !existing.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info, let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated {
                guard paths.prefix(count).contains(where: {
                    BuildWatcher.isBuildProductPath($0) || BuildWatcher.isArchivePath($0, roots: box.archiveRoots)
                }) else { return }
                box.onChange()
            }
        }
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault, callback, &context, existing as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            2.0,   // latency: Xcode writes many files per build; coalesce them
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagUseCFTypes)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// True for `…/Build/Products/<Config>-iphoneos` or `<Config>-iphonesimulator` and anything
    /// inside a `.app` there.
    /// Pure, unit tested.
    nonisolated static func isBuildProductPath(_ path: String) -> Bool {
        let parts = path.split(separator: "/")
        guard let products = parts.indices.dropFirst().first(where: { parts[$0] == "Products" && parts[$0 - 1] == "Build" }),
              products + 1 < parts.count,
              parts[products + 1].hasSuffix("-iphoneos") || parts[products + 1].hasSuffix("-iphonesimulator") else { return false }
        let rest = parts.count - (products + 2)
        return rest == 0 || parts[products + 2].hasSuffix(".app")
    }

    /// True for an archive folder, a date folder in it (an archive was moved in or deleted), an
    /// archive itself and its products; not for its dSYMs.
    /// Pure, unit tested.
    nonisolated static func isArchivePath(_ path: String, roots: [String]) -> Bool {
        let parts = path.split(separator: "/")
        for root in roots {
            let rootParts = root.split(separator: "/")
            guard parts.starts(with: rootParts) else { continue }
            let rest = parts.dropFirst(rootParts.count)
            guard let archive = rest.firstIndex(where: { $0.hasSuffix("." + ArchiveScanner.folderExtension) }) else {
                if rest.count <= 1 { return true }
                continue
            }
            if archive + 1 == parts.count || parts[archive + 1] == "Products" { return true }
        }
        return false
    }
}
