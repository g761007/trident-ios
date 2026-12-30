//
//  ArchiveScanner.swift
//  Trident
//

import Foundation

/// Finds the iOS apps in Xcode's archives (`<root>/<date>/<name>.xcarchive`). `fastlane` and
/// Product > Archive put the build that was really exported here, while DerivedData keeps an
/// older one. Only reads; archives are never changed.
nonisolated enum ArchiveScanner {
    static let folderExtension = "xcarchive"
    /// Shown where a build has its configuration ("Debug"): archives do not say which one was used.
    static let configurationName = "Archive"

    /// Xcode's archive folder: the custom location when one is set in Xcode, and the default.
    /// Read the way Xcode 27.2 does it (`-[IDEDeveloperPaths distributionArchivesLocation]` in
    /// IDEFoundation): a string under this key, used only when it is an absolute path.
    static func roots(customLocation: String? = xcodeCustomLocation()) -> [URL] {
        var roots = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/Archives")]
        if let custom = customLocation.map({ ($0 as NSString).expandingTildeInPath }), custom.hasPrefix("/") {
            roots.insert(URL(fileURLWithPath: custom, isDirectory: true), at: 0)
        }
        return roots
    }

    static func xcodeCustomLocation() -> String? {
        CFPreferencesCopyAppValue("IDECustomDistributionArchivesLocation" as CFString, "com.apple.dt.Xcode" as CFString) as? String
    }

    /// True for `…/<name>.xcarchive/Products/Applications/<App>.app`.
    static func isInArchive(appURL: URL) -> Bool {
        let parts = appURL.deletingLastPathComponent().pathComponents.suffix(3)
        return parts.count == 3 && parts.dropFirst().elementsEqual(["Products", "Applications"])
            && parts.first!.hasSuffix("." + folderExtension)
    }

    /// Every iOS app in the archives directly in `roots` and in their date folders, unordered.
    static func scan(roots: [URL], now: Date) -> BuildScanner.Result {
        var result = BuildScanner.Result(builds: [])
        var seen = Set<String>()
        for root in roots {
            let top = BuildScanner.children(of: root)
            let archives = top.filter(isArchive) + top.filter { !isArchive($0) }.flatMap { BuildScanner.children(of: $0).filter(isArchive) }
            for archive in archives where seen.insert(archive.standardizedFileURL.path).inserted {
                add(archive, to: &result, now: now)
            }
        }
        return result
    }

    private static func isArchive(_ url: URL) -> Bool { url.pathExtension == folderExtension }

    private static func add(_ archive: URL, to result: inout BuildScanner.Result, now: Date) {
        let plistURL = archive.appendingPathComponent("Info.plist")
        let touched = [archive, plistURL].compactMap(BuildScanner.modificationDate).max() ?? .distantPast
        let isRecent = now.timeIntervalSince(touched) < BuildScanner.settleTime
        // Xcode describes the app here only when the archive holds exactly one; an archive of a
        // library has no ApplicationProperties, and one still being written has no Info.plist.
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              plist["ApplicationProperties"] != nil else {
            if isRecent { result.hasUnsettled = true }
            return
        }
        for app in BuildScanner.children(of: archive.appendingPathComponent("Products/Applications")) where app.pathExtension == "app" {
            // Mac apps keep their Info.plist in Contents/, so they are not read here; the platform
            // leaves out the other systems (tvOS, watchOS, visionOS).
            guard let info = try? AppBundleInfo.read(appURL: app), info.platform == .device, let signed = info.buildDate else {
                if isRecent { result.hasUnsettled = true }
                continue
            }
            let latest = max(signed, touched, BuildScanner.modificationDate(of: app) ?? signed)
            guard now.timeIntervalSince(latest) >= BuildScanner.settleTime else {
                result.hasUnsettled = true
                continue
            }
            result.builds.append(BuildCandidate(appURL: app, info: info, buildDate: signed, configuration: configurationName,
                                                projectName: AppBundleInfo.cleaned(archive.deletingPathExtension().lastPathComponent) ?? info.bundleIdentifier))
        }
    }
}
