//
//  AppRoster.swift
//  Trident
//

import Foundation

/// One app in the sidebar, keyed by bundle id.
nonisolated struct AppEntry: Codable, Identifiable, Equatable, Sendable {
    /// Bundle id.
    var id: String
    var displayName: String
    /// ⌘ number, 1...9; nil when the app was added after 9 was used.
    var slot: Int?
    /// The .app the user chose last (Debug and Release builds may differ).
    var preferredPath: String?
    var addedAt: Date
    /// The last build Trident read for this app, for when it is gone ("Last: 1.0 (7) · Debug · 2 wk ago").
    var lastSeen: LastSeenBuild? = nil
}

nonisolated struct LastSeenBuild: Codable, Equatable, Sendable {
    /// "1.0 (7)"
    var versionText: String?
    /// "Debug", from the build folder name, "Archive" or ".ipa"; nil when unknown.
    var configuration: String?
    var builtAt: Date?

    /// "Debug" for ".../Build/Products/Debug-iphoneos/Lumen.app" and ".../Debug-iphonesimulator/Lumen.app",
    /// "Archive" for the app in an archive and ".ipa" for one unpacked from an .ipa.
    static func configuration(of appURL: URL) -> String? {
        if ArchiveScanner.isInArchive(appURL: appURL) { return ArchiveScanner.configurationName }
        if UnpackStore.isUnpacked(appURL: appURL) { return ".ipa" }
        let folder = appURL.deletingLastPathComponent().lastPathComponent
        guard let platform = BuildPlatform.from(folderOf: appURL) else { return nil }
        return AppBundleInfo.cleaned(String(folder.dropLast(platform.folderSuffix.count)))
    }
}

/// What ⌘<n> points at.
nonisolated enum SlotResolution: Equatable, Sendable {
    case app(bundleID: String)
    /// The app that had this number was removed; numbers are never reused.
    case empty(removedName: String)
    /// No app ever had this number.
    case neverUsed
}

/// The sidebar's apps and their fixed ⌘ numbers. Pure, unit tested.
///
/// Order is the order apps were added. A new app gets the highest number ever used + 1,
/// even when lower numbers are free and even when the same app had a number before:
/// removing an app leaves its number empty and never renumbers the others.
nonisolated struct AppRoster: Codable, Equatable, Sendable {
    static let maxSlot = 9

    var entries: [AppEntry] = []
    /// Only grows (until a future "Reorder…" resets it on the user's request).
    var highestSlotEverUsed = 0
    /// Empty numbers → the name of the app that had it.
    var retiredSlots: [Int: String] = [:]

    func entry(_ bundleID: String) -> AppEntry? {
        entries.first { $0.id == bundleID }
    }

    /// Adds an app, or updates the name and path of one already listed (its number stays).
    @discardableResult
    mutating func add(bundleID: String, displayName: String, path: String?, now: Date) -> AppEntry {
        if let i = entries.firstIndex(where: { $0.id == bundleID }) {
            entries[i].displayName = displayName
            if let path { entries[i].preferredPath = path }
            return entries[i]
        }
        var slot: Int?
        if highestSlotEverUsed < Self.maxSlot {
            highestSlotEverUsed += 1
            slot = highestSlotEverUsed
        }
        let entry = AppEntry(id: bundleID, displayName: displayName, slot: slot, preferredPath: path, addedAt: now)
        entries.append(entry)
        return entry
    }

    /// Remembers the build just read for an app.
    mutating func setLastSeen(_ build: LastSeenBuild, for bundleID: String) {
        guard let i = entries.firstIndex(where: { $0.id == bundleID }), entries[i].lastSeen != build else { return }
        entries[i].lastSeen = build
    }

    /// Removes an app; its number becomes empty and is not given to anyone else.
    mutating func remove(bundleID: String) {
        guard let i = entries.firstIndex(where: { $0.id == bundleID }) else { return }
        let entry = entries.remove(at: i)
        if let slot = entry.slot { retiredSlots[slot] = entry.displayName }
    }

    func resolve(slot: Int) -> SlotResolution {
        if let entry = entries.first(where: { $0.slot == slot }) { return .app(bundleID: entry.id) }
        if let name = retiredSlots[slot] { return .empty(removedName: name) }
        return .neverUsed
    }

    static func decode(_ data: Data?) -> AppRoster? {
        data.flatMap { try? JSONDecoder().decode(AppRoster.self, from: $0) }
    }

    func encoded() -> Data? { try? JSONEncoder().encode(self) }
}
