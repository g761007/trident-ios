//
//  ContentView.swift
//  Trident
//
//  Created by Daniel Hsieh on 2025/11/19.
//

import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Direction A: the app sidebar, and the app's page with the device table, the log drawer
/// and the fixed target bar at the bottom.
struct ContentView: View {
    @EnvironmentObject var state: AppState
    @State private var isChoosingApp = false

    var body: some View {
        NavigationSplitView(columnVisibility: $state.sidebarVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 180, ideal: 196, max: 260)
        } detail: {
            DetailView()
                .navigationTitle(state.currentAppName ?? "Trident")
                .navigationSubtitle(state.versionText)
                .toolbar {
                    // Sidebar collapsed (AF15): the apps are still one click away in the title bar.
                    ToolbarItem(placement: .navigation) {
                        if state.sidebarVisibility == .detailOnly, !state.roster.entries.isEmpty {
                            AppSwitchMenu()
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            state.refreshDevices()
                        } label: {
                            Label("Refresh Devices", systemImage: "arrow.clockwise")
                        }
                        .disabled(state.isRefreshing || state.isInstalling)
                        .help(Text(state.isInstalling ? "Refresh is available when the install finishes." : "Refresh devices (⇧⌘R)"))
                        Toggle(isOn: $state.isLogShown) {
                            Text("Log")
                        }
                        .help(Text("Show or hide the log (⌥⌘L)"))
                    }
                }
        }
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: AppState.openableTypes) { result in
            if case .success(let url) = result { state.selectApp(url, source: "chooser") }
        }
        .onChange(of: state.chooseAppRequest) { isChoosingApp = true }
        .sheet(item: $state.deviceInfo) { DeviceInfoSheet(info: $0) }
        .sheet(isPresented: $state.isCheckingIDs) { CheckIDsSheet(text: state.fixtureIDText) }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = AppState.openable(in: urls) else { return false }
            state.selectApp(url, source: "drop")
            return true
        }
        .onAppear {
            if state.isFixture, let window = NSApp.windows.first(where: { $0.isVisible }) ?? NSApp.windows.first {
                window.setFrame(NSRect(x: 120, y: 120, width: 900, height: 600), display: true)
            }
            // The unit tests' host and UI fixtures never list devices or scan builds.
            guard !SettingsStore.isTestHost, !state.isFixture else { return }
            state.removeUnpackedLeftovers()
            state.refreshDevices()
            state.rescanBuilds()
            state.watchBuildFolders()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            NSApp.dockTile.badgeLabel = nil
            guard !state.isFixture else { return }
            // Again each time: the first archive, or a new location in Xcode, makes a new folder.
            if !SettingsStore.isTestHost { state.watchBuildFolders() }
            state.rescanBuilds()
            state.loadInstalledProfiles()
            // Simulators only: listing them is local and quick, and never touches the phones.
            if !SettingsStore.isTestHost { state.refreshSimulators() }
        }
    }
}

/// "Lumen ⌘1 ▾": every app with its ⌘ number, for when the sidebar is collapsed.
struct AppSwitchMenu: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Menu {
            ForEach(state.roster.entries) { entry in
                Button {
                    state.switchApp(to: entry.id)
                } label: {
                    Text(verbatim: Self.title(entry, current: state.currentBundleID))
                }
            }
        } label: {
            Text(verbatim: state.currentEntry.map { Self.title($0, current: nil) } ?? "Trident")
        }
        .fixedSize()
        .help(Text("Switch App…"))
        .accessibilityLabel(Text("Switch App…"))
    }

    nonisolated static func title(_ entry: AppEntry, current: String?) -> String {
        let mark = entry.id == current ? "✓ " : ""
        return mark + entry.displayName + (entry.slot.map { "  ⌘\($0)" } ?? "")
    }
}

struct DetailView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if state.toolsMissing { ToolsMissingBanner() }
            OtherBatchStrip()
            IPAStrip()
            if let entry = state.currentEntry {
                AppHeaderView(entry: entry)
                DeviceTableView()
                    .frame(maxHeight: .infinity, alignment: .top)
                    .fixedSize(horizontal: false, vertical: !needsScroll)
                lastBatchLine
                Spacer(minLength: 0)
            } else {
                FirstRunView()
                Spacer(minLength: 0)
            }
            if state.isLogShown { LogDrawer(log: state.logStore) }
            TargetBarView()
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .frame(minWidth: 600)
    }

    /// The table grows with its rows until the page is full, then scrolls inside.
    private var needsScroll: Bool { state.tableRows.count > (state.isLogShown ? 5 : 8) }

    /// "Last batch: Lumen (317) · 2 devices: 2 installed · yesterday 18:20" — only when the
    /// table shows no result of this session (spec N-8).
    @ViewBuilder
    private var lastBatchLine: some View {
        if state.pageBatch == nil, let record = state.currentRecord, let app = state.currentAppName {
            let installed = record.results.filter { $0.outcome == .installed }.count
            let builds = record.installedBuilds.map(\.build).joined(separator: ", ")
            // Same short form as the sidebar ("2w ago", "2週前").
            let when = record.results.compactMap(\.at).max().map { UIText.shortAgo($0) }
            if record.results.allSatisfy({ $0.outcome == .imported }) {
                Text(UIText.lastBatchImported(app: app, devices: record.results.count))
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text(UIText.lastBatch(app: app, builds: builds, devices: record.results.count, installed: installed, when: when ?? ""))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

/// Small capsule label.
struct Tag: View {
    let text: String
    let systemImage: String?

    var body: some View {
        HStack(spacing: 3) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption2)
        .padding(.horizontal, 5)
        .padding(.vertical, 1)
        .background(Capsule().fill(Color.secondary.opacity(0.15)))
        .foregroundStyle(.secondary)
    }
}
