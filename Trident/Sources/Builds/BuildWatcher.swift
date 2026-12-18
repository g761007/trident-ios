//
//  BuildWatcher.swift
//  Trident
//

import Foundation
import CoreServices

/// Watches the build search folders with FSEvents and calls `onChange` (on the main queue)
/// when something under a device or simulator build product changes. It only triggers a rescan;
/// nothing is ever installed automatically.
final class BuildWatcher {
    private var stream: FSEventStreamRef?
    private let box: Box

    /// Retained by the stream's context; forwards events to the main actor.
    private final class Box {
        let onChange: () -> Void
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

    /// (Re)starts watching existing folders among `paths`.
    func start(paths: [String]) {
        stop()
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }

        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, eventPaths, _, _ in
            guard let info, let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] else { return }
            guard paths.prefix(count).contains(where: BuildWatcher.isBuildProductPath) else { return }
            let box = Unmanaged<Box>.fromOpaque(info).takeUnretainedValue()
            MainActor.assumeIsolated { box.onChange() }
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
}
