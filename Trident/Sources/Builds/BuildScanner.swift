//
//  BuildScanner.swift
//  Trident
//

import Foundation

/// A device or simulator build of an iOS app found in DerivedData, or the app in an Xcode archive.
nonisolated struct BuildCandidate: Identifiable, Equatable, Sendable {
    let appURL: URL
    let info: AppBundleInfo
    /// When signing finished (`_CodeSignature/CodeResources`).
    let buildDate: Date
    /// "Debug", "Release" or a custom configuration name, from `<Config>-iphoneos` or
    /// `<Config>-iphonesimulator`; "Archive" for an archive.
    let configuration: String
    let projectName: String
    /// An archive signed for the App Store or TestFlight, which can't be installed directly. It is
    /// listed, but never suggested or chosen by itself while there is another build.
    var isForStore = false

    var id: String { appURL.path }
    /// Device or simulator build (Info.plist first, then the folder name).
    var platform: BuildPlatform { info.platform ?? .device }
    var isArchive: Bool { ArchiveScanner.isInArchive(appURL: appURL) }
    var name: String { AppBundleInfo.name(of: info, at: appURL) }
}

/// Finds recent builds without walking all of DerivedData: only
/// `<root>/<project>-<hash>/Build/Products/<Config>-iphoneos/<App>.app` and
/// `<Config>-iphonesimulator/<App>.app` (fixed depth).
nonisolated enum BuildScanner {
    /// A build touched more recently than this is probably still being written; it is listed
    /// on a later scan.
    static let settleTime: TimeInterval = 3
    /// Newest builds kept per bundle id and platform, so an app built often never pushes the
    /// others out, and its simulator builds never push out its device builds. Archives are counted
    /// apart: daily Debug builds must not hide the last archive, nor a row of archives today's build.
    static let defaultLimit = 3

    struct Result: Equatable, Sendable {
        var builds: [BuildCandidate]
        /// True when a build was left out because it is still being written.
        var hasUnsettled = false
    }

    /// Xcode's DerivedData folder: the custom location when one is set in Xcode, else the default.
    static func derivedDataRoots() -> [URL] {
        var roots = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Developer/Xcode/DerivedData")]
        // NOT VERIFIED on a Mac with a custom location set (none was set where this was written).
        if let custom = CFPreferencesCopyAppValue("IDECustomDerivedDataLocation" as CFString, "com.apple.dt.Xcode" as CFString) as? String,
           !custom.isEmpty {
            roots.insert(URL(fileURLWithPath: (custom as NSString).expandingTildeInPath), at: 0)
        }
        return roots
    }

    /// Scans DerivedData-style roots (folders of `<project>-<hash>`). A root that has its own
    /// `Build/Products` (e.g. `xcodebuild -derivedDataPath`) is scanned as one project.
    /// - Parameters:
    ///   - archiveRoots: Xcode's archive folders, listed together with the builds.
    ///   - limit: builds kept per bundle id and platform, and archives per bundle id.
    static func scan(roots: [URL], archiveRoots: [URL] = [], now: Date, limit: Int = defaultLimit) -> Result {
        let fm = FileManager.default
        var result = ArchiveScanner.scan(roots: archiveRoots, now: now)
        var seen = Set<String>()

        for root in roots {
            var projectFolders = children(of: root)
            if fm.fileExists(atPath: root.appendingPathComponent("Build/Products").path) {
                projectFolders.insert(root, at: 0)
            }
            for folder in projectFolders {
                let products = folder.appendingPathComponent("Build/Products")
                for configFolder in children(of: products) {
                    guard let platform = [BuildPlatform.device, .simulator]
                        .first(where: { configFolder.lastPathComponent.hasSuffix($0.folderSuffix) }) else { continue }
                    for app in children(of: configFolder) where app.pathExtension == "app" {
                        guard seen.insert(app.standardizedFileURL.path).inserted else { continue }
                        switch candidate(app: app, projectFolder: folder, configFolder: configFolder, platform: platform, now: now) {
                        case .ready(let build): result.builds.append(build)
                        case .unsettled: result.hasUnsettled = true
                        case .notABuild: break
                        }
                    }
                }
            }
        }
        result.builds.sort { $0.buildDate > $1.buildDate }
        var kept: [String: Int] = [:]
        result.builds = result.builds.filter { build in
            let key = build.info.bundleIdentifier + "|" + (build.isArchive ? "archive" : build.platform.rawValue)
            kept[key, default: 0] += 1
            return kept[key]! <= limit
        }
        // Only for the few that are listed.
        for i in result.builds.indices where result.builds[i].isArchive {
            result.builds[i].isForStore = ProfileReader.isForStore(appURL: result.builds[i].appURL)
        }
        return result
    }

    private enum Found {
        case ready(BuildCandidate)
        case unsettled
        case notABuild
    }

    private static func candidate(app: URL, projectFolder: URL, configFolder: URL, platform: BuildPlatform, now: Date) -> Found {
        guard let info = try? AppBundleInfo.read(appURL: app), let signed = info.buildDate else {
            // No Info.plist or signature: half-written (recently changed) or not a signed build.
            let recent = modificationDate(of: app).map { now.timeIntervalSince($0) < settleTime } ?? false
            return recent ? .unsettled : .notABuild
        }
        let latest = max(signed, modificationDate(of: app) ?? signed)
        if now.timeIntervalSince(latest) < settleTime { return .unsettled }
        let configuration = AppBundleInfo.cleaned(String(configFolder.lastPathComponent.dropLast(platform.folderSuffix.count))) ?? "?"
        return .ready(BuildCandidate(appURL: app, info: info, buildDate: signed, configuration: configuration,
                                     projectName: AppBundleInfo.cleaned(projectName(of: projectFolder)) ?? info.bundleIdentifier))
    }

    /// From the DerivedData folder's `info.plist` `WorkspacePath`, else its name without the hash.
    static func projectName(of folder: URL) -> String {
        if let data = try? Data(contentsOf: folder.appendingPathComponent("info.plist")),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let workspace = plist["WorkspacePath"] as? String, !workspace.isEmpty {
            return URL(fileURLWithPath: workspace).deletingPathExtension().lastPathComponent
        }
        let name = folder.lastPathComponent
        if let dash = name.lastIndex(of: "-") {
            let hash = name[name.index(after: dash)...]
            if hash.count >= 20, hash.allSatisfy({ $0.isLowercase && $0.isLetter }) {
                return String(name[..<dash])
            }
        }
        return name
    }

    static func children(of url: URL) -> [URL] {
        (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }

    static func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
