//
//  ProfileMatch.swift
//  Trident
//

import Foundation

/// What a build's provisioning profile says about one device, in the order `Preflight` checks it.
nonisolated enum ProfileCoverage: Equatable, Sendable {
    case includes(until: Date?)
    /// Enterprise: any device.
    case allDevices(until: Date?)
    case missing(until: Date?)
    case expired(Date)
    /// App Store or TestFlight: names no devices, can't be installed directly.
    case store

    static func of(_ profile: ProvisioningProfile, deviceID: String, now: Date = Date()) -> ProfileCoverage {
        if let expiry = profile.expirationDate, expiry < now { return .expired(expiry) }
        if profile.isForStore { return .store }
        if profile.provisionsAllDevices { return .allDevices(until: profile.expirationDate) }
        return profile.includes(deviceID: deviceID) == true ? .includes(until: profile.expirationDate)
            : .missing(until: profile.expirationDate)
    }
}

/// Whether a profile Xcode keeps on this Mac already covers a device that a build's own profile
/// lacks. Pure, unit tested.
nonisolated enum ProfileMatch {
    /// True only when one installed profile has not expired, is for this app and team, is of the same
    /// kind as the build's (development or distribution) and lists the device. Anything that can't be
    /// read, on either side, is no match: better no hint than a wrong one.
    static func covers(deviceID: String, bundleID: String, buildProfile: ProvisioningProfile,
                       installed: [ProvisioningProfile], now: Date = Date()) -> Bool {
        guard let isDevelopment = buildProfile.isDevelopment else { return false }
        return installed.contains { profile in
            guard let expiry = profile.expirationDate, expiry > now, let appID = profile.appID else { return false }
            return profile.isDevelopment == isDevelopment
                && !profile.teams.isDisjoint(with: buildProfile.teams)
                && profile.provisionedDevices?.contains(deviceID.uppercased()) == true
                && matches(appID: appID, bundleID: bundleID)
        }
    }

    /// `appID` is "<prefix>.com.example.app", or a wildcard: "<prefix>.com.example.*", "<prefix>.*".
    static func matches(appID: String, bundleID: String) -> Bool {
        guard let dot = appID.firstIndex(of: ".") else { return false }
        let pattern = appID[appID.index(after: dot)...]
        guard pattern.hasSuffix("*") else { return pattern == bundleID }
        let start = pattern.dropLast()
        return (start.isEmpty || start.hasSuffix(".")) && bundleID.hasPrefix(start) && bundleID.count > start.count
    }
}
