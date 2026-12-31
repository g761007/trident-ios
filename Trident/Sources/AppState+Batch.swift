//
//  AppState+Batch.swift
//  Trident
//

import Foundation
import AppKit
import UserNotifications

extension AppState {
    /// Hidden setting: `defaults write io.github.g761007.trident-ios MaxConcurrentInstalls <n>`.
    var maxConcurrentInstalls: Int {
        let value = defaults.integer(forKey: "MaxConcurrentInstalls")
        return value > 0 ? value : BatchEngine.defaultMaxConcurrent
    }

    /// Reads the chosen app's provisioning profile in the background for the preflight check.
    func loadProfile() {
        appProfile = nil
        profileReadID = nil
        guard let url = appURL, !isFixture else { return }   // a UI fixture sets its own
        let id = UUID()
        profileReadID = id
        Task {
            let profile = await readProfile(url)
            // Another app was chosen, or the profile was read again, meanwhile.
            guard profileReadID == id else { return }
            profileWasRead(profile)
        }
    }

    /// Reads the profile at once: the build was replaced at the same path, or is about to be
    /// installed while its profile is still being read. The check must not use the profile of the
    /// build before, nor run without one. A read still running no longer counts.
    func readProfileNow() {
        guard let appURL, !isFixture else { return }
        profileWasRead(ProfileReader.readDirectly(appURL.appendingPathComponent(ProfileReader.fileName)))
    }

    private func profileWasRead(_ profile: ProvisioningProfile?) {
        profileReadID = nil
        appProfile = profile
        loadInstalledProfiles()
        if profile == nil {
            appendLog("No readable embedded.mobileprovision; the provisioning profile check is skipped.")
        }
    }

    /// The chosen build as a build identity (path + build time + build number).
    var currentBuild: BuildIdentity? {
        guard let appURL, let appInfo else { return nil }
        return BuildIdentity(appURL: appURL, info: appInfo)
    }

    /// The preflight problem shown under a device for the chosen app, if any.
    func preflightProblem(for device: Device) -> String? {
        guard let app = appInfo else { return nil }
        return Preflight.problem(device: device, app: app, profile: appProfile)
    }

    /// Devices whose preflight check is skipped for the current app and build.
    var activeOverrideIDs: Set<String> {
        guard let bundleID = currentBundleID else { return [] }
        return OverrideRules.activeDeviceIDs(bundleID: bundleID, current: currentBuild, overrides: overrides)
    }

    func overrideStatus(for deviceID: String) -> OverrideStatus {
        guard let bundleID = currentBundleID else { return .none }
        return OverrideRules.status(deviceID: deviceID, bundleID: bundleID, current: currentBuild, overrides: overrides)
    }

    /// Which checked devices the next batch installs to or skips.
    var plan: BatchPlan {
        BatchPlanner.plan(checked: checkedDeviceIDs, devices: devices, appURL: appURL, app: appInfo,
                          profile: appProfile, overrides: activeOverrideIDs, isBusy: isInstalling,
                          buildPlatforms: buildPlatforms, appName: currentAppName)
    }

    /// Why a device can't take the chosen build (a simulator and a device build, or the other
    /// way round), or nil.
    func platformBlockReason(for device: Device) -> String? {
        let needed = InstallGate.neededPlatform(for: device, build: appInfo?.platform)
        return InstallGate.platformBlockReason(device, build: appInfo?.platform, appName: currentAppName ?? "",
                                               neededBuildExists: needed.map(buildPlatforms.contains) ?? false)
    }

    /// The newest build of the current app the device needs, when the chosen build is the
    /// other kind ("Use Simulator Build").
    func switchBuild(for device: Device) -> BuildCandidate? {
        guard let bundleID = currentBundleID,
              let needed = InstallGate.neededPlatform(for: device, build: appInfo?.platform) else { return nil }
        return bestBuild(of: bundleID, platform: needed)
    }

    /// "Install Anyway" ticked or unticked for this device × app × current build.
    func setInstallAnyway(_ on: Bool, deviceID: String) {
        guard let bundleID = currentBundleID else { return }
        if on, let build = currentBuild {
            overrides = OverrideRules.adding(deviceID: deviceID, bundleID: bundleID, build: build, to: overrides)
            appendLog("Install Anyway for \(deviceName(deviceID)) × \(currentAppName ?? bundleID) × build \(build.buildNumber ?? "?").")
        } else {
            overrides = OverrideRules.removing(deviceID: deviceID, bundleID: bundleID, from: overrides)
        }
    }

    func toggleChecked(_ deviceID: String) {
        guard !isInstalling else { return }
        selection = TargetRules.toggle(deviceID, in: selection)
        groupOtherApp = nil
    }

    func revertChecks() {
        guard let bundleID = currentBundleID else { return }
        selection = TargetRules.revert(selection, bundleID: bundleID, records: records, groups: groups)
        groupOtherApp = nil
    }

    /// Re-reads the chosen build from disk right before an action (spec §3.3, §3.5).
    /// Returns nil when it can't be read now (Xcode may still be writing it).
    @discardableResult
    func rereadBuild() -> BuildReadResult {
        guard let appURL else { return .unreadable }
        let result = RetryRules.read(appURL: appURL)
        switch result {
        case .ready(let build) where build != currentBuild:
            appInfo = try? AppBundleInfo.read(appURL: appURL)
            readProfileNow()
            appendLog("The build on disk changed: now (\(build.buildNumber ?? "?")).")
        case .ready where profileReadID != nil:
            readProfileNow()
        case .badBundleID:
            appInfo = nil       // the page says why
        case .ready, .unreadable:
            break
        }
        return result
    }

    // MARK: - Install (⌘R)

    /// Installs the current app's build on disk to every checked device that is ready.
    func installBatch() {
        guard !isInstalling, let bundleID = currentBundleID else { return }
        if reopenIPAIfNeeded(force: true) {
            appendLog("The .ipa is being unpacked. Check the build, then install.")
            return
        }
        switch rereadBuild() {
        case .ready:
            break
        case .unreadable:
            appendLog("The build can't be read now (still being written?). Try again in a moment.")
            return
        case .badBundleID(let id):
            appendLog(IPAError.badBundleID(id).message)
            return
        }
        let plan = plan
        guard let appURL, let sourceURL, plan.queuedCount > 0 else {
            if let reason = plan.disabledReason { appendLog(reason) }
            return
        }
        appendLog("=== Batch install: \(plan.queuedCount) of \(checkedDeviceIDs.count) device(s), up to \(maxConcurrentInstalls) at once ===")
        appendLog("App: \(sourceURL.path)")
        for job in plan.jobs {
            if case .skipped(let reason, _) = job.state {
                appendLog("Skipped: \(reason)", device: job.device)
            }
        }
        let listed = Set(devices.map(\.id))
        batchOfflineIDs = checkedDeviceIDs.filter { !listed.contains($0) }.sorted()
        for id in batchOfflineIDs { appendLog("Skipped: \(deviceName(id)) is not connected.") }
        batchMergesIntoRecord = false
        rememberGroup(for: bundleID, installedIDs: Set(plan.jobs.filter { $0.state == .queued }.map(\.id)))
        start(bundleID: bundleID, appURL: appURL, jobs: plan.jobs)
    }

    private func start(bundleID: String, appURL: URL, jobs: [DeviceJob]) {
        batchBundleID = bundleID
        importNotice = nil
        unpackStore.setInstalling(UnpackStore.isUnpacked(appURL: appURL))
        engine.start(appURL: appURL, app: appInfo, jobs: jobs,
                     launchAfterInstall: launchAfterInstall, maxConcurrent: maxConcurrentInstalls)
    }

    func cancelInstall(deviceID: String) {
        guard let job = batch?[deviceID] else { return }
        appendLog("Cancel requested", device: job.device)
        engine.cancel(id: deviceID)
    }

    func cancelAll() {
        guard isInstalling else { return }
        appendLog("=== Cancel all requested ===")
        engine.cancelAll()
    }

    // MARK: - Retry (⌥⌘R)

    /// The batch shown on the current app's page, if any (S4: never another app's).
    /// An ended batch of the other kind of build (device or simulator) than the chosen one is
    /// not shown either: none of its devices could be retried with the chosen build. The page
    /// shows the app's last batch line instead; choosing that kind again shows the batch again.
    var pageBatch: BatchRun? {
        guard let batch, batchBundleID != nil, batchBundleID == currentBundleID else { return nil }
        if !batch.isBusy, let attempted = batch.app?.platform, let chosen = appInfo?.platform, attempted != chosen {
            return nil
        }
        return batch
    }

    /// What Retry would install, compared right now with the build on disk (S5).
    var retryPlan: RetryPlan {
        guard let batch = pageBatch else { return .sameBuild }
        let attempted = batch.app.map { BuildIdentity(appURL: batch.appURL, info: $0) }
        guard let appURL else { return .unreadable }
        return RetryRules.plan(attempted: attempted, onDisk: RetryRules.read(appURL: appURL))
    }

    /// Installs again to some devices of the page's batch. A newer build on disk is installed
    /// as a new batch whose results are merged into the app's record (mixed builds).
    func retry(_ ids: [String]) {
        guard !ids.isEmpty, let batch = pageBatch, !batch.isBusy, let bundleID = currentBundleID, let appURL else { return }
        if reopenIPAIfNeeded(force: true) {
            appendLog("The .ipa is being unpacked. Check the build, then retry.")
            return
        }
        switch retryPlan {
        case .unreadable:
            appendLog("The build can't be read now (still being written?). Try again in a moment.")
        case .badBundleID(let id):
            appInfo = nil       // the page says why
            appendLog(IPAError.badBundleID(id).message)
        case .sameBuild:
            appendLog("=== Retry: \(ids.count) device(s) ===")
            batchMergesIntoRecord = false
            unpackStore.setInstalling(UnpackStore.isUnpacked(appURL: batch.appURL))
            engine.rerun(ids: ids, launchAfterInstall: launchAfterInstall, maxConcurrent: maxConcurrentInstalls)
        case .newBuild(let build):
            appInfo = try? AppBundleInfo.read(appURL: appURL)
            readProfileNow()
            appendLog("=== Retry with the new build (\(build.buildNumber ?? "?")): \(ids.count) device(s) ===")
            // The build may now be the other kind (device or simulator) than some devices need.
            let jobs = batch.jobsForNewBuildRetry(ids).map { job -> DeviceJob in
                guard job.state == .queued, let reason = platformBlockReason(for: job.device) else { return job }
                appendLog("Skipped: \(reason)", device: job.device)
                return DeviceJob(device: job.device, state: .skipped(reason: reason, canOverride: false))
            }
            guard jobs.contains(where: { $0.state == .queued }) else { return }
            batchOfflineIDs = []
            batchMergesIntoRecord = true
            start(bundleID: bundleID, appURL: appURL, jobs: jobs)
        }
    }

    /// "Retry" or "Retry → (319)" when a newer build is on disk.
    func retryTitle(_ base: String) -> String {
        if case .newBuild(let build) = retryPlan { return "\(base) → (\(build.buildNumber ?? "?"))" }
        return base
    }

    func retryFailed() {
        retry(pageBatch?.failedIDs ?? [])
    }

    func launchAll() {
        guard let ids = pageBatch?.launchableIDs, !ids.isEmpty else { return }
        appendLog("=== Launch on \(ids.count) device(s) ===")
        engine.launch(ids: ids)
    }

    func copySummary() {
        guard let batch = pageBatch else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(batch.summaryText(now: Date()), forType: .string)
    }

    // MARK: - End of a batch

    func batchFinished(_ batch: BatchRun) {
        let s = batch.summary
        appendLog("=== Batch finished: \(s.succeeded) installed, \(s.failed) failed, \(s.skipped) skipped, \(s.cancelled) cancelled ===")
        if let bundleID = batchBundleID { recordResults(of: batch, bundleID: bundleID) }
        unpackStore.setInstalling(false)
        releaseUnpackedApps()
        onBatchIdle?()
        // Only when the user is in another app; the window shows the result otherwise.
        guard !NSApp.isActive else { return }
        NSApp.dockTile.badgeLabel = batch.dockBadge
        let (title, body) = batch.notificationText(offline: batchOfflineIDs.count)
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    /// The devices this batch tried become the app's last batch (a new-build retry is merged
    /// in); installed devices are written to the "On device" history.
    func recordResults(of batch: BatchRun, bundleID: String) {
        let results: [DeviceResult] = batch.jobs.compactMap { job in
            // Carried over from before a new-build retry: already in the record.
            guard job.earlierBuild == nil else { return nil }
            let outcome: DeviceOutcome
            switch job.phase {
            case .succeeded: outcome = .installed
            case .failed: outcome = .failed
            case .cancelled: outcome = .cancelled
            default: return nil   // skipped devices are not part of the last batch
            }
            return DeviceResult(deviceID: job.id, deviceName: job.device.name, outcome: outcome,
                                buildNumber: batch.app?.build, at: batch.finishedAt ?? Date())
        }
        guard !results.isEmpty else { return }
        if batchMergesIntoRecord, var record = records[bundleID] {
            record.merge(results)
            records[bundleID] = record
        } else {
            records[bundleID] = TargetRules.record(bundleID: bundleID, startedAt: batch.startedAt, attempted: results)
        }
        var history = history
        for r in results where r.outcome == .installed {
            history[r.deviceID, default: [:]][bundleID] = r
        }
        self.history = history
        let installed = Set(results.filter { $0.outcome == .installed }.map(\.deviceID))
        overrides = OverrideRules.afterInstall(deviceIDs: installed, bundleID: bundleID,
                                               current: batch.app.map { BuildIdentity(appURL: batch.appURL, info: $0) },
                                               overrides: overrides)
    }

    // MARK: - Names

    /// A device's name: connected now, else the last name Trident saw. Never its UDID.
    func deviceName(_ id: String) -> String {
        if let device = devices.first(where: { $0.id == id }) { return device.name }
        for record in records.values { if let r = record.result(for: id), !r.deviceName.isEmpty { return r.deviceName } }
        if let r = history[id]?.values.first(where: { !$0.deviceName.isEmpty }) { return r.deviceName }
        if let m = groups.flatMap(\.members).first(where: { $0.id == id }) { return m.name }
        return String(localized: "Unknown device")
    }
}
