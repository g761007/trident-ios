import Foundation
import Testing
@testable import Trident

/// AppState wired to the per-app model, on a throwaway store (no devices, no real settings).
@MainActor @Suite(.serialized)
struct AppStateWiringTests {
    let t = Date(timeIntervalSince1970: 1_000)

    func makeState() -> (AppState, SettingsStore) {
        let store = SettingsStore.temporary()
        let state = AppState(settings: store, loadSettings: false)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: t)
        state.roster.add(bundleID: "tidepool", displayName: "Tidepool", path: nil, now: t)
        state.records["lumen"] = AppBatchRecord(bundleID: "lumen", startedAt: t, results: [
            DeviceResult(deviceID: "A", deviceName: "Test A", outcome: .installed, buildNumber: "317", at: t)])
        return (state, store)
    }

    @Test func switchingAppsReplacesTheChecksAndForgetsManualOnes() {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.switchApp(to: "lumen")
        #expect(state.checkedDeviceIDs == ["A"])
        state.toggleChecked("X")
        state.switchApp(to: "tidepool")
        #expect(state.checkedDeviceIDs.isEmpty)          // never installed: nothing checked (S7)
        state.switchApp(to: "lumen")
        #expect(state.checkedDeviceIDs == ["A"])          // X was not kept (S2)
        #expect(store.defaults.string(forKey: AppState.currentAppKey) == "lumen")
    }

    @Test func anEmptyNumberBeepsExplainsAndDoesNotSwitch() {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.switchApp(to: "lumen")
        state.removeApp("tidepool")
        state.switchToSlot(2)
        #expect(state.currentBundleID == "lumen")
        #expect(state.transientStatus?.text == "⌘2 is empty (Tidepool removed) · no change")
        #expect(state.checkedDeviceIDs == ["A"])
        state.switchToSlot(1)
        #expect(state.currentBundleID == "lumen")
    }

    @Test func aRemovedAppIsNotAddedBackByANewBuild() {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.removeApp("tidepool")
        state.recentBuilds = [BuildCandidate(appURL: URL(fileURLWithPath: "/dd/Tidepool.app"),
                                             info: AppBundleInfo(bundleIdentifier: "tidepool", displayName: "Tidepool"),
                                             buildDate: Date().addingTimeInterval(60), configuration: "Debug", projectName: "T"),
                              BuildCandidate(appURL: URL(fileURLWithPath: "/dd/Quill.app"),
                                             info: AppBundleInfo(bundleIdentifier: "quill", displayName: "Quill"),
                                             buildDate: Date().addingTimeInterval(60), configuration: "Debug", projectName: "Q")]
        state.addNewlyBuiltApps()
        #expect(state.roster.entries.map(\.id) == ["lumen", "quill"])
        #expect(state.roster.entry("quill")?.slot == 3)     // highest ever + 1
    }

    @Test func aFinishedBatchBecomesTheLastBatchAndTheOnDeviceHistory() {
        let (state, store) = makeState()
        defer { store.removeAll() }
        var app = AppBundleInfo(bundleIdentifier: "lumen", displayName: "Lumen")
        app.build = "318"
        let error = DeployError(kind: .unknown, title: "Failed", recovery: "", raw: "")
        let batch = BatchRun(appURL: URL(fileURLWithPath: "/dd/Lumen.app"), app: app, startedAt: t, jobs: [
            DeviceJob(device: Device(id: "B", name: "Test B", osVersion: "26"), state: .active(.succeeded(device: "Test B", at: t, launch: .notRequested))),
            DeviceJob(device: Device(id: "C", name: "Test C", osVersion: "26"), state: .active(.failed(error, at: t))),
            DeviceJob(device: Device(id: "D", name: "Test D", osVersion: "17"), state: .skipped(reason: "old iOS", canOverride: true)),
        ])
        state.recordResults(of: batch, bundleID: "lumen")
        #expect(state.records["lumen"]?.deviceIDs == ["B", "C"])          // skipped D is not part of it
        #expect(state.history["B"]?["lumen"]?.buildNumber == "318")
        #expect(state.history["C"] == nil)                                  // failed: nothing on the device

        // A retry with a newer build is merged into the record: mixed builds.
        app.build = "319"
        let retry = BatchRun(appURL: URL(fileURLWithPath: "/dd/Lumen.app"), app: app, startedAt: t, jobs: [
            DeviceJob(device: Device(id: "C", name: "Test C", osVersion: "26"), state: .active(.succeeded(device: "Test C", at: t, launch: .notRequested)))])
        state.batchMergesIntoRecord = true
        state.recordResults(of: retry, bundleID: "lumen")
        #expect(state.records["lumen"]?.deviceIDs == ["B", "C"])
        #expect(state.records["lumen"]?.installedBuilds.map(\.build) == ["318", "319"])
        #expect(AppBatchRecord.decodeAll(store.defaults.data(forKey: SettingsMigration.recordsKey))["lumen"]?.hasMixedBuilds == true)
    }
}

/// Fail → rebuild → retry onto the new build, through AppState's own record keeping (S5, spec
/// §3.5, §3.8). The engine does not run: the retried job's result is set by hand, nothing installs.
@MainActor @Suite(.serialized)
struct NewBuildRetryTests {
    func phone(_ id: String) -> Device {
        Device(id: id, name: "Test \(id)", osVersion: "18.5", connection: .usb, backend: .devicectl)
    }

    @Test func afterARetryOntoANewBuildThePageStillShowsTheWholeBatch() throws {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let state = AppState(settings: store, loadSettings: false)
        let t = Date(timeIntervalSince1970: 1_000)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: t)
        let a = phone("A"), b = phone("B"), d = phone("D")
        state.devices = [a, b, d]
        state.switchApp(to: "lumen")
        state.selection = TargetSelection(checked: [a.id, b.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
        let url = URL(fileURLWithPath: "/tmp/Lumen.app")
        var v318 = AppBundleInfo(bundleIdentifier: "lumen", displayName: "Lumen"); v318.build = "318"
        var v319 = v318; v319.build = "319"

        // First batch on 318: A fails, B installs, D is stopped by the preflight check.
        let first = BatchRun(appURL: url, app: v318, startedAt: t, jobs: [
            DeviceJob(device: a, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: a, raw: ""), at: t))),
            DeviceJob(device: b, state: .active(.succeeded(device: b.name, at: t, launch: .notRequested))),
            DeviceJob(device: d, state: .skipped(reason: "Needs iOS 18.0", canOverride: true)),
        ])
        state.batchBundleID = "lumen"
        state.batch = first
        state.batchMergesIntoRecord = false
        state.recordResults(of: first, bundleID: "lumen")

        // Rebuilt as 319; Retry A. The new batch keeps B and D as they ended.
        let t2 = t.addingTimeInterval(600)
        var retried = BatchRun(appURL: url, app: v319, startedAt: t2, jobs: first.jobsForNewBuildRetry([a.id]))
        #expect(retried.jobs.map(\.id) == ["A", "B", "D"])
        #expect(retried[a.id]?.state == .queued)
        retried[a.id]?.state = .active(.succeeded(device: a.name, at: t2, launch: .notRequested))
        state.batch = retried
        state.batchMergesIntoRecord = true
        state.recordResults(of: retried, bundleID: "lumen")

        // Header counts the whole batch; B is still "Installed (318)"; mixed builds.
        let counts = try #require(state.batchCounts)
        #expect(UIText.batchCounts(counts) == "3 devices: 2 installed · 1 skipped")
        #expect(retried.buildNumber(for: try #require(retried[b.id])) == "318")
        #expect(retried.buildNumber(for: try #require(retried[a.id])) == "319")
        let record = try #require(state.records["lumen"])
        #expect(record.result(for: "A")?.buildNumber == "319")
        #expect(record.result(for: "B")?.buildNumber == "318")
        #expect(record.result(for: "B")?.at == t)             // B's result was not rewritten
        #expect(record.hasMixedBuilds)
        // D stays checked.
        #expect(state.checkedDeviceIDs.contains(d.id))
    }
}

/// Design QA fixes that live in AppState: header link, dimming, the no-build header and button.
@MainActor @Suite(.serialized)
struct DesignQAStateTests {
    let t = Date(timeIntervalSince1970: 1_000)

    func makeState() -> (AppState, SettingsStore) {
        let store = SettingsStore.temporary()
        let state = AppState(settings: store, loadSettings: false)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: t)
        state.roster.add(bundleID: "quill", displayName: "Quill", path: nil, now: t)
        state.records["lumen"] = AppBatchRecord(bundleID: "lumen", startedAt: t, results: [
            DeviceResult(deviceID: "A", deviceName: "Test A", outcome: .installed, buildNumber: "317", at: t)])
        state.devices = [Device(id: "A", name: "Test A", osVersion: "18.5", connection: .usb, backend: .devicectl)]
        state.groups = [DeviceGroup(name: "Tidepool QA", members: [.init(id: "A", name: "Test A"), .init(id: "D", name: "Test D")],
                                    bundleIDs: ["tidepool"])]
        return (state, store)
    }

    /// AF13 / M9: after picking a group, the header offers "Revert to last batch".
    @Test func aPickedGroupOffersRevertToTheLastBatch() throws {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.switchApp(to: "lumen")
        #expect(state.revertTitle == nil)                     // on the last batch: nothing to revert
        state.applyGroup(try #require(state.groups.first))
        #expect(state.revertTitle == "Revert to last batch")
        state.revertChecks()
        #expect(state.checkedDeviceIDs == ["A"])
        // An app with no last batch has nothing to go back to.
        state.switchApp(to: "quill")
        state.applyGroup(try #require(state.groups.first))
        #expect(state.revertTitle == nil)
    }

    /// AF04 / spec §3.6: a checked device that is not connected is dimmed; connected ones are not.
    @Test func checkedButNotConnectedRowsAreDimmed() throws {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.switchApp(to: "lumen")
        state.toggleChecked("D")
        let rows = Dictionary(uniqueKeysWithValues: state.tableRows.map { ($0.id, $0) })
        #expect(try #require(rows["D"]).isDimmed)
        #expect(!(try #require(rows["A"]).isDimmed))
    }

    /// AF10: with no build the header says so and the button is just "Install".
    @Test func noBuildHeaderAndButton() {
        let (state, store) = makeState()
        defer { store.removeAll() }
        state.switchApp(to: "lumen")
        #expect(state.buildState == .missing)
        #expect(state.idleCountsText == "1 connected · 1 checked · no build, install disabled")
        #expect(state.installTitle == "Install")
    }
}

/// Sidebar second line and the title facts for a missing build (design QA, owner verdict).
struct SidebarSubtitleTests {
    let now = Date(timeIntervalSince1970: 2_000_000_000)

    @Test func aStatusIsShownAloneWithoutTheVersion() {
        #expect(UIText.sidebarSubtitle(versionText: "0.3 (12)", builtAt: now, hasBuild: true, installed: false, now: now).text
                == "Not installed yet")
        let missing = UIText.sidebarSubtitle(versionText: nil, builtAt: nil, hasBuild: false, installed: true, now: now)
        #expect(missing.text == "Build not found" && missing.isWarning)
    }

    @Test func olderBuildsUseShortTimes() {
        let line = UIText.sidebarSubtitle(versionText: "1.0 (7)", builtAt: now.addingTimeInterval(-14 * 86_400),
                                          hasBuild: true, installed: true, now: now).text
        #expect(line == "1.0 (7) · 2w ago")         // RelativeDateTimeFormatter .abbreviated
        #expect(!line.contains("weeks"))
    }

    /// The "Last batch" line under the table uses the same short time as the sidebar.
    @Test func lastBatchLineUsesTheShortTime() {
        let when = UIText.shortAgo(now.addingTimeInterval(-14 * 86_400), now: now)
        #expect(when == "2w ago")
        #expect(UIText.lastBatch(app: "Orbit Notes", builds: "7", devices: 1, installed: 1, when: when)
                == "Last batch: Orbit Notes (7) · 1 device: 1 installed · 2w ago")
    }

    @Test func aMissingBuildShowsWhatWasThereLast() {
        let last = LastSeenBuild(versionText: "1.0 (7)", configuration: "Debug", builtAt: now.addingTimeInterval(-14 * 86_400))
        let meta = UIText.lastSeenMeta(last, now: now)
        #expect(meta.hasPrefix("Last: 1.0 (7) · Debug · 2w ago"))
        #expect(meta.hasSuffix(" · path no longer exists"))
    }

    @Test func rostersSavedBefore13StillLoad() throws {
        let json = #"{"entries":[{"id":"lumen","displayName":"Lumen","slot":1,"addedAt":0}],"highestSlotEverUsed":1,"retiredSlots":{}}"#
        let roster = try #require(AppRoster.decode(Data(json.utf8)))
        #expect(roster.entries.first?.lastSeen == nil)
    }
}

/// 1.4 simulators: one kind of build per batch, said once on the status line with the switch.
@MainActor @Suite(.serialized)
struct SimulatorStateTests {
    @Test func aDeviceBuildSkipsTheSimulatorAndOffersItsSimulatorBuild() throws {
        let dd = FakeDerivedData()
        let deviceBuild = try dd.app("Lumen", folder: "L-abcdefghijklmnopqrstuvwxyzab", bundleID: "lumen", age: 300)
        let simBuild = try dd.app("Lumen", folder: "L-abcdefghijklmnopqrstuvwxyzab", config: "Debug-iphonesimulator",
                                  bundleID: "lumen", age: 600)
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let state = AppState(settings: store, loadSettings: false)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: Date())
        state.recentBuilds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds
        let phone = Device(id: "A", name: "Test A", osVersion: "27.0", connection: .usb, backend: .devicectl)
        let sim = Device(id: "S", name: "Test Sim", osVersion: "27.0", connection: .simulator, backend: .simctl)
        state.devices = [phone, sim]
        state.switchApp(to: "lumen")
        #expect(state.appURL?.standardizedFileURL == deviceBuild.standardizedFileURL)   // the newest build
        state.toggleChecked("A")
        state.toggleChecked("S")

        let c = state.statusContext
        #expect(c.willInstall == 1)
        #expect(c.blockedNames.isEmpty)   // not "stopped by the preflight check"
        let mismatch = try #require(c.platformMismatch)
        #expect(mismatch.names == ["Test Sim"] && mismatch.needs == .simulator)
        #expect(mismatch.switchPath.map { URL(fileURLWithPath: $0).standardizedFileURL } == simBuild.standardizedFileURL)
        #expect(state.platformBlockReason(for: sim) == "Needs a simulator build; this is a device build.")
        // A newer simulator build is never offered as "a newer build" of the device build.
        #expect(state.newerBuildElsewhere == nil)

        // "Use Simulator Build": same app, checks kept; now the phone is the one skipped.
        state.selectApp(try #require(state.switchBuild(for: sim)).appURL, source: "test")
        #expect(state.appInfo?.platform == .simulator)
        #expect(state.checkedDeviceIDs == ["A", "S"])
        #expect(state.plan.jobs.first { $0.id == "S" }?.state == .queued)
        #expect(state.statusContext.platformMismatch?.needs == .device)
        #expect(state.platformBlockReason(for: phone) == "Needs a device build; this is a simulator build.")
    }

    /// A device-build batch where the phone failed is not offered for Retry with the simulator
    /// build: Retry would skip the phone and do nothing (a dead "Retry → (7)" button).
    @Test func choosingTheOtherKindOfBuildDoesNotOfferRetryOfTheLastBatch() throws {
        let dd = FakeDerivedData()
        let deviceBuild = try dd.app("Lumen", folder: "L-abcdefghijklmnopqrstuvwxyzab", bundleID: "lumen", age: 300)
        let simBuild = try dd.app("Lumen", folder: "L-abcdefghijklmnopqrstuvwxyzab", config: "Debug-iphonesimulator",
                                  bundleID: "lumen", age: 600)
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let state = AppState(settings: store, loadSettings: false)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: Date())
        state.recentBuilds = BuildScanner.scan(roots: [dd.root], now: dd.now).builds
        let phone = Device(id: "A", name: "Test A", osVersion: "27.0", connection: .usb, backend: .devicectl)
        let sim = Device(id: "S", name: "Test Sim", osVersion: "27.0", connection: .simulator, backend: .simctl)
        state.devices = [phone, sim]
        state.switchApp(to: "lumen")
        #expect(state.appInfo?.platform == .device)

        // The device-build batch ended: the phone failed, the simulator was skipped.
        let t = Date(timeIntervalSince1970: 1_000)
        let batch = BatchRun(appURL: deviceBuild, app: try AppBundleInfo.read(appURL: deviceBuild), startedAt: t, jobs: [
            DeviceJob(device: phone, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: phone, raw: ""), at: t))),
            DeviceJob(device: sim, state: .skipped(reason: "Needs a simulator build; this is a device build.", canOverride: false)),
        ])
        state.batchBundleID = "lumen"
        state.batch = batch
        #expect(state.pageBatch != nil)
        #expect(state.retryPlan == .sameBuild)
        #expect(state.statusContext.failedNames == ["Test A"])

        // "Use Simulator Build" (or the build menu): the phone's failure is not offered for Retry.
        state.selectApp(simBuild, source: "test")
        #expect(state.appInfo?.platform == .simulator)
        #expect(state.pageBatch == nil)
        #expect(state.retryPlan == .sameBuild)                 // not .newBuild(simulator build)
        #expect(state.retryTitle("Retry") == "Retry")
        let c = state.statusContext
        #expect(c.retryNewBuild == nil)                         // no "New build 7: Retry installs it"
        #expect(c.failedNames.isEmpty)
        state.retry(["A"])
        #expect(!state.isInstalling && state.batch == batch)   // nothing started, nothing changed

        // Back to the device build: the batch and its Retry are shown again.
        state.selectApp(deviceBuild, source: "test")
        #expect(state.pageBatch == batch)
        #expect(state.retryPlan == .sameBuild)
        #expect(state.statusContext.failedNames == ["Test A"])
    }

    /// English keeps "On device" for simulators (owner's choice); Chinese must not call a simulator a phone.
    @Test func simulatorRowsSayOnDeviceInEnglishAndSimulatorInChinese() throws {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        let state = AppState(settings: store, loadSettings: false)
        state.roster.add(bundleID: "lumen", displayName: "Lumen", path: nil, now: Date())
        state.roster.add(bundleID: "orbit", displayName: "Orbit Notes", path: nil, now: Date())
        let phone = Device(id: "A", name: "Test A", osVersion: "27.0", connection: .usb, backend: .devicectl)
        let sim = Device(id: "S", name: "Test Sim", osVersion: "27.0", connection: .simulator, backend: .simctl)
        state.devices = [phone, sim]
        for id in ["A", "S"] {
            state.history[id] = ["lumen": DeviceResult(deviceID: id, deviceName: "Test \(id)", outcome: .installed, buildNumber: "7", at: nil)]
        }
        state.switchApp(to: "lumen")
        #expect(state.onDeviceText(phone) == "On device: Lumen (7) · ")
        #expect(state.onDeviceText(sim) == "On device: Lumen (7) · ")
        state.switchApp(to: "orbit")
        #expect(state.onDeviceText(phone) == "On device: Lumen (7) · no Orbit Notes")
        #expect(state.onDeviceText(sim) == "On device: Lumen (7) · no Orbit Notes")

        let path = try #require(Bundle.main.path(forResource: "zh-Hant", ofType: "lproj"))
        let zh = try #require(Bundle(path: path))
        func zhText(_ key: String) -> String { zh.localizedString(forKey: key, value: "MISSING", table: nil) }
        #expect(String(format: zhText("On simulator: %@ (%@) · %@"), "Lumen", "7", "昨天") == "模擬器上：Lumen (7) · 昨天")
        #expect(String(format: zhText("On simulator: %@ (%@) · no %@"), "Lumen", "7", "Orbit Notes") == "模擬器上：Lumen (7) · 沒有 Orbit Notes")
        #expect(zhText("On device: %@ (%@) · %@").hasPrefix("手機上："))   // phones keep their wording
        #expect(zhText("Devices") == "裝置")                                // the list holds phones and simulators
    }
}
