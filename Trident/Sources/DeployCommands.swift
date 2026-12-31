//
//  DeployCommands.swift
//  Trident
//

import SwiftUI

/// The Deploy menu (spec §4). Titles name what will happen ("Install to 2 Devices · Lumen (319)").
/// Empty ⌘ numbers stay enabled: a disabled item never runs its action, and an empty number
/// must beep and explain itself (S8).
struct DeployCommands: Commands {
    @ObservedObject var state: AppState

    var body: some Commands {
        CommandMenu("Deploy") {
            Button(installTitle) { state.installBatch() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(!state.isInstallAvailable)
            Button(state.retryTitle(String(localized: "Retry Failed"))) { state.retryFailed() }
                .keyboardShortcut("r", modifiers: [.command, .option])
                .disabled(state.pageBatch?.failedIDs.isEmpty ?? true || state.isInstalling)
            Button("Cancel All") { state.cancelAll() }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!state.isInstalling)
            Divider()
            Button("Switch App…") {
                // A collapsed sidebar opens first; the list takes focus once it is on screen,
                // then ↑↓ switch apps.
                let wasHidden = state.sidebarVisibility == .detailOnly
                state.sidebarVisibility = .all
                if wasHidden {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { state.sidebarFocusRequest += 1 }
                } else {
                    state.sidebarFocusRequest += 1
                }
            }
            .keyboardShortcut("k", modifiers: .command)
            ForEach(1...AppRoster.maxSlot, id: \.self) { slot in
                Button(slotTitle(slot)) { state.switchToSlot(slot) }
                    .keyboardShortcut(KeyEquivalent(Character("\(slot)")), modifiers: .command)
            }
            Divider()
            Button("Refresh Devices") { state.refreshDevices() }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(state.isRefreshing || state.isInstalling)
            Button("Check Device IDs…") { state.isCheckingIDs = true }
            Toggle("Launch After Install", isOn: $state.launchAfterInstall)
                .disabled(state.isInstalling)
        }
    }

    private var installTitle: String {
        let base = state.installTitle
        guard let app = state.currentAppName, case .ready(let build) = state.buildState else { return base }
        return "\(base) · \(app) (\(build))"
    }

    private func slotTitle(_ slot: Int) -> String {
        switch state.roster.resolve(slot: slot) {
        case .app(let id): return state.roster.entry(id)?.displayName ?? id
        case .empty, .neverUsed: return String(localized: "App \(slot) (empty)")
        }
    }
}
