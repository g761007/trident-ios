//
//  AppState.swift
//  Trident
//
//  Created by Daniel Hsieh on 2025/11/19.
//

import SwiftUI
import Combine
import AppKit

/// The log lines, apart from AppState so that a new line redraws the log and not the whole page.
final class LogStore: ObservableObject {
    @Published private(set) var lines: [LogLine] = []
    /// The number of the first line. A line keeps its number for good, so a view can tell which
    /// lines are gone and which are new; cleared lines count as gone.
    private(set) var firstNumber = 0
    // Maximum number of log lines kept
    private let maxLogLines = 2000

    func append(_ new: [LogLine]) {
        firstNumber += max(0, lines.count + new.count - maxLogLines)
        // Keep only the last maxLogLines lines to prevent unlimited growth
        lines = LogLine.appending(new, to: lines, limit: maxLogLines)
    }

    func replace(with new: [LogLine]) {
        firstNumber += lines.count
        lines = new
    }
}

/// The app's observable object: stored state, persistence, devices and the log (see `LogStore`).
/// Behaviour lives in the extensions (+Apps, +Batch, +Groups, +Builds, +Status).
class AppState: ObservableObject {
    /// Persistent settings: UserDefaults.standard in the app, a throwaway suite in tests.
    let settings: SettingsStore
    var defaults: UserDefaults { settings.defaults }

    // MARK: Devices

    @Published var devices: [Device] = []
    @Published var isRefreshing: Bool = false
    /// Simulators only are being listed again (the app came to the front).
    var isRefreshingSimulators = false
    /// No install tool was found at the last refresh (no devicectl and no ios-deploy).
    @Published var toolsMissing = false

    // MARK: Apps (spec §3.1–3.2)

    /// Sidebar apps with fixed ⌘ numbers.
    @Published var roster = AppRoster() {
        didSet { defaults.set(roster.encoded(), forKey: SettingsMigration.rosterKey) }
    }
    /// Each app's last batch, by bundle id.
    @Published var records: [String: AppBatchRecord] = [:] {
        didSet { defaults.set(AppBatchRecord.encodeAll(records), forKey: SettingsMigration.recordsKey) }
    }
    /// What Trident last installed on each device, per app: device id → bundle id → result.
    /// Feeds the "On device" column. Only Trident's own installs, never read from the device.
    @Published var history: [String: [String: DeviceResult]] = [:] {
        didSet { defaults.set(try? JSONEncoder().encode(history), forKey: Self.historyKey) }
    }
    /// The app whose page is shown.
    @Published var currentBundleID: String? {
        didSet { defaults.set(currentBundleID, forKey: Self.currentAppKey) }
    }
    /// The chosen build of the current app.
    @Published var appURL: URL? {
        didSet {
            defaults.set(sourceURL?.path, forKey: Self.lastAppPathKey)
            appInfo = appURL.flatMap { try? AppBundleInfo.read(appURL: $0) }
            loadProfile()
            releaseUnpackedApps()
        }
    }
    /// Info.plist values of the chosen build, or nil when unreadable.
    @Published var appInfo: AppBundleInfo? {
        didSet {
            guard let appInfo, let appURL, roster.entry(appInfo.bundleIdentifier) != nil else { return }
            roster.setLastSeen(LastSeenBuild(versionText: appInfo.versionText, configuration: LastSeenBuild.configuration(of: appURL),
                                             builtAt: appInfo.buildDate), for: appInfo.bundleIdentifier)
        }
    }
    /// The chosen build's embedded provisioning profile, or nil (no profile, or still loading).
    @Published var appProfile: ProvisioningProfile?
    /// The read of `appProfile` still running, if any; the result of any other read is thrown away.
    @Published var profileReadID: UUID?
    /// Replaced in tests.
    var readProfile: @Sendable (URL) async -> ProvisioningProfile? = { await ProfileReader.read(appURL: $0) }

    /// The profiles Xcode keeps on this Mac, for the hint that one now includes a device
    /// (see AppState+DeviceInfo).
    @Published var installedProfiles: [ProvisioningProfile] = []
    var installedProfileLibrary: InstalledProfiles
    /// The open info sheet.
    @Published var deviceInfo: DeviceInfo?
    /// The "Check Device IDs" sheet is open.
    @Published var isCheckingIDs = false

    // MARK: .ipa files (see AppState+IPA)

    let unpackStore: UnpackStore
    /// The strip above the page: unpacking, or why an .ipa was not opened.
    @Published var ipaStatus: IPAStatus?
    /// The unpacked app on the page, when it came from an .ipa.
    var unpackedIPA: UnpackedIPA?
    var unpackTask: Task<Void, Never>?
    /// The request being unpacked; a result of any other request is thrown away.
    @Published var unpackID: UUID?
    var unpackStamp: IPAStamp?
    /// An .ipa that could not be opened or was cancelled: not tried again by itself.
    var refusedIPA: IPAStamp?

    // MARK: Targets

    /// Checked devices of the current app and where they came from.
    @Published var selection = TargetSelection(checked: [], basis: .none) {
        didSet { defaults.set(Array(selection.checked).sorted(), forKey: "CheckedDeviceIDs") }
    }
    var checkedDeviceIDs: Set<String> { selection.checked }
    /// "Install Anyway" per device × app × build; memory only.
    @Published var overrides: Set<InstallOverride> = []
    /// The chosen group was last used for another app: offer that app (never switch by itself).
    @Published var groupOtherApp: String?
    @Published var launchAfterInstall: Bool = false {
        didSet { defaults.set(launchAfterInstall, forKey: "LaunchAfterInstall") }
    }
    /// Named device groups; each remembers the apps it was used for.
    @Published var groups: [DeviceGroup] = [] {
        didSet { defaults.set(try? JSONEncoder().encode(groups), forKey: "DeviceGroups") }
    }

    // MARK: Builds

    /// The newest device builds in DerivedData (and added folders), a few per bundle id, newest first.
    @Published var recentBuilds: [BuildCandidate] = []
    /// Extra folders searched for builds, besides DerivedData.
    @Published var extraBuildFolders: [String] = [] {
        didSet {
            defaults.set(extraBuildFolders, forKey: "BuildSearchFolders")
            watchBuildFolders()
        }
    }
    var isBuildRescanScheduled = false
    /// Builds made after this moment join the sidebar by themselves.
    let launchedAt = Date()
    lazy var buildWatcher = BuildWatcher { [weak self] in self?.rescanBuilds() }

    // MARK: Batch

    /// The current or last batch of this session.
    @Published var batch: BatchRun?
    /// The app the batch installs; results show on that app's page only (S4).
    @Published var batchBundleID: String?
    /// Checked devices that were not connected when the batch started (counted as skipped).
    var batchOfflineIDs: [String] = []
    /// How the batch's results go into the app's record when it ends.
    var batchMergesIntoRecord = false
    var isInstalling: Bool { batch?.isBusy ?? false }
    /// Called when a batch ends (the updater waits for it before relaunching).
    var onBatchIdle: (() -> Void)?

    // MARK: Status line

    /// The empty-⌘ message, shown alone for about 4 seconds.
    @Published var transientStatus: StatusItem?
    var transientTask: Task<Void, Never>?
    /// "Imported from AppDeployX: …", shown until the first batch.
    @Published var importNotice: (groups: Int, apps: Int)?

    // MARK: Log

    let logStore = LogStore()
    /// Show only this device's log lines; nil shows everything.
    @Published var logFilterDeviceID: String?
    var visibleLogText: String { LogLine.render(logStore.lines, deviceID: logFilterDeviceID) }
    /// A device the table should scroll to (clicked in the sidebar).
    @Published var scrollTargetDeviceID: String?
    /// Asks the sidebar to take keyboard focus (⌘K).
    @Published var sidebarFocusRequest = 0
    /// Asks the window to show the .app chooser (⌘O, "Choose .app or .ipa…" on the status line).
    @Published var chooseAppRequest = 0
    @Published var sidebarVisibility: NavigationSplitViewVisibility = .all
    @Published var isLogShown = false {
        didSet { defaults.set(isLogShown, forKey: "LogDrawerShown") }
    }
    @Published var logHeight: CGFloat = 128 {
        didSet { defaults.set(Double(logHeight), forKey: "LogDrawerHeight") }
    }
    // MARK: Registering devices (see AppState+Registration); replaced in tests

    var pasteboard = NSPasteboard.general
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Asks where to save the devices file; nil when cancelled.
    var chooseExportURL: @MainActor () -> URL? = { AppState.askForExportURL() }

    /// Debug UI fixture mode: no device listing, no build scan.
    var isFixture = false
    /// UI fixture: the device whose preflight popover opens by itself.
    var fixturePreflightDeviceID: String?
    /// UI fixture: the text in the "Check Device IDs" sheet.
    var fixtureIDText = ""

    // Queue & buffer for handling logs
    private let logQueue = DispatchQueue(label: "Trident.logQueue")
    private var pendingLog: [LogLine] = []
    private var isFlushScheduled: Bool = false

    let devicectl = DevicectlBackend()
    let iosDeploy = IOSDeployBackend()
    let simctl = SimctlBackend()
    lazy var engine: BatchEngine = makeEngine()

    static let lastAppPathKey = "LastAppBundlePath"
    static let currentAppKey = "CurrentAppBundleID"
    static let historyKey = "InstallHistory"

    private func makeEngine() -> BatchEngine {
        let devicectl = devicectl
        let iosDeploy = iosDeploy
        let simctl = simctl
        let engine = BatchEngine(
            backendFor: { device in
                switch device.backend {
                case .devicectl: return devicectl
                case .simctl: return simctl
                case .iosDeploy: return iosDeploy
                }
            },
            logFor: { [weak self] device in
                guard let self else { return { _ in } }
                return self.logSink(for: device)
            }
        )
        engine.onChange = { [weak self] batch in self?.batch = batch }
        engine.onFinish = { [weak self] batch in self?.batchFinished(batch) }
        return engine
    }

    // MARK: - Init

    /// - Parameters:
    ///   - settings: nil chooses the standard defaults in the app and a throwaway store when
    ///     the app hosts the unit tests.
    ///   - loadSettings: false starts empty (UI fixtures fill the state themselves).
    init(settings: SettingsStore? = nil, loadSettings: Bool = true) {
        let settings = settings ?? (SettingsStore.isTestHost ? .temporary() : .standard)
        self.settings = settings
        // A throwaway store keeps its unpacked apps next to its settings file.
        unpackStore = UnpackStore(root: settings.suiteName.map { URL(fileURLWithPath: $0 + "-unpacked", isDirectory: true) }
                                  ?? UnpackStore.defaultRoot)
        // Never the real profiles in tests and UI fixtures.
        installedProfileLibrary = InstalledProfiles(folders: settings.suiteName == nil ? InstalledProfiles.xcodeFolders : [])
        guard loadSettings else { return }
        let importReport = settings.suiteName == nil
            ? LegacyImport.run(legacy: LegacyImport.readLegacyDomain(named: Self.legacyDomainName), into: settings.defaults)
            : nil
        let defaults = settings.defaults
        groups = GroupRules.decode(defaults.data(forKey: "DeviceGroups"))
        let migration = SettingsMigration.run(
            defaults: defaults,
            builds: { BuildScanner.scan(roots: BuildScanner.derivedDataRoots()
                        + (defaults.stringArray(forKey: "BuildSearchFolders") ?? []).map { URL(fileURLWithPath: $0, isDirectory: true) },
                        now: Date()).builds },
            readInfo: { try? AppBundleInfo.read(appURL: URL(fileURLWithPath: $0)) },
            now: Date())
        launchAfterInstall = defaults.bool(forKey: "LaunchAfterInstall")
        isLogShown = defaults.bool(forKey: "LogDrawerShown")
        if defaults.double(forKey: "LogDrawerHeight") > 0 { logHeight = min(260, max(96, defaults.double(forKey: "LogDrawerHeight"))) }
        extraBuildFolders = defaults.stringArray(forKey: "BuildSearchFolders") ?? []
        roster = AppRoster.decode(defaults.data(forKey: SettingsMigration.rosterKey)) ?? AppRoster()
        records = AppBatchRecord.decodeAll(defaults.data(forKey: SettingsMigration.recordsKey))
        history = (defaults.data(forKey: Self.historyKey)).flatMap {
            try? JSONDecoder().decode([String: [String: DeviceResult]].self, from: $0)
        } ?? [:]
        if let importReport { logImport(importReport) }
        if let migration, importReport?.copied.isEmpty == false {
            importNotice = (importReport?.groupCount ?? 0, migration.roster.entries.count)
            appendLog("Moved AppDeployX 1.2 settings to \(migration.roster.entries.count) app(s) in the sidebar.")
        }
        restoreCurrentApp(migratedBundleID: migration?.currentBundleID)
    }

    /// The AppDeployX 1.2 domain to import from. Debug builds accept `-LegacyImportDomain <name>`
    /// so the import can be tried on a test domain instead of the real one.
    private static var legacyDomainName: String {
        #if DEBUG
        if let name = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["LegacyImportDomain"] as? String {
            return name
        }
        #endif
        return LegacyImport.legacyDomain
    }

    private func logImport(_ report: LegacyImport.Report) {
        if !report.copied.isEmpty {
            appendLog("Imported AppDeployX 1.2 settings: \(report.copied.joined(separator: ", ")) (\(report.groupCount) group(s)).")
        }
        if !report.rejected.isEmpty {
            appendLog("Did not import unreadable AppDeployX 1.2 settings: \(report.rejected.joined(separator: ", ")).")
        }
    }

    /// Reopens the app shown last, with the checks saved for it.
    private func restoreCurrentApp(migratedBundleID: String?) {
        let saved = defaults.string(forKey: Self.currentAppKey) ?? migratedBundleID
        guard let bundleID = saved, let entry = roster.entry(bundleID) else { return }
        currentBundleID = bundleID
        if let path = entry.preferredPath, FileManager.default.fileExists(atPath: path) {
            useBuild(URL(fileURLWithPath: path), source: "last app")
        }
        let checked = Set(defaults.stringArray(forKey: "CheckedDeviceIDs") ?? [])
        selection = TargetRules.restore(checked: checked, bundleID: bundleID, records: records, groups: groups)
    }

    // MARK: - Log

    func appendLog(_ text: String, device: Device? = nil) {
        // UI fixtures show a fixed log (and never local paths).
        guard !isFixture else { return }
        let lines = LogLine.lines(text, deviceID: device?.id, deviceName: device?.logName)
        logQueue.async { [weak self] in
            guard let self = self else { return }
            self.pendingLog += lines

            // Schedule flush if not already scheduled
            if !self.isFlushScheduled {
                self.isFlushScheduled = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    self?.flushPendingLog()
                }
            }
        }
    }

    private func flushPendingLog() {
        logQueue.async { [weak self] in
            guard let self = self else { return }
            let chunk = self.pendingLog
            self.pendingLog = []
            self.isFlushScheduled = false

            guard !chunk.isEmpty else { return }

            DispatchQueue.main.async {
                self.logStore.append(chunk)
            }
        }
    }

    func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(visibleLogText, forType: .string)
    }

    func clearLog() {
        logQueue.async { [weak self] in
            guard let self = self else { return }
            self.pendingLog = []
            self.isFlushScheduled = false
        }
        DispatchQueue.main.async {
            self.logStore.replace(with: [])
        }
    }

    /// Log lines shown directly (UI fixtures).
    func setLogLines(_ lines: [LogLine]) {
        logStore.replace(with: lines)
    }

    // MARK: - Refresh Devices

    /// Hidden override: `defaults write io.github.g761007.trident-ios ForceBackend ios-deploy|devicectl`
    private let forceBackendKey = "ForceBackend"

    /// Log callback safe to call from any thread.
    var logSink: LogSink {
        { @Sendable [weak self] text in
            DispatchQueue.main.async { self?.appendLog(text) }
        }
    }

    /// Log callback for one device: lines are prefixed with its name and can be filtered.
    func logSink(for device: Device) -> LogSink {
        { @Sendable [weak self] text in
            DispatchQueue.main.async { self?.appendLog(text, device: device) }
        }
    }

    func refreshDevices() {
        guard !isRefreshing, !isInstalling else { return }
        isRefreshing = true
        appendLog("=== Refresh devices ===")

        let devicectl = devicectl
        let iosDeploy = iosDeploy
        let simctl = simctl
        let force = BackendSelector.forcedBackend(defaults.string(forKey: forceBackendKey))
        if let force {
            appendLog("ForceBackend override active: \(force.displayName)")
        }

        Task {
            defer { isRefreshing = false }
            // Listed even when ios-deploy is forced, so Wi-Fi devices can be shown as blocked.
            async let devicectlList = list(devicectl, skip: false)
            async let iosDeployList = list(iosDeploy, skip: force == .devicectl)
            async let simctlList = list(simctl, skip: false)
            let (fromDevicectl, fromIOSDeploy, fromSimctl) = await (devicectlList, iosDeployList, simctlList)

            let hasDevicectl = await devicectl.isAvailable()
            toolsMissing = fromDevicectl == nil && fromIOSDeploy == nil && !hasDevicectl
            if fromDevicectl == nil && fromIOSDeploy == nil {
                appendLog("ERROR: No usable install tool. Install Xcode (recommended, provides devicectl) or run: brew install ios-deploy")
            }
            // Checks are never changed by a refresh (1.3: nothing is checked automatically).
            devices = BackendSelector.merge(devicectl: fromDevicectl, iosDeploy: fromIOSDeploy,
                                            simulators: fromSimctl ?? [], force: force)

            if devices.isEmpty {
                appendLog("No physical devices found.")
            } else {
                appendLog("Found \(devices.count) device(s).")
                for device in devices {
                    appendLog("  \(device.name) · iOS \(device.osVersion) · \(device.connection.displayName) · \(device.backend.displayName)")
                }
            }
        }
    }

    /// Lists booted simulators again, leaving physical devices as they are (when Trident comes to
    /// the front: a simulator started in Xcode shows up without a full refresh). Quiet unless
    /// the list changed.
    func refreshSimulators() {
        guard !isRefreshing, !isRefreshingSimulators, !isInstalling else { return }
        isRefreshingSimulators = true
        let simctl = simctl
        Task {
            defer { isRefreshingSimulators = false }
            guard await simctl.isAvailable() else { return }
            let simulators: [Device]
            do {
                simulators = try await simctl.listDevices(log: logSink)
            } catch {
                appendLog("simctl could not list simulators:")
                logFailure(error)
                return
            }
            // A full refresh or a batch started meanwhile: it owns the list now.
            guard !isRefreshing, !isInstalling else { return }
            let updated = BackendSelector.replacingSimulators(in: devices, with: simulators)
            guard updated != devices else { return }
            devices = updated
            appendLog("Simulators changed: \(simulators.count) booted.")
            for device in simulators {
                appendLog("  \(device.name) · iOS \(device.osVersion) · \(device.connection.displayName) · \(device.backend.displayName)")
            }
        }
    }

    /// Lists devices with one backend; nil when the tool is missing, skipped or failed.
    private func list(_ backend: some DeviceBackend, skip: Bool) async -> [Device]? {
        guard !skip else { return nil }
        guard await backend.isAvailable() else {
            if backend.kind == .devicectl {
                appendLog("devicectl not found. Install Xcode to use devicectl; falling back to ios-deploy.")
            }
            return nil
        }
        do {
            return try await backend.listDevices(log: logSink)
        } catch {
            appendLog("\(backend.kind.displayName) could not list devices:")
            logFailure(error)
            return nil
        }
    }

    func logFailure(_ error: Error) {
        BatchEngine.logFailure(error) { appendLog($0) }
    }

    func openXcode() {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        } else {
            NSWorkspace.shared.open(URL(string: "macappstore://apps.apple.com/app/xcode/id497799835")!)
        }
    }
}
