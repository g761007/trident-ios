//
//  StatusLine.swift
//  Trident
//

import Foundation

/// One message for the target bar's second line.
nonisolated struct StatusItem: Equatable, Sendable {
    /// Lower comes first (design QA order): what just happened or needs a decision, then why
    /// Install is unavailable, then failures and their next step, then skipped devices, then info.
    nonisolated enum Level: Int, Comparable, Sendable {
        /// Just happened or needs a decision: the group was last used for another app, the build
        /// changed (retry onto a new build, resumed check, mixed builds).
        case decision = 1
        /// Why Install is unavailable, and what to do.
        case blocking = 2
        /// Failed devices: see the row, then Retry.
        case failure = 3
        /// Checked devices that will be skipped: not connected, stopped by the preflight check.
        case skipped = 4
        /// Just built, a newer build elsewhere, imports: grey.
        case info = 5

        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    nonisolated enum Action: Equatable, Sendable {
        case chooseApp
        case switchApp(bundleID: String)
        case useBuild(path: String)
    }

    var level: Level
    var isWarning: Bool
    var text: String
    var action: Action? = nil
    var actionTitle: String? = nil
    /// Position in the device table, so same-level items keep the table's order.
    var order = 0
}

/// What the line shows: every message in priority order, joined with "·". The view cuts the
/// end when it does not fit, so the same messages show in every language (no "+N").
nonisolated struct ComposedStatus: Equatable, Sendable {
    var items: [StatusItem]
    /// Any item is a warning: the whole line is orange and starts with one ⚠.
    var isWarning: Bool

    /// The whole line as plain text, for the tooltip and VoiceOver. A sentence-final "。" or "."
    /// is dropped before the " · " separator ("…改裝 319 · 測試機…", not "…319。 · 測試機…").
    var fullText: String {
        items.enumerated().map { i, item in
            let endsSentence = item.text.hasSuffix("。") || (item.text.hasSuffix(".") && !item.text.hasSuffix("⌘."))
            return i < items.count - 1 && endsSentence ? String(item.text.dropLast()) : item.text
        }.joined(separator: " · ")
    }
}

/// The state the second line is written from. Names are display names, never UDIDs.
nonisolated struct StatusContext: Sendable {
    nonisolated enum BuildState: Equatable, Sendable {
        case ready(buildNumber: String)
        case missing
        case unreadable
        case badBundleID(String)
    }

    var appName: String?
    var build: BuildState = .missing
    /// Another app's batch is running (S4).
    var otherAppInstalling: String?
    var isInstalling = false
    /// An .ipa is being unpacked: the build on the page is about to be replaced.
    var unpacking: String?
    /// Nothing checked because the app was never installed (S7).
    var neverInstalled = false
    var checkedCount = 0
    var willInstall = 0
    /// Checked devices that are not connected, in table order.
    var offlineNames: [String] = []
    /// Checked devices stopped by a device problem or preflight, in table order.
    var blockedNames: [String] = []
    /// Checked devices that need the other kind of build (a simulator and a device build), the
    /// kind they need, and the newest such build to switch to.
    var platformMismatch: (names: [String], needs: BuildPlatform, switchPath: String?)?
    var failedNames: [String] = []
    /// The row's reason when exactly one device failed ("Test A is locked").
    var failedReason: String?
    /// Retry would install a newer build: (new, old) build numbers (S5).
    var retryNewBuild: (new: String, old: String)?
    /// Devices whose Install Anyway was for an older build (S6).
    var resumedOverrides: [(device: String, old: String)] = []
    /// After a retry with a new build: devices still on the old one (AF07).
    var mixedBuilds: (stillOld: [String], old: String, new: String)?
    var justBuilt: String?
    var newerBuildElsewhere: (configuration: String, build: String, path: String)?
    /// The chosen group was last used for another app (AF13).
    var groupOtherApp: (appName: String, bundleID: String)?
    var importNotice: (groups: Int, apps: Int)?
}

/// Orders, merges and words the second line (spec §3.3–3.8, §5). Pure, unit tested.
nonisolated enum StatusLine {
    /// - Parameter transient: the empty-⌘ message: shown alone while it lasts.
    static func compose(_ items: [StatusItem], transient: StatusItem? = nil) -> ComposedStatus {
        if let transient {
            return ComposedStatus(items: [transient], isWarning: transient.isWarning)
        }
        let sorted = items.enumerated()
            .sorted { ($0.element.level, $0.element.order, $0.offset) < ($1.element.level, $1.element.order, $1.offset) }
            .map(\.element)
        return ComposedStatus(items: sorted, isWarning: sorted.contains { $0.isWarning })
    }

    /// Every message that applies now, unordered. Same-kind devices are merged into one item.
    static func items(_ c: StatusContext) -> [StatusItem] {
        var items: [StatusItem] = []
        func add(_ level: StatusItem.Level, warning: Bool, _ text: String,
                 action: StatusItem.Action? = nil, title: String? = nil, order: Int = 0) {
            items.append(StatusItem(level: level, isWarning: warning, text: text, action: action, actionTitle: title, order: order))
        }

        // Why Install is unavailable, in the order of spec §3.3.
        guard let app = c.appName else {
            add(.blocking, warning: false, UIText.noApp)
            return items
        }
        switch c.build {
        case _ where c.unpacking != nil: add(.blocking, warning: false, UIText.unpackingWait(c.unpacking!))
        case .missing: add(.blocking, warning: true, UIText.buildMissing(app), action: .chooseApp, title: UIText.chooseAppAction)
        case .unreadable: add(.blocking, warning: false, UIText.buildUnreadable)
        case .badBundleID(let id): add(.blocking, warning: true, IPAError.badBundleID(id).message)
        case .ready: break
        }
        if let other = c.otherAppInstalling {
            add(.blocking, warning: false, UIText.busyOtherApp(other))
        } else if c.isInstalling {
            add(.blocking, warning: false, UIText.busyThisApp)
        } else if c.willInstall == 0, c.unpacking == nil {
            if c.checkedCount == 0 {
                add(.blocking, warning: false, c.neverInstalled ? UIText.neverInstalled(app) : UIText.noneChecked)
            } else if c.offlineNames.count == c.checkedCount {
                add(.blocking, warning: true, UIText.allOffline(UIText.names(c.offlineNames)))
            } else {
                add(.blocking, warning: true, UIText.allBlocked)
            }
        }

        // Failures and skipped devices.
        let allOfflineShown = c.willInstall == 0 && c.checkedCount > 0 && c.offlineNames.count == c.checkedCount
        // Retrying would install a newer build (S5): a decision, said first, instead of the plain "failed".
        if let r = c.retryNewBuild {
            add(.decision, warning: true, UIText.retryNewBuild(new: r.new, old: r.old), order: 0)
        } else if !c.failedNames.isEmpty && !c.isInstalling {
            if c.failedNames.count == 1, let reason = c.failedReason {
                add(.failure, warning: true, UIText.failedOne(reason: reason))
            } else {
                add(.failure, warning: true, UIText.failed(UIText.names(c.failedNames)))
            }
        }
        if !c.offlineNames.isEmpty && !allOfflineShown {
            add(.skipped, warning: true, UIText.someOffline(UIText.names(c.offlineNames)), order: 0)
        }
        if !c.blockedNames.isEmpty {
            add(.skipped, warning: true, UIText.preflightSkipped(UIText.names(c.blockedNames)), order: 1)
        }
        if let m = c.platformMismatch, !m.names.isEmpty {
            let simulator = m.needs == .simulator
            let text = simulator ? UIText.needsSimulatorBuild(m.names) : UIText.needsDeviceBuild(m.names)
            add(.skipped, warning: true, text, action: m.switchPath.map { .useBuild(path: $0) },
                title: m.switchPath == nil ? nil : (simulator ? UIText.useSimulatorBuild : UIText.useDeviceBuild), order: 2)
        }

        // The build changed (S6 resumed check, mixed builds after a retry).
        for (i, o) in c.resumedOverrides.enumerated() {
            let new = { if case .ready(let b) = c.build { return b }; return "" }()
            add(.decision, warning: true, UIText.overrideResumed(new: new, device: o.device), order: 1 + i)
        }
        if let m = c.mixedBuilds, !m.stillOld.isEmpty {
            add(.decision, warning: true, UIText.mixedBuilds(stillOld: m.stillOld, old: m.old, new: m.new),
                order: 100)
        }
        // The chosen group was last used for another app (AF13): asks before anything else.
        if let g = c.groupOtherApp {
            add(.decision, warning: false, UIText.groupUsedForOtherApp(g.appName),
                action: .switchApp(bundleID: g.bundleID), title: UIText.switchToAppAction(g.appName), order: -1)
        }

        // Information. "Just built" is already part of the build-changed sentences.
        if let built = c.justBuilt, c.retryNewBuild == nil, c.resumedOverrides.isEmpty {
            add(.info, warning: false, UIText.justBuilt(built))
        }
        if let newer = c.newerBuildElsewhere {
            add(.info, warning: false, UIText.newerBuildElsewhere(configuration: newer.configuration, build: newer.build),
                action: .useBuild(path: newer.path), title: UIText.switchAction)
        }
        if let n = c.importNotice {
            add(.info, warning: false, UIText.imported(groups: n.groups, apps: n.apps))
        }
        return items
    }

    /// The message for ⌘<slot> when it has no app.
    static func emptySlotItem(slot: Int, resolution: SlotResolution) -> StatusItem? {
        switch resolution {
        case .app: return nil
        case .empty(let name): return StatusItem(level: .decision, isWarning: true, text: UIText.emptySlot(slot, removed: name))
        case .neverUsed: return StatusItem(level: .decision, isWarning: true, text: UIText.unusedSlot(slot))
        }
    }
}
