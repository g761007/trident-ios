//
//  AppState+IPA.swift
//  Trident
//
//  Opening an .ipa: it is unpacked in the background, then used like any .app. The app's list
//  entry keeps the path of the .ipa; the unpacked copy lives only while it is needed.
//

import Foundation
import UniformTypeIdentifiers

/// What the strip above the page says about an .ipa.
enum IPAStatus: Equatable {
    /// `fraction` is nil until the file is complete (a new export may still be written).
    case unpacking(name: String, fraction: Double?)
    case failed(name: String, message: String)
}

/// The unpacked copy of an .ipa.
struct UnpackedIPA: Equatable {
    var ipaURL: URL
    var stamp: IPAStamp
    var appURL: URL
}

extension URL {
    nonisolated var isIPA: Bool { pathExtension.lowercased() == "ipa" }
}

extension AppState {
    /// What the chooser (⌘O) accepts.
    static let openableTypes: [UTType] = [.applicationBundle] + [UTType(filenameExtension: "ipa", conformingTo: .data)].compactMap { $0 }

    /// The first .app or .ipa among dropped files.
    static func openable(in urls: [URL]) -> URL? { urls.first { $0.pathExtension == "app" || $0.isIPA } }

    var isUnpacking: Bool { unpackID != nil }

    /// The file the user chose: the .ipa for an unpacked app, else the .app itself.
    var sourceURL: URL? {
        if let unpackedIPA, unpackedIPA.appURL == appURL { return unpackedIPA.ipaURL }
        return appURL
    }

    /// The .ipa the user chose for the current app, while the file exists. The page may show
    /// another build: one that took its place while the file was gone.
    var currentIPA: URL? {
        guard let path = currentEntry?.preferredPath, URL(fileURLWithPath: path).isIPA,
              FileManager.default.fileExists(atPath: path) else { return nil }
        return URL(fileURLWithPath: path)
    }

    // MARK: Opening

    /// Unpacks an .ipa in the background and shows its app. A newer request, choosing another app
    /// or Cancel ends this one, and its result is then thrown away.
    /// - Parameter bundleID: the app it must hold (the .ipa of an app in the list); nil for one
    ///   the user just chose.
    func openIPA(_ url: URL, source: String, expecting bundleID: String? = nil) {
        cancelUnpacking()
        let name = AppBundleInfo.visible(url.lastPathComponent)
        guard let stamp = IPAStamp(url) else {
            openFailed(IPAError.unreadable, name: name, stamp: nil)
            return
        }
        if let app = unpackStore.app(key: stamp.key), let info = try? AppBundleInfo.read(appURL: app) {
            show(UnpackedIPA(ipaURL: url, stamp: stamp, appURL: app), info: info, source: source, expecting: bundleID)
            return
        }

        let id = UUID()
        unpackID = id
        unpackStamp = stamp
        ipaStatus = .unpacking(name: name, fraction: nil)
        appendLog("Unpacking (\(source)): \(url.path)")
        let store = unpackStore
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            DispatchQueue.main.async {
                guard let self, self.unpackID == id else { return }
                self.ipaStatus = .unpacking(name: name, fraction: fraction)
            }
        }
        unpackTask = Task {
            do {
                let result = try await Self.unpack(url, store: store, report: report)
                guard unpackID == id else {
                    store.discard(result.staging)
                    return
                }
                unpackID = nil
                do {
                    let folder = try store.keep(result.staging, key: result.stamp.key)
                    let app = folder.appendingPathComponent("Payload/\(result.app.lastPathComponent)")
                    let info = try AppBundleInfo.read(appURL: app)
                    ipaStatus = nil
                    show(UnpackedIPA(ipaURL: url, stamp: result.stamp, appURL: app), info: info, source: source, expecting: bundleID)
                } catch {
                    store.discard(result.staging)
                    throw Refusal(reason: error, stamp: result.stamp)
                }
            } catch {
                guard unpackID == id || unpackID == nil && !Task.isCancelled else { return }
                unpackID = nil
                let refusal = error as? Refusal
                // Without a stamp (the file was still changing) it may be tried again by itself.
                openFailed(refusal?.reason ?? error, name: name, stamp: refusal?.stamp)
            }
        }
    }

    /// Why one version of an .ipa was not opened: something is wrong with it, or it could not be
    /// written to disk.
    private struct Refusal: Error {
        var reason: Error
        var stamp: IPAStamp
    }

    /// Runs off the main thread. On an error, or when the calling task is cancelled, nothing is left behind.
    private nonisolated static func unpack(_ url: URL, store: UnpackStore, report: @escaping @Sendable (Double) -> Void) async throws
        -> (staging: URL, app: URL, stamp: IPAStamp) {
        let work = Task.detached(priority: .userInitiated) {
            var stamp = IPAStamp(url)
            // Wait until the export is done, like for a build that is still being signed.
            while let current = stamp, 0..<BuildScanner.settleTime ~= Date().timeIntervalSince(current.modified) {
                try await Task.sleep(for: .milliseconds(300))
                stamp = IPAStamp(url)
            }
            guard let stamp else { throw IPAError.unreadable }
            var staging: URL?
            do {
                let folder = try store.makeStaging()
                staging = folder
                var reported = Date.distantPast
                let app = try IPAUnpacker.unpack(url, into: folder, now: Date().addingTimeInterval(-BuildScanner.settleTime)) { fraction in
                    // Ten times a second is enough for the bar; each report redraws the page.
                    guard Date().timeIntervalSince(reported) >= 0.1 else { return }
                    reported = Date()
                    report(fraction)
                }
                guard IPAStamp(url) == stamp else { throw IPAError.changedWhileReading }
                try Task.checkCancellation()
                return (folder, app, stamp)
            } catch {
                if let staging { store.discard(staging) }
                try Task.checkCancellation()
                // Half of the old file and half of a new one look damaged; the new one may be fine.
                guard IPAStamp(url) == stamp else { throw IPAError.changedWhileReading }
                throw Refusal(reason: error, stamp: stamp)
            }
        }
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// Shows the unpacked app like a chosen .app; the list remembers the .ipa.
    private func show(_ unpacked: UnpackedIPA, info: AppBundleInfo, source: String, expecting bundleID: String?) {
        let name = AppBundleInfo.name(of: info, at: unpacked.appURL)
        if let bundleID, bundleID != info.bundleIdentifier {
            openFailed(IPAError.otherApp(name), name: AppBundleInfo.visible(unpacked.ipaURL.lastPathComponent), stamp: unpacked.stamp)
            releaseUnpackedApps()
            return
        }
        refusedIPA = nil
        unpackedIPA = unpacked
        roster.add(bundleID: info.bundleIdentifier, displayName: name, path: unpacked.ipaURL.path, now: Date())
        removedBundleIDs.remove(info.bundleIdentifier)
        if currentBundleID == info.bundleIdentifier {
            appURL = unpacked.appURL     // another build of the same app: checks stay
        } else {
            switchApp(to: info.bundleIdentifier)
        }
        appendLog("Selected App (\(source)): \(unpacked.ipaURL.path)")
    }

    /// Says in the strip why a file was not opened.
    func openFailed(_ error: Error, name: String, stamp: IPAStamp?) {
        refusedIPA = stamp
        let message = (error as? IPAError)?.message ?? error.localizedDescription
        ipaStatus = .failed(name: name, message: message)
        appendLog("Could not open \(name): \(message)")
        announce(UIText.ipaFailed(name, message))
    }

    /// Cancel in the strip: the same file is not unpacked again until the user asks for it.
    func cancelUnpackingByUser() {
        refusedIPA = unpackStamp
        cancelUnpacking()
        appendLog("Unpacking cancelled.")
    }

    /// Stops unpacking and takes its strip (or the last error) away.
    func cancelUnpacking() {
        unpackTask?.cancel()
        unpackTask = nil
        unpackID = nil
        unpackStamp = nil
        ipaStatus = nil
    }

    // MARK: Keeping it current

    /// Shows a build the user chose or an app remembers: an .app at once, an .ipa when unpacked.
    func useBuild(_ url: URL?, source: String) {
        guard let url, url.isIPA else {
            appURL = url
            return
        }
        if let unpackedIPA, unpackedIPA.ipaURL == url, unpackedIPA.stamp == IPAStamp(url),
           FileManager.default.fileExists(atPath: unpackedIPA.appURL.path) {
            appURL = unpackedIPA.appURL
        } else {
            appURL = nil
            openIPA(url, source: source, expecting: currentBundleID)
        }
    }

    /// The current app comes from an .ipa that was exported again, or whose unpacked copy is gone:
    /// unpacks it again. Returns true when the page can't be used as it is now. A file that was
    /// refused or cancelled is tried again only when it changes or `force` is set (⌘R).
    func reopenIPAIfNeeded(force: Bool = false) -> Bool {
        if isUnpacking { return appURL == nil || force }
        guard let ipa = currentIPA, let stamp = IPAStamp(ipa) else { return false }
        if let unpackedIPA, unpackedIPA.appURL == appURL, unpackedIPA.stamp == stamp,
           FileManager.default.fileExists(atPath: unpackedIPA.appURL.path) { return false }
        // Another build is on the page: it stays usable when the .ipa can't be opened.
        if appURL != nil, appURL != unpackedIPA?.appURL, stamp == refusedIPA { return false }
        if force || stamp != refusedIPA {
            openIPA(ipa, source: "file changed", expecting: currentBundleID)
        }
        return true
    }

    /// Deletes unpacked apps nobody needs: all but the one on the page and the one being installed.
    func releaseUnpackedApps() {
        if let unpackedIPA, unpackedIPA.appURL != appURL { self.unpackedIPA = nil }
        let inUse = [unpackedIPA?.appURL, isInstalling ? batch?.appURL : nil].compactMap { $0 }
        unpackStore.removeAll(except: inUse.compactMap(UnpackStore.keptFolder))
    }

    /// At launch: deletes what a Trident that crashed left behind.
    func removeUnpackedLeftovers() {
        let root = unpackStore.root
        Task.detached(priority: .utility) { UnpackStore.removeLeftovers(root: root) }
    }

    /// Trident quits. During an install the files stay for the install tool, which may outlive
    /// Trident; the next launch deletes them.
    func endUnpacking() {
        cancelUnpacking()
        if !isInstalling { unpackStore.endSession() }
    }
}
