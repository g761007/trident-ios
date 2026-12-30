import Foundation
import Testing
@testable import Trident

/// Builds a fake DerivedData tree in a temporary folder.
struct FakeDerivedData {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("BuildScannerTests-\(UUID().uuidString)")
    let now = Date()

    /// Creates `<root>/<folder>/Build/Products/<config>/<name>.app`, signed `age` seconds ago.
    @discardableResult
    func app(_ name: String, folder: String = "Demo-abcdefghijklmnopqrstuvwxyzab", config: String = "Debug-iphoneos",
             bundleID: String? = nil, age: TimeInterval? = 600, workspace: String? = nil) throws -> URL {
        let fm = FileManager.default
        let project = root.appendingPathComponent(folder)
        let app = project.appendingPathComponent("Build/Products/\(config)/\(name).app")
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        if let workspace {
            let data = try PropertyListSerialization.data(fromPropertyList: ["WorkspacePath": workspace], format: .xml, options: 0)
            try data.write(to: project.appendingPathComponent("info.plist"))
        }
        let plist: [String: Any] = ["CFBundleIdentifier": bundleID ?? "com.example.\(name.lowercased())",
                                    "CFBundleName": name, "CFBundleShortVersionString": "1.0", "CFBundleVersion": "7"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        // An unsigned bundle is treated as just written (no signature yet).
        let folderTime = now.addingTimeInterval(-(age ?? 1))
        if let age {
            let signature = app.appendingPathComponent("_CodeSignature")
            try fm.createDirectory(at: signature, withIntermediateDirectories: true)
            try Data().write(to: signature.appendingPathComponent("CodeResources"))
            try fm.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: signature.appendingPathComponent("CodeResources").path)
        }
        try fm.setAttributes([.modificationDate: folderTime], ofItemAtPath: app.path)
        return app
    }
}

struct BuildScannerTests {
    @Test func listsDeviceBuildsNewestFirstAcrossProjects() throws {
        let dd = FakeDerivedData()
        try dd.app("Old", folder: "Old-aaaaaaaaaaaaaaaaaaaaaaaaaaaa", age: 3600)
        try dd.app("New", folder: "New-bbbbbbbbbbbbbbbbbbbbbbbbbbbb", age: 60)
        try dd.app("Mid", folder: "Mid-cccccccccccccccccccccccccccc", config: "release-iphoneos", age: 600)
        let result = BuildScanner.scan(roots: [dd.root], now: dd.now)
        #expect(result.builds.map(\.name) == ["New", "Mid", "Old"])
        #expect(result.builds[1].configuration == "release")   // custom lowercase configuration
        #expect(result.builds[0].info.versionText == "1.0 (7)")
        #expect(!result.hasUnsettled)
    }

    @Test func keepsTheNewestFewPerAppSoAnAppBuiltOftenDoesNotHideTheOthers() throws {
        let dd = FakeDerivedData()
        for i in 0..<12 {
            try dd.app("Lumen", folder: "P\(i)-abcdefghijklmnopqrstuvwxyzab", bundleID: "com.example.lumen", age: TimeInterval(100 + i * 10))
        }
        try dd.app("Tidepool", folder: "T-abcdefghijklmnopqrstuvwxyzab", age: 5000)
        let builds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds
        #expect(builds.filter { $0.info.bundleIdentifier == "com.example.lumen" }.count == BuildScanner.defaultLimit)
        #expect(builds.last?.name == "Tidepool")
        #expect(builds.first?.appURL.path.contains("/P0-") == true)   // the newest Lumen is kept
    }

    /// 1.4: simulator builds are listed too (they install on booted simulators); Mac builds are not.
    @Test func listsDeviceAndSimulatorBuildsButSkipsMacBuildsAndNonApps() throws {
        let dd = FakeDerivedData()
        try dd.app("Sim", config: "Debug-iphonesimulator", age: 300)
        try dd.app("Mac", config: "Debug")
        try dd.app("Device")
        try FileManager.default.createDirectory(at: dd.root.appendingPathComponent("Demo-abcdefghijklmnopqrstuvwxyzab/Build/Products/Debug-iphoneos/Kit.framework"),
                                                withIntermediateDirectories: true)
        let builds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds
        #expect(builds.map(\.name) == ["Sim", "Device"])
        #expect(builds.map(\.platform) == [.simulator, .device])
        #expect(builds.map(\.configuration) == ["Debug", "Debug"])
    }

    /// Simulator builds are made far more often than device builds: they must never push an
    /// app's device builds out of its newest few.
    @Test func simulatorBuildsDoNotPushOutDeviceBuilds() throws {
        let dd = FakeDerivedData()
        for i in 0..<6 {
            try dd.app("Lumen", folder: "S\(i)-abcdefghijklmnopqrstuvwxyzab", config: "Debug-iphonesimulator",
                       bundleID: "com.example.lumen", age: TimeInterval(100 + i * 10))
        }
        try dd.app("Lumen", folder: "D-abcdefghijklmnopqrstuvwxyzab", bundleID: "com.example.lumen", age: 5000)
        let builds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds
        #expect(builds.filter { $0.platform == .simulator }.count == BuildScanner.defaultLimit)
        #expect(builds.filter { $0.platform == .device }.map { $0.appURL.path.contains("/D-") } == [true])
    }

    @Test func configurationNameIsReadForBothPlatforms() {
        #expect(LastSeenBuild.configuration(of: URL(fileURLWithPath: "/x/Build/Products/Debug-iphoneos/A.app")) == "Debug")
        #expect(LastSeenBuild.configuration(of: URL(fileURLWithPath: "/x/Build/Products/Beta-iphonesimulator/A.app")) == "Beta")
        #expect(LastSeenBuild.configuration(of: URL(fileURLWithPath: "/x/Build/Products/Debug/A.app")) == nil)
    }

    @Test func aBuildStillBeingSignedIsLeftForTheNextScan() throws {
        let dd = FakeDerivedData()
        try dd.app("Signing", age: 1)        // signed 1 s ago: may still change
        let now = BuildScanner.scan(roots: [dd.root], now: dd.now)
        #expect(now.builds.isEmpty && now.hasUnsettled)
        let later = BuildScanner.scan(roots: [dd.root], now: dd.now.addingTimeInterval(10))
        #expect(later.builds.map(\.name) == ["Signing"] && !later.hasUnsettled)
    }

    @Test func anUnsignedBundleIsUnsettledWhileNewAndNeverListed() throws {
        let dd = FakeDerivedData()
        try dd.app("Unsigned", age: nil)     // no CodeResources yet
        let now = BuildScanner.scan(roots: [dd.root], now: dd.now)
        #expect(now.builds.isEmpty && now.hasUnsettled)
        let later = BuildScanner.scan(roots: [dd.root], now: dd.now.addingTimeInterval(1_000))
        #expect(later.builds.isEmpty && !later.hasUnsettled)   // an old unsigned folder is not a device build
    }

    @Test func projectNameComesFromWorkspacePathOrTheFolderName() throws {
        let dd = FakeDerivedData()
        try dd.app("A", folder: "SFDemo-abcdefghijklmnopqrstuvwxyzab", workspace: "/Users/x/Code/My Project.xcworkspace")
        try dd.app("B", folder: "Plain-abcdefghijklmnopqrstuvwxyzab")
        try dd.app("C", folder: "my-tool")   // no hash suffix
        let names = Dictionary(uniqueKeysWithValues: BuildScanner.scan(roots: [dd.root], now: dd.now).builds.map { ($0.name, $0.projectName) })
        #expect(names == ["A": "My Project", "B": "Plain", "C": "my-tool"])
    }

    @Test func namesOfFoldersAreCleaned() throws {
        let dd = FakeDerivedData()
        try dd.app("A", folder: "Pl\u{202E}ain\n-abcdefghijklmnopqrstuvwxyzab", config: "De\u{202E}bug-iphoneos")
        try dd.app("B", folder: "\u{202E}", config: "\u{202E}-iphoneos")
        let builds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds.sorted { $0.name < $1.name }
        #expect(builds.map(\.projectName) == ["Plain", "com.example.b"] && builds.map(\.configuration) == ["Debug", "?"])
        #expect(builds.allSatisfy { FileManager.default.fileExists(atPath: $0.appURL.path) })
    }

    @Test func aProjectBuildFolderCanBeARootAndDuplicatesAreListedOnce() throws {
        let dd = FakeDerivedData()
        try dd.app("Own", folder: "Proj-abcdefghijklmnopqrstuvwxyzab")
        let projectFolder = dd.root.appendingPathComponent("Proj-abcdefghijklmnopqrstuvwxyzab")
        let builds = BuildScanner.scan(roots: [projectFolder, dd.root], now: dd.now).builds
        #expect(builds.map(\.name) == ["Own"])
    }

    @Test func missingRootsAreIgnored() {
        #expect(BuildScanner.scan(roots: [URL(fileURLWithPath: "/nonexistent/DerivedData")], now: Date()).builds.isEmpty)
    }
}
