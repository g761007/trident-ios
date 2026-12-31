//
//  UIText.swift
//  Trident
//
//  Interface text built in code (status line, header, counts, notifications), in one place.
//  English is the development language; zh-Hant lives in Resources/Localizable.xcstrings.
//  Log lines stay English and are not localized.
//

import Foundation

nonisolated enum UIText {
    /// "Test A, Test B and Test C" in the user's language.
    static func names(_ names: [String]) -> String {
        names.formatted(.list(type: .and))
    }

    // MARK: Status line (line 2). English messages stay about 45 characters or less with typical
    // names (design QA T48), so they fit at 900 pt; no sentence-final period.

    // Why Install is unavailable.

    static var noApp: String { String(localized: "Choose an app, then choose devices") }
    static func buildMissing(_ app: String) -> String { String(localized: "No build of \(app) found") }
    static var chooseAppAction: String { String(localized: "Choose .app or .ipa…") + " ⌘O" }
    static var buildUnreadable: String { String(localized: "Build still being written: wait a moment") }
    static func unpackingWait(_ file: String) -> String { String(localized: "Unpacking \(file): wait, or Cancel") }
    static func neverInstalled(_ app: String) -> String { String(localized: "\(app) not installed yet: check devices") }
    static var noneChecked: String { String(localized: "Check at least one device") }
    static func allOffline(_ names: String) -> String { String(localized: "\(names) not connected: connect to install") }
    static var allBlocked: String { String(localized: "No checked device can install: see the rows") }
    static var busyThisApp: String { String(localized: "Installing: wait, or Cancel All (⌘.)") }
    static func busyOtherApp(_ app: String) -> String { String(localized: "\(app) is installing: wait for it") }

    // The strip about an .ipa.

    static func unpacking(_ file: String, fraction: Double?) -> String {
        guard let fraction else { return String(localized: "Opening \(file)…") }
        return String(localized: "Unpacking \(file)… \(fraction.formatted(.percent.precision(.fractionLength(0))))")
    }
    static func ipaFailed(_ file: String, _ reason: String) -> String { String(localized: "Couldn't open \(file). \(reason)") }

    // Failures and skipped devices.

    /// One failed device, with the reason its row shows ("Test A is locked").
    static func failedOne(reason: String) -> String { String(localized: "\(reason): see the row, then Retry") }
    static func failed(_ names: String) -> String { String(localized: "\(names) failed: see the rows") }
    static func someOffline(_ names: String) -> String { String(localized: "\(names) not connected · will be skipped") }
    static func preflightSkipped(_ names: String) -> String { String(localized: "\(names) stopped by the preflight check") }
    /// Simulators checked while a device build is chosen (one kind of build per batch).
    static func needsSimulatorBuild(_ devices: [String]) -> String {
        if devices.count == 1 { return String(localized: "\(devices[0]) needs a simulator build") }
        return String(localized: "\(names(devices)) need a simulator build")
    }
    /// Phones checked while a simulator build is chosen.
    static func needsDeviceBuild(_ devices: [String]) -> String {
        if devices.count == 1 { return String(localized: "\(devices[0]) needs a device build") }
        return String(localized: "\(names(devices)) need a device build")
    }
    static var useSimulatorBuild: String { String(localized: "Use Simulator Build") }
    /// "Device build" / "Simulator build": the build kind icons in the sidebar and the build menu.
    static func buildKind(_ platform: BuildPlatform) -> String {
        platform == .simulator ? String(localized: "Simulator build") : String(localized: "Device build")
    }
    static var useDeviceBuild: String { String(localized: "Use Device Build") }

    // The build changed.

    static func retryNewBuild(new: String, old: String) -> String {
        String(localized: "New build \(new): Retry installs it, not \(old)")
    }
    static func overrideResumed(new: String, device: String) -> String {
        String(localized: "Build \(new): Install Anyway for \(device) ended")
    }
    /// Devices of a mixed batch still on the older build (AF07).
    static func mixedBuilds(stillOld: [String], old: String, new: String) -> String {
        if stillOld.count == 1 { return String(localized: "\(stillOld[0]) is on \(old): Install updates it to \(new)") }
        return String(localized: "\(names(stillOld)) are on \(old): Install updates them to \(new)")
    }

    // Information.

    static func justBuilt(_ build: String) -> String { String(localized: "Just built (\(build))") }
    static func newerBuildElsewhere(configuration: String, build: String) -> String {
        String(localized: "A newer \(configuration) build (\(build)) is available")
    }
    static var switchAction: String { String(localized: "Switch") }
    static func groupUsedForOtherApp(_ otherApp: String) -> String { String(localized: "Last used for \(otherApp)") }
    static func switchToAppAction(_ app: String) -> String { String(localized: "Switch to \(app)") }
    static func imported(groups: Int, apps: Int) -> String {
        let g = String(localized: "\(groups) groups"), a = String(localized: "\(apps) apps")
        return String(localized: "Imported from AppDeployX: \(g), \(a)")
    }

    // MARK: VoiceOver announcements (spec §6)

    static func announceSwitched(_ app: String, basis: String?) -> String {
        guard let basis else { return String(localized: "\(app), nothing checked") }
        return String(localized: "\(app), \(basis)")
    }
    static func announceBuild(_ build: String) -> String { String(localized: "Build is now \(build)") }
    static func announceResumed(_ device: String) -> String { String(localized: "Check resumed for \(device)") }

    // MARK: Empty ⌘ number (shown alone for about 4 seconds)

    static func emptySlot(_ slot: Int, removed: String) -> String {
        String(localized: "⌘\(slot) is empty (\(removed) removed) · no change")
    }
    static func unusedSlot(_ slot: Int) -> String {
        String(localized: "⌘\(slot) has no app · no change")
    }

    // MARK: Registering devices

    static func copyForApple(_ count: Int) -> String {
        count > 1 ? String(localized: "Copy for Apple Registration (\(count) Devices)") : String(localized: "Copy for Apple Registration")
    }
    static func exportForApple(_ count: Int) -> String {
        count > 1 ? String(localized: "Export for Apple Registration (\(count) Devices)…") : String(localized: "Export for Apple Registration…")
    }
    static var registerHint: String {
        String(localized: "Copies the device ID and opens Apple's registration page: paste it there. After registering, update the profile and build again.")
    }
    static var registerCopied: String {
        String(localized: "Device ID copied: paste it on the page. After registering, update the profile and build again.")
    }
    static func exportFailed(_ reason: String) -> String { String(localized: "Couldn't save the devices file: \(reason)") }

    // MARK: What a provisioning profile says about a device

    /// Only what is known: the profile includes it. Never that an install will work.
    static var coveredByNewProfile: String { String(localized: "A profile already includes this device: build again") }
    static func coveredByNewProfileDetail(_ name: String, isXcodeManaged: Bool) -> String {
        isXcodeManaged ? String(localized: "The provisioning profile “\(name)” on this Mac already includes this device. Build again in Xcode.")
            : String(localized: "The provisioning profile “\(name)” on this Mac already includes this device. Build again in Xcode; with manual signing, choose that profile first.")
    }

    static func profileStatus(_ status: DeviceAppInfo.Status) -> (text: String, isWarning: Bool) {
        func until(_ text: String, _ date: Date?) -> String {
            guard let date else { return text }
            return text + " · " + String(localized: "valid until \(date.formatted(date: .abbreviated, time: .omitted))")
        }
        switch status {
        case .profile(.includes(let date)): return (until(String(localized: "The provisioning profile includes this device"), date), false)
        case .profile(.allDevices(let date)): return (until(String(localized: "Enterprise provisioning profile: any device"), date), false)
        case .profile(.missing(let date)): return (until(String(localized: "The provisioning profile does not include this device"), date), true)
        case .profile(.expired(let date)): return (Preflight.expired(date), true)
        case .profile(.store): return (Preflight.forStore, true)
        case .coveredByNewProfile: return (coveredByNewProfile, true)
        case .reading: return (String(localized: "Reading the provisioning profile…"), false)
        case .noProfile: return (String(localized: "No readable provisioning profile"), false)
        case .simulatorBuild: return (buildKind(.simulator), false)
        case .notUnpacked: return (String(localized: "The .ipa is not unpacked: choose the app to see its profile"), false)
        case .noBuild: return (String(localized: "Build not found"), false)
        }
    }

    // MARK: Check Device IDs

    static var notAnID: String {
        String(localized: "Not a device ID: it has 40 digits and letters (0–9, A–F), or 8 and 16 with a hyphen between them")
    }
    static var otherID: String {
        String(localized: "Not the ID of an iPhone or iPad: simulators and Xcode's own identifiers look like this")
    }
    static var isDeviceID: String { String(localized: "Has the form of a device ID") }
    static func knownDevice(_ name: String) -> String { String(localized: "Known device: \(name)") }
    static var unknownDevice: String { String(localized: "Trident has not seen this device") }

    // MARK: Device table header

    /// The page title already names the app, so the header does not (design QA T48).
    static var basisLastBatch: String { String(localized: "From last batch") }
    static func basisMatchingGroup(_ group: String) -> String { String(localized: "(group \(group))") }
    static func basisGroup(_ group: String) -> String { String(localized: "Group \(group)") }
    static var basisEdited: String { String(localized: "Edited") }
    static var revertToLastBatch: String { String(localized: "Revert to last batch") }
    static var revertToGroup: String { String(localized: "Revert to the group") }

    /// Header counts when the app has no build: nothing can install (AF10).
    static func idleCountsNoBuild(connected: Int, checked: Int) -> String {
        String(localized: "\(connected) connected · \(checked) checked · no build, install disabled")
    }

    /// The app title's facts when its build is gone (AF10).
    static func lastSeenMeta(_ last: LastSeenBuild, now: Date = Date()) -> String {
        var parts = [last.versionText, last.configuration].compactMap { $0 }
        if let date = last.builtAt { parts.append(shortAgo(date, now: now)) }
        parts.append(String(localized: "path no longer exists"))
        return String(localized: "Last: \(parts.joined(separator: " · "))")
    }

    /// "16:45" today, else "2 wk ago" (abbreviated, so the sidebar stays narrow).
    static func shortAgo(_ date: Date, now: Date = Date()) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return date.formatted(date: .omitted, time: .shortened) }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.dateTimeStyle = .named
        return formatter.localizedString(for: date, relativeTo: now)
    }

    /// A build's time in the build menus: short for a build, the full date for an archive.
    static func buildDate(_ build: BuildCandidate) -> String {
        build.isArchive ? build.buildDate.formatted(date: .abbreviated, time: .shortened) : shortAgo(build.buildDate)
    }

    /// The sidebar row's second line: only the status when there is one, else version and time.
    static func sidebarSubtitle(versionText: String?, builtAt: Date?, hasBuild: Bool, installed: Bool,
                                now: Date = Date()) -> (text: String, isWarning: Bool) {
        if !hasBuild { return (String(localized: "Build not found"), true) }
        if !installed { return (String(localized: "Not installed yet"), false) }
        return ([versionText, builtAt.map { shortAgo($0, now: now) }].compactMap { $0 }.joined(separator: " · "), false)
    }

    static func idleCounts(_ c: TargetCounts.Idle) -> String {
        if c.skipped == 0 {
            return String(localized: "\(c.connected) connected · \(c.checked) checked: \(c.willInstall) will install")
        }
        return String(localized: "\(c.connected) connected · \(c.checked) checked: \(c.willInstall) will install · \(c.skipped) skipped")
    }
    static func batchCounts(_ c: TargetCounts.Batch) -> String {
        var parts = [String(localized: "\(c.installed) installed")]
        if c.failed > 0 { parts.append(String(localized: "\(c.failed) failed")) }
        if c.skipped > 0 { parts.append(String(localized: "\(c.skipped) skipped")) }
        if c.cancelled > 0 { parts.append(String(localized: "\(c.cancelled) cancelled")) }
        if c.installing > 0 { parts.append(String(localized: "\(c.installing) installing")) }
        if c.waiting > 0 { parts.append(String(localized: "\(c.waiting) waiting")) }
        return String(localized: "\(c.total) devices: \(parts.joined(separator: " · "))")
    }
    /// "Last batch: Lumen (317) · 2 devices: 2 installed · yesterday" (device count uses the plural rule).
    static func lastBatch(app: String, builds: String, devices: Int, installed: Int, when: String) -> String {
        let installedText = String(localized: "\(installed) installed")
        let counts = String(localized: "\(devices) devices: \(installedText)")
        return String(localized: "Last batch: \(app) (\(builds)) · \(counts) · \(when)")
    }
    /// A record imported from AppDeployX 1.2 has targets but no results.
    static func lastBatchImported(app: String, devices: Int) -> String {
        let count = String(localized: "\(devices) devices")
        return String(localized: "Last batch: \(app) · \(count) (from AppDeployX 1.2, no results)")
    }
    static func mixedBuildsTag(_ builds: [(build: String, count: Int)]) -> String {
        let list = builds.map { "\($0.build) ×\($0.count)" }.joined(separator: " · ")
        return String(localized: "Mixed builds: \(list)")
    }

    /// Notification: "Lumen 4.2.0 (318): 2/3 installed · 1 skipped".
    static func notification(app: String, _ c: TargetCounts.Batch) -> String {
        var text = String(localized: "\(app): \(c.installed)/\(c.total) installed")
        if c.failed > 0 { text += " · " + String(localized: "\(c.failed) failed") }
        if c.skipped > 0 { text += " · " + String(localized: "\(c.skipped) skipped") }
        if c.cancelled > 0 { text += " · " + String(localized: "\(c.cancelled) cancelled") }
        return text
    }
}
