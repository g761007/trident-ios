import Foundation
import Testing
@testable import Trident

/// Builds a fake Archives folder.
struct FakeArchives {
    let root: URL
    let now = Date()

    init() throws { root = try makeTestFolder("ArchiveScannerTests") }

    /// `<root>/<day>/<name>.xcarchive`, finished `age` seconds ago.
    @discardableResult
    func archive(_ name: String, app: String? = "Lumen", id: String = "com.example.lumen", build: String = "318", day: String? = "2026-01-02",
                 age: TimeInterval = 600, platform: String = "iphoneos", isMac: Bool = false, hasInfo: Bool = true, signed: Bool = true,
                 profile: Data? = nil) throws -> URL {
        let fm = FileManager.default
        let date = now.addingTimeInterval(-age)
        let archive = (day.map { root.appendingPathComponent($0) } ?? root).appendingPathComponent("\(name).xcarchive")
        var touched = [archive]
        try fm.createDirectory(at: archive.appendingPathComponent("Products"), withIntermediateDirectories: true)
        if let app {
            let url = archive.appendingPathComponent("Products/Applications/\(app).app")
            let contents = isMac ? url.appendingPathComponent("Contents") : url
            try fm.createDirectory(at: contents.appendingPathComponent("_CodeSignature"), withIntermediateDirectories: true)
            try FakeIPA.plist(id: id, name: app, build: build, platform: platform).write(to: contents.appendingPathComponent("Info.plist"))
            let resources = contents.appendingPathComponent("_CodeSignature/CodeResources")
            if signed { try Data().write(to: resources); touched.append(resources) }
            try profile?.write(to: url.appendingPathComponent("embedded.mobileprovision"))
            touched.append(url)
        }
        if hasInfo {
            let info = archive.appendingPathComponent("Info.plist")
            let plist: [String: Any] = app == nil ? ["ArchiveVersion": 2] : ["ArchiveVersion": 2, "ApplicationProperties": ["CFBundleIdentifier": id]]
            try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: info)
            touched.append(info)
        }
        for url in touched { try fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path) }
        return archive
    }

    func scan(derivedData: [URL] = [], later: TimeInterval = 0) -> BuildScanner.Result {
        BuildScanner.scan(roots: derivedData, archiveRoots: [root], now: now.addingTimeInterval(later))
    }
}

struct ArchiveScannerTests {
    /// The user's case: DerivedData still has an older build than the archive that was exported.
    @Test func anArchiveIsListedWithTheBuildsByDate() throws {
        let archives = try FakeArchives(), dd = FakeDerivedData()
        try dd.app("Lumen", bundleID: "com.example.lumen", age: 9_000)
        try archives.archive("Lumen 2026-1-2", age: 600)
        let builds = archives.scan(derivedData: [dd.root]).builds
        #expect(builds.map(\.isArchive) == [true, false])
        #expect(builds.map(\.configuration) == ["Archive", "Debug"])
        #expect(builds[0].info.versionText == "4.2.0 (318)" && builds[0].platform == .device)
        #expect(LastSeenBuild.configuration(of: builds[0].appURL) == "Archive")
    }

    /// Archives and builds have their own limits: neither pushes the other out.
    @Test func archivesAndBuildsDoNotPushEachOtherOut() throws {
        let archives = try FakeArchives(), dd = FakeDerivedData()
        for i in 0..<6 {
            try archives.archive("Lumen \(i)", build: "\(400 - i)", age: TimeInterval(100 + i))
            try dd.app("Lumen", folder: "P\(i)-abcdefghijklmnopqrstuvwxyzab", bundleID: "com.example.lumen", age: TimeInterval(5_000 + i))
        }
        try archives.archive("Quill", app: "Quill", id: "com.example.quill", age: 90_000)
        let builds = archives.scan(derivedData: [dd.root]).builds
        #expect(builds.filter { $0.isArchive && $0.name == "Lumen" }.map(\.info.build) == ["400", "399", "398"])
        #expect(builds.filter { !$0.isArchive }.count == BuildScanner.defaultLimit)
        #expect(builds.last?.name == "Quill")
    }

    @Test func onlySignedIOSAppsAreListed() throws {
        let archives = try FakeArchives()
        try archives.archive("Mac", app: "Mac", platform: "macosx", isMac: true)
        try archives.archive("TV", app: "TV", platform: "appletvos")
        try archives.archive("Library", app: nil)
        try archives.archive("Unsigned", signed: false)
        try archives.archive("Moved", app: "Moved", id: "com.example.moved", day: nil)   // directly in the folder
        let result = archives.scan()
        #expect(result.builds.map(\.name) == ["Moved"] && !result.hasUnsettled)
    }

    @Test func anArchiveStillBeingWrittenWaits() throws {
        let archives = try FakeArchives()
        let unfinished = try archives.archive("Lumen", age: 1, hasInfo: false)
        #expect(archives.scan() == .init(builds: [], hasUnsettled: true))
        #expect(archives.scan(later: 60) == .init(builds: []))          // given up by Xcode: never listed
        try FileManager.default.removeItem(at: unfinished)
        try archives.archive("Lumen", age: 1)
        #expect(archives.scan() == .init(builds: [], hasUnsettled: true))
        #expect(archives.scan(later: 10).builds.map(\.name) == ["Lumen"])
    }

    @Test func archivesForTheAppStoreAreMarked() throws {
        let archives = try FakeArchives()
        try archives.archive("Store", build: "3", age: 100, profile: FakeIPA.profile(devices: nil))
        try archives.archive("Ad Hoc", build: "2", age: 200, profile: FakeIPA.profile(devices: ["A"]))
        try archives.archive("No profile", build: "1", age: 300)
        let builds = archives.scan().builds
        #expect(builds.map(\.info.build) == ["3", "2", "1"] && builds.map(\.isForStore) == [true, false, false])
    }

    @Test func theLocationSetInXcodeComesFirstWhenItIsAbsolute() {
        let standard = ArchiveScanner.roots(customLocation: nil)
        #expect(standard.map(\.lastPathComponent) == ["Archives"])
        #expect(ArchiveScanner.roots(customLocation: "/Volumes/Work/My Archives").map(\.path) == ["/Volumes/Work/My Archives", standard[0].path])
        #expect(ArchiveScanner.roots(customLocation: "relative") == standard && ArchiveScanner.roots(customLocation: "") == standard)
    }
}

struct ArchiveWatcherPathTests {
    @Test(arguments: [
        ("/x/Archives", true), ("/x/Archives/2026-01-02/", true),        // an archive was moved in or deleted
        ("/x/Archives/2026-01-02/Lumen.xcarchive/", true),
        ("/x/Archives/2026-01-02/Lumen.xcarchive/Products/Applications/Lumen.app/", true),
        ("/x/Archives/2026-01-02/Lumen.xcarchive/dSYMs/Lumen.app.dSYM/", false),
        ("/x/Archives/2026-01-02/other/", false), ("/x/ArchivesOld/2026-01-02/", false), ("/x", false),
    ])
    func onlyArchivesTriggerARescan(path: String, expected: Bool) {
        #expect(BuildWatcher.isArchivePath(path, roots: ["/x/Archives"]) == expected)
    }
}

@MainActor
struct ArchiveWatcherTests {
    /// Real FSEvents: Xcode moves a finished archive into the date folder.
    @Test func reportsAnArchiveMovedIn() async throws {
        let archives = try FakeArchives()
        let elsewhere = try FakeArchives().archive("Lumen", day: nil)
        var calls = 0
        let watcher = BuildWatcher { calls += 1 }
        watcher.start(paths: [], archiveRoots: [archives.root.path])
        defer { watcher.stop() }
        try await Task.sleep(for: .milliseconds(500))
        let day = archives.root.appendingPathComponent("2026-01-02")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: elsewhere, to: day.appendingPathComponent("Lumen.xcarchive"))
        for _ in 0..<20 where calls == 0 { try await Task.sleep(for: .milliseconds(500)) }
        #expect(calls >= 1)
    }
}
