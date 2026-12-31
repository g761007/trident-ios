import Foundation
import Testing
@testable import Trident

/// A build made again at the same path: its new profile counts at once. The files are read as in the
/// app; no test sets `appProfile` itself. Nothing is installed: only `plan` is looked at.
@MainActor @Suite(.serialized)
final class ProfileRereadTests {
    let store = SettingsStore.temporary()
    let state: AppState
    let folder: URL
    let a = "00000001-000000000000000A", b = "00000001-000000000000000B"

    init() throws {
        folder = try FakeProfile.folder()
        state = AppState(settings: store, loadSettings: false)
        state.installedProfileLibrary = InstalledProfiles(folders: [folder])
        state.devices = [Device(id: a, name: "Test A", osVersion: "26.2", backend: .devicectl)]
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: nil, now: Date())
        state.currentBundleID = "com.example.lumen"
        state.selection = TargetSelection(checked: [a], basis: .none)
    }

    deinit {
        store.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes the build over the one before, signed `age` seconds ago. Its profile is a signed file
    /// like a real one (a throwaway key), so `security` reads it too.
    @discardableResult
    func build(_ number: String, devices: [String], age: TimeInterval) async throws -> URL {
        let app = folder.appendingPathComponent("Lumen.app"), signature = app.appendingPathComponent("_CodeSignature/CodeResources")
        try FileManager.default.createDirectory(at: signature.deletingLastPathComponent(), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.lumen", "CFBundleVersion": number,
                                                              "DTPlatformName": "iphoneos"], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        try FakeProfile.plist(devices: devices).write(to: folder.appendingPathComponent("p.plist"))
        let script = """
            cd "$1" && { [ -f c ] || /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -subj /CN=Test -keyout k -out c -days 2 2>/dev/null; } &&
            /usr/bin/openssl smime -sign -nodetach -binary -outform DER -signer c -inkey k -in p.plist -out "Lumen.app/$2"
            """
        let signed = try await ProcessRunner.run(executable: URL(fileURLWithPath: "/bin/sh"),
                                                 arguments: ["-c", script, "sh", folder.path, ProfileReader.fileName])
        #expect(signed.succeeded, "\(signed.output)")
        try Data().write(to: signature)
        for url in [signature, app] {
            try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        return app
    }

    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<300 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    /// The three places that notice a new build at the same path.
    enum Trigger: CaseIterable { case comingBack, install, retry }

    func pull(_ trigger: Trigger) {
        switch trigger {
        case .comingBack: state.buildsChanged()
        case .install: state.rereadBuild()          // what ⌘R does before it plans
        case .retry:
            // A simulator can't take the device build, so the retry ends before it starts a tool.
            let sim = Device(id: "S", name: "Test Sim", osVersion: "26.2", connection: .simulator, backend: .simctl)
            state.batchBundleID = "com.example.lumen"
            state.batch = BatchRun(appURL: state.appURL!, app: state.appInfo, startedAt: Date(), jobs: [
                DeviceJob(device: sim, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: sim, raw: ""), at: Date()))),
            ])
            state.retry(["S"])
            #expect(!state.isInstalling)
        }
    }

    @Test(arguments: Trigger.allCases)
    func aRebuildAtTheSamePathWithTheDeviceInstalls(trigger: Trigger) async throws {
        state.appURL = try await build("1", devices: [b], age: 60)
        try await until { state.appProfile != nil }
        #expect(state.plan.queuedCount == 0)
        try await build("2", devices: [a, b], age: 30)
        pull(trigger)
        #expect(state.appInfo?.build == "2")
        #expect(state.plan.queuedCount == 1 && state.preflightProblem(for: state.devices[0]) == nil)
    }

    /// The other direction: the device is gone from the new profile. There is no moment in which the
    /// old profile, or none, would let it through.
    @Test(arguments: Trigger.allCases)
    func aRebuildWithoutTheDeviceIsStoppedAtOnce(trigger: Trigger) async throws {
        state.appURL = try await build("1", devices: [a, b], age: 60)
        try await until { state.appProfile != nil }
        #expect(state.plan.queuedCount == 1)
        try await build("2", devices: [b], age: 30)
        pull(trigger)
        #expect(state.plan.queuedCount == 0 && state.canRegister(a))
    }

    /// Holds back the result of the first background read, which has read the file already.
    actor Gate {
        private(set) var hasRead = false, isDelivered = false
        private var isOpen = false
        func open() { isOpen = true }
        func hold() async {
            hasRead = true
            while !isOpen { try? await Task.sleep(for: .milliseconds(5)) }
            isDelivered = true
        }
    }

    func holdFirstRead() -> Gate {
        let gate = Gate()
        state.readProfile = { url in
            let profile = await ProfileReader.read(appURL: url)
            if await !gate.hasRead { await gate.hold() }
            return profile
        }
        return gate
    }

    func deliver(_ gate: Gate) async throws {
        await gate.open()
        while await !gate.isDelivered { try await Task.sleep(for: .milliseconds(5)) }
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test(arguments: [true, false])
    func anOlderReadThatEndsLastDoesNotCount(rebuildIsNoticed: Bool) async throws {
        let gate = holdFirstRead()
        let app = try await build("1", devices: [b], age: 60)
        state.appURL = app
        while await !gate.hasRead { try await Task.sleep(for: .milliseconds(5)) }
        try await build("2", devices: [a, b], age: 30)
        if rebuildIsNoticed { state.buildsChanged() } else { state.appURL = app }     // or chosen again: a second read
        try await until { state.plan.queuedCount == 1 && state.appProfile != nil }
        try await deliver(gate)
        #expect(state.appProfile?.provisionedDevices == [a, b] && state.plan.queuedCount == 1)
    }

    /// ⌘R right after choosing a build: the check waits for no read.
    @Test func installingWhileTheProfileIsStillReadChecksItFirst() async throws {
        let gate = holdFirstRead()
        state.appURL = try await build("1", devices: [b], age: 60)
        #expect(state.appProfile == nil)
        state.rereadBuild()
        #expect(state.appProfile?.provisionedDevices == [b] && state.plan.queuedCount == 0)
        try await deliver(gate)
        #expect(state.plan.queuedCount == 0)
    }
}
