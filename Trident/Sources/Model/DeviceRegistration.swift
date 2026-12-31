//
//  DeviceRegistration.swift
//  Trident
//

import Foundation

/// A device to register in an Apple Developer account.
nonisolated struct RegistrableDevice: Equatable, Sendable {
    let id: String
    let name: String

    /// nil for a simulator, and for an ID that is not a hardware UDID: registering it would use up
    /// one of the account's device places for nothing.
    init?(id: String, name: String, isSimulator: Bool) {
        guard !isSimulator, DeviceID.isHardwareUDID(id) else { return nil }
        self.id = id
        self.name = Self.singleLine(name)
    }

    /// "Test A: 00000000-000000000000000A", for the person who manages the account.
    var nameAndID: String { "\(name): \(id)" }

    /// A tab or a line break would start a new column or row in Apple's file. At most 100 characters;
    /// "Device" when nothing can be seen of the name.
    static func singleLine(_ name: String) -> String {
        let words = name.split { $0.isWhitespace || $0.isNewline }.map { AppBundleInfo.visible(String($0)) }
        return AppBundleInfo.cleaned(words.filter { !$0.isEmpty }.joined(separator: " ")) ?? "Device"
    }
}

/// What to copy or export for registering devices. Pure, unit tested.
nonisolated enum DeviceRegistration {
    static let pageURL = URL(string: "https://developer.apple.com/account/resources/devices/add")!
    static let fileName = "devices.txt"

    /// Apple's file for registering several devices: tab-separated, with a header row, as in Apple's
    /// own sample (developer.apple.com/account/resources/downloads/Multiple-Upload-Samples.zip).
    /// The sample's platforms are "ios" and "mac"; there is none for iPad, which is "ios" too.
    static func appleFile(_ devices: [RegistrableDevice]) -> String {
        (["Device ID\tDevice Name\tDevice Platform"] + devices.map { "\($0.id)\t\($0.name)\tios" }).joined(separator: "\n")
    }

    /// The devices a menu opened on one row is about: every checked device when that row is checked
    /// too, else that one only. `checked` is in the table's order.
    static func scope(clicked id: String, checked: [String]) -> [String] {
        checked.contains(id) ? checked : [id]
    }
}
