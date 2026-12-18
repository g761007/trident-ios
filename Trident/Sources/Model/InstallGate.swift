//
//  InstallGate.swift
//  Trident
//

import Foundation

/// Pure rules for when Install is allowed.
nonisolated enum InstallGate {
    /// Device problems known before installing, from the device list.
    static func deviceBlockReason(_ device: Device) -> String? {
        if device.backend == .iosDeploy && device.connection == .wifi {
            return String(localized: "ios-deploy supports USB only. Connect \(device.name) with a cable, or remove the ForceBackend override.")
        }
        if !device.isPaired {
            return String(localized: "\(device.name) is not paired with this Mac. Unlock it, tap Trust, then refresh.")
        }
        if device.developerModeEnabled == false {
            return String(localized: "Developer Mode is off on \(device.name). Turn it on in Settings > Privacy & Security > Developer Mode, then refresh.")
        }
        if !device.canInstall {
            return String(localized: "\(device.name) can't accept installs right now. Unlock it and refresh, or install ios-deploy for older iOS versions.")
        }
        return nil
    }

    /// The build platform a device needs when the chosen build is the other kind, else nil.
    /// An unknown build platform never blocks.
    static func neededPlatform(for device: Device, build: BuildPlatform?) -> BuildPlatform? {
        guard let build else { return nil }
        let needed: BuildPlatform = device.isSimulator ? .simulator : .device
        return needed == build ? nil : needed
    }

    /// A simulator needs a simulator build and a phone a device build (one build per batch).
    /// Not overridable: the install would fail. When the app has a build of the needed kind,
    /// the row offers to switch to it; otherwise the reason says how to make one.
    static func platformBlockReason(_ device: Device, build: BuildPlatform?, appName: String,
                                    neededBuildExists: Bool) -> String? {
        switch neededPlatform(for: device, build: build) {
        case nil:
            return nil
        case .simulator:
            if neededBuildExists { return String(localized: "Needs a simulator build; this is a device build.") }
            return String(localized: "No simulator build of \(appName). In Xcode, choose a simulator as the run destination and build (⌘B); Trident finds it.")
        case .device:
            if neededBuildExists { return String(localized: "Needs a device build; this is a simulator build.") }
            return String(localized: "No device build of \(appName). In Xcode, choose a device or Any iOS Device as the run destination and build (⌘B); Trident finds it.")
        }
    }
}
