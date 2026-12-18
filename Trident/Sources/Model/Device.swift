//
//  Device.swift
//  Trident
//

import Foundation

/// Which command-line tool talks to a device.
nonisolated enum BackendKind: String, Sendable, Equatable {
    case devicectl
    case iosDeploy = "ios-deploy"
    /// `xcrun simctl`, for booted iOS Simulators on this Mac.
    case simctl

    var displayName: String { rawValue }
}

/// How the Mac currently reaches a device.
nonisolated enum ConnectionType: Sendable, Equatable {
    case usb
    case wifi
    /// A booted iOS Simulator on this Mac.
    case simulator

    var displayName: String {
        switch self {
        case .usb: return "USB"
        case .wifi: return "Wi-Fi"
        case .simulator: return String(localized: "Simulator")
        }
    }
}

/// Device family, from devicectl's `hardware.deviceType`. Matches `UIDeviceFamily` 1 and 2.
nonisolated enum DeviceKind: String, Sendable, Equatable, Hashable {
    case iPhone
    case iPad

    /// The `UIDeviceFamily` number apps use for this kind.
    var familyNumber: Int { self == .iPhone ? 1 : 2 }
}

nonisolated struct Device: Identifiable, Hashable, Sendable {
    let id: String      // UDID
    let name: String
    let osVersion: String
    var connection: ConnectionType = .usb
    var backend: BackendKind = .iosDeploy
    /// False for a Wi-Fi device that devicectl can reach but has no open connection to yet.
    var isConnected: Bool = true
    var isPaired: Bool = true
    /// nil when unknown (ios-deploy devices).
    var developerModeEnabled: Bool? = nil
    /// Whether the backend reports it can install on this device now.
    var canInstall: Bool = true
    /// nil when unknown (ios-deploy devices, or a type devicectl did not report).
    var kind: DeviceKind? = nil
    /// Model name from devicectl's `hardware.marketingName` ("iPhone 16 Pro"); nil for ios-deploy.
    var model: String? = nil

    var isSimulator: Bool { connection == .simulator }

    /// The name in log prefixes: a simulator may have the same name as a phone.
    var logName: String { isSimulator ? "\(name) (Simulator)" : name }

    /// Major iOS version, or nil when it can't be parsed.
    var osMajorVersion: Int? {
        osVersion.split(separator: ".").first.flatMap { Int($0) }
    }
}
