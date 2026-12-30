import Foundation
import Testing
@testable import Trident

struct UnpackStoreTests {
    let box: URL
    let root: URL
    let fm = FileManager.default

    init() throws {
        box = try makeTestFolder("UnpackStoreTests")
        root = box.appendingPathComponent("Unpacked", isDirectory: true)
    }

    /// Unpacks a pretend app: `<session>/ipa-<key>/Payload/Lumen.app`.
    @discardableResult
    func fill(_ store: UnpackStore, key: String = "k1") throws -> URL {
        let staging = try store.makeStaging()
        try fm.createDirectory(at: staging.appendingPathComponent("Payload/Lumen.app"), withIntermediateDirectories: true)
        try store.keep(staging, key: key)
        return try #require(store.app(key: key))
    }
    func session(of app: URL) -> URL { app.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent() }

    /// Deleting happens in the background.
    func waitUntilGone(_ url: URL) async throws {
        for _ in 0..<100 where fm.fileExists(atPath: url.path) { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!fm.fileExists(atPath: url.path))
    }

    @Test func twoCopiesOfTridentNeverDeleteEachOthersFiles() throws {
        let release = UnpackStore(root: root), trial = UnpackStore(root: root)
        let a = try fill(release), b = try fill(trial)
        #expect(session(of: a) != session(of: b))
        UnpackStore.removeLeftovers(root: root)
        #expect(fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path))
        trial.endSession()
        #expect(fm.fileExists(atPath: a.path) && !fm.fileExists(atPath: session(of: b).path))
        release.endSession()
        #expect(!fm.fileExists(atPath: session(of: a).path))
    }

    /// The lock of another process counts, and goes away with the process however it ends.
    @Test func aSessionOfAnotherProcessIsKeptUntilItEnds() async throws {
        let folder = root.appendingPathComponent("session-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let other = Process()
        other.executableURL = URL(fileURLWithPath: "/usr/bin/lockf")
        other.arguments = ["-k", folder.appendingPathComponent("lock").path, "/bin/cat"]
        let input = Pipe(), output = Pipe()
        other.standardInput = input
        other.standardOutput = output
        try other.run()
        input.fileHandleForWriting.write(Data("ready".utf8))
        #expect(output.fileHandleForReading.availableData == Data("ready".utf8))   // it runs, so it holds the lock
        UnpackStore.removeLeftovers(root: root)
        #expect(fm.fileExists(atPath: folder.path))
        try input.fileHandleForWriting.close()
        other.waitUntilExit()
        UnpackStore.removeLeftovers(root: root)
        #expect(!fm.fileExists(atPath: folder.path))
    }

    /// Like a crash: the lock goes, the files stay.
    func crash(marked: Bool = false) throws -> URL {
        let store = UnpackStore(root: root)
        let app = try fill(store)
        if marked { store.setInstalling(true) }
        return session(of: app)
    }

    @Test func aCrashedSessionIsDeletedAtTheNextLaunch() throws {
        let left = try crash()
        #expect(fm.fileExists(atPath: left.path))
        UnpackStore.removeLeftovers(root: root)
        #expect(!fm.fileExists(atPath: left.path))
    }

    /// The install tool may still be reading when Trident is already gone.
    @Test func aSessionThatWasInstallingIsKeptForAnHour() throws {
        let left = try crash(marked: true)
        UnpackStore.removeLeftovers(root: root)
        #expect(fm.fileExists(atPath: left.path))
        UnpackStore.removeLeftovers(root: root, now: Date().addingTimeInterval(UnpackStore.installGrace + 60))
        #expect(!fm.fileExists(atPath: left.path))
    }

    @Test func onlyItsOwnFoldersAreDeletedAndLinksAreNotFollowed() throws {
        let precious = box.appendingPathComponent("precious")
        try fm.createDirectory(at: precious, withIntermediateDirectories: true)
        try Data("keep".utf8).write(to: precious.appendingPathComponent("file"))
        let left = try crash()
        // Inside a leftover session: a link to a folder elsewhere.
        try fm.createSymbolicLink(at: left.appendingPathComponent("ipa-k1/link"), withDestinationURL: precious)
        // Next to it: a session name that is a link, and things that are not Trident's.
        let link = root.appendingPathComponent("session-\(UUID().uuidString)"), file = root.appendingPathComponent("session-\(UUID().uuidString)")
        let other = root.appendingPathComponent("Other"), notes = root.appendingPathComponent("session-notes")
        try fm.createSymbolicLink(at: link, withDestinationURL: precious)
        try Data().write(to: file)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.createDirectory(at: notes, withIntermediateDirectories: true)

        UnpackStore.removeLeftovers(root: root)
        #expect(!fm.fileExists(atPath: left.path))
        #expect(fm.fileExists(atPath: precious.appendingPathComponent("file").path))
        #expect(fm.fileExists(atPath: link.path) && fm.fileExists(atPath: file.path) && fm.fileExists(atPath: other.path))
        #expect(fm.fileExists(atPath: notes.path))      // starts like a session, but is not one of ours
    }

    @Test func aRootThatIsALinkIsNotUsedOrCleaned() throws {
        let real = box.appendingPathComponent("real"), old = real.appendingPathComponent("session-\(UUID().uuidString)")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: root, withDestinationURL: real)
        UnpackStore.removeLeftovers(root: root)
        #expect(fm.fileExists(atPath: old.path))
        #expect(throws: (any Error).self) { try UnpackStore(root: root).makeStaging() }
    }

    @Test func appsInUseAreKeptAndTheOthersDeleted() async throws {
        let store = UnpackStore(root: root)
        let a = try fill(store, key: "a"), b = try fill(store, key: "b")
        let staging = try store.makeStaging()       // another file is being unpacked
        store.removeAll(except: [try #require(UnpackStore.keptFolder(of: b))])
        #expect(!fm.fileExists(atPath: a.path) && fm.fileExists(atPath: b.path) && fm.fileExists(atPath: staging.path))
        store.discard(staging)
        #expect(!fm.fileExists(atPath: staging.path))
        store.endSession()
        try await waitUntilGone(session(of: b))
    }

    @Test func aFolderElsewhereIsNeverDiscarded() throws {
        let store = UnpackStore(root: root)
        let app = try fill(store)
        for name in ["ipa-mine", "Documents"] {
            let elsewhere = box.appendingPathComponent(name)
            try fm.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            store.discard(elsewhere)
            #expect(fm.fileExists(atPath: elsewhere.path))
        }
        store.discard(session(of: app))
        store.discard(session(of: app).appendingPathComponent("ipa-k1/.."))
        #expect(fm.fileExists(atPath: app.path))
    }

    /// Someone emptied Caches while Trident runs.
    @Test func aMissingSessionIsMadeAgain() throws {
        let store = UnpackStore(root: root)
        try fill(store)
        try fm.removeItem(at: root)
        let app = try fill(store)
        #expect(fm.fileExists(atPath: app.path))
    }
}
