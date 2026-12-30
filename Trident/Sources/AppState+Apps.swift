//
//  AppState+Apps.swift
//  Trident
//
//  The sidebar's apps: choosing, switching, ⌘1–9, removing.
//

import Foundation
import AppKit
import SwiftUI

extension AppState {
    var currentEntry: AppEntry? { currentBundleID.flatMap(roster.entry) }

    /// Apps the user removed from the list: a new build does not add them back by itself.
    var removedBundleIDs: Set<String> {
        get { Set(defaults.stringArray(forKey: "RemovedBundleIDs") ?? []) }
        set { defaults.set(newValue.sorted(), forKey: "RemovedBundleIDs") }
    }

    /// The current app's name for messages: sidebar name, else Info.plist, else folder name.
    var currentAppName: String? {
        currentEntry?.displayName ?? appInfo?.displayName ?? appURL.map { AppBundleInfo.name(of: appInfo, at: $0) }
    }

    /// Opens an .app or .ipa (⌘O, drop, build menu): adds it to the sidebar if needed and shows its page.
    func selectApp(_ url: URL, source: String) {
        if url.isIPA {
            openIPA(url, source: source)
            return
        }
        guard url.pathExtension == "app" else {
            appendLog("Not an .app bundle: \(url.path)")
            return
        }
        let info: AppBundleInfo
        do {
            info = try AppBundleInfo.read(appURL: url)
        } catch let error as BadBundleID {
            cancelUnpacking()
            openFailed(IPAError.badBundleID(error.id), name: AppBundleInfo.visible(url.lastPathComponent), stamp: refusedIPA)
            return
        } catch {
            appendLog("Could not read Info.plist of \(url.path); choose a device or simulator build of an iOS app.")
            return
        }
        cancelUnpacking()       // the last choice wins
        let name = AppBundleInfo.name(of: info, at: url)
        roster.add(bundleID: info.bundleIdentifier, displayName: name, path: url.path, now: Date())
        removedBundleIDs.remove(info.bundleIdentifier)
        if currentBundleID == info.bundleIdentifier {
            appURL = url            // another build of the same app: checks stay
        } else {
            switchApp(to: info.bundleIdentifier)
        }
        appendLog("Selected App (\(source)): \(url.path)")
    }

    /// Shows an app's page: its build, and every check replaced by its last batch (spec §3.1).
    func switchApp(to bundleID: String) {
        guard let entry = roster.entry(bundleID) else { return }
        cancelUnpacking()
        currentBundleID = bundleID
        groupOtherApp = nil
        useBuild(bestURL(for: entry), source: "switch")
        selection = TargetRules.onSwitch(to: bundleID, records: records, groups: groups)
        announce(UIText.announceSwitched(entry.displayName, basis: basisText))
        if let url = sourceURL { appendLog("Switched to \(entry.displayName): \(url.path)") }
        else if isUnpacking { appendLog("Switched to \(entry.displayName).") }
        else { appendLog("Switched to \(entry.displayName): no build found.") }
    }

    /// The app's chosen build (or .ipa) when it still exists, else its best scanned build.
    func bestURL(for entry: AppEntry) -> URL? {
        if let path = entry.preferredPath, FileManager.default.fileExists(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        return bestBuild(of: entry.id)?.appURL
    }

    /// The build to use or offer when the user did not choose one: the newest. An archive signed
    /// for the App Store or TestFlight can't be installed, so it comes after all others.
    func bestBuild(of bundleID: String, platform: BuildPlatform? = nil) -> BuildCandidate? {
        let builds = builds(of: bundleID).filter { platform == nil || $0.platform == platform }
        return builds.first { !$0.isForStore } ?? builds.first
    }

    /// Scanned builds of one app, newest first.
    func builds(of bundleID: String) -> [BuildCandidate] {
        recentBuilds.filter { $0.info.bundleIdentifier == bundleID }
    }

    /// The kinds of build (device, simulator) found for the current app, the chosen one included.
    var buildPlatforms: Set<BuildPlatform> {
        BuildPlatform.available(in: currentBundleID.map(builds(of:)) ?? [], chosen: appInfo?.platform)
    }

    /// ⌘1–⌘9: switches to that app, or beeps and explains an empty number (S8).
    func switchToSlot(_ slot: Int) {
        let resolution = roster.resolve(slot: slot)
        if case .app(let bundleID) = resolution {
            if bundleID != currentBundleID { switchApp(to: bundleID) }
            return
        }
        NSSound.beep()
        let item = StatusLine.emptySlotItem(slot: slot, resolution: resolution)
        showTransient(item)
        if let item { announce(item.text) }
    }

    /// VoiceOver announcement when the target changes without the user looking (spec §6).
    func announce(_ text: String) {
        guard !isFixture, !SettingsStore.isTestHost else { return }
        AccessibilityNotification.Announcement(text).post()
    }

    /// Shows a message alone on the status line for about 4 seconds.
    func showTransient(_ item: StatusItem?, seconds: Double = 4) {
        transientTask?.cancel()
        transientStatus = item
        guard item != nil else { return }
        transientTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            self?.transientStatus = nil
        }
    }

    /// "Remove from List": its ⌘ number stays empty; builds on disk are untouched.
    func removeApp(_ bundleID: String) {
        guard let entry = roster.entry(bundleID) else { return }
        roster.remove(bundleID: bundleID)
        removedBundleIDs.insert(bundleID)
        appendLog("Removed \(entry.displayName) from the list (⌘\(entry.slot.map(String.init) ?? "–") stays empty).")
        if currentBundleID == bundleID {
            if let next = roster.entries.first { switchApp(to: next.id) } else {
                cancelUnpacking()
                currentBundleID = nil
                appURL = nil
                selection = TargetSelection(checked: [], basis: .none)
            }
        }
    }

    func showInFinder(_ bundleID: String) {
        guard let entry = roster.entry(bundleID), let url = bestURL(for: entry) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Sidebar subtitle data for one app: the build on its page, else its best known build.
    func newestBuild(of entry: AppEntry) -> (url: URL, info: AppBundleInfo)? {
        if entry.id == currentBundleID, let url = appURL, let info = appInfo { return (url, info) }
        if let build = bestBuild(of: entry.id) { return (build.appURL, build.info) }
        if let path = entry.preferredPath, let info = try? AppBundleInfo.read(appURL: URL(fileURLWithPath: path)) {
            return (URL(fileURLWithPath: path), info)
        }
        // An .ipa that is not unpacked now: what Trident read the last time.
        if let url = bestURL(for: entry), url.isIPA {
            var info = AppBundleInfo(bundleIdentifier: entry.id, displayName: entry.displayName)
            info.version = entry.lastSeen?.versionText     // already "1.0 (7)"
            info.buildDate = entry.lastSeen?.builtAt
            return (url, info)
        }
        return nil
    }

    /// Builds of other apps finished after launch join the sidebar (never installed automatically),
    /// except apps the user removed from the list.
    func addNewlyBuiltApps() {
        for new in recentBuilds where new.buildDate > launchedAt && roster.entry(new.info.bundleIdentifier) == nil
            && !removedBundleIDs.contains(new.info.bundleIdentifier) {
            let build = bestBuild(of: new.info.bundleIdentifier) ?? new
            roster.add(bundleID: build.info.bundleIdentifier, displayName: build.name, path: build.appURL.path, now: Date())
            appendLog("New app in the list: \(build.name) (\(build.appURL.path))")
        }
    }
}
