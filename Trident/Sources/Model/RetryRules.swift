//
//  RetryRules.swift
//  Trident
//

import Foundation

/// The build on disk, read right before an action.
nonisolated enum BuildReadResult: Equatable, Sendable {
    case ready(BuildIdentity)
    /// Missing, unreadable, or changed in the last few seconds (Xcode may still be writing it).
    case unreadable
    /// Readable, but its bundle identifier is refused: waiting does not help.
    case badBundleID(String)
}

nonisolated enum RetryPlan: Equatable, Sendable {
    case sameBuild
    /// Retrying installs this newer build ("Retry → (319)").
    case newBuild(BuildIdentity)
    /// Wait: the build can't be read now. Never treated as a new build.
    case unreadable
    case badBundleID(String)

    /// Nothing can be installed now.
    var isBlocked: Bool {
        switch self {
        case .sameBuild, .newBuild: false
        case .unreadable, .badBundleID: true
        }
    }
}

/// Compares the build before Retry / Retry Failed (spec §3.5, S5). Pure except `read`.
nonisolated enum RetryRules {
    /// Reads the .app at `appURL` like `BuildScanner` does: a build touched within
    /// `BuildScanner.settleTime` is still being written and counts as unreadable.
    static func read(appURL: URL, now: Date = Date()) -> BuildReadResult {
        let info: AppBundleInfo
        do {
            info = try AppBundleInfo.read(appURL: appURL)
        } catch let error as BadBundleID {
            return .badBundleID(error.id)
        } catch {
            return .unreadable
        }
        guard let signed = info.buildDate else { return .unreadable }
        let folderDate = (try? FileManager.default.attributesOfItem(atPath: appURL.path))?[.modificationDate] as? Date
        let latest = max(signed, folderDate ?? signed)
        guard now.timeIntervalSince(latest) >= BuildScanner.settleTime else { return .unreadable }
        return .ready(BuildIdentity(appURL: appURL, info: info))
    }

    /// - Parameter attempted: the build the last batch installed (nil when unknown: then any
    ///   readable build counts as the same, as in 1.2).
    static func plan(attempted: BuildIdentity?, onDisk: BuildReadResult) -> RetryPlan {
        switch onDisk {
        case .unreadable: return .unreadable
        case .badBundleID(let id): return .badBundleID(id)
        case .ready(let current):
            guard let attempted, attempted != current else { return .sameBuild }
            return .newBuild(current)
        }
    }
}

/// Counts for the device table header (spec §3.8). Every part adds up to the total.
nonisolated enum TargetCounts {
    /// "3 connected · 3 checked: 2 will install · 1 skipped".
    nonisolated struct Idle: Equatable, Sendable {
        var connected = 0
        var checked = 0
        var willInstall = 0
        /// Checked but not installed: not connected, blocked, or stopped by preflight.
        var skipped = 0
    }

    /// "4.2.0 (318) · 3 devices: 1 installed · 1 failed · 1 skipped".
    nonisolated struct Batch: Equatable, Sendable {
        var total = 0
        var installed = 0
        var failed = 0
        var skipped = 0
        var cancelled = 0
        var installing = 0
        var waiting = 0

        var sum: Int { installed + failed + skipped + cancelled + installing + waiting }
        var attempted: Int { total - skipped }
    }

    static func idle(checked: Set<String>, devices: [Device], plan: BatchPlan) -> Idle {
        let willInstall = plan.queuedCount
        return Idle(connected: devices.count, checked: checked.count, willInstall: willInstall,
                    skipped: checked.count - willInstall)
    }

    /// - Parameter offline: checked devices that were not connected when the batch started
    ///   (they have no job but are part of the total as skipped).
    static func batch(_ run: BatchRun, offline: Int = 0) -> Batch {
        var c = Batch()
        for job in run.jobs {
            switch job.state {
            case .queued: c.waiting += 1
            case .skipped: c.skipped += 1
            case .active(let phase):
                switch phase {
                case .succeeded: c.installed += 1
                case .failed: c.failed += 1
                case .cancelled: c.cancelled += 1
                case .idle, .installing, .cancelling, .launching: c.installing += 1
                }
            }
        }
        c.skipped += offline
        c.total = run.jobs.count + offline
        return c
    }
}
