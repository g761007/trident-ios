//
//  ProfileReader.swift
//  Trident
//

import Foundation

/// Decodes an app's `embedded.mobileprovision` with `security cms -D` (no keychain access).
nonisolated enum ProfileReader {
    static let security = URL(fileURLWithPath: "/usr/bin/security")
    static let fileName = "embedded.mobileprovision"

    /// nil when the app has no embedded profile or it can't be decoded; preflight then skips the check.
    static func read(appURL: URL) async -> ProvisioningProfile? {
        let url = appURL.appendingPathComponent(fileName)
        guard (try? SmallFile.read(url, followsLinks: false)) != nil,
              let result = try? await ProcessRunner.run(executable: security, arguments: ["cms", "-D", "-i", url.path]),
              result.succeeded else { return nil }
        return ProvisioningProfile.parse(result.output)
    }

    /// Whether the app is signed for the App Store or TestFlight; false when that can't be told.
    /// For the scan, which looks at several apps: takes the plist as it stands in the signed file
    /// instead of starting `security` for each one.
    static func isForStore(appURL: URL) -> Bool {
        guard let data = try? SmallFile.read(appURL.appendingPathComponent(fileName), followsLinks: false),
              let start = data.range(of: Data("<?xml".utf8))?.lowerBound,
              let end = data.range(of: Data("</plist>".utf8), in: start..<data.endIndex)?.upperBound else { return false }
        return ProvisioningProfile.parse(String(decoding: data[start..<end], as: UTF8.self))?.isForStore ?? false
    }
}
