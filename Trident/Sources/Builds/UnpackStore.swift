//
//  UnpackStore.swift
//  Trident
//

import Foundation

/// Trident's own folder for apps unpacked from .ipa files:
///
///     <root>/session-<UUID>/lock          held (flock) while that copy of Trident runs
///                          /installing    there while an install reads an unpacked app
///                          /staging-<UUID>/…           being unpacked
///                          /ipa-<key>/Payload/<App>.app
///                          /trash-<UUID>/…             being deleted
///
/// Each running copy of Trident has its own session, so two of them never touch each other's
/// files. The system drops the lock when a process ends in any way; a session nobody holds is
/// left over and is deleted at the next launch. Only folders with these names, directly in
/// their own parent, are ever deleted.
nonisolated final class UnpackStore: @unchecked Sendable {
    /// In Caches, not in the temporary folder: macOS deletes files there after a few days, also
    /// while Trident still shows the app.
    static let defaultRoot = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "Trident")/Unpacked", isDirectory: true)
    /// A session with this young an `installing` mark is kept although its Trident is gone: the
    /// install tool may still be reading. Wi-Fi installs stop after 10 minutes.
    static let installGrace: TimeInterval = 3600

    let root: URL
    private let lock = NSLock()
    private var session: (folder: URL, lockFile: Int32)?

    init(root: URL) { self.root = root }

    deinit { if let session { close(session.lockFile) } }

    // MARK: Unpacking

    /// A new, empty folder to unpack into.
    func makeStaging() throws -> URL {
        let folder = try sessionFolder().appendingPathComponent("staging-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return folder
    }

    /// Moves a finished staging folder to its final place and returns that.
    func keep(_ staging: URL, key: String) throws -> URL {
        let folder = staging.deletingLastPathComponent().appendingPathComponent("ipa-\(key)", isDirectory: true)
        discard(folder)
        try FileManager.default.moveItem(at: staging, to: folder)
        return folder
    }

    /// The app unpacked earlier for this key, while it is still there.
    func app(key: String) -> URL? {
        guard let folder = lock.withLock({ session?.folder }) else { return nil }
        let payload = folder.appendingPathComponent("ipa-\(key)/Payload")
        return BuildScanner.children(of: payload).first { $0.pathExtension.lowercased() == "app" }
            .map { payload.appendingPathComponent($0.lastPathComponent) }
    }

    /// True for an app in one of the `ipa-<key>` folders.
    static func isUnpacked(appURL: URL) -> Bool { keptFolder(of: appURL) != nil }

    /// `…/ipa-<key>` for `…/ipa-<key>/Payload/<App>.app`.
    static func keptFolder(of appURL: URL) -> URL? {
        let payload = appURL.deletingLastPathComponent(), folder = payload.deletingLastPathComponent()
        return payload.lastPathComponent == "Payload" && folder.lastPathComponent.hasPrefix("ipa-")
            && folder.deletingLastPathComponent().lastPathComponent.hasPrefix("session-") ? folder : nil
    }

    // MARK: Deleting

    /// Deletes the unpacked apps that are not in `folders`. Staging folders belong to the task
    /// that is unpacking and are left alone.
    func removeAll(except folders: [URL]) {
        guard let session = lock.withLock({ session?.folder }) else { return }
        let kept = Set(folders.map(\.lastPathComponent))
        for folder in BuildScanner.children(of: session)
        where folder.lastPathComponent.hasPrefix("ipa-") && !kept.contains(folder.lastPathComponent) {
            discard(folder)
        }
    }

    /// Takes a folder of this session out of use at once and deletes it in the background.
    func discard(_ folder: URL) {
        guard let session = lock.withLock({ session?.folder }) else { return }
        let trash = session.appendingPathComponent("trash-\(UUID().uuidString)", isDirectory: true)
        guard Self.isOwnFolder(folder, in: session, prefixes: ["staging-", "ipa-"]),
              rename(folder.path, trash.path) == 0 else { return }
        Task.detached(priority: .utility) { Self.delete(trash, in: session, prefixes: ["trash-"]) }
    }

    /// Marks that an install reads an unpacked app, in case Trident ends before the install tool does.
    func setInstalling(_ on: Bool) {
        guard let session = lock.withLock({ session?.folder }) else { return }
        let mark = session.appendingPathComponent("installing").path
        if on { close(open(mark, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW | O_CLOEXEC, 0o600)) } else { unlink(mark) }
    }

    /// Deletes this copy's session (Trident quits). Not while an install is running.
    func endSession() {
        lock.withLock {
            guard let current = session else { return }
            session = nil
            Self.delete(current.folder, in: root, prefixes: ["session-"])
            close(current.lockFile)
        }
    }

    /// Deletes sessions left by a Trident that crashed or was stopped. Sessions of a Trident that
    /// is running (this one or another copy) are locked and stay.
    static func removeLeftovers(root: URL, now: Date = Date()) {
        guard isOwnFolder(root), let rootLock = lockFile(root.appendingPathComponent(".lock"), wait: true) else { return }
        defer { close(rootLock) }
        for folder in BuildScanner.children(of: root) where isOwnFolder(folder, in: root, prefixes: ["session-"]) {
            let path = folder.appendingPathComponent("lock")
            var held: Int32?
            if access(path.path, F_OK) == 0 {
                held = lockFile(path, wait: false)
                guard held != nil else { continue }   // in use
            }
            defer { held.map { _ = close($0) } }
            if let mark = BuildScanner.modificationDate(of: folder.appendingPathComponent("installing")),
               now.timeIntervalSince(mark) < installGrace { continue }
            delete(folder, in: root, prefixes: ["session-"])
        }
    }

    // MARK: Private

    /// This copy's session, made when first needed (or again when someone emptied Caches).
    private func sessionFolder() throws -> URL {
        try lock.withLock {
            if let session {
                if Self.isOwnFolder(session.folder) { return session.folder }
                close(session.lockFile)
                self.session = nil
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            // With the root locked, `removeLeftovers` never sees a session that is not locked yet.
            guard Self.isOwnFolder(root), let rootLock = Self.lockFile(root.appendingPathComponent(".lock"), wait: true) else {
                throw CocoaError(.fileWriteNoPermission)
            }
            defer { close(rootLock) }
            let folder = root.appendingPathComponent("session-\(UUID().uuidString)", isDirectory: true)
            guard mkdir(folder.path, 0o700) == 0 else { throw CocoaError(.fileWriteUnknown) }
            guard let held = Self.lockFile(folder.appendingPathComponent("lock"), wait: false) else { throw CocoaError(.fileWriteUnknown) }
            session = (folder, held)
            return folder
        }
    }

    /// Opens (or makes) a lock file and locks it; nil when another process holds it.
    private static func lockFile(_ url: URL, wait: Bool) -> Int32? {
        let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        guard flock(fd, wait ? LOCK_EX : LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    /// A real folder of this user, not a link to one.
    private static func isOwnFolder(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR && info.st_uid == getuid()
    }

    /// A folder with one of our names (all but `ipa-<key>` end in a UUID), directly in `parent`.
    private static func isOwnFolder(_ url: URL, in parent: URL, prefixes: [String]) -> Bool {
        let name = url.lastPathComponent
        return prefixes.contains { name.hasPrefix($0) && ($0 == "ipa-" || UUID(uuidString: String(name.dropFirst($0.count))) != nil) }
            && url.standardizedFileURL.deletingLastPathComponent().path == parent.standardizedFileURL.path
            && isOwnFolder(parent) && isOwnFolder(url)
    }

    /// `removeItem` deletes links themselves and never what they point to.
    private static func delete(_ url: URL, in parent: URL, prefixes: [String]) {
        guard isOwnFolder(url, in: parent, prefixes: prefixes) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
