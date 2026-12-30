//
//  BatchSummary+Text.swift
//  Trident
//

import Foundation

extension BatchRun {
    /// Devices that "Retry Failed" installs to again.
    var failedIDs: [String] {
        jobs.filter { if case .failed = $0.phase { return true }; return false }.map(\.id)
    }

    /// Devices that "Launch All" launches on: installed, and the backend can launch (devicectl).
    var launchableIDs: [String] {
        jobs.filter { job in
            guard case .succeeded = job.phase else { return false }
            return job.device.backend == .devicectl
        }.map(\.id)
    }

    /// When the last job ended, or nil while any job is still running.
    var finishedAt: Date? {
        guard !isBusy else { return nil }
        return jobs.compactMap { job -> Date? in
            switch job.phase {
            case .succeeded(_, let at, _), .failed(_, let at), .cancelled(let at): return at
            default: return nil
            }
        }.max()
    }

    /// "2/3 installed · 0:12" (finished) or "1/3 installed, 2 running" (running).
    func headline(now: Date) -> String {
        let s = summary
        let attempted = s.total - s.skipped
        var text = "\(s.succeeded)/\(attempted) installed"
        if s.running > 0 { text += ", \(s.running) running" }
        if s.failed > 0 { text += ", \(s.failed) failed" }
        if s.cancelled > 0 { text += ", \(s.cancelled) cancelled" }
        if s.skipped > 0 { text += ", \(s.skipped) skipped" }
        let elapsed = Int(((finishedAt ?? now).timeIntervalSince(startedAt)).rounded())
        return text + " · " + String(format: "%d:%02d", max(0, elapsed) / 60, max(0, elapsed) % 60)
    }

    /// Plain-text result for the clipboard. Device names only; never UDIDs.
    func summaryText(now: Date) -> String {
        var lines: [String] = []
        let appName = AppBundleInfo.name(of: app, at: appURL)
        let version = app?.versionText.map { " \($0)" } ?? ""
        lines.append("Trident: \(appName)\(version)")
        lines.append(headline(now: now))
        for job in jobs {
            lines.append("\(job.symbol) \(job.device.name): \(job.statusText)")
        }
        return lines.joined(separator: "\n")
    }
}

extension BatchRun {
    /// Title and body for the "batch finished" notification. The title uses the same counting
    /// formula as the device table header: "Lumen 4.2.0 (318): 2/3 installed · 1 skipped".
    /// - Parameter offline: checked devices that were not connected (counted as skipped).
    func notificationText(offline: Int = 0) -> (title: String, body: String) {
        let s = summary
        let appName = AppBundleInfo.name(of: app, at: appURL)
        let version = app?.versionText.map { " \($0)" } ?? ""
        let title = UIText.notification(app: appName + version, TargetCounts.batch(self, offline: offline))
        let body = s.mergedErrors.map { "\($0.error.title): \($0.deviceNames.joined(separator: ", "))" }.joined(separator: "\n")
        return (title, body)
    }

    /// Dock badge: the number of failed devices, or nil when none failed.
    var dockBadge: String? {
        let failed = summary.failed
        return failed > 0 ? String(failed) : nil
    }
}

extension DeviceJob {
    var symbol: String {
        switch state {
        case .queued: return "…"
        case .skipped: return "–"
        case .active(let phase):
            switch phase {
            case .succeeded(_, _, .failed): return "!"
            case .succeeded: return "✓"
            case .failed: return "✗"
            case .cancelled: return "–"
            default: return "…"
            }
        }
    }

    var statusText: String {
        switch state {
        case .queued: return "Waiting"
        case .skipped(let reason, _): return "Skipped. \(reason)"
        case .active(let phase):
            switch phase {
            case .idle, .installing: return "Installing"
            case .cancelling: return "Cancelling"
            case .launching: return "Launching"
            case .succeeded(_, _, .notRequested): return "Installed"
            case .succeeded(_, _, .launched): return "Installed and launched"
            case .succeeded(_, _, .failed(let error)): return "Installed; launch failed: \(error.title)"
            case .failed(let error, _): return "\(error.title). \(error.recovery)"
            case .cancelled: return "Cancelled"
            }
        }
    }
}
