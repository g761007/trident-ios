//
//  BatchEngine.swift
//  Trident
//

import Foundation

/// Runs one batch: installs to every queued device with its own Task, at most
/// `maxConcurrent` at once, and keeps each device's `InstallPhase` in `batch`.
/// Main actor; backends run their tools off the main thread through `ProcessRunner`.
final class BatchEngine {
    /// From the spike (plan section 5.1): two USB installs at once were stable and ~34% faster
    /// than one after the other; 3 covers the usual 2–3 phones (3 at once was not tested).
    /// Override: `defaults write io.github.g761007.trident-ios MaxConcurrentInstalls <n>`.
    static let defaultMaxConcurrent = 3

    /// Devices whose installs never overlap each other, because running them in parallel
    /// was not verified: ios-deploy (one USB tool process at a time), Wi-Fi devices and simulators.
    nonisolated enum SerialLane: Hashable, Sendable {
        case iosDeploy
        case wifi
        case simulator

        static func of(_ device: Device) -> SerialLane? {
            if device.backend == .iosDeploy { return .iosDeploy }
            if device.connection == .simulator { return .simulator }
            if device.connection == .wifi { return .wifi }
            return nil
        }
    }

    private(set) var batch: BatchRun? {
        didSet { onChange?(batch) }
    }
    /// Called on every change of `batch`.
    var onChange: ((BatchRun?) -> Void)?
    /// Called once when the last job of a run ends.
    var onFinish: ((BatchRun) -> Void)?

    private let backendFor: (Device) -> any DeviceBackend
    /// Log for one device (deviceID, text); callable from any thread.
    private let logFor: (Device) -> LogSink
    private let now: () -> Date
    private var tasks: [String: Task<Void, Never>] = [:]

    init(backendFor: @escaping (Device) -> any DeviceBackend,
         logFor: @escaping (Device) -> LogSink,
         now: @escaping () -> Date = Date.init) {
        self.backendFor = backendFor
        self.logFor = logFor
        self.now = now
    }

    var isBusy: Bool { batch?.isBusy ?? false }

    /// Starts a new batch. Skipped jobs are kept so the results show them.
    func start(appURL: URL, app: AppBundleInfo?, jobs: [DeviceJob], launchAfterInstall: Bool, maxConcurrent: Int) {
        guard !isBusy else { return }
        batch = BatchRun(appURL: appURL, app: app, startedAt: now(), jobs: jobs)
        run(ids: jobs.filter { $0.state == .queued }.map(\.id), launchAfterInstall: launchAfterInstall, maxConcurrent: maxConcurrent)
    }

    /// Installs again to some devices of the finished batch (Retry, Install Anyway).
    func rerun(ids: [String], launchAfterInstall: Bool, maxConcurrent: Int) {
        guard var current = batch, !current.isBusy else { return }
        let ids = ids.filter { current[$0] != nil }
        guard !ids.isEmpty else { return }
        for id in ids {
            current[id]?.state = .queued
            current[id]?.didCancel = false
            current[id]?.earlierBuild = nil
        }
        batch = current
        run(ids: ids, launchAfterInstall: launchAfterInstall, maxConcurrent: maxConcurrent)
    }

    private func run(ids: [String], launchAfterInstall: Bool, maxConcurrent: Int) {
        guard let batch, !ids.isEmpty else { return }
        let shared = AsyncLimiter(limit: maxConcurrent)
        var lanes: [SerialLane: AsyncLimiter] = [:]
        for id in ids {
            guard let job = batch[id] else { continue }
            let lane = SerialLane.of(job.device).map { key in
                if let existing = lanes[key] { return existing }
                let limiter = AsyncLimiter(limit: 1)
                lanes[key] = limiter
                return limiter
            }
            tasks[id] = Task {
                // Lane first, then the shared slot, always in this order (no deadlock).
                if let lane { await lane.acquire() }
                await shared.acquire()
                await self.runJob(id: id, launchAfterInstall: launchAfterInstall)
                await shared.release()
                if let lane { await lane.release() }
                self.jobEnded(id)
            }
        }
    }

    private func runJob(id: String, launchAfterInstall: Bool) async {
        // Cancelled while waiting for a slot.
        guard let job = batch?[id], job.state == .queued, !Task.isCancelled, let batch else { return }
        let device = job.device
        let log = logFor(device)
        let backend = backendFor(device)

        send(id, .started(device: device.name))
        log("=== Install via \(device.backend.displayName), \(device.connection.displayName) ===")
        do {
            try await backend.install(appURL: batch.appURL, on: device, log: log)
            send(id, .installSucceeded)
            if launchAfterInstall, backend.supportsLaunch, case .succeeded = self.batch?[id]?.phase {
                await launch(id: id, device: device, backend: backend, log: log)
            }
        } catch {
            if self.batch?[id]?.didCancel != true { Self.logFailure(error, to: log) }
            send(id, .installFailed(error as? DeployError ?? DeployError(
                kind: .unknown, title: "Install failed", recovery: "See the log for details.",
                raw: error.localizedDescription)))
        }
        switch self.batch?[id]?.phase {
        case .succeeded(_, _, .launched): log("=== Install succeeded, app launched ===")
        case .succeeded(_, _, .failed): log("=== Install succeeded, launch failed ===")
        case .succeeded: log("=== Install succeeded ===")
        case .cancelled: log("=== Install cancelled ===")
        default: log("=== Install failed ===")
        }
    }

    /// Launches the app on devices where it is installed (used by "Launch All").
    func launch(ids: [String]) {
        guard let current = batch, !current.isBusy else { return }
        for id in ids {
            guard let job = current[id], case .succeeded(let name, let at, _) = job.phase else { continue }
            let backend = backendFor(job.device)
            guard backend.supportsLaunch else { continue }
            self.batch?[id]?.state = .active(.succeeded(device: name, at: at, launch: .notRequested))
            self.batch?[id]?.didCancel = false
            tasks[id] = Task {
                await self.launch(id: id, device: job.device, backend: backend, log: self.logFor(job.device))
                self.jobEnded(id)
            }
        }
    }

    private func launch(id: String, device: Device, backend: any DeviceBackend, log: @escaping LogSink) async {
        guard let bundleID = batch?.app?.bundleIdentifier else {
            send(id, .launchStarted)
            send(id, .launchFailed(DeployError(kind: .unknown, title: "Launch failed",
                                               recovery: "The app's Info.plist could not be read. Launch the app on the device by hand.",
                                               raw: "")))
            return
        }
        send(id, .launchStarted)
        do {
            log("Launching \(bundleID)…")
            try await backend.launch(bundleID: bundleID, on: device, log: log)
            send(id, .launchSucceeded)
        } catch {
            Self.logFailure(error, to: log)
            send(id, .launchFailed(error as? DeployError ?? DeployError(
                kind: .unknown, title: "Launch failed", recovery: "Launch the app on the device by hand.",
                raw: error.localizedDescription)))
        }
    }

    // MARK: - Cancel

    /// Cancels one device: a queued job ends at once, a running install is stopped.
    func cancel(id: String) {
        guard let job = batch?[id] else { return }
        switch job.state {
        case .queued:
            batch?[id]?.didCancel = true
            batch?[id]?.state = .active(.cancelled(at: now()))
            tasks[id]?.cancel()
        case .active(.installing):
            batch?[id]?.didCancel = true
            send(id, .cancelRequested)
            tasks[id]?.cancel()   // terminates the tool; the phase becomes .cancelled when it exits
        default:
            break
        }
    }

    func cancelAll() {
        for job in batch?.jobs ?? [] { cancel(id: job.id) }
    }

    /// Waits until every running job has ended (used by tests).
    func waitUntilIdle() async {
        while let task = tasks.values.first {
            await task.value
        }
    }

    // MARK: - Private

    private func send(_ id: String, _ event: InstallEvent) {
        guard let job = batch?[id] else { return }
        let phase = job.phase ?? .idle
        batch?[id]?.state = .active(InstallPhase.reduce(phase, event, didCancel: job.didCancel, now: now()))
    }

    private func jobEnded(_ id: String) {
        tasks[id] = nil
        if tasks.isEmpty, let batch, !batch.isBusy {
            onFinish?(batch)
        }
    }

    nonisolated static func logFailure(_ error: Error, to log: (String) -> Void) {
        if let error = error as? DeployError {
            log("ERROR: \(error.title)")
            log(error.recovery)
            if !error.raw.isEmpty { log(error.raw) }
        } else {
            log("ERROR: \(error.localizedDescription)")
        }
    }
}
