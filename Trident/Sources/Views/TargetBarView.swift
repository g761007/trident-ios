//
//  TargetBarView.swift
//  Trident
//

import SwiftUI

/// Fixed at the bottom of the page, outside the log split, so the button never moves:
/// line 1 "Lumen 4.2.0 (318) → [devices ▾]", line 2 the status line; "Launch after install"
/// and the one prominent button on the right.
struct TargetBarView: View {
    @EnvironmentObject var state: AppState
    @State private var naming: (id: UUID?, name: String)?

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                targetLine
                StatusLineView()
            }
            // Line 2 takes the free width before the spacer does; otherwise it is only as
            // wide as line 1 and cut early.
            .layoutPriority(1)
            Spacer(minLength: 8)
            Toggle("Launch after install", isOn: $state.launchAfterInstall)
                .toggleStyle(.checkbox)
                .disabled(state.isInstalling)
                .help(Text("Open the app on each device or simulator after a successful install (not on ios-deploy devices)."))
                .fixedSize()
            Button {
                state.installBatch()
            } label: {
                Text("\(state.installTitle)  ⌘R").padding(.horizontal, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(state.installBlockedReason != nil)
            .help(state.installBlockedReason ?? "")
            .accessibilityLabel(Text(installAccessibility))
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.2)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Install target"))
        .alert(naming?.id == nil ? "Save Checked Devices as Group" : "Rename Group", isPresented: Binding(
            get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: Binding(get: { naming?.name ?? "" }, set: { naming?.name = $0 }))
            Button("Cancel", role: .cancel) { naming = nil }
            Button("Save") {
                if let naming {
                    let name = naming.name.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty {
                        if let id = naming.id { state.renameGroup(id, to: name) } else { state.createGroup(named: name) }
                    }
                }
                naming = nil
            }
        }
    }

    private var installAccessibility: String {
        String(localized: "Install \(state.currentAppName ?? "") \(state.versionText) to \(state.plan.queuedCount) devices")
    }

    // MARK: Line 1

    @ViewBuilder
    private var targetLine: some View {
        if let app = state.currentAppName {
            HStack(spacing: 4) {
                Text("\(app) \(state.versionText) →").fontWeight(.medium).lineLimit(1).layoutPriority(1)
                deviceMenu
            }
        } else {
            Text("Choose an app → choose devices").fontWeight(.medium).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    /// Checked names: in full, as "Test A, B, D", or as "4 devices", whatever fits.
    private var checkedNames: [String] { state.tableRows.filter(\.isChecked).map(\.name) }

    private var deviceMenu: some View {
        Menu {
            Section("Groups (change the checks, not the app)") {
                if state.groups.isEmpty { Text("No groups yet") }
                ForEach(state.groups) { group in
                    Button {
                        state.applyGroup(group)
                    } label: {
                        Text(groupLabel(group))
                    }
                }
            }
            Menu("Check Devices One by One") {
                ForEach(state.tableRows) { row in
                    Toggle(row.name, isOn: Binding(get: { row.isChecked }, set: { _ in state.toggleChecked(row.id) }))
                }
            }
            Button("Save Checked Devices as Group…") { naming = (nil, "") }
                .disabled(state.checkedDeviceIDs.isEmpty)
            if !state.groups.isEmpty {
                Menu("Edit Groups") {
                    ForEach(state.groups) { group in
                        Menu(group.name) {
                            Button("Update with Checked Devices") { state.updateGroupMembers(group.id) }
                                .disabled(state.checkedDeviceIDs.isEmpty)
                            Button("Rename…") { naming = (group.id, group.name) }
                            Button("Delete Group", role: .destructive) { state.deleteGroup(group.id) }
                        }
                    }
                }
            }
        } label: {
            Text(menuTitle).lineLimit(1)
        }
        .fixedSize()
        .disabled(state.isInstalling)
        .accessibilityLabel(Text("Devices: \(UIText.names(checkedNames)), \(checkedNames.count) in all, click to choose a group"))
    }

    /// Two names in full, more as "Test A, B, D", more than four as "5 devices" (spec §2.2).
    private var menuTitle: String {
        let names = checkedNames
        guard !names.isEmpty else { return String(localized: "Choose devices") }
        if names.count <= 2 { return names.joined(separator: String(localized: ", ")) }
        if names.count <= 4 { return Self.abbreviated(names) }
        return String(localized: "\(names.count) devices")
    }

    /// "Test A, B, D" when the names share everything up to their last word.
    static func abbreviated(_ names: [String]) -> String {
        let prefixes = names.map { name -> String in
            guard let space = name.lastIndex(of: " ") else { return "" }
            return String(name[...space])
        }
        guard let first = prefixes.first, !first.isEmpty, prefixes.allSatisfy({ $0 == first }) else {
            return String(localized: "\(names.count) devices")
        }
        return first + names.map { String($0.dropFirst(first.count)) }.joined(separator: String(localized: ", "))
    }

    private func groupLabel(_ group: DeviceGroup) -> String {
        let members = group.members.map(\.name).joined(separator: String(localized: ", "))
        let mark = state.activeGroupID == group.id ? "✓ " : ""
        if let other = group.bundleIDs.sorted().first, other != state.currentBundleID, let entry = state.roster.entry(other) {
            return mark + String(localized: "\(group.name) — \(members) · last used for \(entry.displayName)")
        }
        return mark + "\(group.name) — \(members)"
    }
}

/// Line 2: every message in priority order, joined with "·", cut at the end when it does not
/// fit (the same in every language). One ⚠ when any is a warning. Actions ("Switch to
/// Tidepool", "Choose .app or .ipa… ⌘O") are link buttons after the text, so they are never cut; the
/// tooltip and VoiceOver get the whole line.
struct StatusLineView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let composed = StatusLine.compose(state.statusItems, transient: state.transientStatus)
        HStack(spacing: 6) {
            Text((composed.isWarning ? "⚠ " : "") + composed.fullText)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(composed.isWarning ? Color.orange : Color.secondary)
                .help(composed.fullText)
                .accessibilityLabel(Text((composed.isWarning ? String(localized: "Warning") + ". " : "") + composed.fullText))
            ForEach(Array(composed.items.enumerated()), id: \.offset) { _, item in
                if let title = item.actionTitle, let action = item.action {
                    Button(title) { perform(action) }
                        .buttonStyle(.link)
                        .fixedSize()
                }
            }
        }
        .font(.callout)
    }

    private func perform(_ action: StatusItem.Action) {
        switch action {
        case .chooseApp: state.chooseAppRequest += 1
        case .switchApp(let id): state.switchApp(to: id)
        case .useBuild(let path): state.selectApp(URL(fileURLWithPath: path), source: "newer build")
        }
    }
}
