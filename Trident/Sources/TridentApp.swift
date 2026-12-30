//
//  TridentApp.swift
//  Trident
//
//  Created by Daniel Hsieh on 2025/11/19.
//

import SwiftUI

@main
struct TridentApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var appState = AppState.forLaunch()
    private let appUpdater = AppUpdater()

    var body: some Scene {
        Window("Trident", id: "main") {
            ContentView()
                .environmentObject(appState)
                .onAppear {
                    let delegate = appUpdater.delegate
                    delegate.isBusy = { [weak appState] in appState?.isInstalling ?? false }
                    appState.onBatchIdle = { delegate.gate.batchEnded() }
                    appDelegate.onTerminate = { [appState] in appState.endUnpacking() }
                }
                // The window's minimum is 900×600 including the toolbar (spec §2).
                .frame(minWidth: 900, minHeight: 548)
        }
        .defaultSize(width: 960, height: 640)
        .windowResizability(.contentMinSize)
        .commands {
            // Single-window app: no File > New Window
            CommandGroup(replacing: .newItem) {
                Button("Choose .app or .ipa…") { appState.chooseAppRequest += 1 }
                    .keyboardShortcut("o", modifiers: .command)
            }
            CommandGroup(after: .appInfo) {
                CheckForUpdatesView(updater: appUpdater.updater)
            }
            SidebarCommands()
            DeployCommands(state: appState)
            CommandGroup(after: .sidebar) {
                Button(appState.isLogShown ? "Hide Log" : "Show Log") { appState.isLogShown.toggle() }
                    .keyboardShortcut("l", modifiers: [.command, .option])
            }
        }
    }
}

extension AppState {
    /// The app's state at launch: real settings, or a Debug-only UI fixture (`-UIFixture AF01`).
    static func forLaunch() -> AppState {
        #if DEBUG
        if let fixture = UIFixtures.requested() { return fixture }
        #endif
        return AppState()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
