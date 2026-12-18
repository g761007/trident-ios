//
//  ErrorTranslator.swift
//  Trident
//

import Foundation

/// Turns raw devicectl / ios-deploy / simctl failures into a title and a next step.
/// Unknown failures keep the tool's own message; the raw output is always kept for the log.
///
/// Evidence for each rule:
/// - verified: seen on the owner's Mac
/// - binary: string found in the tool's binary, not yet seen in a real install failure
/// - GUESSED: no evidence yet; confirm on a device and update
nonisolated enum ErrorTranslator {
    struct Rule {
        let kind: DeployError.Kind
        let needles: [String]
    }

    /// Checked in order; the first rule with a matching needle wins.
    static let rules: [Rule] = [
        // binary (CoreDevice): "The operation failed since Developer Mode is turned off on the device."
        Rule(kind: .developerModeOff, needles: ["developer mode is turned off", "developer mode is disabled", "developer mode is not enabled"]),
        // binary (CoreDevice + ios-deploy): locked device messages
        Rule(kind: .deviceLocked, needles: ["device is locked", "passcode protected", "until first unlock"]),
        // binary (ios-deploy): pairing messages; "not trusted" is GUESSED
        Rule(kind: .notPaired, needles: ["not paired with the device", "no longer paired", "rejected the pairing", "not yet responded to the pairing", "not trusted"]),
        // binary (ios-deploy MobileInstallation table); checked before "not in profile"
        Rule(kind: .profileExpired, needles: ["provisioning profile has expired", "identity used to sign the executable is no longer valid", "certificate has expired"]),
        // binary (ios-deploy MobileInstallation table)
        Rule(kind: .deviceNotInProfile, needles: ["valid provisioning profile for this executable was not found", "cannot be installed on this device", "not included in the provisioning profile"]),
        // binary (ios-deploy): "No space is available on the device."; others GUESSED
        Rule(kind: .insufficientSpace, needles: ["no space", "not enough space", "insufficient storage", "insufficient space"]),
        // GUESSED (ios-deploy)
        Rule(kind: .deviceNotFound, needles: ["timed out waiting for device", "device was not found", "no device found"]),
    ]

    /// GUESSED: wording for a lost or unreachable network connection.
    static let networkNeedles = ["unable to connect", "could not connect", "couldn't connect", "connection was lost",
                                 "connection interrupted", "network is unreachable", "tunnel", "not connected"]
    /// GUESSED: wording when devicectl's --timeout is hit.
    static let timeoutNeedles = ["timed out", "timeout", "time out"]

    /// simctl wording for a simulator that is gone or no longer booted.
    /// "invalid device" is verified (Xcode 27.2, unknown UDID); the shutdown wording is GUESSED.
    static let simulatorNotRunningNeedles = ["invalid device", "current state: shutdown", "device is not booted",
                                             "no devices are booted"]
    /// The only `rules` that can apply to a simulator. The others are about a physical device
    /// (pairing, Developer Mode, lock, provisioning profile, cable) and would give wrong advice.
    static let simulatorRuleKinds: [DeployError.Kind] = [.insufficientSpace]

    // MARK: - Entry points

    static func translate(devicectl info: DevicectlBackend.ErrorInfo?, output: String, device: Device?,
                          fallbackTitle: String = "Install failed") -> DeployError {
        let raw = [info?.summary, output.isEmpty ? nil : String(output.suffix(4000))]
            .compactMap { $0 }.joined(separator: "\n")
        // verified: CoreDeviceError 1000 = the specified device was not found
        if let info, info.chain.contains(where: { $0.domain == "com.apple.dt.CoreDeviceError" && $0.code == 1000 }) {
            return make(device?.connection == .wifi ? .wifiUnreachable : .deviceNotFound, device: device, raw: raw)
        }
        let text = ((info?.allMessages ?? []) + [output]).joined(separator: "\n")
        let infoTitle = info?.chain.last(where: { !$0.messages.isEmpty })?.messages.first
        return translate(text: text, raw: raw, device: device, fallbackTitle: infoTitle ?? fallbackTitle)
    }

    static func translate(iosDeployOutput output: String, exitStatus: Int32, device: Device?) -> DeployError {
        let raw = String(output.suffix(4000))
        let lastErrorLine = output.split(separator: "\n").last { $0.localizedCaseInsensitiveContains("error") }
        let fallback = lastErrorLine.map { String($0).trimmingCharacters(in: .whitespaces) }
            ?? "Install failed (ios-deploy exit code \(exitStatus))"
        return translate(text: output, raw: raw, device: device, fallbackTitle: fallback)
    }

    /// simctl has no JSON errors: its text is matched. The title is simctl's own message line,
    /// e.g. the line after "An error was encountered processing the command (domain=…, code=…):".
    static func translate(simctlOutput output: String, exitStatus: Int32, device: Device?,
                          fallbackTitle: String = "Install failed") -> DeployError {
        let raw = String(output.suffix(4000))
        let lower = output.lowercased()
        if simulatorNotRunningNeedles.contains(where: lower.contains) {
            return make(.simulatorNotRunning, device: device, raw: raw)
        }
        let lines = output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let message = lines.firstIndex { $0.hasPrefix("An error was encountered processing the command") }
            .flatMap { $0 + 1 < lines.count ? lines[$0 + 1] : nil }
            ?? lines.last
        let title = message.map { $0.count > 160 ? String($0.prefix(160)) + "…" : $0 }
            ?? "\(fallbackTitle) (simctl exit code \(exitStatus))"
        if let rule = rules.first(where: { simulatorRuleKinds.contains($0.kind) && $0.needles.contains(where: lower.contains) }) {
            return make(rule.kind, device: device, raw: raw)
        }
        return DeployError(kind: .unknown, title: title, recovery: "See the log for the full output.", raw: raw)
    }

    static func translate(text: String, raw: String, device: Device?, fallbackTitle: String) -> DeployError {
        let lower = text.lowercased()
        if let rule = rules.first(where: { $0.needles.contains(where: lower.contains) }) {
            return make(rule.kind, device: device, raw: raw)
        }
        if device?.connection == .wifi {
            if timeoutNeedles.contains(where: lower.contains) { return make(.wifiTimeout, device: device, raw: raw) }
            if networkNeedles.contains(where: lower.contains) { return make(.wifiUnreachable, device: device, raw: raw) }
        }
        return DeployError(kind: .unknown, title: fallbackTitle, recovery: "See the log for the full output.", raw: raw)
    }

    // MARK: - Messages

    static func make(_ kind: DeployError.Kind, device: Device?, raw: String) -> DeployError {
        let name = device?.name ?? String(localized: "the device")
        let (title, recovery): (String, String)
        switch kind {
        case .notPaired:
            (title, recovery) = (String(localized: "\(name) doesn't trust this Mac"),
                                 String(localized: "Unlock the device, tap Trust when asked (or pair it in Xcode > Devices and Simulators), then refresh."))
        case .developerModeOff:
            (title, recovery) = (String(localized: "Developer Mode is off on \(name)"),
                                 String(localized: "Turn it on in Settings > Privacy & Security > Developer Mode, restart the device, then try again."))
        case .deviceNotInProfile:
            (title, recovery) = (String(localized: "This build's provisioning profile doesn't include \(name)"),
                                 String(localized: "Add the device to the profile and rebuild, or use a build whose profile includes it."))
        case .deviceLocked:
            (title, recovery) = (String(localized: "\(name) is locked"), String(localized: "Unlock the device and try again."))
        case .profileExpired:
            (title, recovery) = (String(localized: "The provisioning profile or signing certificate has expired"),
                                 String(localized: "Renew the profile or certificate, rebuild, then try again."))
        case .insufficientSpace:
            (title, recovery) = (String(localized: "Not enough storage on \(name)"), String(localized: "Free up space on the device and try again."))
        case .deviceNotFound:
            (title, recovery) = (String(localized: "\(name) was not found"), String(localized: "Check the USB cable and that the device is unlocked, then refresh."))
        case .wifiUnreachable:
            (title, recovery) = (String(localized: "Can't reach \(name) over Wi-Fi"),
                                 String(localized: "Make sure the device is unlocked, awake and on the same network as this Mac, or connect it with a USB cable, then refresh."))
        case .wifiTimeout:
            (title, recovery) = (String(localized: "The Wi-Fi install to \(name) timed out"),
                                 String(localized: "Wi-Fi installs can be slow or drop. Keep the device awake and near the router, or use a USB cable."))
        case .simulatorNotRunning:
            (title, recovery) = (String(localized: "\(name) is not running"),
                                 String(localized: "Start the simulator in Xcode or the Simulator app, then refresh devices."))
        case .toolMissing:
            (title, recovery) = (String(localized: "No install tool found"), String(localized: "Install Xcode (provides devicectl), or run: brew install ios-deploy"))
        case .unknown:
            (title, recovery) = (String(localized: "Install failed"), String(localized: "See the log for the full output."))
        }
        return DeployError(kind: kind, title: title, recovery: recovery, raw: raw)
    }
}
