import Testing
@testable import Trident

struct BackendSelectorTests {
    func device(_ id: String, os: String = "18.5", connection: ConnectionType = .usb,
                backend: BackendKind, canInstall: Bool = true) -> Device {
        var d = Device(id: id, name: id, osVersion: os, connection: connection, backend: backend)
        d.canInstall = canInstall
        return d
    }

    @Test func devicectlWinsWhenItCanInstall() {
        let merged = BackendSelector.merge(
            devicectl: [device("A", backend: .devicectl)],
            iosDeploy: [device("A", backend: .iosDeploy)],
            force: nil)
        #expect(merged.map(\.backend) == [.devicectl])
    }

    @Test func olderIOSOrMissingCapabilityFallsBackToIOSDeployWhenItSeesTheDevice() {
        let merged = BackendSelector.merge(
            devicectl: [device("Old", os: "16.7", backend: .devicectl),
                        device("NoCap", backend: .devicectl, canInstall: false)],
            iosDeploy: [device("Old", os: "16.7", backend: .iosDeploy),
                        device("NoCap", backend: .iosDeploy)],
            force: nil)
        #expect(merged.map(\.backend) == [.iosDeploy, .iosDeploy])
    }

    @Test func devicesOnlySeenByIOSDeployAreAdded() {
        let merged = BackendSelector.merge(
            devicectl: [device("A", backend: .devicectl)],
            iosDeploy: [device("B", os: "15.8", backend: .iosDeploy)],
            force: nil)
        #expect(merged.map(\.id) == ["A", "B"])
        #expect(merged.map(\.backend) == [.devicectl, .iosDeploy])
    }

    @Test func wifiDevicesStayOnDevicectl() {
        let merged = BackendSelector.merge(
            devicectl: [device("W", connection: .wifi, backend: .devicectl)],
            iosDeploy: [],
            force: nil)
        #expect(merged.first?.backend == .devicectl)
        #expect(merged.first?.connection == .wifi)
    }

    @Test func withoutDevicectlEverythingUsesIOSDeploy() {
        let merged = BackendSelector.merge(devicectl: nil, iosDeploy: [device("A", backend: .iosDeploy)], force: nil)
        #expect(merged.map(\.backend) == [.iosDeploy])
    }

    @Test func withNoToolsTheListIsEmpty() {
        #expect(BackendSelector.merge(devicectl: nil, iosDeploy: nil, force: nil).isEmpty)
    }

    @Test func forcingIOSDeployMarksWiFiDevicesAsBlocked() {
        let merged = BackendSelector.merge(
            devicectl: [device("A", backend: .devicectl), device("W", connection: .wifi, backend: .devicectl)],
            iosDeploy: [device("A", backend: .iosDeploy)],
            force: .iosDeploy)
        #expect(merged.map(\.id) == ["A", "W"])
        #expect(merged.allSatisfy { $0.backend == .iosDeploy })
        let wifi = merged[1]
        #expect(InstallGate.deviceBlockReason(wifi)?.contains("USB only") == true)
        #expect(InstallGate.deviceBlockReason(merged[0]) == nil)
    }

    @Test func forcingDevicectlIgnoresIOSDeploy() {
        let merged = BackendSelector.merge(
            devicectl: [device("A", os: "16.7", backend: .devicectl)],
            iosDeploy: [device("A", os: "16.7", backend: .iosDeploy), device("B", backend: .iosDeploy)],
            force: .devicectl)
        #expect(merged.map(\.id) == ["A"])
        #expect(merged.map(\.backend) == [.devicectl])
    }

    @Test func forceBackendDefaultParsing() {
        #expect(BackendSelector.forcedBackend("ios-deploy") == .iosDeploy)
        #expect(BackendSelector.forcedBackend(" DeviceCtl ") == .devicectl)
        #expect(BackendSelector.forcedBackend("bogus") == nil)
        #expect(BackendSelector.forcedBackend(nil) == nil)
    }
}

struct DisplayOrderTests {
    @Test func usbFirstThenConnectedWiFiThenOnDemandWiFiKeepingOriginalOrder() {
        var onDemand = Device(id: "W2", name: "W2", osVersion: "26.5", connection: .wifi, backend: .devicectl)
        onDemand.isConnected = false
        let connectedWiFi = Device(id: "W1", name: "W1", osVersion: "26.5", connection: .wifi, backend: .devicectl)
        let usbA = Device(id: "U1", name: "U1", osVersion: "18.5", connection: .usb, backend: .devicectl)
        let usbB = Device(id: "U2", name: "U2", osVersion: "18.5", connection: .usb, backend: .devicectl)

        let merged = BackendSelector.merge(devicectl: [onDemand, usbA, connectedWiFi, usbB], iosDeploy: nil, force: nil)
        #expect(merged.map(\.id) == ["U1", "U2", "W1", "W2"])
    }

}

/// Simulators (1.4) join the list after the phones.
struct SimulatorListTests {
    func device(_ id: String, connection: ConnectionType = .usb, backend: BackendKind) -> Device {
        Device(id: id, name: id, osVersion: "18.5", connection: connection, backend: backend)
    }

    func sim(_ id: String) -> Device {
        Device(id: id, name: id, osVersion: "27.0", connection: .simulator, backend: .simctl)
    }

    @Test func simulatorsComeAfterEveryPhone() {
        var onDemand = device("WD", connection: .wifi, backend: .devicectl)
        onDemand.isConnected = false
        let merged = BackendSelector.merge(
            devicectl: [onDemand, device("U", backend: .devicectl)],
            iosDeploy: nil, simulators: [sim("S1"), sim("S2")], force: nil)
        #expect(merged.map(\.id) == ["U", "WD", "S1", "S2"])
    }

    @Test func forceBackendNeverHidesSimulators() {
        for force in [BackendKind.iosDeploy, .devicectl] {
            let merged = BackendSelector.merge(devicectl: [device("U", backend: .devicectl)],
                                               iosDeploy: [device("U", backend: .iosDeploy)],
                                               simulators: [sim("S")], force: force)
            #expect(merged.last?.id == "S" && merged.last?.backend == .simctl)
        }
        #expect(BackendSelector.merge(devicectl: nil, iosDeploy: nil, simulators: [sim("S")], force: nil).map(\.id) == ["S"])
        // "simctl" is not a physical-device backend to force.
        #expect(BackendSelector.forcedBackend("simctl") == nil)
    }

    @Test func aSimulatorIsNeverListedTwice() {
        // devicectl drops simulated devices; if one ever came through, the phone entry stays alone.
        let merged = BackendSelector.merge(devicectl: [device("X", backend: .devicectl)], iosDeploy: nil,
                                           simulators: [sim("X"), sim("S")], force: nil)
        #expect(merged.map(\.id) == ["X", "S"])
        #expect(merged[0].backend == .devicectl)
    }

    /// Coming to the front lists simulators only: phones (and their order) stay as they were.
    @Test func replacingSimulatorsKeepsPhones() {
        let before = [device("U", backend: .devicectl), device("W", connection: .wifi, backend: .devicectl), sim("Old")]
        let after = BackendSelector.replacingSimulators(in: before, with: [sim("New1"), sim("New2")])
        #expect(after.map(\.id) == ["U", "W", "New1", "New2"])
        #expect(BackendSelector.replacingSimulators(in: before, with: []).map(\.id) == ["U", "W"])
    }
}

