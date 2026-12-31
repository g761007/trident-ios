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
    /// The name of the newest installed profile the next build could use instead of the build's own, and that
    /// lists the device; nil when there is none. It has not expired and is for this app and team, of
    /// the same kind (development or distribution), managed in the same way (Xcode refuses its own
    /// profiles for manual signing) and made later: signing keeps using the newer one. A wildcard
    /// profile counts only when the build uses that same App ID: it lacks capabilities such as push.
    /// Anything that can't be read, on either side, is no match: better no hint than a wrong one.
    static func newerProfileName(including deviceID: String, bundleID: String, buildProfile: ProvisioningProfile,
                                 installed: [ProvisioningProfile], now: Date = Date()) -> String? {
        guard let isDevelopment = buildProfile.isDevelopment, let isXcodeManaged = buildProfile.isXcodeManaged,
              let created = buildProfile.creationDate, let buildAppID = buildProfile.appID else { return nil }
        return installed.filter { profile in
            guard let expiry = profile.expirationDate, expiry > now, let appID = profile.appID,
                  let date = profile.creationDate, date > created else { return false }
            return profile.isDevelopment == isDevelopment
                && profile.isXcodeManaged == isXcodeManaged
                && !profile.teams.isDisjoint(with: buildProfile.teams)
                && profile.provisionedDevices?.contains(deviceID.uppercased()) == true
                && matches(appID: appID, bundleID: bundleID)
                && (!appID.hasSuffix("*") || appID == buildAppID)
        }.max { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }?.name.flatMap(AppBundleInfo.cleaned)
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
