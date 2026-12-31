//
//  AppState+DeviceInfo.swift
//  Trident
//
//  What the provisioning profiles on this Mac say about a device: the device's info sheet and the
//  hint that a profile now includes a device the chosen build lacks. Only reads.
//

import Foundation

/// The device whose info sheet is open.
struct DeviceInfo: Identifiable, Equatable {
    let id: String
    let name: String
    /// nil when not connected.
    let device: Device?
    /// One entry per app in the sidebar; nil while the profiles are being read.
    var apps: [DeviceAppInfo]?
}

/// The build of one app the sidebar shows, and what its profile says about the device.
nonisolated struct DeviceAppInfo: Identifiable, Equatable, Sendable {
    nonisolated enum Status: Equatable, Sendable {
        case profile(ProfileCoverage)
        /// Not included, but a profile Xcode keeps on this Mac includes the device now.
        case coveredByNewProfile
        /// The profile is still being read, or the .ipa it is in unpacked.
        case reading
        case noProfile
        case simulatorBuild
        /// The .ipa is only unpacked while its app is chosen.
        case notUnpacked
        case noBuild
    }

    let id: String
    let name: String
    let versionText: String?
    var status: Status
}

extension AppState {
    /// Reads Xcode's profiles again (only files that changed) when an app's profile was read and
    /// when Trident comes to the front, for the "build again" hint.
    func loadInstalledProfiles() {
        let library = installedProfileLibrary
        Task {
            let profiles = await library.read()
            if installedProfiles != profiles { installedProfiles = profiles }
        }
    }

    /// The chosen build's profile lacks the device, but a newer one on this Mac
    /// includes it: its name.
    func newProfileName(including id: String) -> String? {
        guard let appInfo, let appProfile, Preflight.isMissingFromProfile(deviceID: id, profile: appProfile) else { return nil }
        return ProfileMatch.newerProfileName(including: id, bundleID: appInfo.bundleIdentifier, buildProfile: appProfile, installed: installedProfiles)
    }

    // MARK: Device info

    func showDeviceInfo(_ id: String) {
        deviceInfo = DeviceInfo(id: id, name: deviceName(id), device: devices.first { $0.id == id })
        // The same builds as in the sidebar.
        let builds = roster.entries.map { entry in (entry, newestBuild(of: entry)) }
        let library = installedProfileLibrary
        Task {
            let installed = await library.read()
            let apps = await Task.detached(priority: .userInitiated) {
                builds.map { entry, build in
                    DeviceAppInfo(id: entry.id, name: entry.displayName, versionText: build?.info.versionText,
                                  status: Self.status(deviceID: id, bundleID: entry.id, build: build, installed: installed))
                }
            }.value
            // Closed, or opened for another device, meanwhile.
            if deviceInfo?.id == id { deviceInfo?.apps = apps }
        }
    }

    nonisolated static func status(deviceID: String, bundleID: String, build: (url: URL, info: AppBundleInfo)?,
                                   installed: [ProvisioningProfile], now: Date = Date()) -> DeviceAppInfo.Status {
        guard let build else { return .noBuild }
        if build.url.isIPA { return .notUnpacked }
        if build.info.platform == .simulator { return .simulatorBuild }
        guard let profile = ProfileReader.readDirectly(build.url.appendingPathComponent(ProfileReader.fileName)) else { return .noProfile }
        let coverage = ProfileCoverage.of(profile, deviceID: deviceID, now: now)
        if case .missing = coverage,
           ProfileMatch.newerProfileName(including: deviceID, bundleID: bundleID, buildProfile: profile, installed: installed, now: now) != nil {
            return .coveredByNewProfile
        }
        return .profile(coverage)
    }

    // MARK: Checking IDs

    /// The name of a device Trident knows, connected or stored; IDs compare without case.
    func knownDeviceName(_ id: String) -> String? {
        let all = devices.map { (id: $0.id, name: $0.name) } + offlineKnownDevices
        return all.first { $0.id.caseInsensitiveCompare(id) == .orderedSame }?.name
    }

    /// What the chosen build's profile says about a device, in the words of the table and the info sheet.
    func currentProfileStatus(deviceID: String) -> DeviceAppInfo.Status {
        if isUnpacking && appURL == nil || profileReadID != nil { return .reading }
        if appInfo?.platform == .simulator { return .simulatorBuild }
        if newProfileName(including: deviceID) != nil { return .coveredByNewProfile }
        if let appProfile { return .profile(ProfileCoverage.of(appProfile, deviceID: deviceID)) }
        return appURL == nil ? .noBuild : .noProfile
    }

    /// What Trident says about one pasted entry: its form, the current app's profile, a known name.
    func notes(on entry: DeviceIDCheck) -> [String] {
        let known = knownDeviceName(entry.text).map(UIText.knownDevice)
        switch entry {
        case .notAnID: return [UIText.notAnID]
        case .otherID: return [UIText.otherID] + [known].compactMap { $0 }
        case .deviceID(let id):
            let profile = currentAppName.map { app in
                app + ": " + UIText.profileStatus(currentProfileStatus(deviceID: id)).text
            }
            return [UIText.isDeviceID, profile, known ?? UIText.unknownDevice].compactMap { $0 }
        }
    }
}
