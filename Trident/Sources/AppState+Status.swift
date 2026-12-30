//
//  AppState+Status.swift
//  Trident
//
//  What the page shows, derived from the stored state: table rows, counts, the status line.
//

import Foundation

/// One row of the device table: a connected device, or a checked one that is not connected.
struct DeviceRowModel: Identifiable, Equatable {
    var id: String
    var name: String
    /// nil when not connected now.
    var device: Device?
    var isChecked: Bool

    /// Not connected now: the row is dimmed, its warning stays readable (spec §3.6).
    var isDimmed: Bool { device == nil }
}

extension AppState {
    // MARK: Build state

    var buildState: StatusContext.BuildState {
        guard let appURL, FileManager.default.fileExists(atPath: appURL.path) else { return .missing }
        guard let info = appInfo else {
            if case .badBundleID(let id) = RetryRules.read(appURL: appURL) { return .badBundleID(id) }
            return .unreadable
        }
        return .ready(buildNumber: info.build ?? "?")
    }

    /// "4.2.0 (318)".
    var versionText: String { appInfo?.versionText ?? "" }

    /// The current build is newer than the app's last batch and less than an hour old.
    var justBuilt: Bool {
        guard let date = appInfo?.buildDate, Date().timeIntervalSince(date) < 3600 else { return false }
        guard let record = currentBundleID.flatMap({ records[$0] }) else { return false }
        return date > record.startedAt
    }

    var currentRecord: AppBatchRecord? { currentBundleID.flatMap { records[$0] } }

    // MARK: Rows

    /// Connected devices in list order, then checked devices that are not connected.
    var tableRows: [DeviceRowModel] {
        let listed = devices.map { DeviceRowModel(id: $0.id, name: $0.name, device: $0, isChecked: checkedDeviceIDs.contains($0.id)) }
        let listedIDs = Set(devices.map(\.id))
        let offline = orderedChecked.filter { !listedIDs.contains($0) }
            .map { DeviceRowModel(id: $0, name: deviceName($0), device: nil, isChecked: true) }
        return listed + offline
    }

    /// Checked ids in a stable order: last batch order first, then by name.
    private var orderedChecked: [String] {
        let recordOrder = currentRecord?.deviceIDs ?? []
        let rest = checkedDeviceIDs.subtracting(recordOrder).sorted { deviceName($0) < deviceName($1) }
        return recordOrder.filter(checkedDeviceIDs.contains) + rest
    }

    /// Devices known but not connected, for the sidebar.
    var offlineKnownDevices: [(id: String, name: String)] {
        let listed = Set(devices.map(\.id))
        var ids = Set(history.keys)
        for r in records.values { ids.formUnion(r.deviceIDs) }
        for g in groups { ids.formUnion(g.memberIDs) }
        return ids.subtracting(listed).map { ($0, deviceName($0)) }.sorted { $0.name < $1.name }
    }

    /// "On device: Lumen (317) · yesterday 18:20" — from Trident's own install history.
    /// The "On simulator" keys read "On device" in English too (owner's choice); zh-Hant says 模擬器上.
    func onDeviceText(_ device: Device) -> String? {
        guard let bundleID = currentBundleID else { return nil }
        let installs = history[device.id] ?? [:]
        if let mine = installs[bundleID] {
            let name = roster.entry(bundleID)?.displayName ?? bundleID
            let when = mine.at.map { $0.formatted(.relative(presentation: .named)) } ?? ""
            let build = mine.buildNumber ?? "?"
            return device.isSimulator
                ? String(localized: "On simulator: \(name) (\(build)) · \(when)")
                : String(localized: "On device: \(name) (\(build)) · \(when)")
        }
        if let (otherID, other) = installs.max(by: { ($0.value.at ?? .distantPast) < ($1.value.at ?? .distantPast) }) {
            let otherName = roster.entry(otherID)?.displayName ?? otherID
            let build = other.buildNumber ?? "?"
            let current = currentAppName ?? ""
            return device.isSimulator
                ? String(localized: "On simulator: \(otherName) (\(build)) · no \(current)")
                : String(localized: "On device: \(otherName) (\(build)) · no \(current)")
        }
        return nil
    }

    // MARK: Counts and header

    var idleCounts: TargetCounts.Idle {
        TargetCounts.idle(checked: checkedDeviceIDs, devices: devices, plan: plan)
    }

    var batchCounts: TargetCounts.Batch? {
        pageBatch.map { TargetCounts.batch($0, offline: batchOfflineIDs.count) }
    }

    /// "From last batch (group QA)", "Group QA" or nil.
    var basisText: String? {
        guard currentAppName != nil else { return nil }
        switch selection.basis {
        case .none: return nil
        case .lastBatch(let groupID):
            let base = UIText.basisLastBatch
            guard let name = groups.first(where: { $0.id == groupID })?.name else { return base }
            return base + " " + UIText.basisMatchingGroup(name)
        case .group(let id):
            return groups.first { $0.id == id }.map { UIText.basisGroup($0.name) }
        }
    }

    /// "Revert to last batch" while the checks were edited by hand.
    var revertTitle: String? {
        guard currentAppName != nil else { return nil }
        if !selection.isEdited {
            // A group picked as it is, when this app has a last batch to go back to (M9, AF13).
            guard case .group = selection.basis, let id = currentBundleID, records[id] != nil else { return nil }
            return UIText.revertToLastBatch
        }
        if case .group = selection.basis { return UIText.revertToGroup }
        if case .none = selection.basis { return nil }
        return UIText.revertToLastBatch
    }

    // MARK: Status line

    var statusContext: StatusContext {
        var c = StatusContext(appName: currentEntry == nil ? nil : currentAppName)
        c.build = buildState
        if isInstalling {
            if batchBundleID == currentBundleID { c.isInstalling = true }
            else { c.otherAppInstalling = batchBundleID.flatMap { roster.entry($0)?.displayName } ?? "" }
        }
        if case .unpacking(let name, _) = ipaStatus { c.unpacking = name }
        let plan = plan
        c.checkedCount = checkedDeviceIDs.count
        c.willInstall = plan.queuedCount
        c.neverInstalled = currentRecord == nil && checkedDeviceIDs.isEmpty
        let rows = tableRows.filter(\.isChecked)
        c.offlineNames = rows.filter { $0.device == nil }.map(\.name)
        let skippedJobs = plan.jobs.filter { if case .skipped = $0.state { return true }; return false }
        // Skipped only because the build is the other kind: said once, with "Use Simulator Build".
        let mismatched = skippedJobs.filter {
            InstallGate.deviceBlockReason($0.device) == nil && InstallGate.neededPlatform(for: $0.device, build: appInfo?.platform) != nil
        }
        let skipped = Set(skippedJobs.map(\.id)).subtracting(mismatched.map(\.id))
        c.blockedNames = rows.filter { skipped.contains($0.id) }.map(\.name)
        if let first = mismatched.first, let needs = InstallGate.neededPlatform(for: first.device, build: appInfo?.platform) {
            let ids = Set(mismatched.map(\.id))
            c.platformMismatch = (rows.filter { ids.contains($0.id) }.map(\.name), needs, switchBuild(for: first.device)?.appURL.path)
        }
        if let batch = pageBatch {
            let failed = batch.jobs.compactMap { job -> (name: String, reason: String)? in
                if case .failed(let error, _) = job.phase { return (job.device.name, error.title) }
                return nil
            }
            c.failedNames = failed.map(\.name)
            if failed.count == 1 { c.failedReason = failed[0].reason }
            if case .newBuild(let build) = retryPlan, !c.failedNames.isEmpty {
                c.retryNewBuild = (build.buildNumber ?? "?", batch.app?.build ?? "?")
            }
        }
        c.resumedOverrides = rows.compactMap { row in
            if case .resumed(let old) = overrideStatus(for: row.id) { return (row.name, old.buildNumber ?? "?") }
            return nil
        }
        if let record = currentRecord, record.hasMixedBuilds, let newest = record.installedBuilds.last {
            let stillOld = record.results.filter { $0.outcome == .installed && $0.buildNumber != newest.build }
            c.mixedBuilds = (stillOld.map(\.deviceName), stillOld.first?.buildNumber ?? "?", newest.build)
        }
        if justBuilt, case .ready(let b) = buildState { c.justBuilt = b }
        if let newer = newerBuildElsewhere {
            c.newerBuildElsewhere = (newer.configuration, newer.info.build ?? "?", newer.appURL.path)
        }
        if let other = groupOtherApp, let entry = roster.entry(other) {
            c.groupOtherApp = (entry.displayName, other)
        }
        if let notice = importNotice { c.importNotice = notice }
        return c
    }

    var statusItems: [StatusItem] { StatusLine.items(statusContext) }

    /// Why Install (and ⌘R) is unavailable, or nil when it can run.
    var installBlockedReason: String? {
        statusItems.first { $0.level == .blocking }?.text
    }

    /// Install and ⌘R can be used. Without a build on the page they open the app's .ipa again,
    /// after it was refused or cancelled.
    var isInstallAvailable: Bool {
        installBlockedReason == nil || appURL == nil && !isUnpacking && !isInstalling && currentIPA != nil
    }

    /// "Install to 2 devices".
    var installTitle: String {
        if buildState == .missing || plan.queuedCount == 0 { return String(localized: "Install") }
        return String(localized: "Install to \(plan.queuedCount) devices")
    }

    /// The device table header's counts; with no build: "3 connected · 1 checked · no build, install disabled".
    var idleCountsText: String {
        if buildState == .missing { return UIText.idleCountsNoBuild(connected: idleCounts.connected, checked: idleCounts.checked) }
        return UIText.idleCounts(idleCounts)
    }
}
