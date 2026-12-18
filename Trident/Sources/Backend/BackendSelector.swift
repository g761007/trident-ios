//
//  BackendSelector.swift
//  Trident
//

import Foundation

/// Decides which backend serves each device. Pure, unit tested.
nonisolated enum BackendSelector {
    /// devicectl is used for iOS 17 and later. Earlier versions go to ios-deploy when it sees
    /// the device (community guidance; Apple documents no minimum iOS version for devicectl).
    static let devicectlMinimumMajorVersion = 17

    /// - Parameters:
    ///   - devicectl: devicectl's devices, or nil when devicectl is not available.
    ///   - iosDeploy: ios-deploy's (USB) devices, or nil when ios-deploy is not installed.
    ///   - simulators: booted simulators from simctl (devicectl drops simulated devices, so a
    ///     simulator is never listed twice).
    ///   - force: the hidden `ForceBackend` override; it applies to physical devices only.
    /// The result lists USB devices first, then connected Wi-Fi, then on-demand Wi-Fi devices,
    /// then simulators, so the default selection is the most reliable device.
    static func merge(devicectl: [Device]?, iosDeploy: [Device]?, simulators: [Device] = [], force: BackendKind?) -> [Device] {
        let physical = choose(devicectl: devicectl, iosDeploy: iosDeploy, force: force)
        return sortedForDisplay(physical + simulators.filter { sim in !physical.contains { $0.id == sim.id } })
    }

    static func sortedForDisplay(_ devices: [Device]) -> [Device] {
        func rank(_ d: Device) -> Int {
            switch d.connection {
            case .usb: return 0
            case .wifi: return d.isConnected ? 1 : 2
            case .simulator: return 3
            }
        }
        return devices.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// The list with its simulators replaced by `simulators` (physical devices unchanged).
    static func replacingSimulators(in devices: [Device], with simulators: [Device]) -> [Device] {
        let physical = devices.filter { !$0.isSimulator }
        return sortedForDisplay(physical + simulators.filter { sim in !physical.contains { $0.id == sim.id } })
    }

    private static func choose(devicectl: [Device]?, iosDeploy: [Device]?, force: BackendKind?) -> [Device] {
        let fallback = iosDeploy ?? []

        switch force {
        case .devicectl:
            return devicectl ?? []
        case .iosDeploy:
            // ios-deploy is USB only: still show Wi-Fi devices so the user sees why they are blocked.
            let wifiOnly = (devicectl ?? []).filter { d in
                d.connection == .wifi && !fallback.contains { $0.id == d.id }
            }.map { d -> Device in
                var copy = d
                copy.backend = .iosDeploy
                return copy
            }
            return fallback + wifiOnly
        case nil, .simctl:   // simctl is not a physical-device backend; never returned by `forcedBackend`
            break
        }

        guard let devicectl else { return fallback }

        var merged: [Device] = devicectl.map { device in
            let isOld = device.osMajorVersion.map { $0 < devicectlMinimumMajorVersion } ?? false
            if (!device.canInstall || isOld), let usb = fallback.first(where: { $0.id == device.id }) {
                return usb
            }
            return device
        }
        merged += fallback.filter { usb in !merged.contains { $0.id == usb.id } }
        return merged
    }

    /// Reads the `ForceBackend` user default (`defaults write io.github.g761007.trident-ios ForceBackend ios-deploy`).
    /// Only `devicectl` and `ios-deploy` are accepted; it never applies to simulators.
    static func forcedBackend(_ value: String?) -> BackendKind? {
        value.flatMap { BackendKind(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }
            .flatMap { $0 == .simctl ? nil : $0 }
    }
}
