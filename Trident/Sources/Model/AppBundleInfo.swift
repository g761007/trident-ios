//
//  AppBundleInfo.swift
//  Trident
//

import Foundation

/// Where an iOS build runs: on a physical device (`iphoneos`) or in the iOS Simulator
/// (`iphonesimulator`). One kind never installs on the other.
nonisolated enum BuildPlatform: String, Sendable, Equatable, Hashable, CaseIterable {
    case device
    case simulator

    /// The `Build/Products` folder suffix Xcode uses for this platform.
    var folderSuffix: String { self == .device ? "-iphoneos" : "-iphonesimulator" }

    /// The kinds of build an app has: its scanned builds and the chosen one, which may live
    /// outside the scanned folders. An unknown kind (nil) adds nothing.
    static func available(in builds: [BuildCandidate], chosen: BuildPlatform?) -> Set<BuildPlatform> {
        var platforms = Set(builds.map(\.platform))
        if let chosen { platforms.insert(chosen) }
        return platforms
    }

    /// From Info.plist: `DTPlatformName` first, then `CFBundleSupportedPlatforms`.
    /// nil when neither names an iOS platform.
    static func from(infoPlist dict: [String: Any]) -> BuildPlatform? {
        if let name = dict["DTPlatformName"] as? String, let platform = from(name: name) { return platform }
        for name in dict["CFBundleSupportedPlatforms"] as? [String] ?? [] {
            if let platform = from(name: name) { return platform }
        }
        return nil
    }

    /// From the folder holding the .app (`Debug-iphoneos`, `Debug-iphonesimulator`); nil otherwise.
    static func from(folderOf appURL: URL) -> BuildPlatform? {
        let folder = appURL.deletingLastPathComponent().lastPathComponent
        if folder.hasSuffix(BuildPlatform.device.folderSuffix) { return .device }
        if folder.hasSuffix(BuildPlatform.simulator.folderSuffix) { return .simulator }
        return nil
    }

    private static func from(name: String) -> BuildPlatform? {
        switch name.lowercased() {
        case "iphoneos": return .device
        case "iphonesimulator": return .simulator
        default: return nil
        }
    }
}

/// The bundle identifier in an Info.plist is not one: it could be read as an option by `devicectl`
/// or `simctl`, which get it as an argument.
nonisolated struct BadBundleID: Error, Equatable {
    let id: String
}

/// Reads an iOS .app's Info.plist (at the bundle root, not in Contents/).
/// `Bundle(url:)` is not used because it expects a macOS bundle layout.
nonisolated struct AppBundleInfo: Equatable, Sendable {
    let bundleIdentifier: String
    let displayName: String?
    var version: String? = nil
    var build: String? = nil
    /// `MinimumOSVersion`, e.g. "15.0".
    var minimumOSVersion: String? = nil
    /// `UIDeviceFamily`: 1 = iPhone, 2 = iPad. Empty when the key is missing.
    var deviceFamilies: Set<Int> = []
    /// When the build finished: the modification time of `_CodeSignature/CodeResources`.
    /// Info.plist's own time is not used: Xcode does not rewrite it when it did not change.
    var buildDate: Date? = nil
    /// Device or simulator build, from Info.plist, else the build folder's name; nil when unknown.
    var platform: BuildPlatform? = nil

    /// "1.2 (34)", "1.2" or nil.
    var versionText: String? {
        switch (version, build) {
        case let (v?, b?) where v != b: return "\(v) (\(b))"
        case let (v?, _): return v
        case let (nil, b?): return "(\(b))"
        default: return nil
        }
    }

    static func read(appURL: URL) throws -> AppBundleInfo {
        let plistURL = appURL.appendingPathComponent("Info.plist")
        let data = try SmallFile.read(plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil)
        guard let dict = plist as? [String: Any],
              let identifier = dict["CFBundleIdentifier"] as? String, !identifier.isEmpty else {
            throw CocoaError(.propertyListReadCorrupt, userInfo: [
                NSLocalizedDescriptionKey: "CFBundleIdentifier is missing in \(plistURL.path)"
            ])
        }
        guard isBundleID(identifier) else { throw BadBundleID(id: identifier) }
        func text(_ key: String) -> String? { (dict[key] as? String).flatMap(cleaned) }
        var info = AppBundleInfo(bundleIdentifier: identifier, displayName: text("CFBundleDisplayName") ?? text("CFBundleName"))
        info.version = text("CFBundleShortVersionString")
        info.build = text("CFBundleVersion")
        info.minimumOSVersion = text("MinimumOSVersion")
        info.deviceFamilies = Set((dict["UIDeviceFamily"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
        info.buildDate = buildDate(of: appURL)
        info.platform = BuildPlatform.from(infoPlist: dict) ?? BuildPlatform.from(folderOf: appURL)
        return info
    }

    /// Letters, digits, "-", "_" and ".", not starting with "-". Narrower than what works: Xcode builds
    /// apps with other characters (with a warning) and simulators take them, all but "/".
    static func isBundleID(_ text: String) -> Bool {
        text.utf8.count <= 255 && text.utf8.first != UInt8(ascii: "-") && text.utf8.allSatisfy {
            switch $0 {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."): true
            default: false
            }
        }
    }

    /// The app's name for the user: from Info.plist, else its folder's name, else its bundle id.
    static func name(of info: AppBundleInfo?, at appURL: URL) -> String {
        info?.displayName ?? cleaned(appURL.deletingPathExtension().lastPathComponent) ?? info?.bundleIdentifier ?? ""
    }

    /// A name or version for display and for the settings: `visible` and at most 100 Unicode
    /// scalars; nil when nothing can be seen of it. Only the start is looked at: an Info.plist can
    /// hold megabytes of text, and this runs on the main thread too.
    static func cleaned(_ text: String) -> String? {
        let start = String(String.UnicodeScalarView(text.unicodeScalars.prefix(1_000)))
        let result = visible(start).unicodeScalars.prefix(100)
        return result.allSatisfy { $0.properties.isWhitespace || $0.properties.isDefaultIgnorableCodePoint } ? nil : String(String.UnicodeScalarView(result))
    }

    /// Text for display without control characters, line breaks and marks that change the direction
    /// of the text around it. Never for a path that is used to open a file.
    static func visible(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter {
            !$0.properties.isBidiControl && ![.control, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }))
    }

    /// Modification time of `_CodeSignature/CodeResources`, which code signing writes last.
    static func buildDate(of appURL: URL) -> Date? {
        let url = appURL.appendingPathComponent("_CodeSignature/CodeResources")
        return (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
