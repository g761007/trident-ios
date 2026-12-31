//
//  DeviceTableView.swift
//  Trident
//

import SwiftUI

/// Targets and results in one table: a header with the counts (the only place that counts)
/// and the basis of the checks, then one row per device.
struct DeviceTableView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(state.tableRows) { row in
                            DeviceRowView(row: row)
                                .id(row.id)
                            if row.id != state.tableRows.last?.id { Divider().padding(.leading, 36) }
                        }
                        if state.tableRows.isEmpty {
                            Text(state.isRefreshing ? "Looking for devices…" : "Connect an iPhone with a cable, unlock it and tap Trust.")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                        }
                    }
                }
                .onChange(of: state.scrollTargetDeviceID) {
                    guard let id = state.scrollTargetDeviceID else { return }
                    withAnimation { proxy.scrollTo(id, anchor: .center) }
                    state.scrollTargetDeviceID = nil
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 8) {
            if let counts = state.batchCounts, let batch = state.pageBatch {
                Text(batchTitle(batch)).font(.headline)
                Text(UIText.batchCounts(counts)).foregroundStyle(.secondary).monospacedDigit()
                if let record = state.currentRecord, record.hasMixedBuilds {
                    Badge(text: UIText.mixedBuildsTag(record.installedBuilds), color: .orange)
                }
                Spacer(minLength: 4)
                batchActions(batch)
            } else {
                Text("Devices").font(.headline)
                // The counts keep their room; the basis on the right is cut first.
                Text(state.idleCountsText).foregroundStyle(.secondary).monospacedDigit()
                    .help(state.idleCountsText)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                basis
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 34)
    }

    /// Mixed builds: the title has the version only, the build numbers move to the badge.
    private func batchTitle(_ batch: BatchRun) -> String {
        let name = state.currentAppName ?? ""
        if state.currentRecord?.hasMixedBuilds == true { return "\(name) \(batch.app?.version ?? "")" }
        return "\(name) \(batch.app?.versionText ?? "")"
    }

    @ViewBuilder
    private func batchActions(_ batch: BatchRun) -> some View {
        if batch.isBusy {
            Button { state.cancelAll() } label: { Text("Cancel All ⌘.") }
        } else if !batch.failedIDs.isEmpty {
            Button { state.retryFailed() } label: { Text(state.retryTitle(String(localized: "Retry Failed")) + " ⌥⌘R") }
                .disabled(state.retryPlan.isBlocked)
        }
    }

    @ViewBuilder
    private var basis: some View {
        if let revert = state.revertTitle {
            HStack(spacing: 4) {
                if state.selection.isEdited {
                    Text("Edited ·").foregroundStyle(.secondary)
                } else if let text = state.basisText {
                    Text(verbatim: text + " ·").foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).help(text)
                }
                Button(revert) { state.revertChecks() }
                    .buttonStyle(.link)
                    .lineLimit(1)
                    .fixedSize()
                    .disabled(state.isInstalling)
            }
        } else if let text = state.basisText {
            Text(text).foregroundStyle(.secondary).truncationMode(.tail).help(text)
        }
    }
}

/// One device: checkbox, name and facts, then its state for this app, then its action.
struct DeviceRowView: View {
    @EnvironmentObject var state: AppState
    let row: DeviceRowModel
    @State private var showsPreflight = false

    private var job: DeviceJob? { state.pageBatch?[row.id] }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Toggle(isOn: Binding(get: { row.isChecked }, set: { _ in state.toggleChecked(row.id) })) { EmptyView() }
                .toggleStyle(.checkbox)
                .labelsHidden()
                .disabled(state.isInstalling)
                .opacity(row.isDimmed ? 0.55 : 1)
                .accessibilityLabel(Text("Install to \(row.name)"))
            VStack(alignment: .leading, spacing: 1) {
                Text(row.name).fontWeight(.medium).lineLimit(1)
                    .foregroundStyle(row.isDimmed ? .secondary : .primary)
                Text(facts).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(width: 172, alignment: .leading)
            .opacity(row.isDimmed ? 0.55 : 1)
            // A Spacer, not a frame: a row with no status (EmptyView) would otherwise shrink and
            // be centred, e.g. a simulator Trident never installed to.
            HStack(spacing: 0) {
                status
                Spacer(minLength: 0)
            }
            action
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 46)
        .overlay {
            if case .resumed = state.overrideStatus(for: row.id), row.isChecked {
                RoundedRectangle(cornerRadius: 6).stroke(.orange, lineWidth: 1.5).padding(2)
            }
        }
        .accessibilityElement(children: .combine)
        .contentShape(Rectangle())
        .contextMenu { DeviceMenuItems(deviceID: row.id) }
    }

    /// "iPhone · iOS 26.2 · USB", "iPhone 17 Pro · iOS 27.0 · Simulator" or "Not connected".
    private var facts: String {
        guard let d = row.device else { return String(localized: "Not connected") }
        return [d.model ?? d.kind?.rawValue, "iOS \(d.osVersion)", d.connection.displayName].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Status

    @ViewBuilder
    private var status: some View {
        if let job, case .skipped(let reason, true) = job.state {
            // Stopped by the preflight check: the same orange tag as before the batch (spec §3.4).
            preflight(reason, skipped: true)
        } else if let job {
            JobStatusView(job: job, build: state.pageBatch?.buildNumber(for: job))
        } else if state.isInstalling, state.batchBundleID == state.currentBundleID {
            Text(row.device != nil && row.isChecked ? "Joins the next install" : "Not in this batch").foregroundStyle(.secondary)
        } else if let device = row.device {
            idleStatus(device)
        } else if row.isChecked {
            Label("Not connected · will be skipped", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        } else {
            EmptyView()
        }
    }

    @ViewBuilder
    private func idleStatus(_ device: Device) -> some View {
        if let block = InstallGate.deviceBlockReason(device) {
            Label(block, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout).lineLimit(2)
        } else if let reason = state.platformBlockReason(for: device) {
            platformMismatch(reason, device: device)
        } else if let problem = state.preflightProblem(for: device) {
            preflight(problem)
        } else if let record = state.currentRecord?.result(for: row.id), record.outcome == .failed || record.outcome == .cancelled {
            recordStatus(record)
        } else if let text = state.onDeviceText(device) {
            Text(text).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// The chosen build is the other kind (device or simulator): the reason, and the newest
    /// build this device needs when there is one ("Use Simulator Build"). Grey, not orange:
    /// nothing is wrong with the device; checked ones are also named on the status line.
    @ViewBuilder
    private func platformMismatch(_ reason: String, device: Device) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(reason, systemImage: "minus.circle")
                .foregroundStyle(.secondary).font(.callout).lineLimit(2).help(reason)
            if let build = state.switchBuild(for: device) {
                Button(device.isSimulator ? UIText.useSimulatorBuild : UIText.useDeviceBuild) {
                    state.selectApp(build.appURL, source: device.isSimulator ? "use simulator build" : "use device build")
                }
                .buttonStyle(.link)
                .font(.caption)
                .disabled(state.isInstalling)
            } else if row.isChecked {
                Text("Will be skipped").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The last batch's result for a device that is not in this session's batch.
    @ViewBuilder
    private func recordStatus(_ r: DeviceResult) -> some View {
        switch r.outcome {
        case .failed: Label("Failed (\(r.buildNumber ?? "?"))", systemImage: "xmark").foregroundStyle(.red)
        case .cancelled: Label("Cancelled", systemImage: "stop.circle").foregroundStyle(.secondary)
        default: EmptyView()
        }
    }

    /// Preflight tag: the only way to "Install Anyway" is to read the reason first. One style
    /// before and after a batch; `skipped` is true when this batch already skipped the device.
    @ViewBuilder
    private func preflight(_ problem: String, skipped: Bool = false) -> some View {
        let override = state.overrideStatus(for: row.id)
        let newProfile = state.newProfileName(including: row.id)
        let tag = newProfile == nil ? problem : UIText.coveredByNewProfile
        VStack(alignment: .leading, spacing: 1) {
            Button {
                showsPreflight = true
            } label: {
                Label(tag, systemImage: "exclamationmark.triangle")
                    .lineLimit(1)
                    .font(.callout)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Capsule().fill(Color.orange.opacity(0.15)))
                    .foregroundStyle(.orange)
            }
            .buttonStyle(.plain)
            .help(tag)
            .accessibilityLabel(Text("Preflight: \(tag)"))
            switch override {
            case .active:
                HStack(spacing: 4) {
                    Text("Check skipped ·").font(.caption).foregroundStyle(.secondary)
                    Button("Resume") { state.setInstallAnyway(false, deviceID: row.id) }.buttonStyle(.link).font(.caption)
                }
            case .resumed:
                Text("Check resumed (build changed)").font(.caption).foregroundStyle(.orange)
            case .none:
                Text(skipped ? "Skipped" : row.isChecked ? "Will be skipped" : "").font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            guard state.isFixture && state.fixturePreflightDeviceID == row.id else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { showsPreflight = true }
        }
        .popover(isPresented: $showsPreflight, arrowEdge: .bottom) {
            // The new profile is managed in the same way as the build's: `ProfileMatch` takes no other.
            let detail = newProfile.map { UIText.coveredByNewProfileDetail($0, isXcodeManaged: state.appProfile?.isXcodeManaged == true) }
            PreflightPopover(name: row.name, problem: detail ?? problem, deviceID: row.id)
        }
    }

    // MARK: Action

    @ViewBuilder
    private var action: some View {
        if let job, let batch = state.pageBatch {
            switch job.state {
            case .queued, .active(.installing):
                Button("Cancel") { state.cancelInstall(deviceID: job.id) }
            case .active(.failed), .active(.cancelled):
                if !batch.isBusy {
                    Button(state.retryTitle(String(localized: "Retry"))) { state.retry([job.id]) }
                        .disabled(state.retryPlan.isBlocked)
                        .accessibilityAction(named: Text("Retry")) { state.retry([job.id]) }
                }
            default:
                EmptyView()
            }
        }
    }
}

/// Why preflight stopped a device, with the "Install Anyway" box for this device × app × build.
struct PreflightPopover: View {
    @EnvironmentObject var state: AppState
    let name: String
    let problem: String
    let deviceID: String
    @State private var didCopyID = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("\(name) was stopped by the preflight check").font(.headline)
            Text(problem).fixedSize(horizontal: false, vertical: true)
            if state.canRegister(deviceID) {
                register
                Divider()
            }
            Toggle(isOn: Binding(get: { state.overrideStatus(for: deviceID) == .active },
                                 set: { state.setInstallAnyway($0, deviceID: deviceID) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Install anyway")
                    Text("Only for \(name) × \(state.currentAppName ?? "") × build \(state.appInfo?.build ?? "?"). A new build turns the check back on.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.checkbox)
        }
        .padding(14)
        .frame(width: 320)
    }

    /// For a device missing from the profile: register it, or export all that are missing.
    @ViewBuilder
    private var register: some View {
        let missing = state.devicesMissingFromProfile(clicked: deviceID)
        VStack(alignment: .leading, spacing: 4) {
            Button("Register This Device…") {
                state.registerDevice(deviceID)
                didCopyID = true
            }
            if missing.count > 1 {
                Button("Export These \(missing.count) Devices…") { state.exportForApple(missing) }
                    .help(UIText.names(missing.map(\.name)))
            }
            Group {
                Text(didCopyID ? UIText.registerCopied : UIText.registerHint)
                if missing.count > 1 { Text("Upload the exported file on Apple's page under “Register Multiple Devices”.") }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A device's install state in the current batch.
struct JobStatusView: View {
    let job: DeviceJob
    /// The batch's build number, shown with "Installed (318)".
    var build: String?

    var body: some View {
        switch job.state {
        case .queued:
            Label("Waiting…", systemImage: "clock").foregroundStyle(.secondary)
        case .skipped(let reason, _):
            VStack(alignment: .leading, spacing: 1) {
                Label("Skipped", systemImage: "forward.circle").foregroundStyle(.secondary)
                Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(reason)
            }
        case .active(let phase):
            PhaseView(phase: phase, isWiFi: job.device.connection == .wifi, build: build)
        }
    }
}

struct PhaseView: View {
    let phase: InstallPhase
    var isWiFi = false
    var build: String?

    var body: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .installing(_, let startedAt):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: startedAt, by: 1)) { context in
                    let s = max(0, Int(context.date.timeIntervalSince(startedAt)))
                    Text("Installing · \(String(format: "%d:%02d", s / 60, s % 60))").monospacedDigit()
                }
                if isWiFi { Text("(Wi-Fi can take minutes)").font(.caption).foregroundStyle(.secondary) }
            }
        case .cancelling:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Cancelling…") }
        case .launching:
            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Installed. Launching…") }
        case .succeeded(_, let date, let launch):
            VStack(alignment: .leading, spacing: 1) {
                Label(launch == .launched ? String(localized: "Installed (\(build ?? "?")) · \(date.formatted(date: .omitted, time: .shortened)) · launched")
                                          : String(localized: "Installed (\(build ?? "?")) · \(date.formatted(date: .omitted, time: .shortened))"),
                      systemImage: "checkmark")
                    .foregroundStyle(.green)
                if case .failed(let error) = launch {
                    Text("Launch failed: \(error.title)").font(.caption).foregroundStyle(.orange)
                }
            }
        case .failed(let error, _):
            VStack(alignment: .leading, spacing: 1) {
                Label(error.title, systemImage: "xmark").foregroundStyle(.red).lineLimit(1)
                Text(error.recovery).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(error.recovery)
            }
        case .cancelled:
            Label("Cancelled", systemImage: "stop.circle").foregroundStyle(.secondary)
        }
    }
}
