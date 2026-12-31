//
//  InstalledProfiles.swift
//  Trident
//

import Foundation

/// The provisioning profiles Xcode keeps on this Mac. Only reads them: never changes, moves or
/// downloads one. An actor, so the files are read away from the main thread.
actor InstalledProfiles {
    /// Since Xcode 16 the first folder; the second is the one before.
    static let xcodeFolders = ["Library/Developer/Xcode/UserData/Provisioning Profiles", "Library/MobileDevice/Provisioning Profiles"]
        .map { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true) }

    private struct Entry {
        let date: Date?
        let size: Int?
        /// nil when the file can't be read; it is tried again once it changed.
        let profile: ProvisioningProfile?
    }

    let folders: [URL]
    private var entries: [String: Entry] = [:]
    /// How many files were parsed so far (for the tests).
    private(set) var parseCount = 0

    init(folders: [URL]) { self.folders = folders }

    /// All readable profiles. A file is parsed again only when its date or size changed.
    func read() -> [ProvisioningProfile] {
        var current: [String: Entry] = [:]
        // The folder itself may be a link; a link in it is not followed (see `ProfileReader`).
        for url in folders.map({ $0.resolvingSymlinksInPath() }).flatMap(BuildScanner.children) where url.pathExtension == "mobileprovision" {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            let date = attributes?[.modificationDate] as? Date, size = attributes?[.size] as? Int
            if let known = entries[url.path], known.date == date, known.size == size {
                current[url.path] = known
            } else {
                parseCount += 1
                current[url.path] = Entry(date: date, size: size, profile: ProfileReader.readDirectly(url))
            }
        }
        entries = current
        return current.sorted { $0.key < $1.key }.compactMap(\.value.profile)
    }
}
