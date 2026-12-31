//
//  SidebarView.swift
//  Trident
//

import SwiftUI
import UniformTypeIdentifiers

/// Left column: the apps (fixed ⌘ numbers, in the order they were added) and the devices.
/// Choosing an app shows its page; clicking a device only scrolls the table to it.
struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var isListFocused: Bool
    @State private var isChoosingApp = false

    private var selection: Binding<String?> {
        Binding(get: { state.currentBundleID },
                set: { id in if let id, id != state.currentBundleID { state.switchApp(to: id) } })
    }

    var body: some View {
        List(selection: selection) {
            Section {
                if state.roster.entries.isEmpty {
                    Text("No apps yet. Build one in Xcode, or drop an .app or .ipa here.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(nil)
                        .fixedSize(horizontal: false, vertical: true)
                        .selectionDisabled()
                }
                ForEach(state.roster.entries) { entry in
                    AppRow(entry: entry)
                        .tag(entry.id)
                        .contextMenu {
                            Button("Show in Finder") { state.showInFinder(entry.id) }
                            Divider()
                            Button("Remove from List") { state.removeApp(entry.id) }
                        }
                }
            } header: {
                HStack {
                    Text("Apps")
                    Spacer()
                    addMenu
                }
            }

            Section {
                if state.devices.isEmpty && state.offlineKnownDevices.isEmpty {
                    HStack(spacing: 6) {
                        if state.isRefreshing { ProgressView().controlSize(.small) }
                        Text("Connect an iPhone with a cable, unlock it and tap Trust: it shows up here.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(nil)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .selectionDisabled()
                }
                ForEach(state.devices) { device in
                    SidebarDeviceRow(name: device.name, connection: device.connection.displayName, isConnected: true)
                        .onTapGesture { state.scrollTargetDeviceID = device.id }
                        .selectionDisabled()
                        .accessibilityLabel(Text("\(device.name), \(device.connection.displayName) connected"))
                        .accessibilityAddTraits(.isButton)
                        .contextMenu { DeviceMenuItems(deviceID: device.id) }
                }
                ForEach(state.offlineKnownDevices, id: \.id) { device in
                    SidebarDeviceRow(name: device.name, connection: String(localized: "Not connected"), isConnected: false)
                        .selectionDisabled()
                        .accessibilityLabel(Text("\(device.name), not connected"))
                        .contextMenu { DeviceMenuItems(deviceID: device.id) }
                }
            } header: {
                Text("Devices")
            }
        }
        .listStyle(.sidebar)
        .focused($isListFocused)
        .onChange(of: state.sidebarFocusRequest) { isListFocused = true }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = AppState.openable(in: urls) else { return false }
            state.selectApp(url, source: "drop")
            return true
        }
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: AppState.openableTypes) { result in
            if case .success(let url) = result { state.selectApp(url, source: "chooser") }
        }
    }

    /// "Lumen 4.2.0 (318) · Debug", and for an archive also when it was made.
    private func menuItemText(_ build: BuildCandidate) -> String {
        "\(build.name) \(build.info.versionText ?? "") · \(build.configuration)" + (build.isArchive ? " · " + UIText.buildDate(build) : "")
    }

    /// "+": recent builds not in the list yet, or any .app or .ipa.
    private var addMenu: some View {
        let notListed = state.recentBuilds.filter { state.roster.entry($0.info.bundleIdentifier) == nil }
        return Menu {
            if !notListed.isEmpty {
                Section("Recent builds") {
                    ForEach(notListed) { build in
                        Button {
                            state.selectApp(build.appURL, source: "recent build")
                        } label: {
                            Label { Text(verbatim: menuItemText(build)) } icon: { Image(systemName: BuildKindIcons.symbol(build.platform)) }
                        }
                        .accessibilityLabel(Text(verbatim: UIText.buildKind(build.platform) + ", " + menuItemText(build)))
                    }
                }
            }
            Button("Choose .app or .ipa…") { isChoosingApp = true }
        } label: {
            Image(systemName: "plus")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(Text("Add an app"))
        .accessibilityLabel(Text("Add an app"))
    }
}

/// Coloured letter tile used for apps (iOS app icons are not readable from a device build).
struct AppIconTile: View {
    let name: String
    let bundleID: String
    var size: CGFloat = 24

    private static let colors: [Color] = [.orange, .blue, .green, .purple, .pink, .teal, .indigo, .red]

    var body: some View {
        let hash = bundleID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        let color = Self.colors[hash % Self.colors.count]
        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
            .fill(color.gradient)
            .frame(width: size, height: size)
            .overlay(Text(name.prefix(1).uppercased()).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

struct AppRow: View {
    @EnvironmentObject var state: AppState
    let entry: AppEntry

    var body: some View {
        HStack(spacing: 8) {
            AppIconTile(name: entry.displayName, bundleID: entry.id)
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.displayName)
                    .lineLimit(1)
                subtitle
                    .font(.caption)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if state.isInstalling && state.batchBundleID == entry.id {
                ProgressView().controlSize(.small)
            }
            // The build kinds sit under the ⌘ number, so the name keeps its width.
            VStack(alignment: .trailing, spacing: 1) {
                if let slot = entry.slot {
                    Text("⌘\(slot)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                BuildKindIcons(platforms: buildKinds)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var build: (url: URL, info: AppBundleInfo)? { state.newestBuild(of: entry) }
    /// Device and/or simulator build found, so the kind shows before the app is chosen.
    private var buildKinds: Set<BuildPlatform> {
        BuildPlatform.available(in: state.builds(of: entry.id), chosen: build?.info.platform)
    }

    private var subtitle: some View {
        let line = UIText.sidebarSubtitle(versionText: build?.info.versionText, builtAt: build?.info.buildDate,
                                          hasBuild: build != nil, installed: state.records[entry.id] != nil)
        // On the selected (accent) row orange has too little contrast; use the row's text color.
        return Text(line.text)
            .foregroundStyle(line.isWarning && state.currentBundleID != entry.id ? AnyShapeStyle(Color.orange) : AnyShapeStyle(.secondary))
    }

    nonisolated static func when(_ date: Date) -> String { UIText.shortAgo(date) }

    private var accessibilityText: String {
        var parts = [entry.displayName]
        if let build {
            parts.append(build.info.versionText ?? "")
            parts += BuildPlatform.allCases.filter(buildKinds.contains).map(UIText.buildKind)
            if state.records[entry.id] == nil { parts.append(String(localized: "not installed yet")) }
        } else {
            parts.append(String(localized: "Build not found"))
        }
        if let slot = entry.slot { parts.append(String(localized: "Command \(slot)")) }
        return parts.joined(separator: ", ")
    }
}

struct SidebarDeviceRow: View {
    let name: String
    let connection: String
    let isConnected: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: isConnected ? "circle.fill" : "circle")
                .font(.system(size: 7))
                .foregroundStyle(isConnected ? Color.green : Color.secondary)
            Text(name)
                .lineLimit(1)
                .foregroundStyle(isConnected ? .primary : .secondary)
            Spacer()
            Text(connection)
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
