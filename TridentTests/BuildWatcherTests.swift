import Foundation
import Testing
@testable import Trident

struct BuildWatcherPathTests {
    @Test(arguments: [
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/Debug-iphoneos/App.app/_CodeSignature/", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/Debug-iphoneos/App.app", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/release-iphoneos/", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/Debug-iphonesimulator/App.app/", true),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/Debug/App.app/", false),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Intermediates.noindex/App.build/Debug-iphoneos/", false),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Build/Products/Debug-iphoneos/Kit.framework/", false),
        ("/Users/x/Library/Developer/Xcode/DerivedData/App-abc/Index.noindex/", false),
    ])
    func onlyDeviceAndSimulatorBuildProductsTriggerARescan(path: String, expected: Bool) {
        #expect(BuildWatcher.isBuildProductPath(path) == expected)
    }
}

@MainActor
struct BuildWatcherTests {
    /// Real FSEvents on a temporary folder: a signed product appearing triggers one callback,
    /// a change elsewhere in the build folder does not.
    @Test func reportsChangesUnderDeviceBuildProducts() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("BuildWatcherTests-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var calls = 0
        let watcher = BuildWatcher { calls += 1 }
        watcher.start(paths: [root.path])
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))

        let intermediates = root.appendingPathComponent("App-x/Build/Intermediates.noindex/App.build/Debug-iphoneos")
        try FileManager.default.createDirectory(at: intermediates, withIntermediateDirectories: true)
        try Data().write(to: intermediates.appendingPathComponent("file.o"))
        try await Task.sleep(for: .seconds(3))
        #expect(calls == 0)

        let signature = root.appendingPathComponent("App-x/Build/Products/Debug-iphoneos/App.app/_CodeSignature")
        try FileManager.default.createDirectory(at: signature, withIntermediateDirectories: true)
        try Data().write(to: signature.appendingPathComponent("CodeResources"))
        for _ in 0..<20 where calls == 0 {
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(calls >= 1)
    }
}
