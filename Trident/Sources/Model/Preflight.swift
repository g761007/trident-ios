//
//  Preflight.swift
//  Trident
//

import Foundation

/// Checks that compare the app with a device before installing. Pure, unit tested.
/// A problem skips that device only; the user can still choose "Install Anyway".
/// Unknown values (no MinimumOSVersion, no device type…) never block.
nonisolated enum Preflight {
    static func problem(device: Device, app: AppBundleInfo, profile: ProvisioningProfile? = nil, now: Date = Date()) -> String? {
        if let expiry = profile?.expirationDate, expiry < now {
            return expired(expiry)
        }
        // A simulator does not look at the profile.
        if profile?.isForStore == true, !device.isSimulator {
            return forStore
        }
        if isMissingFromProfile(deviceID: device.id, profile: profile, now: now) {
            return String(localized: "\(device.name) is not in the app's provisioning profile. Register the device in your Apple Developer account (Xcode can do it), then build again.")
        }
        if let minimum = app.minimumOSVersion,
           device.osVersion != "unknown",
           compareVersions(device.osVersion, minimum) == .orderedAscending {
            return String(localized: "Needs iOS \(minimum); \(device.name) has iOS \(device.osVersion).")
        }
        if let kind = device.kind, !app.deviceFamilies.isEmpty,
           !app.deviceFamilies.contains(kind.familyNumber) {
            let supported = app.deviceFamilies.contains(1) ? "iPhone" : "iPad"
            return String(localized: "This app supports \(supported) only; \(device.name) is an \(kind.rawValue).")
        }
        return nil
    }

    static func expired(_ date: Date) -> String {
        String(localized: "The app's provisioning profile expired on \(date.formatted(date: .abbreviated, time: .omitted)). Build the app again in Xcode.")
    }
    static var forStore: String {
        String(localized: "This build is signed for the App Store or TestFlight, which can't be installed directly. Export it for Release Testing (Ad Hoc) or Debugging (Development).")
    }

    /// The profile is still valid and lists its devices, but not this one: registering it helps.
    static func isMissingFromProfile(deviceID: String, profile: ProvisioningProfile?, now: Date = Date()) -> Bool {
        if let expiry = profile?.expirationDate, expiry < now { return false }
        return profile?.includes(deviceID: deviceID) == false
    }

    /// Compares dotted version strings numerically; missing parts count as 0 ("17" == "17.0.0").
    static func compareVersions(_ a: String, _ b: String) -> ComparisonResult {
        func parts(_ s: String) -> [Int] { s.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 } }
        let pa = parts(a), pb = parts(b)
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0
            let y = i < pb.count ? pb[i] : 0
            if x != y { return x < y ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }
}
