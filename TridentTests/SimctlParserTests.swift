import Foundation
import Testing
@testable import Trident

/// Fixtures are shaped like Xcode 27.2's `simctl list … --json` output; UDIDs and names are synthetic.
struct SimctlParserTests {
    func json(_ name: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Fixture.data(name)) as? [String: Any])
    }

    func parsed() throws -> [Device] {
        try SimctlBackend.parseDevices(json("simctl-list-devices-booted.json"),
                                       runtimes: json("simctl-list-runtimes.json"),
                                       deviceTypes: json("simctl-list-devicetypes.json"))
    }

    @Test func keepsBootedAvailableIOSSimulatorsOnly() throws {
        // Dropped: shut down, unavailable, visionOS, and an unknown runtime with an unknown type.
        #expect(try parsed().map(\.name) == ["Test Sim A", "Test Sim iPad", "Test Sim Irregular", "Test Sim Unlisted Runtime"])
    }

    @Test func versionComesFromTheRuntimesListNeverFromTheIdentifier() throws {
        let devices = try parsed()
        #expect(devices[0].osVersion == "27.0")
        // "iOS-27-2-iPhone19-4" would parse to nonsense; the runtimes list says 27.2.
        #expect(devices[2].osVersion == "27.2")
        // Runtime not in the list: unknown, so preflight's minimum iOS check does not block it.
        #expect(devices[3].osVersion == "unknown")
        #expect(Preflight.problem(device: devices[3], app: AppBundleInfo(bundleIdentifier: "x", displayName: nil, minimumOSVersion: "99.0")) == nil)
    }

    @Test func familyAndModelComeFromTheDeviceType() throws {
        let devices = try parsed()
        #expect(devices[0].kind == .iPhone && devices[0].model == "iPhone 17 Pro")
        #expect(devices[1].kind == .iPad && devices[1].model == "iPad Air 11-inch (M3)")
    }

    @Test func simulatorsAreSimctlDevicesThatCanInstall() throws {
        for device in try parsed() {
            #expect(device.connection == .simulator && device.backend == .simctl && device.isSimulator)
            #expect(device.isConnected && device.isPaired && device.canInstall && device.developerModeEnabled == nil)
            #expect(InstallGate.deviceBlockReason(device) == nil)
        }
        #expect(try parsed()[0].id == "0A000000-0000-4000-8000-000000000001")
    }

    @Test func missingDevicesObjectThrows() {
        #expect(throws: DeployError.self) { try SimctlBackend.parseDevices([:], runtimes: [:], deviceTypes: [:]) }
    }

    @Test func jsonIsFoundEvenWithAWarningAroundIt() {
        let output = "objc[1]: some tool warning\n{\n  \"devices\" : {}\n}\n"
        #expect(SimctlBackend.jsonObject(in: output)?["devices"] != nil)
        #expect(SimctlBackend.jsonObject(in: "Invalid device: X") == nil)
    }
}
