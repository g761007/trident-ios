import Foundation
import Testing
@testable import Trident

/// A backend whose installs just wait, so concurrency and cancellation can be observed.
final class FakeBackend: DeviceBackend, @unchecked Sendable {
    let kind: BackendKind
    let supportsLaunch: Bool
    private let lock = NSLock()
    private var running = 0
    private(set) var maxRunning = 0
    private(set) var installed: [String] = []
    private(set) var launched: [String] = []
    var delays: [String: Duration] = [:]
    var failing: Set<String> = []
    var failingLaunch: Set<String> = []

    init(kind: BackendKind = .devicectl, supportsLaunch: Bool = true) {
        self.kind = kind
        self.supportsLaunch = supportsLaunch
    }

    func isAvailable() async -> Bool { true }
    func listDevices(log: @escaping LogSink) async throws -> [Device] { [] }

    func install(appURL: URL, on device: Device, log: @escaping LogSink) async throws {
        lock.withLock { running += 1; maxRunning = max(maxRunning, running) }
        defer { lock.withLock { running -= 1 } }
        // Cancelling throws here, like a terminated tool exiting with an error.
        try await Task.sleep(for: lock.withLock { delays[device.id] } ?? .milliseconds(30))
        if lock.withLock({ failing.contains(device.id) }) {
            throw DeployError(kind: .deviceLocked, title: "Device is locked", recovery: "Unlock it.", raw: "")
        }
        lock.withLock { installed.append(device.id) }
    }

    func launch(bundleID: String, on device: Device, log: @escaping LogSink) async throws {
        if lock.withLock({ failingLaunch.contains(device.id) }) {
            throw DeployError(kind: .unknown, title: "Launch failed", recovery: "Launch by hand.", raw: "")
        }
        lock.withLock { launched.append(device.id) }
    }
}

@MainActor
struct BatchEngineTests {
    let appURL = URL(fileURLWithPath: "/tmp/Demo.app")
    let app = AppBundleInfo(bundleIdentifier: "com.example.demo", displayName: "Demo")

    func device(_ id: String, backend: BackendKind = .devicectl, connection: ConnectionType = .usb) -> Device {
        Device(id: id, name: "Phone \(id)", osVersion: "18.5", connection: connection, backend: backend)
    }

    func queued(_ devices: [Device]) -> [DeviceJob] {
        devices.map { DeviceJob(device: $0, state: .queued) }
    }

    func engine(_ devicectl: FakeBackend, _ iosDeploy: FakeBackend = FakeBackend(kind: .iosDeploy, supportsLaunch: false),
                finished: ((BatchRun) -> Void)? = nil) -> BatchEngine {
        let engine = BatchEngine(backendFor: { $0.backend == .devicectl ? devicectl : iosDeploy }, logFor: { _ in { _ in } })
        engine.onFinish = finished
        return engine
    }

    func outcome(_ engine: BatchEngine, _ id: String) -> String {
        switch engine.batch?[id]?.state {
        case .queued: return "queued"
        case .skipped: return "skipped"
        case .active(.succeeded(_, _, .launched)): return "launched"
        case .active(.succeeded(_, _, .failed)): return "installed, launch failed"
        case .active(.succeeded): return "installed"
        case .active(.failed): return "failed"
        case .active(.cancelled): return "cancelled"
        default: return "running"
        }
    }

    @Test func installsAllDevicesWithoutExceedingTheLimit() async {
        let backend = FakeBackend()
        let engine = engine(backend)
        let devices = (1...5).map { device("D\($0)") }
        engine.start(appURL: appURL, app: app, jobs: queued(devices), launchAfterInstall: false, maxConcurrent: 2)
        await engine.waitUntilIdle()
        #expect(Set(backend.installed) == Set(devices.map(\.id)))
        #expect(backend.maxRunning == 2)   // ran in parallel, but never more than 2
        #expect(devices.allSatisfy { outcome(engine, $0.id) == "installed" })
        #expect(engine.batch?.isBusy == false)
    }

    @Test func limitOfOneRunsSequentially() async {
        let backend = FakeBackend()
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B"), device("C")]), launchAfterInstall: false, maxConcurrent: 1)
        await engine.waitUntilIdle()
        #expect(backend.maxRunning == 1)
        #expect(backend.installed == ["A", "B", "C"])   // FIFO
    }

    @Test func iosDeployAndWiFiDevicesNeverOverlapEachOther() async {
        let devicectl = FakeBackend()
        let iosDeploy = FakeBackend(kind: .iosDeploy, supportsLaunch: false)
        let engine = engine(devicectl, iosDeploy)
        let old = [device("O1", backend: .iosDeploy), device("O2", backend: .iosDeploy), device("O3", backend: .iosDeploy)]
        engine.start(appURL: appURL, app: app, jobs: queued(old + [device("U1"), device("U2")]), launchAfterInstall: false, maxConcurrent: 5)
        await engine.waitUntilIdle()
        #expect(iosDeploy.maxRunning == 1)
        #expect(devicectl.maxRunning == 2)
        #expect(iosDeploy.installed.count == 3)

        #expect(BatchEngine.SerialLane.of(device("W", connection: .wifi)) == .wifi)
        #expect(BatchEngine.SerialLane.of(device("U")) == nil)
    }

    /// Several simulators at once was not verified, so they install one after the other, while
    /// USB phones still run in parallel beside them.
    @Test func simulatorsInstallOneAtATimeBesideUSBPhones() async {
        let devicectl = FakeBackend()
        let simctl = FakeBackend(kind: .simctl)
        let engine = BatchEngine(backendFor: { $0.backend == .simctl ? simctl : devicectl }, logFor: { _ in { _ in } })
        let sims = ["S1", "S2", "S3"].map { device($0, backend: .simctl, connection: .simulator) }
        engine.start(appURL: appURL, app: app, jobs: queued(sims + [device("U1"), device("U2")]),
                     launchAfterInstall: true, maxConcurrent: 5)
        await engine.waitUntilIdle()
        #expect(simctl.maxRunning == 1)
        #expect(simctl.installed == ["S1", "S2", "S3"])
        #expect(devicectl.maxRunning == 2)
        #expect(sims.allSatisfy { outcome(engine, $0.id) == "launched" })   // simctl launches after install
        #expect(BatchEngine.SerialLane.of(sims[0]) == .simulator)
    }

    @Test func oneFailureDoesNotStopTheOthers() async {
        let backend = FakeBackend()
        backend.failing = ["B"]
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B"), device("C")]), launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect([outcome(engine, "A"), outcome(engine, "B"), outcome(engine, "C")] == ["installed", "failed", "installed"])
        #expect(engine.batch?.summary.mergedErrors.first?.deviceNames == ["Phone B"])
    }

    @Test func cancellingOneDeviceLeavesTheOthersRunning() async throws {
        let backend = FakeBackend()
        backend.delays = ["A": .milliseconds(200), "B": .seconds(10)]
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B")]), launchAfterInstall: false, maxConcurrent: 3)
        try await Task.sleep(for: .milliseconds(50))
        engine.cancel(id: "B")
        #expect(engine.batch?["B"]?.phase == .cancelling)
        let started = ContinuousClock.now
        await engine.waitUntilIdle()
        #expect(ContinuousClock.now - started < .seconds(5))   // B's tool was stopped, not waited for
        #expect(outcome(engine, "A") == "installed")
        #expect(outcome(engine, "B") == "cancelled")   // the tool's error exit is not shown as a failure
        #expect(backend.installed == ["A"])
    }

    @Test func cancellingAQueuedDeviceEndsItWithoutInstalling() async {
        let backend = FakeBackend()
        backend.delays = ["A": .milliseconds(100)]
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B")]), launchAfterInstall: false, maxConcurrent: 1)
        #expect(engine.batch?["B"]?.state == .queued)
        engine.cancel(id: "B")
        #expect(outcome(engine, "B") == "cancelled")   // at once, not after A
        await engine.waitUntilIdle()
        #expect(backend.installed == ["A"])
        #expect(outcome(engine, "B") == "cancelled")
    }

    @Test func cancelAllEndsEveryJobAsCancelled() async throws {
        let backend = FakeBackend()
        backend.delays = ["A": .seconds(10), "B": .seconds(10), "C": .seconds(10)]
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B"), device("C")]), launchAfterInstall: false, maxConcurrent: 2)
        try await Task.sleep(for: .milliseconds(50))
        engine.cancelAll()
        await engine.waitUntilIdle()
        #expect(["A", "B", "C"].allSatisfy { outcome(engine, $0) == "cancelled" })
        #expect(engine.batch?.summary.cancelled == 3)
    }

    @Test func launchFailureKeepsTheInstallSuccessfulAndIOSDeploySkipsLaunch() async {
        let devicectl = FakeBackend()
        devicectl.failingLaunch = ["B"]
        let iosDeploy = FakeBackend(kind: .iosDeploy, supportsLaunch: false)
        let engine = engine(devicectl, iosDeploy)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B"), device("O", backend: .iosDeploy)]),
                     launchAfterInstall: true, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(outcome(engine, "A") == "launched")
        #expect(outcome(engine, "B") == "installed, launch failed")
        #expect(outcome(engine, "O") == "installed")
        #expect(engine.batch?.summary.failed == 0)
    }

    @Test func skippedJobsAreKeptButNotInstalled() async {
        let backend = FakeBackend()
        let engine = engine(backend)
        let jobs = [DeviceJob(device: device("A"), state: .queued),
                    DeviceJob(device: device("S"), state: .skipped(reason: "Needs iOS 19.0", canOverride: true))]
        engine.start(appURL: appURL, app: app, jobs: jobs, launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(backend.installed == ["A"])
        #expect(outcome(engine, "S") == "skipped")
    }

    @Test func finishIsReportedOnceAfterTheLastJob() async {
        var finished: [BatchSummary] = []
        let engine = engine(FakeBackend()) { finished.append($0.summary) }
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B")]), launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(finished.count == 1)
        #expect(finished.first?.succeeded == 2)
    }

    @Test func retryRunsOnlyTheGivenDevicesAndKeepsTheOtherResults() async {
        let backend = FakeBackend()
        backend.failing = ["B"]
        var finishCount = 0
        let engine = engine(backend) { _ in finishCount += 1 }
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B")]), launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(engine.batch?.failedIDs == ["B"])

        backend.failing = []
        engine.rerun(ids: engine.batch?.failedIDs ?? [], launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(backend.installed == ["A", "B"])   // A was not installed again
        #expect(outcome(engine, "A") == "installed" && outcome(engine, "B") == "installed")
        #expect(finishCount == 2)
    }

    @Test func installAnywayRerunsASkippedDevice() async {
        let backend = FakeBackend()
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app,
                     jobs: [DeviceJob(device: device("S"), state: .skipped(reason: "Needs iOS 19.0", canOverride: true))],
                     launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        engine.rerun(ids: ["S"], launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(outcome(engine, "S") == "installed")
    }

    @Test func launchAllLaunchesOnInstalledDevices() async {
        let backend = FakeBackend()
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A"), device("B")]), launchAfterInstall: false, maxConcurrent: 3)
        await engine.waitUntilIdle()
        #expect(backend.launched.isEmpty)
        engine.launch(ids: engine.batch?.launchableIDs ?? [])
        await engine.waitUntilIdle()
        #expect(Set(backend.launched) == ["A", "B"])
        #expect(outcome(engine, "A") == "launched" && outcome(engine, "B") == "launched")
    }

    @Test func anotherBatchCannotStartWhileOneIsRunning() async {
        let backend = FakeBackend()
        backend.delays = ["A": .milliseconds(200)]
        let engine = engine(backend)
        engine.start(appURL: appURL, app: app, jobs: queued([device("A")]), launchAfterInstall: false, maxConcurrent: 3)
        let first = engine.batch?.id
        engine.start(appURL: appURL, app: app, jobs: queued([device("B")]), launchAfterInstall: false, maxConcurrent: 3)
        #expect(engine.batch?.id == first)
        await engine.waitUntilIdle()
        #expect(backend.installed == ["A"])
    }
}

struct LogLineTests {
    @Test func prefixesEveryLineWithTheDeviceName() {
        let lines = LogLine.lines("one\ntwo", deviceID: "A", deviceName: "Phone A")
        #expect(lines == [LogLine(deviceID: "A", text: "[Phone A] one"), LogLine(deviceID: "A", text: "[Phone A] two")])
        #expect(LogLine.lines("general", deviceID: nil, deviceName: nil) == [LogLine(deviceID: nil, text: "general")])
    }

    @Test func filtersByDeviceAndKeepsTheNewestLines() {
        let all = LogLine.appending(
            LogLine.lines("a1", deviceID: "A", deviceName: "A") + LogLine.lines("g", deviceID: nil, deviceName: nil)
                + LogLine.lines("b1", deviceID: "B", deviceName: "B"),
            to: [LogLine(deviceID: nil, text: "old")], limit: 3)
        #expect(all.map(\.text) == ["[A] a1", "g", "[B] b1"])
        #expect(LogLine.render(all, deviceID: nil) == "[A] a1\ng\n[B] b1")
        #expect(LogLine.render(all, deviceID: "B") == "[B] b1")
    }
}
