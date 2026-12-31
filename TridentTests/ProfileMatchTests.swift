import Foundation
import Testing
@testable import Trident

/// Fake profiles as they stand in a signed file: some bytes around the plist.
enum FakeProfile {
    static func data(appID: String? = "PREFIX0000.com.example.lumen", team: String? = "TEAMID0000", isDevelopment: Bool? = true,
                     devices: [String]? = [], allDevices: Bool = false, expires: Date? = .distantFuture,
                     created: TimeInterval? = 1_700_000_000, isXcodeManaged: Bool? = true) throws -> Data {
        try Data([0x30, 0x82, 0xFF]) + plist(appID: appID, team: team, isDevelopment: isDevelopment, devices: devices,
                                             allDevices: allDevices, expires: expires, created: created, isXcodeManaged: isXcodeManaged) + Data([0, 0xFE])
    }

    static func plist(appID: String? = "PREFIX0000.com.example.lumen", team: String? = "TEAMID0000", isDevelopment: Bool? = true,
                      devices: [String]? = [], allDevices: Bool = false, expires: Date? = .distantFuture,
                      created: TimeInterval? = 1_700_000_000, isXcodeManaged: Bool? = true) throws -> Data {
        var entitlements: [String: Any] = [:]
        entitlements["application-identifier"] = appID
        entitlements["get-task-allow"] = isDevelopment
        var plist: [String: Any] = ["Name": "Fake", "Entitlements": entitlements]
        plist["TeamIdentifier"] = team.map { [$0] }
        plist["ProvisionedDevices"] = devices
        if allDevices { plist["ProvisionsAllDevices"] = true }
        // Whole seconds: a plist keeps no fractions.
        plist["ExpirationDate"] = expires.map { Date(timeIntervalSince1970: min($0.timeIntervalSince1970, 4_000_000_000).rounded()) }
        plist["CreationDate"] = created.map { Date(timeIntervalSince1970: $0) }
        plist["IsXcodeManaged"] = isXcodeManaged
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ProfileMatchTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

struct ProfileMatchTests {
    let device = "00000001-000000000000000A"
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// `age`: how many seconds ago it was made. The build's is 100 seconds old, one on this Mac 10.
    func profile(_ name: String? = "New", appID: String? = "PREFIX0000.com.example.lumen", teams: Set<String> = ["TEAMID0000"],
                 isDevelopment: Bool? = true, isXcodeManaged: Bool? = true, devices: Set<String>? = ["00000001-000000000000000A"],
                 expiresIn: TimeInterval? = 60, age: TimeInterval? = 10) -> ProvisioningProfile {
        ProvisioningProfile(name: name, provisionedDevices: devices, expirationDate: expiresIn.map(now.addingTimeInterval), teams: teams,
                            appID: appID, isDevelopment: isDevelopment, isXcodeManaged: isXcodeManaged,
                            creationDate: age.map { now.addingTimeInterval(-$0) })
    }
    func built(appID: String? = "PREFIX0000.com.example.lumen", teams: Set<String> = ["TEAMID0000"], isDevelopment: Bool? = true,
               isXcodeManaged: Bool? = true, age: TimeInterval? = 100) -> ProvisioningProfile {
        profile("Build", appID: appID, teams: teams, isDevelopment: isDevelopment, isXcodeManaged: isXcodeManaged, devices: [], age: age)
    }

    func name(_ installed: [ProvisioningProfile], build: ProvisioningProfile? = nil) -> String? {
        ProfileMatch.newerProfileName(including: device.lowercased(), bundleID: "com.example.lumen",
                                      buildProfile: build ?? built(), installed: [built()] + installed, now: now)
    }
    func covers(_ installed: ProvisioningProfile, build: ProvisioningProfile? = nil) -> Bool { name([installed], build: build) != nil }

    @Test func aNewProfileOfTheSameAppTeamAndKindWithTheDeviceCovers() {
        #expect(covers(profile()))
        #expect(covers(profile(isDevelopment: false), build: built(isDevelopment: false)))
        #expect(covers(profile(isXcodeManaged: false), build: built(isXcodeManaged: false)))
        // Two match: the name of the newest one, for choosing it in Xcode.
        #expect(name([profile("Older", age: 20), profile("Newest"), profile("Other", age: 30)]) == "Newest")
        #expect(name([profile("New\u{202E}\n")]) == "New")
    }

    @Test func anythingThatDiffersIsNoMatch() {
        #expect(!covers(profile(devices: ["00000001-000000000000000B"])))
        #expect(!covers(profile(devices: nil)))                                 // App Store
        #expect(!covers(profile(expiresIn: -1)))
        #expect(!covers(profile(teams: ["TEAMID1111"])))
        #expect(!covers(profile(appID: "PREFIX0000.com.example.tidepool")))
        #expect(!covers(profile(isDevelopment: false)))                         // Ad Hoc profile, development build
        #expect(!covers(profile(), build: built(isDevelopment: false)))
    }

    /// Xcode refuses its own profiles for manual signing: building again would fail.
    @Test func aProfileManagedInTheOtherWayIsNoMatch() {
        #expect(!covers(profile(isXcodeManaged: true), build: built(isXcodeManaged: false)))
        #expect(!covers(profile(isXcodeManaged: false), build: built(isXcodeManaged: true)))
    }

    /// The device was taken out later and the old file is still there: the next build uses the newer one again.
    @Test func anOlderProfileIsNoMatch() {
        #expect(!covers(profile(age: 200)))
        #expect(!covers(profile(age: 100)))                                     // made at the same time
    }

    /// A build with an App ID of its own may need what a wildcard profile lacks, such as push.
    @Test func aWildcardCountsOnlyForABuildWithTheSameOne() {
        for wildcard in ["PREFIX0000.com.example.*", "PREFIX0000.*"] {
            #expect(!covers(profile(appID: wildcard)))
            #expect(covers(profile(appID: wildcard), build: built(appID: wildcard)))
        }
        #expect(!covers(profile(appID: "PREFIX0000.*"), build: built(appID: "PREFIX0000.com.example.*")))
        #expect(covers(profile(), build: built(appID: "PREFIX0000.*")))         // now one of its own
    }

    /// Nothing is guessed when a value could not be read, on either side.
    @Test func anUnreadableValueIsNoMatch() {
        #expect(!covers(profile(isDevelopment: nil), build: built(isDevelopment: nil)))
        #expect(!covers(profile(isDevelopment: nil)) && !covers(profile(), build: built(isDevelopment: nil)))
        #expect(!covers(profile(isXcodeManaged: nil), build: built(isXcodeManaged: nil)))
        #expect(!covers(profile(isXcodeManaged: nil)) && !covers(profile(), build: built(isXcodeManaged: nil)))
        // Missing is not the same as "not managed by Xcode".
        #expect(!covers(profile(isXcodeManaged: nil), build: built(isXcodeManaged: false)))
        #expect(!covers(profile(isXcodeManaged: false), build: built(isXcodeManaged: nil)))
        #expect(!covers(profile(age: nil)) && !covers(profile(), build: built(age: nil)))
        #expect(!covers(profile(teams: [])) && !covers(profile(), build: built(teams: [])))
        #expect(!covers(profile(appID: nil)) && !covers(profile(), build: built(appID: nil)))
        #expect(!covers(profile(expiresIn: nil)))
        #expect(!covers(profile(nil)))
    }

    @Test(arguments: [
        ("P.com.example.lumen", "com.example.lumen", true),
        ("P.com.example.lumen", "com.example.lumen.widget", false),
        ("P.com.example.*", "com.example.lumen.widget", true),
        ("P.com.example.*", "com.example", false),
        ("P.com.example.*", "com.example.", false),
        ("P.com.example.*", "com.examples.lumen", false),
        ("P.com.exam*", "com.example.lumen", false),       // not a form Apple uses
        ("P.*", "com.example.lumen", true),
        ("*", "com.example.lumen", false),
        ("", "com.example.lumen", false),
    ])
    func wildcardsCoverWholePartsOnly(appID: String, bundleID: String, expected: Bool) {
        #expect(ProfileMatch.matches(appID: appID, bundleID: bundleID) == expected)
    }

    @Test func coverageFollowsPreflightsOrder() {
        let expiry = now.addingTimeInterval(60)
        #expect(ProfileCoverage.of(profile(), deviceID: device, now: now) == .includes(until: expiry))
        #expect(ProfileCoverage.of(profile(devices: []), deviceID: device, now: now) == .missing(until: expiry))
        #expect(ProfileCoverage.of(profile(devices: nil), deviceID: device, now: now) == .store)
        #expect(ProfileCoverage.of(profile(expiresIn: -1), deviceID: device, now: now) == .expired(now.addingTimeInterval(-1)))
        #expect(ProfileCoverage.of(ProvisioningProfile(provisionsAllDevices: true), deviceID: device, now: now) == .allDevices(until: nil))
    }

    @Test func teamAppAndKindAreReadFromAProfile() throws {
        let real = try #require(ProvisioningProfile.parse(try Fixture.text("provisioning-profile.txt")))
        #expect(real.teams == ["TEAMID0000"] && real.isDevelopment == true)
        #expect(real.appID == nil)      // not in this fixture
        let plain = try #require(ProvisioningProfile.parse(String(decoding: try FakeProfile.data(team: nil, isDevelopment: nil), as: UTF8.self)))
        #expect(plain.isXcodeManaged == true && plain.creationDate == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(plain.appID == "PREFIX0000.com.example.lumen" && plain.teams.isEmpty && plain.isDevelopment == nil)
    }
}

struct InstalledProfilesTests {
    @Test func onlyChangedFilesAreParsedAgainAndBrokenOnesAreLeftOut() async throws {
        let folder = try FakeProfile.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let a = folder.appendingPathComponent("a.mobileprovision")
        try FakeProfile.data(devices: ["A"]).write(to: a)
        try Data("not a profile".utf8).write(to: folder.appendingPathComponent("broken.mobileprovision"))
        try FakeProfile.data(devices: ["C"]).write(to: folder.appendingPathComponent("notes.txt"))
        let library = InstalledProfiles(folders: [folder, folder.appendingPathComponent("missing")])
        #expect(await library.read().map(\.provisionedDevices) == [["A"]])
        #expect(await library.parseCount == 2)
        _ = await library.read()
        #expect(await library.parseCount == 2)          // nothing changed, the broken one included

        try FakeProfile.data(devices: ["A", "B"]).write(to: a)
        #expect(await library.read().map(\.provisionedDevices) == [["A", "B"]])
        #expect(await library.parseCount == 3)
        try FileManager.default.removeItem(at: a)
        #expect(await library.read().isEmpty)
    }

    @Test func theFolderMayBeALinkButNotAFileInIt() async throws {
        let folder = try FakeProfile.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appendingPathComponent("real"), link = folder.appendingPathComponent("link")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        try FakeProfile.data(devices: ["A"]).write(to: real.appendingPathComponent("a.mobileprovision"))
        let outside = folder.appendingPathComponent("outside")
        try FakeProfile.data(devices: ["B"]).write(to: outside)
        try FileManager.default.createSymbolicLink(at: real.appendingPathComponent("b.mobileprovision"), withDestinationURL: outside)
        #expect(await InstalledProfiles(folders: [link]).read().map(\.provisionedDevices) == [["A"]])
    }

    /// Tests and UI fixtures must never look at the profiles of the Mac they run on.
    @MainActor @Test func aThrowawayStoreHasNoProfileFolders() async {
        let store = SettingsStore.temporary()
        defer { store.removeAll() }
        #expect(await AppState(settings: store, loadSettings: false).installedProfileLibrary.folders.isEmpty)
    }
}

struct DeviceIDCheckTests {
    let a = "00000001-000000000000000A", old = "00000000000000000000000000000000000000ab"
    let uuid = "00000000-0000-0000-0000-00000000000D"

    @Test func findsEachIDOnceWithOrWithoutNames() {
        let text = "Test A: \(a)\n\(a.lowercased()), \(old)\r\n\n  (\(uuid))\nhello there"
        #expect(DeviceIDCheck.entries(in: text) == [.deviceID(a), .deviceID(old), .otherID(uuid), .notAnID("hello there")])
        #expect(DeviceIDCheck.entries(in: " \n").isEmpty)
    }

    @Test func readsItsOwnExport() throws {
        let device = try #require(RegistrableDevice(id: a, name: "Test A", isSimulator: false))
        let file = DeviceRegistration.appleFile([device])
        #expect(DeviceIDCheck.entries(in: file) == [.deviceID(a)])
        #expect(DeviceIDCheck.entries(in: "\u{FEFF}" + file) == [.deviceID(a)])       // the header row is still known
    }

    @Test(arguments: ["UDID=%", "My ID is %.", "【%】", "[%]", "|%|", "\u{FEFF}%", "{%}", "ID：%。", "測試機%", "udid=%&name=x", "- % / A"])
    func signsAroundAnIDDoNotMatter(form: String) {
        for id in [a, old] {
            #expect(DeviceIDCheck.entries(in: form.replacingOccurrences(of: "%", with: id)) == [.deviceID(id)], "\(form)")
        }
        #expect(DeviceIDCheck.entries(in: form.replacingOccurrences(of: "%", with: uuid)) == [.otherID(uuid)], "\(form)")
    }

    /// A typing error must not turn into another device's ID.
    @Test(arguments: ["0%", "%0", "%-0", "0-%", "x%", "%G", "０%", "%０", "%Ａ"])
    func nothingIsCutOutOfALongerString(form: String) {
        for id in [a, old] {
            let text = form.replacingOccurrences(of: "%", with: id)
            #expect(DeviceIDCheck.entries(in: text) == [.notAnID(text)])
        }
    }
}

/// The info sheet and the "build again" hint, on fake builds and a fake profile folder.
@MainActor @Suite(.serialized)
final class DeviceInfoTests {
    let store = SettingsStore.temporary()
    let state: AppState
    let folder: URL
    let a = "00000001-000000000000000A", b = "00000001-000000000000000B"

    init() throws {
        folder = try FakeProfile.folder()
        state = AppState(settings: store, loadSettings: false)
        state.installedProfileLibrary = InstalledProfiles(folders: [folder])
        state.devices = [Device(id: a, name: "Test A", osVersion: "26.2", backend: .devicectl)]
    }

    deinit {
        store.removeAll()
        try? FileManager.default.removeItem(at: folder)
    }

    func addApp(_ name: String, profile: Data?, platform: String = "iphoneos") throws {
        let id = "com.example.\(name.lowercased())"
        let app = folder.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleVersion": "7", "DTPlatformName": platform],
                                           format: .xml, options: 0).write(to: app.appendingPathComponent("Info.plist"))
        try profile?.write(to: app.appendingPathComponent(ProfileReader.fileName))
        state.roster.add(bundleID: id, displayName: name, path: app.path, now: Date())
    }

    func until(_ condition: () -> Bool) async throws {
        for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func eachAppsProfileIsShownForTheDevice() async throws {
        try addApp("Lumen", profile: FakeProfile.data(devices: [a]))
        try addApp("Tidepool", profile: FakeProfile.data(appID: "P.com.example.tidepool", devices: [b]))
        try addApp("Quill", profile: FakeProfile.data(appID: "P.com.example.quill", devices: [b]))
        try addApp("Orbit", profile: nil)
        try addApp("Harbor", profile: nil, platform: "iphonesimulator")
        state.roster.add(bundleID: "com.example.gone", displayName: "Gone", path: "/nonexistent/Gone.app", now: Date())
        try FakeProfile.data(appID: "P.com.example.quill", devices: [a, b], created: 1_700_000_100).write(to: folder.appendingPathComponent("new.mobileprovision"))
        state.showDeviceInfo(a)
        #expect(state.deviceInfo?.name == "Test A")
        try await until { state.deviceInfo?.apps != nil }
        let expiry = Date(timeIntervalSince1970: 4_000_000_000)
        #expect(state.deviceInfo?.apps?.map(\.status) == [.profile(.includes(until: expiry)), .profile(.missing(until: expiry)),
                                                          .coveredByNewProfile, .noProfile, .simulatorBuild, .noBuild])
        #expect(state.deviceInfo?.apps?.first?.versionText == "(7)")
    }

    @Test func aNewProfileTurnsTheOrangeTagIntoBuildAgain() async throws {
        // No appURL: choosing a build would read its own profile over this one.
        state.appInfo = AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen")
        state.appProfile = ProvisioningProfile.parse(String(decoding: try FakeProfile.data(devices: [b]), as: UTF8.self))
        #expect(state.canRegister(a) && state.newProfileName(including: a) == nil)
        try FakeProfile.data(devices: [a, b], created: 1_700_000_100).write(to: folder.appendingPathComponent("new.mobileprovision"))
        state.loadInstalledProfiles()
        try await until { state.newProfileName(including: a) == "Fake" }
        // Already registered: nothing to register or export, but the build itself still stops.
        #expect(!state.canRegister(a) && state.devicesMissingFromProfile(clicked: a).isEmpty)
        // The check of a pasted ID says the same.
        state.currentBundleID = "com.example.lumen"
        #expect(state.currentProfileStatus(deviceID: a.lowercased()) == .coveredByNewProfile)
        #expect(state.preflightProblem(for: state.devices[0]) != nil)
    }

    /// With automatic signing Xcode picks the profile itself: there is nothing to choose.
    @Test func onlyAManualProfileHasToBeChosenInXcode() {
        let managed = UIText.coveredByNewProfileDetail("Lumen Dev", isXcodeManaged: true)
        let manual = UIText.coveredByNewProfileDetail("Lumen Dev", isXcodeManaged: false)
        #expect(managed.contains("“Lumen Dev”") && managed.hasSuffix("Build again in Xcode."))
        #expect(manual.contains("“Lumen Dev”") && manual.hasSuffix("with manual signing, choose that profile first."))
    }

    @Test func pastedIDsAreComparedWithTheProfileAndKnownDevices() throws {
        state.appInfo = AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen")
        state.currentBundleID = "com.example.lumen"
        state.roster.add(bundleID: "com.example.lumen", displayName: "Lumen", path: nil, now: Date())
        state.appProfile = ProvisioningProfile(provisionedDevices: [a])
        let known = state.notes(on: .deviceID(a.lowercased()))
        #expect(known.contains("Lumen: The provisioning profile includes this device"))
        #expect(known.contains("Known device: Test A"))
        let unknown = state.notes(on: .deviceID(b))
        #expect(unknown.contains("Lumen: The provisioning profile does not include this device"))
        #expect(unknown.contains("Trident has not seen this device"))
        #expect(state.notes(on: .notAnID("x")).count == 1)
    }

    @Test func aPastedIDIsNotSaidToHaveNoProfileWhileItIsRead() async throws {
        try addApp("Lumen", profile: FakeProfile.data(devices: [a]))
        let app = folder.appendingPathComponent("Lumen.app")
        #expect(state.currentProfileStatus(deviceID: a) == .noBuild)
        state.appURL = app
        #expect(state.currentProfileStatus(deviceID: a) == .reading)
        try await until { state.profileReadID == nil }
        #expect(state.currentProfileStatus(deviceID: a) == .noProfile)      // not signed, so `security` can't read it
        state.appURL = nil
        state.unpackID = UUID()
        #expect(state.currentProfileStatus(deviceID: a) == .reading)
        state.unpackID = nil
        try addApp("Lumen", profile: nil, platform: "iphonesimulator")
        state.appURL = app
        try await until { state.profileReadID == nil }
        #expect(state.currentProfileStatus(deviceID: a) == .simulatorBuild)
    }
}
