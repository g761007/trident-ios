import Foundation
import Testing
@testable import Trident

/// Plan §2.5 step 2: 1.2 settings → per-app roster and last batches. Uses throwaway suites only.
@Suite(.serialized)
struct SettingsMigrationTests {
    let now = Date(timeIntervalSince1970: 2_000_000)

    /// Fake Info.plist reads: path → bundle id (missing paths return nil).
    let apps: [String: (id: String, name: String)] = [
        "/dd/Lumen-Debug.app": ("com.example.lumen", "Lumen"),
        "/dd/Lumen-Release.app": ("com.example.lumen", "Lumen"),
        "/dd/Tidepool.app": ("com.example.tidepool", "Tidepool"),
        "/dd/Quill.app": ("com.example.quill", "Quill"),
    ]
    func readInfo(_ path: String) -> AppBundleInfo? {
        apps[path].map { AppBundleInfo(bundleIdentifier: $0.id, displayName: $0.name) }
    }
    func build(_ id: String, _ name: String, age: TimeInterval) -> BuildCandidate {
        BuildCandidate(appURL: URL(fileURLWithPath: "/dd/\(name)-scan.app"),
                       info: AppBundleInfo(bundleIdentifier: id, displayName: name),
                       buildDate: now.addingTimeInterval(-age), configuration: "Debug", projectName: name)
    }
    func migrate(last: String? = nil, recent: [String] = [], targets: [String: [String]] = [:], groups: [DeviceGroup] = [],
                 lastBatch: LastBatch? = nil, checked: [String] = [], builds: [BuildCandidate] = []) -> SettingsMigration.Result {
        SettingsMigration.migrate(lastAppPath: last, recentPaths: recent, lastTargets: targets, groups: groups,
                                  lastBatch: lastBatch, checkedIDs: checked, builds: builds, readInfo: readInfo, now: now)
    }

    @Test func theLastAppIsOneThenTheRecentListInOrder() {
        let r = migrate(last: "/dd/Quill.app", recent: ["/dd/Tidepool.app", "/dd/Quill.app", "/dd/Lumen-Debug.app"])
        #expect(r.roster.entries.map(\.displayName) == ["Quill", "Tidepool", "Lumen"])
        #expect(r.roster.entries.map(\.slot) == [1, 2, 3])
        #expect(r.roster.highestSlotEverUsed == 3)
    }

    @Test func anAppWithoutANameGetsTheCleanedNameOfItsFolder() {
        let path = "/dd/Lu\u{202E}m\nen.app"
        let r = SettingsMigration.migrate(lastAppPath: path, recentPaths: [], lastTargets: [:], groups: [], lastBatch: nil, checkedIDs: [], builds: [],
                                          readInfo: { _ in AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: nil) }, now: now)
        #expect(r.roster.entries.map(\.displayName) == ["Lumen"] && r.roster.entries.first?.preferredPath == path)
    }

    @Test func debugAndReleaseOfOneAppCountOnceWithTheMoreRecentPath() {
        let r = migrate(last: "/dd/Lumen-Release.app", recent: ["/dd/Lumen-Release.app", "/dd/Lumen-Debug.app", "/dd/Tidepool.app"])
        #expect(r.roster.entries.map(\.id) == ["com.example.lumen", "com.example.tidepool"])
        #expect(r.roster.entry("com.example.lumen")?.preferredPath == "/dd/Lumen-Release.app")
    }

    @Test func goneAppsAreLeftOut() {
        let r = migrate(last: "/dd/Gone.app", recent: ["/dd/Gone.app", "/dd/Tidepool.app"])
        #expect(r.roster.entries.map(\.displayName) == ["Tidepool"])
        #expect(r.roster.entries.first?.slot == 1)
        #expect(r.currentBundleID == nil)
    }

    @Test func appsKnownOnlyFromTargetsOrGroupsAreAddedWhenTheyHaveABuildNewestFirst() {
        let group = DeviceGroup(name: "QA", members: [], bundleIDs: ["com.example.orbit"])
        let r = migrate(recent: ["/dd/Tidepool.app"], targets: ["com.example.nova": ["A"], "com.example.nobuild": ["A"]],
                        groups: [group],
                        builds: [build("com.example.orbit", "Orbit", age: 600), build("com.example.nova", "Nova", age: 60),
                                 build("com.example.unknown", "Unknown", age: 1)])
        #expect(r.roster.entries.map(\.displayName) == ["Tidepool", "Nova", "Orbit"])   // no build → not listed
    }

    @Test func moreThanNineAppsLeaveTheRestWithoutANumber() {
        let builds = (1...11).map { build("com.example.app\($0)", "App\($0)", age: TimeInterval($0)) }
        let r = migrate(targets: Dictionary(uniqueKeysWithValues: builds.map { ($0.info.bundleIdentifier, ["A"]) }), builds: builds)
        #expect(r.roster.entries.count == 11)
        #expect(r.roster.entries.compactMap(\.slot) == Array(1...9))
        #expect(r.roster.highestSlotEverUsed == 9)
    }

    @Test func eachAppGetsItsLastBatchAndTheGlobalOneOnlyFillsAGap() {
        let group = DeviceGroup(name: "QA", members: [.init(id: "A", name: "Test A")])
        let r = migrate(targets: ["com.example.lumen": ["A", "B"]], groups: [group],
                        lastBatch: LastBatch(appPath: "/dd/Lumen-Debug.app", deviceIDs: ["Z"]))
        #expect(r.records["com.example.lumen"]?.deviceIDs == ["A", "B"])          // not replaced by the global one
        #expect(r.records["com.example.lumen"]?.results.map(\.deviceName) == ["Test A", ""])
        #expect(r.records["com.example.lumen"]?.results.allSatisfy { $0.outcome == .imported } == true)

        let gap = migrate(targets: ["com.example.lumen": ["A"]], lastBatch: LastBatch(appPath: "/dd/Tidepool.app", deviceIDs: ["C"]))
        #expect(gap.records["com.example.tidepool"]?.deviceIDs == ["C"])
    }

    @Test func theCurrentAppStartsWithItsLastBatchElseTheOldChecks() {
        let withRecord = migrate(last: "/dd/Lumen-Debug.app", targets: ["com.example.lumen": ["A"]], checked: ["X"])
        #expect(withRecord.currentBundleID == "com.example.lumen")
        #expect(withRecord.checked == ["A"])
        let without = migrate(last: "/dd/Quill.app", targets: ["com.example.lumen": ["A"]], checked: ["X"])
        #expect(without.checked == ["X"])
    }

    @Test func runWritesTheNewKeysOnceAndARerunChangesNothing() throws {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let d = store.defaults
        d.set("/dd/Lumen-Debug.app", forKey: "LastAppBundlePath")
        d.set(["/dd/Lumen-Debug.app", "/dd/Tidepool.app"], forKey: "RecentAppBundlePaths")
        d.set(["com.example.lumen": ["A"]], forKey: "LastTargetsByBundleID")
        d.set(["X"], forKey: "CheckedDeviceIDs")

        let first = try #require(SettingsMigration.run(defaults: d, builds: { [] }, readInfo: readInfo, now: now))
        #expect(d.integer(forKey: SettingsMigration.schemaKey) == 2)
        #expect(AppRoster.decode(d.data(forKey: SettingsMigration.rosterKey)) == first.roster)
        #expect(AppBatchRecord.decodeAll(d.data(forKey: SettingsMigration.recordsKey)) == first.records)
        #expect(d.stringArray(forKey: "CheckedDeviceIDs") == ["A"])

        // The user removes Tidepool and adds Quill; a second run must not renumber anything.
        var roster = first.roster
        roster.remove(bundleID: "com.example.tidepool")
        roster.add(bundleID: "com.example.quill", displayName: "Quill", path: "/dd/Quill.app", now: now)
        d.set(roster.encoded(), forKey: SettingsMigration.rosterKey)
        #expect(SettingsMigration.run(defaults: d, builds: { [] }, readInfo: readInfo, now: now) == nil)
        #expect(AppRoster.decode(d.data(forKey: SettingsMigration.rosterKey)) == roster)
    }

    @Test func aFreshInstallGetsAnEmptyRoster() throws {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let r = try #require(SettingsMigration.run(defaults: store.defaults, builds: { [] }, readInfo: readInfo, now: now))
        #expect(r.roster.entries.isEmpty)
        #expect(r.records.isEmpty)
    }
}
