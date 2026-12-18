import Foundation
import Testing
@testable import Trident

struct BatchPlannerTests {
    let appURL = URL(fileURLWithPath: "/tmp/Demo.app")

    func device(_ id: String, os: String = "18.5", ready: Bool = true) -> Device {
        var d = Device(id: id, name: "Phone \(id)", osVersion: os, connection: .usb, backend: .devicectl)
        d.kind = .iPhone
        d.developerModeEnabled = ready
        return d
    }

    func app(minOS: String? = nil) -> AppBundleInfo {
        var info = AppBundleInfo(bundleIdentifier: "com.example.demo", displayName: "Demo")
        info.minimumOSVersion = minOS
        return info
    }

    @Test func notReadyDeviceIsSkippedWithoutBlockingTheOthers() {
        let devices = [device("A"), device("B", ready: false), device("C")]
        let plan = BatchPlanner.plan(checked: ["A", "B", "C"], devices: devices, appURL: appURL, app: app(), isBusy: false)
        #expect(plan.disabledReason == nil)
        #expect(plan.jobs.map(\.id) == ["A", "B", "C"])
        #expect(plan.jobs[0].state == .queued && plan.jobs[2].state == .queued)
        guard case .skipped(let reason, let canOverride) = plan.jobs[1].state else { Issue.record("B not skipped"); return }
        #expect(reason.contains("Developer Mode is off"))
        #expect(!canOverride)   // device problems can't be forced
        #expect(plan.queuedCount == 2)
    }

    @Test func preflightProblemSkipsButCanBeOverridden() {
        let devices = [device("A", os: "16.7"), device("B", os: "18.5")]
        let plan = BatchPlanner.plan(checked: ["A", "B"], devices: devices, appURL: appURL, app: app(minOS: "17.0"), isBusy: false)
        #expect(plan.jobs[0].state == .skipped(reason: "Needs iOS 17.0; Phone A has iOS 16.7.", canOverride: true))
        #expect(plan.jobs[1].state == .queued)

        let forced = BatchPlanner.plan(checked: ["A", "B"], devices: devices, appURL: appURL, app: app(minOS: "17.0"),
                                       overrides: ["A"], isBusy: false)
        #expect(forced.jobs.allSatisfy { $0.state == .queued })
    }

    @Test func onlyCheckedListedDevicesAreTargetedInListOrder() {
        let devices = [device("A"), device("B"), device("C")]
        let plan = BatchPlanner.plan(checked: ["C", "A", "offline"], devices: devices, appURL: appURL, app: app(), isBusy: false)
        #expect(plan.jobs.map(\.id) == ["A", "C"])
    }

    @Test func explainsWhyInstallIsDisabled() {
        let devices = [device("A")]
        #expect(BatchPlanner.plan(checked: [], devices: devices, appURL: appURL, app: app(), isBusy: false).disabledReason == "Check at least one device.")
        #expect(BatchPlanner.plan(checked: ["A"], devices: devices, appURL: nil, app: nil, isBusy: false).disabledReason == "Choose an .app first.")
        #expect(BatchPlanner.plan(checked: [], devices: [], appURL: nil, app: nil, isBusy: true).disabledReason == "An install is in progress.")
    }

    @Test func allSkippedDisablesInstallWithTheReason() {
        let one = BatchPlanner.plan(checked: ["B"], devices: [device("B", ready: false)], appURL: appURL, app: app(), isBusy: false)
        #expect(one.disabledReason?.contains("Developer Mode is off") == true)

        let two = BatchPlanner.plan(checked: ["A", "B"], devices: [device("A", os: "15.0"), device("B", ready: false)],
                                    appURL: appURL, app: app(minOS: "17.0"), isBusy: false)
        #expect(two.disabledReason == "None of the checked devices can install now. See the note under each device.")
    }

    @Test func unreadableAppSkipsPreflightButStillInstalls() {
        let plan = BatchPlanner.plan(checked: ["A"], devices: [device("A", os: "9.0")], appURL: appURL, app: nil, isBusy: false)
        #expect(plan.jobs[0].state == .queued)
    }

}

struct BatchSummaryTests {
    let t = Date(timeIntervalSince1970: 1_000)

    func job(_ id: String, _ state: JobState) -> DeviceJob {
        DeviceJob(device: Device(id: id, name: "Phone \(id)", osVersion: "18.5"), state: state)
    }

    func error(_ kind: DeployError.Kind, _ title: String, raw: String = "") -> DeployError {
        DeployError(kind: kind, title: title, recovery: "Fix it.", raw: raw)
    }

    @Test func countsEveryOutcomeAndMergesTheSameError() {
        let locked = error(.deviceLocked, "Device is locked")
        let jobs = [
            job("A", .active(.succeeded(device: "Phone A", at: t, launch: .notRequested))),
            job("B", .active(.failed(locked, at: t))),
            job("C", .active(.failed(error(.deviceLocked, "Device is locked", raw: "different raw text"), at: t))),
            job("D", .active(.failed(error(.insufficientSpace, "Not enough space"), at: t))),
            job("E", .skipped(reason: "x", canOverride: false)),
            job("F", .active(.cancelled(at: t))),
            job("G", .queued),
            job("H", .active(.installing(device: "Phone H", startedAt: t))),
        ]
        let s = BatchSummary(jobs: jobs)
        #expect((s.succeeded, s.failed, s.skipped, s.cancelled, s.running) == (1, 3, 1, 1, 2))
        #expect(s.total == 8)
        #expect(s.mergedErrors.map(\.error.title) == ["Device is locked", "Not enough space"])
        #expect(s.mergedErrors[0].deviceNames == ["Phone B", "Phone C"])
    }

    @Test func batchIsBusyWhileAnyJobIsQueuedOrRunning() {
        let done = job("A", .active(.succeeded(device: "Phone A", at: t, launch: .notRequested)))
        var batch = BatchRun(appURL: URL(fileURLWithPath: "/tmp/D.app"), app: nil, startedAt: t, jobs: [done, job("S", .skipped(reason: "x", canOverride: true))])
        #expect(!batch.isBusy)
        batch.jobs.append(job("Q", .queued))
        #expect(batch.isBusy)
        batch["Q"]?.state = .active(.launching(device: "Phone Q"))
        #expect(batch.isBusy)
        batch["Q"]?.state = .active(.cancelled(at: t))
        #expect(!batch.isBusy)
    }
}

/// One kind of build per batch (1.4 plan A): a device build skips simulators, a simulator
/// build skips phones. Never overridable, because the install would fail.
struct SimulatorPlanTests {
    let appURL = URL(fileURLWithPath: "/tmp/Debug-iphoneos/Demo.app")
    let phone = Device(id: "P", name: "Phone P", osVersion: "27.0", connection: .usb, backend: .devicectl, kind: .iPhone)
    let sim = Device(id: "S", name: "Sim S", osVersion: "27.0", connection: .simulator, backend: .simctl, kind: .iPhone)

    func app(_ platform: BuildPlatform?, minOS: String? = nil, families: Set<Int> = []) -> AppBundleInfo {
        var info = AppBundleInfo(bundleIdentifier: "com.example.demo", displayName: "Demo")
        info.platform = platform
        info.minimumOSVersion = minOS
        info.deviceFamilies = families
        return info
    }

    func skip(_ plan: BatchPlan, _ id: String) -> (reason: String, canOverride: Bool)? {
        guard case .skipped(let reason, let canOverride)? = plan.jobs.first(where: { $0.id == id })?.state else { return nil }
        return (reason, canOverride)
    }

    @Test func deviceBuildSkipsSimulatorsAndOffersTheSimulatorBuild() throws {
        let plan = BatchPlanner.plan(checked: ["P", "S"], devices: [phone, sim], appURL: appURL, app: app(.device),
                                     isBusy: false, buildPlatforms: [.device, .simulator])
        #expect(plan.jobs.first { $0.id == "P" }?.state == .queued)
        let s = try #require(skip(plan, "S"))
        #expect(s.reason == "Needs a simulator build; this is a device build.")
        #expect(!s.canOverride)
        #expect(plan.disabledReason == nil)   // the phone still installs
    }

    @Test func withoutASimulatorBuildTheReasonSaysHowToMakeOne() throws {
        let plan = BatchPlanner.plan(checked: ["S"], devices: [sim], appURL: appURL, app: app(.device),
                                     isBusy: false, buildPlatforms: [.device], appName: "Lumen")
        let s = try #require(skip(plan, "S"))
        #expect(s.reason.hasPrefix("No simulator build of Lumen. In Xcode, choose a simulator"))
        #expect(plan.disabledReason == s.reason)   // the only checked device: Install says why
    }

    @Test func simulatorBuildSkipsPhones() throws {
        let plan = BatchPlanner.plan(checked: ["P", "S"], devices: [phone, sim], appURL: appURL, app: app(.simulator),
                                     isBusy: false, buildPlatforms: [.simulator])
        #expect(plan.jobs.first { $0.id == "S" }?.state == .queued)
        let p = try #require(skip(plan, "P"))
        #expect(p.reason.hasPrefix("No device build of Demo."))
        #expect(!p.canOverride)
        let withDeviceBuild = BatchPlanner.plan(checked: ["P"], devices: [phone], appURL: appURL, app: app(.simulator),
                                                isBusy: false, buildPlatforms: [.simulator, .device])
        #expect(skip(withDeviceBuild, "P")?.reason == "Needs a device build; this is a simulator build.")
    }

    @Test func unknownBuildPlatformNeverBlocks() {
        let plan = BatchPlanner.plan(checked: ["P", "S"], devices: [phone, sim], appURL: appURL, app: app(nil), isBusy: false)
        #expect(plan.queuedCount == 2)
    }

    @Test func overridesDoNotSkipThePlatformCheck() {
        let plan = BatchPlanner.plan(checked: ["S"], devices: [sim], appURL: appURL, app: app(.device),
                                     overrides: ["S"], isBusy: false)
        #expect(skip(plan, "S")?.canOverride == false)
    }

    @Test func preflightStillAppliesToSimulators() throws {
        let old = BatchPlanner.plan(checked: ["S"], devices: [sim], appURL: appURL, app: app(.simulator, minOS: "28.0"), isBusy: false)
        let tooOld = try #require(skip(old, "S"))
        #expect(tooOld.reason == "Needs iOS 28.0; Sim S has iOS 27.0." && tooOld.canOverride)
        let iPadOnly = BatchPlanner.plan(checked: ["S"], devices: [sim], appURL: appURL, app: app(.simulator, families: [2]), isBusy: false)
        #expect(skip(iPadOnly, "S")?.reason == "This app supports iPad only; Sim S is an iPhone.")
    }

    @Test func neededPlatformComparesTheDeviceWithTheBuild() {
        #expect(InstallGate.neededPlatform(for: sim, build: .device) == .simulator)
        #expect(InstallGate.neededPlatform(for: phone, build: .simulator) == .device)
        #expect(InstallGate.neededPlatform(for: sim, build: .simulator) == nil)
        #expect(InstallGate.neededPlatform(for: phone, build: .device) == nil)
        #expect(InstallGate.neededPlatform(for: sim, build: nil) == nil)
    }
}
