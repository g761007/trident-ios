import AppKit
import Foundation
import Testing
@testable import Trident

struct DeviceRegistrationTests {
    static let newID = "00000001-000000000000000A"
    static let oldID = "00000000000000000000000000000000000000ab"

    @Test(arguments: [
        (newID, true),
        (oldID, true),
        ("00000000-0000-0000-0000-00000000000A", false),   // CoreDevice identifier or simulator
        ("00000001000000000000000A", false),               // the hyphen is missing
        ("00000001-000000000000000", false),               // one digit short
        ("00000001-000000000000000G", false),
        ("00000001-000000000000000A ", false),
        ("０0000001-000000000000000A", false),              // a full-width digit
        ("", false),
    ])
    func onlyAHardwareUDIDPasses(id: String, expected: Bool) {
        #expect(DeviceID.isHardwareUDID(id) == expected)
    }

    /// Byte for byte like Apple's sample: header, tabs, "ios", no line break at the end.
    @Test func theFileHasTheFormOfApplesSample() throws {
        let devices = [try #require(RegistrableDevice(id: Self.newID, name: "Test A", isSimulator: false)),
                       try #require(RegistrableDevice(id: Self.oldID, name: "Test B", isSimulator: false))]
        #expect(DeviceRegistration.appleFile(devices)
                == "Device ID\tDevice Name\tDevice Platform\n\(Self.newID)\tTest A\tios\n\(Self.oldID)\tTest B\tios")
    }

    @Test(arguments: [
        ("Test\tA", "Test A"),
        ("Test\r\nA\n", "Test A"),
        ("Test\u{2028}A\u{85}B", "Test A B"),
        ("Test\u{0}\u{202E} A", "Test A"),
        ("測試機 A 🍎", "測試機 A 🍎"),
        ("\t\n", "Device"),
        ("\u{200B}\u{2060} \u{200D}", "Device"),
        (String(repeating: "A", count: 5_000), String(repeating: "A", count: 100)),
    ])
    func aNameNeverStartsANewColumnOrRow(name: String, expected: String) throws {
        let device = try #require(RegistrableDevice(id: Self.newID, name: name, isSimulator: false))
        #expect(device.name == expected)
        #expect(DeviceRegistration.appleFile([device]).split(separator: "\n").count == 2)
        #expect(device.nameAndID == "\(expected): \(Self.newID)")
    }

    @Test func simulatorsAndOtherIdentifiersCanNotBeRegistered() {
        #expect(RegistrableDevice(id: "00000000-0000-0000-0000-00000000000A", name: "Test A", isSimulator: false) == nil)
        #expect(RegistrableDevice(id: Self.newID, name: "iPhone Air", isSimulator: true) == nil)
    }

    @Test func aCheckedRowStandsForAllCheckedOnes() {
        #expect(DeviceRegistration.scope(clicked: "B", checked: ["A", "B"]) == ["A", "B"])
        #expect(DeviceRegistration.scope(clicked: "C", checked: ["A", "B"]) == ["C"])
        #expect(DeviceRegistration.scope(clicked: "C", checked: []) == ["C"])
    }
}

/// The actions, with a pasteboard, a browser and a save dialog of the test's own.
@MainActor @Suite(.serialized)
final class DeviceRegistrationActionTests {
    let store = SettingsStore.temporary()
    let state: AppState
    let pasteboard = NSPasteboard(name: .init("trident-tests-\(UUID().uuidString)"))
    var opened: [URL] = []
    let a = "00000001-000000000000000A", b = "00000001-000000000000000B"
    let offline = "00000001-000000000000000C", simulator = "00000000-0000-0000-0000-00000000000D"

    init() {
        state = AppState(settings: store, loadSettings: false)
        state.pasteboard = pasteboard
        state.chooseExportURL = { nil }
        state.openURL = { [unowned self] in opened.append($0) }
        state.devices = [Device(id: a, name: "Test A", osVersion: "26.2", backend: .devicectl),
                         Device(id: b, name: "Test B", osVersion: "26.2", backend: .devicectl),
                         Device(id: simulator, name: "iPhone Air", osVersion: "27.2", connection: .simulator, backend: .simctl)]
        state.groups = [DeviceGroup(name: "QA", members: [.init(id: offline, name: "Test C")])]
    }

    deinit {
        pasteboard.releaseGlobally()
        store.removeAll()
    }

    @Test func aDeviceThatIsNotConnectedHasItsStoredID() {
        #expect(state.copyableID(offline) == offline)
        #expect(state.registrable(offline)?.name == "Test C")
        // A stored UUID may be a simulator's or CoreDevice's: nothing to copy.
        #expect(state.copyableID("00000000-0000-0000-0000-00000000000E") == nil)
    }

    @Test func aSimulatorOnlyHasItsID() {
        #expect(state.copyableID(simulator) == simulator)
        #expect(state.registrable(simulator) == nil)
    }

    @Test func checkedSimulatorsAreLeftOutOfTheFile() {
        state.selection = TargetSelection(checked: [a, offline, simulator], basis: .none)
        #expect(state.registrableDevices(clicked: a).map(\.id) == [a, offline])
        #expect(state.registrableDevices(clicked: b).map(\.id) == [b])
    }

    @Test func registeringCopiesTheIDThenOpensApplesPage() {
        state.registerDevice(a)
        #expect(pasteboard.string(forType: .string) == a)
        #expect(opened.map(\.absoluteString) == ["https://developer.apple.com/account/resources/devices/add"])
        #expect(state.transientStatus?.text == UIText.registerCopied)
        state.registerDevice(simulator)
        #expect(opened.count == 1)
    }

    @Test func onlyDevicesTheProfileMissesAreOffered() {
        state.selection = TargetSelection(checked: [offline], basis: .none)
        #expect(state.devicesMissingFromProfile(clicked: b).isEmpty)        // no profile read
        state.appProfile = ProvisioningProfile(provisionedDevices: [a])
        #expect(state.devicesMissingFromProfile(clicked: offline).map(\.id) == [offline])     // b is not checked
        #expect(state.devicesMissingFromProfile(clicked: b).map(\.id) == [b, offline])        // b was clicked
        #expect(!state.canRegister(a) && state.canRegister(b))
        // Expired: a new profile is needed first, the orange tag says so.
        state.appProfile?.expirationDate = .distantPast
        #expect(state.devicesMissingFromProfile(clicked: b).isEmpty)
    }

    @Test func exportingWritesTheChosenFileOnly() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("DeviceRegistrationTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("devices.txt")
        let devices = state.registrableDevices(clicked: a)
        state.exportForApple(devices)                           // cancelled
        #expect(!FileManager.default.fileExists(atPath: file.path))
        state.chooseExportURL = { file }
        state.exportForApple(devices)
        #expect(try String(contentsOf: file, encoding: .utf8) == DeviceRegistration.appleFile(devices))
        state.chooseExportURL = { folder.appendingPathComponent("missing/devices.txt") }
        state.exportForApple(devices)
        #expect(state.transientStatus?.isWarning == true)
    }
}
