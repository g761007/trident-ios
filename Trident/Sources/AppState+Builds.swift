//
//  AppState+Builds.swift
//  Trident
//

import Foundation

extension AppState {
    var buildSearchRoots: [URL] {
        BuildScanner.derivedDataRoots() + extraBuildFolders.map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    /// Scans for recent device and simulator builds and archives off the main thread. When a build is still being
    /// written, scans again once it has settled. Never installs anything.
    func rescanBuilds() {
        let roots = buildSearchRoots
        Task {
            let result = await Task.detached(priority: .utility) {
                BuildScanner.scan(roots: roots, archiveRoots: ArchiveScanner.roots(), now: Date())
            }.value
            if recentBuilds != result.builds {
                recentBuilds = result.builds
            }
            buildsChanged()
            if result.hasUnsettled && !isBuildRescanScheduled {
                isBuildRescanScheduled = true
                try? await Task.sleep(for: .seconds(BuildScanner.settleTime + 0.5))
                isBuildRescanScheduled = false
                rescanBuilds()
            }
        }
    }

    /// The chosen build was rebuilt in place: its header and target bar update where they are
    /// (spec §3.7). A missing build comes back once a build of the app appears.
    func buildsChanged() {
        addNewlyBuiltApps()
        if reopenIPAIfNeeded() { return }
        if let appURL {
            let onDisk = RetryRules.read(appURL: appURL)
            if case .badBundleID = onDisk { appInfo = nil }     // the page says why
            if case .ready(let build) = onDisk, build != currentBuild {
                let wasActive = activeOverrideIDs
                appInfo = try? AppBundleInfo.read(appURL: appURL)
                readProfileNow()
                appendLog("New build of \(currentAppName ?? "the app"): (\(build.buildNumber ?? "?")).")
                announce(UIText.announceBuild(build.buildNumber ?? "?"))
                for id in wasActive.subtracting(activeOverrideIDs).sorted() {
                    appendLog("Install Anyway for \(deviceName(id)) was for an older build; the check is back on.")
                    announce(UIText.announceResumed(deviceName(id)))
                }
            }
        } else if let entry = currentEntry, let url = bestURL(for: entry) {
            appURL = url
            appendLog("Found a build of \(entry.displayName): \(url.path)")
        }
    }

    /// A newer build of the current app at another path (e.g. Release), offered with "Switch".
    /// Only of the same kind: a newer simulator build never replaces a device build by itself.
    /// Never an archive signed for the App Store or TestFlight: it can't be installed.
    var newerBuildElsewhere: BuildCandidate? {
        guard let bundleID = currentBundleID, let appURL else { return nil }
        let currentDate = appInfo?.buildDate ?? .distantPast
        let platform = appInfo?.platform ?? .device
        return builds(of: bundleID).first {
            $0.appURL.standardizedFileURL != appURL.standardizedFileURL && $0.buildDate > currentDate && $0.platform == platform
                && !$0.isForStore
        }
    }

    /// Watches the search folders so a finished Xcode build or archive shows up without a manual rescan.
    func watchBuildFolders() {
        buildWatcher.start(paths: buildSearchRoots.map(\.path), archiveRoots: ArchiveScanner.roots().map(\.path))
    }

    func addBuildFolder(_ url: URL) {
        guard !extraBuildFolders.contains(url.path) else { return }
        extraBuildFolders.append(url.path)
        rescanBuilds()
    }

    func removeBuildFolder(_ path: String) {
        extraBuildFolders.removeAll { $0 == path }
        rescanBuilds()
    }
}
