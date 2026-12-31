//
//  UIFixtures.swift
//  Trident
//
//  Debug builds only: fake apps, devices and batches for checking the interface without a
//  phone (spec mockups AF01–AF15, plus SIM01: phones and simulators, ARC01 and ARC02: a newer
//  archive offered and chosen, IPA01–IPA04: unpacking an .ipa, one chosen, one that can't
//  install, one refused, DEV01–DEV04: devices missing from the profile, one that a new profile
//  includes, the device info, checking IDs). Launch with `-UIFixture AF05` and optionally
//  `-UIFixtureAppearance dark`. Uses a throwaway settings store; never lists devices,
//  scans builds or installs. Release builds do not contain this file's code.
//

#if DEBUG
import AppKit
import Foundation
import SwiftUI

enum UIFixtures {
    /// The fixture named by `-UIFixture <name>`, or nil.
    static func requested() -> AppState? {
        let args = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        guard let name = args["UIFixture"] as? String else { return nil }
        if (args["UIFixtureAppearance"] as? String) == "dark" {
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        } else {
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        }
        return make(name.uppercased())
    }

    private static var zh: Bool { Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true }
    private static func phone(_ letter: String) -> String { zh ? "測試機 \(letter)" : "Test \(letter)" }

    /// A fake UDID in the form of a real one, so the device menu has everything.
    private static func id(_ letter: String) -> String { "00000000-000000000000000\(letter)" }

    /// Fake device builds in a temporary folder: real Info.plist and signature times,
    /// so the build header, build menu and retry checks read them like real builds.
    private static let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("TridentUIFixtures")

    private static func makeApp(_ name: String, id: String, version: String, build: String,
                                config: String = "Debug", platform: BuildPlatform = .device, age: TimeInterval,
                                in folder: String? = nil) -> (URL, AppBundleInfo) {
        let url = root.appendingPathComponent((folder ?? "\(name)-\(config)/Build/Products/\(config)\(platform.folderSuffix)") + "/\(name).app")
        let fm = FileManager.default
        try? fm.removeItem(at: url)
        try? fm.createDirectory(at: url.appendingPathComponent("_CodeSignature"), withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": id, "CFBundleName": name, "CFBundleDisplayName": name,
                                    "CFBundleShortVersionString": version, "CFBundleVersion": build,
                                    "MinimumOSVersion": "18.0", "UIDeviceFamily": [1],
                                    "DTPlatformName": platform == .simulator ? "iphonesimulator" : "iphoneos"]
        try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Info.plist"))
        let signature = url.appendingPathComponent("_CodeSignature/CodeResources")
        try? Data().write(to: signature)
        let date = Date().addingTimeInterval(-age)
        try? fm.setAttributes([.modificationDate: date], ofItemAtPath: signature.path)
        try? fm.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return (url, (try? AppBundleInfo.read(appURL: url)) ?? AppBundleInfo(bundleIdentifier: id, displayName: name))
    }

    private static func device(_ letter: String, os: String, wifi: Bool = false) -> Device {
        var d = Device(id: id(letter), name: phone(letter), osVersion: os, connection: wifi ? .wifi : .usb,
                       backend: .devicectl, kind: .iPhone)
        d.model = ["A": "iPhone 17 Pro", "B": "iPhone 16", "C": "iPhone 15 Pro", "D": "iPhone XS"][letter]
        return d
    }

    private static func simulator(_ model: String, id: String, os: String) -> Device {
        var d = Device(id: id, name: model, osVersion: os, connection: .simulator, backend: .simctl, kind: .iPhone)
        d.model = model
        return d
    }

    private static func result(_ letter: String, _ outcome: DeviceOutcome, build: String, ago: TimeInterval) -> DeviceResult {
        DeviceResult(deviceID: id(letter), deviceName: phone(letter), outcome: outcome, buildNumber: build,
                     at: Date().addingTimeInterval(-ago))
    }

    static func make(_ name: String) -> AppState {
        let state = AppState(settings: .temporary(), loadSettings: false)
        state.isFixture = true
        let day: TimeInterval = 86_400
        let lumen = makeApp("Lumen", id: "com.example.lumen", version: "4.2.0", build: name == "AF06" || name == "AF07" || name == "AF08" ? "319" : "318", age: 120)
        let tidepool = makeApp("Tidepool", id: "com.example.tidepool", version: "2.7", build: "91", age: day)
        let orbit = makeApp("Orbit Notes", id: "com.example.orbit", version: "1.0", build: "7", age: 14 * day)
        let quill = makeApp("Quill", id: "com.example.quill", version: "0.3", build: "12", age: 3 * day)
        let apps = [lumen, tidepool, orbit, quill]
        state.recentBuilds = apps.map { BuildCandidate(appURL: $0.0, info: $0.1, buildDate: $0.1.buildDate ?? Date(),
                                                       configuration: "Debug", projectName: $0.1.displayName ?? "") }
        if name != "AF11" {
            for (url, info) in apps {
                state.roster.add(bundleID: info.bundleIdentifier, displayName: info.displayName ?? "", path: url.path, now: Date())
            }
        }
        let a = device("A", os: "26.2"), b = device("B", os: "27.1"), c = device("C", os: "26.5", wifi: true)
        let d = device("D", os: "17.5")
        state.devices = [a, b, c]
        state.groups = [DeviceGroup(name: "Lumen QA", members: [.init(id: a.id, name: a.name), .init(id: b.id, name: b.name)],
                                    bundleIDs: ["com.example.lumen"]),
                        DeviceGroup(name: "Tidepool QA", members: [.init(id: c.id, name: c.name), .init(id: id("D"), name: phone("D"))],
                                    bundleIDs: ["com.example.tidepool"])]
        state.records["com.example.lumen"] = AppBatchRecord(bundleID: "com.example.lumen", startedAt: Date().addingTimeInterval(-day),
            results: [result("A", .installed, build: "317", ago: day), result("B", .installed, build: "317", ago: day)])
        state.records["com.example.tidepool"] = AppBatchRecord(bundleID: "com.example.tidepool", startedAt: Date().addingTimeInterval(-day),
            results: [result("C", .installed, build: "91", ago: day), result("D", .installed, build: "91", ago: day)])
        state.records["com.example.orbit"] = AppBatchRecord(bundleID: "com.example.orbit", startedAt: Date().addingTimeInterval(-14 * day),
            results: [result("A", .installed, build: "7", ago: 14 * day)])
        state.history = [id("A"): ["com.example.lumen": result("A", .installed, build: "317", ago: day)],
                         id("B"): ["com.example.lumen": result("B", .installed, build: "317", ago: day)],
                         id("C"): ["com.example.tidepool": result("C", .installed, build: "91", ago: day)],
                         id("D"): ["com.example.tidepool": result("D", .installed, build: "91", ago: day)]]
        state.launchAfterInstall = true
        let lumenID = "com.example.lumen"
        switch name {
        case "AF01":
            state.switchApp(to: lumenID)
        case "AF02":
            state.switchApp(to: lumenID)
            state.isLogShown = true
        case "AF03":
            state.switchApp(to: lumenID)
            state.isLogShown = true
            state.batchBundleID = lumenID
            state.batch = BatchRun(appURL: lumen.0, app: lumen.1, startedAt: Date().addingTimeInterval(-24), jobs: [
                DeviceJob(device: a, state: .active(.installing(device: a.name, startedAt: Date().addingTimeInterval(-21)))),
                DeviceJob(device: b, state: .active(.succeeded(device: b.name, at: Date().addingTimeInterval(-5), launch: .launched))),
            ])
        case "AF04":
            // ⌘2: the checks became Tidepool's last batch; D is not connected.
            state.switchApp(to: "com.example.tidepool")
        case "AF05":
            state.devices = [a, b, d]
            state.switchApp(to: lumenID)
            state.selection = TargetSelection(checked: [a.id, b.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
            state.batchBundleID = lumenID
            state.batch = BatchRun(appURL: lumen.0, app: lumen.1, startedAt: Date().addingTimeInterval(-30), jobs: [
                DeviceJob(device: a, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: a, raw: ""),
                                                           at: Date().addingTimeInterval(-10)))),
                DeviceJob(device: b, state: .active(.succeeded(device: b.name, at: Date().addingTimeInterval(-11), launch: .notRequested))),
                DeviceJob(device: d, state: .skipped(reason: Preflight.problem(device: d, app: lumen.1) ?? "", canOverride: true)),
            ])
            state.fixturePreflightDeviceID = d.id
        case "AF06", "AF07":
            state.devices = [a, b, d]
            state.switchApp(to: lumenID)
            var old = lumen.1
            old.build = "318"
            old.buildDate = Date().addingTimeInterval(-600)
            state.batchBundleID = lumenID
            state.selection = TargetSelection(checked: [a.id, b.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
            if name == "AF06" {
                state.batch = BatchRun(appURL: lumen.0, app: old, startedAt: Date().addingTimeInterval(-600), jobs: [
                    DeviceJob(device: a, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: a, raw: ""),
                                                               at: Date().addingTimeInterval(-590)))),
                    DeviceJob(device: b, state: .active(.succeeded(device: b.name, at: Date().addingTimeInterval(-581), launch: .notRequested))),
                    DeviceJob(device: d, state: .skipped(reason: Preflight.problem(device: d, app: lumen.1) ?? "", canOverride: true)),
                ])
            } else {
                // Built the same way the app does it: AF06's batch, retry of A onto 319 (S5).
                state.isLogShown = true
                state.records[lumenID] = AppBatchRecord(bundleID: lumenID, startedAt: Date().addingTimeInterval(-600), results: [
                    result("A", .installed, build: "319", ago: 20), result("B", .installed, build: "318", ago: 581)])
                let before = BatchRun(appURL: lumen.0, app: old, startedAt: Date().addingTimeInterval(-600), jobs: [
                    DeviceJob(device: a, state: .active(.failed(ErrorTranslator.make(.deviceLocked, device: a, raw: ""),
                                                               at: Date().addingTimeInterval(-590)))),
                    DeviceJob(device: b, state: .active(.succeeded(device: b.name, at: Date().addingTimeInterval(-581), launch: .notRequested))),
                    DeviceJob(device: d, state: .skipped(reason: Preflight.problem(device: d, app: lumen.1) ?? "", canOverride: true)),
                ])
                var retried = BatchRun(appURL: lumen.0, app: lumen.1, startedAt: Date().addingTimeInterval(-40),
                                       jobs: before.jobsForNewBuildRetry([a.id]))
                retried[a.id]?.state = .active(.succeeded(device: a.name, at: Date().addingTimeInterval(-20), launch: .notRequested))
                state.batch = retried
            }
        case "AF08":
            state.devices = [a, b, d]
            state.switchApp(to: lumenID)
            state.isLogShown = true
            state.selection = TargetSelection(checked: [a.id, b.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
            var old = BuildIdentity(appURL: lumen.0, info: lumen.1)
            old.buildNumber = "318"
            old.buildDate = Date().addingTimeInterval(-900)
            state.overrides = [InstallOverride(deviceID: d.id, bundleID: lumenID, build: old)]
        case "AF09":
            state.switchApp(to: "com.example.quill")
        case "AF10":
            state.switchApp(to: "com.example.orbit")
            state.appURL = nil
            try? FileManager.default.removeItem(at: orbit.0)
            state.recentBuilds.removeAll { $0.info.bundleIdentifier == "com.example.orbit" }
            state.roster.setLastSeen(LastSeenBuild(versionText: "1.0 (7)", configuration: "Debug", builtAt: Date().addingTimeInterval(-14 * day)),
                                     for: "com.example.orbit")
        case "AF11":
            state.devices = []
            state.records = [:]
            state.history = [:]
            state.groups = []
            state.isRefreshing = true
            state.toolsMissing = true
        case "AF13":
            state.devices = [a, b, c]
            state.switchApp(to: lumenID)
            if let group = state.groups.last { state.applyGroup(group) }
        case "AF14":
            state.switchApp(to: lumenID)
            state.removeApp("com.example.orbit")
            state.showTransient(StatusLine.emptySlotItem(slot: 3, resolution: state.roster.resolve(slot: 3)), seconds: 3600)
        case "SIM01":
            // Orbit Notes with a simulator build chosen: two simulators from its last batch are
            // checked, the phones are grey and offer "Use Device Build". Orbit has both kinds.
            let orbitSim = makeApp("Orbit Notes", id: "com.example.orbit", version: "1.0", build: "8",
                                   platform: .simulator, age: 240)
            state.recentBuilds.insert(BuildCandidate(appURL: orbitSim.0, info: orbitSim.1, buildDate: orbitSim.1.buildDate ?? Date(),
                                                     configuration: "Debug", projectName: "Orbit Notes"), at: 0)
            let s1 = simulator("iPhone 17 Pro", id: "fixture-S1", os: "27.2")
            let s2 = simulator("iPhone Air", id: "fixture-S2", os: "27.2")
            state.devices = [a, b, c, s1, s2]
            let simResults = [DeviceResult(deviceID: s1.id, deviceName: s1.name, outcome: .installed, buildNumber: "7", at: Date().addingTimeInterval(-day)),
                              DeviceResult(deviceID: s2.id, deviceName: s2.name, outcome: .installed, buildNumber: "7", at: Date().addingTimeInterval(-day))]
            state.records["com.example.orbit"] = AppBatchRecord(bundleID: "com.example.orbit", startedAt: Date().addingTimeInterval(-day),
                                                                results: simResults)
            state.history[s1.id] = ["com.example.orbit": simResults[0]]
            state.history[s2.id] = ["com.example.orbit": simResults[1]]
            state.switchApp(to: "com.example.orbit")
            state.appURL = orbitSim.0
        case "ARC01", "ARC02":
            // The archive that was exported is newer than the Debug build in DerivedData.
            let archive = makeApp("Lumen", id: lumenID, version: "4.2.0", build: "320", age: 60,
                                  in: "Archives/2026-01-02/Lumen.xcarchive/Products/Applications")
            state.recentBuilds.insert(BuildCandidate(appURL: archive.0, info: archive.1, buildDate: archive.1.buildDate ?? Date(),
                                                     configuration: ArchiveScanner.configurationName, projectName: "Lumen"), at: 0)
            state.switchApp(to: lumenID)
            if name == "ARC02" { state.appURL = archive.0 }
        case "IPA01", "IPA04":
            state.switchApp(to: lumenID)
            state.ipaStatus = name == "IPA01" ? .unpacking(name: "Lumen.ipa", fraction: 0.42)
                : .failed(name: "Lumen.ipa", message: IPAError.unsafeLink("Payload/Lumen.app/Data").message)
        case "IPA02", "IPA03":
            let app = makeApp("Lumen", id: lumenID, version: "4.2.0", build: "320", age: 60, in: "session-fixture/ipa-fixture/Payload")
            state.switchApp(to: lumenID)
            state.appURL = app.0
            state.appProfile = ProvisioningProfile(provisionedDevices: name == "IPA02" ? [a.id.uppercased(), b.id.uppercased()] : nil)
            if name == "IPA03" { state.fixturePreflightDeviceID = a.id }
        case "DEV01", "DEV02":
            // Only A is in the build's profile; D is checked and not connected.
            func profile(_ letters: [String], age: Double = 30) -> ProvisioningProfile {
                ProvisioningProfile(name: "iOS Team Provisioning Profile: \(lumenID)", provisionedDevices: Set(letters.map { id($0) }),
                                    expirationDate: Date().addingTimeInterval(90 * day), teams: ["TEAMID0000"], appID: "PREFIX0000.\(lumenID)",
                                    isDevelopment: true, isXcodeManaged: true, creationDate: Date().addingTimeInterval(-age * day))
            }
            state.switchApp(to: lumenID)
            state.selection = TargetSelection(checked: [a.id, b.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
            state.appProfile = profile(["A"])
            if name == "DEV02" { state.installedProfiles = [profile(["A", "B"], age: 0)] }
            state.fixturePreflightDeviceID = b.id
        case "DEV03":
            func embed(_ app: (URL, AppBundleInfo), days: Double, _ extra: [String: Any]) {
                var plist = extra
                plist["ExpirationDate"] = Date().addingTimeInterval(days * day)
                try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                    .write(to: app.0.appendingPathComponent(ProfileReader.fileName))
            }
            embed(lumen, days: 90, ["ProvisionedDevices": [a.id, b.id]])
            embed(tidepool, days: 200, ["ProvisionedDevices": [c.id]])
            embed(orbit, days: 300, ["ProvisionsAllDevices": true])
            embed(quill, days: -3, ["ProvisionedDevices": [a.id]])
            state.switchApp(to: lumenID)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { state.showDeviceInfo(a.id) }
        case "DEV04":
            state.switchApp(to: lumenID)
            state.appProfile = ProvisioningProfile(provisionedDevices: [a.id], expirationDate: Date().addingTimeInterval(90 * day))
            state.fixtureIDText = "\(a.name): \(a.id)\n00000000-000000000000000E\n00000000-0000-0000-0000-00000000000F\n00000000-0000"
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { state.isCheckingIDs = true }
        case "AF15":
            state.devices = [a, b, c, d]
            state.switchApp(to: lumenID)
            state.selection = TargetSelection(checked: [a.id, b.id, c.id, d.id], basis: .lastBatch(matchingGroupID: nil), isEdited: true)
            state.sidebarVisibility = .detailOnly
            state.isLogShown = true
        default:
            state.switchApp(to: lumenID)
        }
        // Set last, so the log shows no local paths from setting up the fixture. AF07, AF08 and
        // AF15 get a log that matches what their page shows; the others keep the 318 batch.
        func t(_ ago: TimeInterval) -> String {
            Date().addingTimeInterval(-ago).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))
        }
        func line(_ text: String, _ device: Device? = nil) -> [LogLine] {
            LogLine.lines(text, deviceID: device?.id, deviceName: device?.name)
        }
        switch name {
        case "AF07":
            state.setLogLines(line("\(t(600)) === Batch install: 2 of 3 device(s), up to 3 at once ===")
                + line("\(t(600)) App: Lumen.app (4.2.0 (318))")
                + line("\(t(600)) Skipped: Needs iOS 18.0; Test D has iOS 17.5.", d)
                + line("\(t(590)) === Install failed ===", a)
                + line("\(t(581)) === Install succeeded ===", b)
                + line("\(t(40)) === Retry with the new build (319): 1 device(s) ===")
                + line("\(t(20)) === Install succeeded ===", a))
        case "AF08":
            state.setLogLines(line("\(t(130)) The build on disk changed: now (319).")
                + line("\(t(130)) Install Anyway for \(d.name) was for an older build; the check is back on."))
        case "AF15":
            state.setLogLines(line("\(t(300)) === Refresh devices ===") + line("\(t(299)) Found 4 device(s).")
                + line("\(t(120)) Switched to Lumen: Lumen.app (4.2.0 (318))"))
        default:
            state.setLogLines(LogLine.lines("""
                11:59:02 === Batch install: 2 of 2 device(s), up to 3 at once ===
                11:59:02 App: Lumen.app (4.2.0 (318))
                """, deviceID: nil, deviceName: nil)
                + LogLine.lines("11:59:02 === Install via devicectl, USB ===", deviceID: a.id, deviceName: a.name)
                + LogLine.lines("11:59:21 === Install succeeded, app launched ===", deviceID: b.id, deviceName: b.name))
        }
        return state
    }
}
#endif
