import Foundation
import Testing
@testable import Trident

struct AppBundleInfoTests {
    func makeApp(_ plist: [String: Any]?, format: PropertyListSerialization.PropertyListFormat = .xml,
                 folder: String? = nil) throws -> URL {
        var parent = FileManager.default.temporaryDirectory.appendingPathComponent("AppBundleInfoTests-\(UUID().uuidString)")
        if let folder { parent.appendPathComponent(folder) }
        let app = parent.appendingPathComponent("Demo.app")
        try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
        if let plist {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: format, options: 0)
            try data.write(to: app.appendingPathComponent("Info.plist"))
        }
        return app
    }

    @Test func readsBundleIdentifierFromXMLPlistAtTheBundleRoot() throws {
        let app = try makeApp(["CFBundleIdentifier": "com.example.demo", "CFBundleDisplayName": "Demo"])
        #expect(try AppBundleInfo.read(appURL: app) == AppBundleInfo(bundleIdentifier: "com.example.demo", displayName: "Demo"))
    }

    @Test func readsBinaryPlistAndFallsBackToBundleName() throws {
        let app = try makeApp(["CFBundleIdentifier": "com.example.bin", "CFBundleName": "Bin"], format: .binary)
        #expect(try AppBundleInfo.read(appURL: app) == AppBundleInfo(bundleIdentifier: "com.example.bin", displayName: "Bin"))
    }

    @Test func missingIdentifierOrPlistThrows() throws {
        let noID = try makeApp(["CFBundleName": "NoID"])
        #expect(throws: (any Error).self) { try AppBundleInfo.read(appURL: noID) }
        let noPlist = try makeApp(nil)
        #expect(throws: (any Error).self) { try AppBundleInfo.read(appURL: noPlist) }
        #expect(throws: (any Error).self) { try AppBundleInfo.read(appURL: URL(fileURLWithPath: "/nonexistent/X.app")) }
    }

    /// An identifier becomes an argument of `devicectl` and `simctl`, where "-" starts an option.
    @Test(arguments: ["--json-output=/tmp/x", "-x", "com.example/demo", "com.example demo", "com.example.\u{202E}demo", "com.例.demo", "com.example\n",
                      String(repeating: "a", count: 256)])
    func anIdentifierWithOtherCharactersIsRefused(id: String) throws {
        let app = try makeApp(["CFBundleIdentifier": id])
        #expect(throws: BadBundleID.self) { try AppBundleInfo.read(appURL: app) }
    }

    @Test(arguments: ["com.example.Demo-2", "x", "9.a-b.", "com.example.my_app", "_x"])
    func ordinaryIdentifiersAreKeptAsTheyAre(id: String) throws {
        #expect(try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": id])).bundleIdentifier == id)
    }

    /// Names are shown everywhere and saved: no line breaks, nothing that turns the text around.
    @Test func namesAreCleanedAndShortened() throws {
        func name(_ text: String, _ key: String = "CFBundleDisplayName") throws -> String? {
            try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x", key: text])).displayName
        }
        #expect(try name("Lu\u{202E}m\nen\u{2066}\u{200F}\u{7}\u{2028}") == "Lumen")
        #expect(try name(String(repeating: "a", count: 5_000))?.count == 100)
        #expect(try name("e" + String(repeating: "\u{301}", count: 5_000))?.unicodeScalars.count == 100)
        #expect(try name("你好 👨‍👩‍👧 Café") == "你好 👨‍👩‍👧 Café")
        #expect(try name("\u{202E}\n") == nil)
        let info = try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x", "CFBundleShortVersionString": "1.\n0", "CFBundleVersion": String(repeating: "7", count: 5_000)]))
        #expect(info.version == "1.0" && info.build?.count == 100)
    }

    /// Info.plist may be up to 4 MB, and it is read on the main thread too. The time is this
    /// thread's own work, so that a busy Mac does not make it fail.
    func secondsToRead(name: String) throws -> (name: String?, seconds: Double) {
        let app = try makeApp(["CFBundleIdentifier": "x", "CFBundleDisplayName": name])
        defer { try? FileManager.default.removeItem(at: app.deletingLastPathComponent()) }
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let info = try AppBundleInfo.read(appURL: app)
        return (info.displayName, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9)
    }

    @Test func aNameOfMegabytesIsReadQuickly() throws {
        let read = try secondsToRead(name: String(repeating: "a", count: SmallFile.limit - 4_096))
        #expect(read.name == String(repeating: "a", count: 100))
        #expect(read.seconds < 0.25)
    }

    @Test func aNameOfMegabytesOfLineBreaksIsReadQuickly() throws {
        let read = try secondsToRead(name: String(repeating: "\n", count: SmallFile.limit - 4_096))
        #expect(read.name == nil)
        #expect(read.seconds < 0.25)
    }

    /// Characters that take no space or show nothing are no name; inside a name they stay.
    @Test func aNameThatCannotBeSeenIsNotUsed() throws {
        func name(_ text: String) throws -> String {
            let app = try makeApp(["CFBundleIdentifier": "com.example.lumen", "CFBundleDisplayName": text])
            let nameless = app.deletingLastPathComponent().appendingPathComponent("\u{200B}.app")
            try FileManager.default.moveItem(at: app, to: nameless)
            return AppBundleInfo.name(of: try AppBundleInfo.read(appURL: nameless), at: nameless)
        }
        for text in ["\u{200B}", "\u{3164}", " \u{2060}\u{200B} "] { #expect(try name(text) == "com.example.lumen") }
        for text in ["👨‍👩‍👧", "❤️", "می‌خواهم", "한글", "Lu\u{200B}men"] { #expect(try name(text) == text) }
    }

    /// Without a name in Info.plist the folder's name is used, and that can hold anything too.
    @Test func aFolderNameIsCleanedLikeAName() throws {
        func build(_ folder: String) throws -> BuildCandidate {
            let app = try makeTestFolder("AppBundleInfoTests").appendingPathComponent(folder + ".app")
            try FileManager.default.createDirectory(at: app, withIntermediateDirectories: true)
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": "com.example.lumen"], format: .xml, options: 0)
                .write(to: app.appendingPathComponent("Info.plist"))
            return BuildCandidate(appURL: app, info: try AppBundleInfo.read(appURL: app), buildDate: Date(), configuration: "Debug", projectName: "")
        }
        #expect(try build("Orbit Notes").name == "Orbit Notes")
        let odd = try build("Lu\u{202E}m\nen")
        #expect(odd.name == "Lumen" && odd.appURL.lastPathComponent == "Lu\u{202E}m\nen.app")     // the path stays
        // Nothing is left to show.
        #expect(try build("\u{202E}\n").name == "com.example.lumen" && build(" ").name == "com.example.lumen")
        // The summary, the notification and the reasons on the rows.
        let run = BatchRun(appURL: odd.appURL, app: odd.info, startedAt: Date(), jobs: [])
        #expect(run.summaryText(now: Date()).hasPrefix("Trident: Lumen\n") && run.notificationText().title.hasPrefix("Lumen:"))
        let simulator = Device(id: "S", name: "Test Sim", osVersion: "27.0", connection: .simulator, backend: .simctl)
        var info = odd.info
        info.platform = .device
        let plan = BatchPlanner.plan(checked: ["S"], devices: [simulator], appURL: odd.appURL, app: info, isBusy: false)
        #expect(plan.disabledReason == InstallGate.platformBlockReason(simulator, build: .device, appName: "Lumen", neededBuildExists: false))
        #expect(LastSeenBuild.configuration(of: URL(fileURLWithPath: "/dd/De\u{202E}bug\n-iphoneos/Lumen.app")) == "Debug")
    }

    @Test func theMinimumOSIsCleanedAndShortened() throws {
        func minimum(_ text: String) throws -> String? {
            try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x", "MinimumOSVersion": text])).minimumOSVersion
        }
        let huge = try minimum("99.0" + String(repeating: " ", count: 100) + String(repeating: "x", count: 3 << 20))
        #expect(huge?.count == 100 && Preflight.compareVersions("26.0", huge ?? "") == .orderedAscending)
        #expect(try minimum("15.\u{202E}0\n") == "15.0")
        for version in ["9", "15.0", "17.4.1", "26.0", "100.12.3"] { #expect(try minimum(version) == version) }
    }

    @Test func aHugeInfoPlistIsNotRead() throws {
        #expect(throws: SmallFile.TooLarge.self) {
            try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x", "Padding": String(repeating: "a", count: 4 << 20)]))
        }
    }

    @Test func readsVersionMinimumOSAndDeviceFamilies() throws {
        let app = try makeApp([
            "CFBundleIdentifier": "com.example.demo",
            "CFBundleShortVersionString": "9.2.2", "CFBundleVersion": "1430",
            "MinimumOSVersion": "15.0", "UIDeviceFamily": [1, 2],
        ])
        let info = try AppBundleInfo.read(appURL: app)
        #expect(info.version == "9.2.2" && info.build == "1430")
        #expect(info.versionText == "9.2.2 (1430)")
        #expect(info.minimumOSVersion == "15.0")
        #expect(info.deviceFamilies == [1, 2])
    }

    @Test func missingOptionalKeysStayEmpty() throws {
        let info = try AppBundleInfo.read(appURL: try makeApp(["CFBundleIdentifier": "com.example.demo"]))
        #expect(info.version == nil && info.minimumOSVersion == nil && info.versionText == nil)
        #expect(info.deviceFamilies.isEmpty)
        #expect(info.buildDate == nil)   // unsigned bundle: no CodeResources
    }

    @Test func versionTextAvoidsRepeatingAnEqualBuildNumber() {
        var info = AppBundleInfo(bundleIdentifier: "x", displayName: nil)
        info.version = "1.0"; info.build = "1.0"
        #expect(info.versionText == "1.0")
    }

    @Test func buildDateComesFromCodeResourcesNotInfoPlist() throws {
        let app = try makeApp(["CFBundleIdentifier": "com.example.demo"])
        let signature = app.appendingPathComponent("_CodeSignature")
        try FileManager.default.createDirectory(at: signature, withIntermediateDirectories: true)
        let resources = signature.appendingPathComponent("CodeResources")
        try Data().write(to: resources)
        let signedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let plistTime = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: signedAt], ofItemAtPath: resources.path)
        try FileManager.default.setAttributes([.modificationDate: plistTime], ofItemAtPath: app.appendingPathComponent("Info.plist").path)
        #expect(try AppBundleInfo.read(appURL: app).buildDate == signedAt)
    }

    // MARK: Build platform (device or simulator)

    @Test func platformComesFromDTPlatformName() throws {
        let sim = try makeApp(["CFBundleIdentifier": "x", "DTPlatformName": "iphonesimulator"], folder: "Debug-iphoneos")
        #expect(try AppBundleInfo.read(appURL: sim).platform == .simulator)   // Info.plist wins over the folder
        let device = try makeApp(["CFBundleIdentifier": "x", "DTPlatformName": "iphoneos"])
        #expect(try AppBundleInfo.read(appURL: device).platform == .device)
    }

    @Test func platformFallsBackToSupportedPlatforms() throws {
        let sim = try makeApp(["CFBundleIdentifier": "x", "CFBundleSupportedPlatforms": ["iPhoneSimulator"]])
        #expect(try AppBundleInfo.read(appURL: sim).platform == .simulator)
        let device = try makeApp(["CFBundleIdentifier": "x", "CFBundleSupportedPlatforms": ["iPhoneOS"]])
        #expect(try AppBundleInfo.read(appURL: device).platform == .device)
    }

    @Test func platformFallsBackToTheBuildFolderName() throws {
        let sim = try makeApp(["CFBundleIdentifier": "x"], folder: "Debug-iphonesimulator")
        #expect(try AppBundleInfo.read(appURL: sim).platform == .simulator)
        let device = try makeApp(["CFBundleIdentifier": "x"], folder: "Release-iphoneos")
        #expect(try AppBundleInfo.read(appURL: device).platform == .device)
        // A dropped .app with nothing to go on: unknown, and nothing is blocked for it.
        #expect(try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x"])).platform == nil)
        #expect(try AppBundleInfo.read(appURL: makeApp(["CFBundleIdentifier": "x", "DTPlatformName": "macosx"])).platform == nil)
    }

    // MARK: Build kinds shown before a build is chosen (sidebar, build menu)

    func candidate(_ platform: BuildPlatform?) -> BuildCandidate {
        var info = AppBundleInfo(bundleIdentifier: "com.example.lumen", displayName: "Lumen")
        info.platform = platform
        return BuildCandidate(appURL: URL(fileURLWithPath: "/tmp/\(UUID().uuidString)/Lumen.app"), info: info,
                              buildDate: Date(), configuration: "Debug", projectName: "Lumen")
    }

    @Test func availableKindsListOnlyTheKindsThatWereBuilt() {
        #expect(BuildPlatform.available(in: [candidate(.device), candidate(.device)], chosen: nil) == [.device])
        #expect(BuildPlatform.available(in: [candidate(.simulator)], chosen: nil) == [.simulator])
        #expect(BuildPlatform.available(in: [candidate(.device), candidate(.simulator)], chosen: nil) == [.device, .simulator])
        #expect(BuildPlatform.available(in: [], chosen: nil).isEmpty)
    }

    @Test func availableKindsIncludeTheChosenBuildOutsideTheScannedFolders() {
        // A simulator build chosen with "Choose .app…" is not scanned, but the app has one.
        #expect(BuildPlatform.available(in: [candidate(.device)], chosen: .simulator) == [.device, .simulator])
        #expect(BuildPlatform.available(in: [], chosen: .device) == [.device])
        // A chosen build of unknown kind claims nothing.
        #expect(BuildPlatform.available(in: [candidate(.simulator)], chosen: nil) == [.simulator])
    }

    @Test func aScannedBuildOfUnknownKindCountsAsADeviceBuild() {
        // Same rule as the scanner: no platform in Info.plist means an `-iphoneos` folder build.
        #expect(BuildPlatform.available(in: [candidate(nil)], chosen: nil) == [.device])
    }

    @Test func buildKindsAreShownDeviceFirst() {
        #expect(BuildPlatform.allCases == [.device, .simulator])
        #expect(UIText.buildKind(.device) == "Device build")
        #expect(UIText.buildKind(.simulator) == "Simulator build")
    }
}
