//
//  SimctlBackend.swift
//  Trident
//

import Foundation

/// Installs on booted iOS Simulators with `xcrun simctl`. Simulators need a simulator build
/// (`<Config>-iphonesimulator`); the batch planner skips them for a device build.
/// Lists only: it never boots, shuts down or erases a simulator.
nonisolated struct SimctlBackend: DeviceBackend {
    static let xcrun = URL(fileURLWithPath: "/usr/bin/xcrun")
    /// simctl has no timeout option; a hung CoreSimulatorService would otherwise hold up the
    /// whole device refresh. Listing normally takes well under a second.
    static let listTimeout: TimeInterval = 15

    var kind: BackendKind { .simctl }

    func isAvailable() async -> Bool {
        guard let result = try? await ProcessRunner.run(executable: Self.xcrun, arguments: ["--find", "simctl"]) else {
            return false
        }
        return result.succeeded
    }

    /// Booted iOS Simulators. The runtime's version and the device family come from
    /// `simctl list runtimes` and `simctl list devicetypes`, never from identifier strings
    /// (runtime identifiers such as `iOS-27-2-iPhone19-4` are irregular).
    func listDevices(log: @escaping LogSink) async throws -> [Device] {
        async let devices = listJSON(["devices", "booted"])
        async let runtimes = listJSON(["runtimes"])
        async let deviceTypes = listJSON(["devicetypes"])
        return try await Self.parseDevices(devices, runtimes: runtimes, deviceTypes: deviceTypes)
    }

    func install(appURL: URL, on device: Device, log: @escaping LogSink) async throws {
        let result = try await simctl(["install", device.id, appURL.path], log: log)
        log("simctl finished, exit code = \(result.status)")
        guard result.succeeded else {
            throw ErrorTranslator.translate(simctlOutput: result.output, exitStatus: result.status, device: device)
        }
    }

    var supportsLaunch: Bool { true }

    /// Like devicectl's `--terminate-existing`: a running copy of the app is closed first.
    func launch(bundleID: String, on device: Device, log: @escaping LogSink) async throws {
        let result = try await simctl(["launch", "--terminate-running-process", device.id, bundleID], log: log)
        guard result.succeeded else {
            throw ErrorTranslator.translate(simctlOutput: result.output, exitStatus: result.status, device: device,
                                            fallbackTitle: "Launch failed")
        }
    }

    // MARK: - Running

    private func simctl(_ arguments: [String], timeout: TimeInterval? = nil, log: LogSink?) async throws -> ProcessResult {
        try await ProcessRunner.run(executable: Self.xcrun, arguments: ["simctl"] + arguments, timeout: timeout, onOutput: log)
    }

    /// Runs `simctl list <arguments> --json` and returns the parsed object.
    /// Throws `ProcessTimeoutError` after `listTimeout`.
    private func listJSON(_ arguments: [String]) async throws -> [String: Any] {
        let result = try await simctl(["list"] + arguments + ["--json"], timeout: Self.listTimeout, log: nil)
        guard result.succeeded, let object = Self.jsonObject(in: result.output) else {
            throw ErrorTranslator.translate(simctlOutput: result.output, exitStatus: result.status, device: nil,
                                            fallbackTitle: "simctl could not list simulators")
        }
        return object
    }

    // MARK: - Parsing (pure, unit tested)

    /// The JSON object in simctl's output. Output holds stdout and stderr together, so any
    /// text around the object (a tool warning) is ignored.
    static func jsonObject(in output: String) -> [String: Any]? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any]
    }

    /// Parses `simctl list devices booted --json` with the runtimes and device types lists.
    /// Keeps booted, available iOS simulators (iPhone and iPad). A runtime missing from the
    /// runtimes list gives the version "unknown" (preflight then does not block on it).
    static func parseDevices(_ devicesJSON: [String: Any], runtimes runtimesJSON: [String: Any],
                             deviceTypes deviceTypesJSON: [String: Any]) throws -> [Device] {
        guard let byRuntime = devicesJSON["devices"] as? [String: Any] else {
            throw DeployError(kind: .unknown, title: "Unexpected simctl output",
                              recovery: "See the log for details.", raw: "Missing devices")
        }
        let runtimes = Dictionary((runtimesJSON["runtimes"] as? [[String: Any]] ?? []).compactMap { r -> (String, [String: Any])? in
            (r["identifier"] as? String).map { ($0, r) }
        }, uniquingKeysWith: { first, _ in first })
        let deviceTypes = Dictionary((deviceTypesJSON["devicetypes"] as? [[String: Any]] ?? []).compactMap { t -> (String, [String: Any])? in
            (t["identifier"] as? String).map { ($0, t) }
        }, uniquingKeysWith: { first, _ in first })

        var devices: [Device] = []
        // Sorted runtime keys keep the order stable between refreshes.
        for runtimeID in byRuntime.keys.sorted() {
            let runtime = runtimes[runtimeID]
            for entry in byRuntime[runtimeID] as? [[String: Any]] ?? [] {
                let type = (entry["deviceTypeIdentifier"] as? String).flatMap { deviceTypes[$0] }
                let kind = (type?["productFamily"] as? String).flatMap(DeviceKind.init(rawValue:))
                // iOS runtimes only; when the runtime is not listed, an iPhone or iPad type is iOS.
                let isIOS = runtime.map { $0["platform"] as? String == "iOS" } ?? (kind != nil)
                guard isIOS,
                      entry["state"] as? String == "Booted",
                      entry["isAvailable"] as? Bool ?? false,
                      let udid = entry["udid"] as? String, !udid.isEmpty,
                      !devices.contains(where: { $0.id == udid }) else { continue }

                let name = (entry["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? type?["name"] as? String ?? "Simulator"
                var device = Device(id: udid, name: name, osVersion: runtime?["version"] as? String ?? "unknown",
                                    connection: .simulator, backend: .simctl)
                device.kind = kind
                device.model = (type?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                devices.append(device)
            }
        }
        return devices
    }
}
