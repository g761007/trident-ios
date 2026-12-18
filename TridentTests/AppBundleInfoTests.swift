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
