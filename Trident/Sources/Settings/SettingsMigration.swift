//
//  SettingsMigration.swift
//  Trident
//

import Foundation

/// Moves 1.2-style settings (two "recent" lists, one global last batch) to the 1.3 per-app
/// model, once (plan §2.5 step 2). Runs after `LegacyImport`; safe to run again.
nonisolated enum SettingsMigration {
    static let schemaKey = "SettingsSchemaVersion"
    static let currentVersion = 2
    static let rosterKey = "AppRoster"
    static let recordsKey = "AppBatchRecords"

    nonisolated struct Result: Equatable, Sendable {
        var roster = AppRoster()
        var records: [String: AppBatchRecord] = [:]
        /// The app chosen last (`LastAppBundlePath`), if it is still readable.
        var currentBundleID: String?
        /// Checks for that app: its last batch, else the old `CheckedDeviceIDs`.
        var checked: [String] = []
    }

    /// - Parameters:
    ///   - builds: the current build scan; adds apps known only from groups or last targets.
    ///   - readInfo: reads an .app's Info.plist; nil when the path is gone or unreadable.
    static func migrate(lastAppPath: String?, recentPaths: [String], lastTargets: [String: [String]],
                        groups: [DeviceGroup], lastBatch: LastBatch?, checkedIDs: [String],
                        builds: [BuildCandidate], readInfo: (String) -> AppBundleInfo?, now: Date) -> Result {
        var result = Result()

        // 1. Apps by most recent use: the last app, the recent list, then other known bundle
        //    ids that have a build now, newest build first. One entry per bundle id.
        var seenPaths = Set<String>()
        for path in ([lastAppPath].compactMap { $0 } + recentPaths) where seenPaths.insert(path).inserted {
            guard let info = readInfo(path), result.roster.entry(info.bundleIdentifier) == nil else { continue }
            let name = AppBundleInfo.name(of: info, at: URL(fileURLWithPath: path))
            result.roster.add(bundleID: info.bundleIdentifier, displayName: name, path: path, now: now)
        }
        let known = Set(lastTargets.keys).union(groups.flatMap(\.bundleIDs))
        let newest = Dictionary(grouping: builds, by: \.info.bundleIdentifier)
            .compactMapValues { $0.max { $0.buildDate < $1.buildDate } }
        for build in newest.values.filter({ known.contains($0.info.bundleIdentifier) }).sorted(by: { $0.buildDate > $1.buildDate })
        where result.roster.entry(build.info.bundleIdentifier) == nil {
            result.roster.add(bundleID: build.info.bundleIdentifier, displayName: build.name, path: build.appURL.path, now: now)
        }

        // 2. Each app's last batch from 1.2's targets; the global LastBatch only fills a gap.
        let names = Dictionary(groups.flatMap(\.members).map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        func record(_ bundleID: String, _ ids: [String]) -> AppBatchRecord {
            AppBatchRecord(bundleID: bundleID, startedAt: now, results: ids.map {
                DeviceResult(deviceID: $0, deviceName: names[$0] ?? "", outcome: .imported, buildNumber: nil, at: nil)
            })
        }
        for (bundleID, ids) in lastTargets where !ids.isEmpty {
            result.records[bundleID] = record(bundleID, ids)
        }
        if let lastBatch, !lastBatch.deviceIDs.isEmpty, let info = readInfo(lastBatch.appPath),
           result.records[info.bundleIdentifier] == nil {
            result.records[info.bundleIdentifier] = record(info.bundleIdentifier, lastBatch.deviceIDs)
        }

        // 3. The current app and its checks.
        result.currentBundleID = lastAppPath.flatMap(readInfo)?.bundleIdentifier
        if let current = result.currentBundleID, let r = result.records[current] {
            result.checked = r.deviceIDs
        } else {
            result.checked = checkedIDs
        }
        return result
    }

    /// Migrates `defaults` when its schema is older than 2. Returns nil when there was nothing to do.
    static func run(defaults: UserDefaults, builds: () -> [BuildCandidate],
                    readInfo: (String) -> AppBundleInfo?, now: Date) -> Result? {
        guard defaults.integer(forKey: schemaKey) < currentVersion else { return nil }
        let result = migrate(
            lastAppPath: defaults.string(forKey: "LastAppBundlePath"),
            recentPaths: defaults.stringArray(forKey: "RecentAppBundlePaths") ?? [],
            lastTargets: defaults.dictionary(forKey: "LastTargetsByBundleID") as? [String: [String]] ?? [:],
            groups: GroupRules.decode(defaults.data(forKey: "DeviceGroups")),
            lastBatch: LastBatch.decode(defaults.data(forKey: "LastBatch")),
            checkedIDs: defaults.stringArray(forKey: "CheckedDeviceIDs") ?? [],
            builds: builds(), readInfo: readInfo, now: now)
        defaults.set(result.roster.encoded(), forKey: rosterKey)
        defaults.set(AppBatchRecord.encodeAll(result.records), forKey: recordsKey)
        defaults.set(result.checked, forKey: "CheckedDeviceIDs")
        defaults.set(currentVersion, forKey: schemaKey)
        return result
    }
}
