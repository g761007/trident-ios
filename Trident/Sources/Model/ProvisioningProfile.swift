//
//  ProvisioningProfile.swift
//  Trident
//

import Foundation

/// The parts of an app's `embedded.mobileprovision` that preflight uses.
nonisolated struct ProvisioningProfile: Equatable, Sendable {
    var name: String?
    /// nil when the profile has no device list (App Store and TestFlight, enterprise).
    var provisionedDevices: Set<String>?
    var provisionsAllDevices = false
    var expirationDate: Date?
    /// `TeamIdentifier`; empty when missing.
    var teams: Set<String> = []
    /// The App ID with its prefix, e.g. "<prefix>.com.example.app" or "<prefix>.*".
    var appID: String?
    /// Development (`get-task-allow` on) or distribution, e.g. Ad Hoc; nil when the profile does not say.
    var isDevelopment: Bool?
    /// Made by Xcode's automatic signing. nil when the profile does not say: Apple does not document
    /// what a missing `IsXcodeManaged` means, so it is not taken for false.
    var isXcodeManaged: Bool?
    var creationDate: Date?

    /// Parses the decoded profile plist. `security cms -D` output may carry warning lines
    /// around the plist, so only the `<?xml … </plist>` part is read.
    static func parse(_ output: String) -> ProvisioningProfile? {
        guard let start = output.range(of: "<?xml"), let end = output.range(of: "</plist>", range: start.lowerBound..<output.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: Data(output[start.lowerBound..<end.upperBound].utf8), format: nil),
              let dict = plist as? [String: Any] else { return nil }
        var profile = ProvisioningProfile()
        profile.name = dict["Name"] as? String
        profile.provisionedDevices = (dict["ProvisionedDevices"] as? [String]).map { Set($0.map { $0.uppercased() }) }
        profile.provisionsAllDevices = dict["ProvisionsAllDevices"] as? Bool ?? false
        profile.expirationDate = dict["ExpirationDate"] as? Date
        profile.teams = Set(dict["TeamIdentifier"] as? [String] ?? [])
        profile.isXcodeManaged = dict["IsXcodeManaged"] as? Bool
        profile.creationDate = dict["CreationDate"] as? Date
        let entitlements = dict["Entitlements"] as? [String: Any]
        profile.appID = entitlements?["application-identifier"] as? String
        profile.isDevelopment = entitlements?["get-task-allow"] as? Bool
        return profile
    }

    /// Signed for the App Store or TestFlight: the profile names no devices and is not an
    /// enterprise one. Such a build can only be installed by the App Store or TestFlight.
    var isForStore: Bool { provisionedDevices == nil && !provisionsAllDevices }

    /// Whether the profile lets the app run on this device; nil when it can't tell.
    func includes(deviceID: String) -> Bool? {
        if provisionsAllDevices { return true }
        guard let provisionedDevices else { return nil }
        return provisionedDevices.contains(deviceID.uppercased())
    }
}
