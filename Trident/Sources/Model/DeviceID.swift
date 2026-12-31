//
//  DeviceID.swift
//  Trident
//

import Foundation

/// The form of a device identifier. Pure, unit tested.
nonisolated enum DeviceID {
    /// The hardware UDID of an iPhone or iPad, as Apple's developer website takes it: 40 hex digits,
    /// or 8 and 16 hex digits with a hyphen (iPhone XS and later). CoreDevice's own identifier and a
    /// simulator's UDID are UUIDs (8-4-4-4-12), so neither passes.
    static func isHardwareUDID(_ text: String) -> Bool {
        let parts = text.utf8.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
        return [[40], [8, 16]].contains(parts.map(\.count)) && parts.joined().allSatisfy(isHexDigit)
    }

    private static func isHexDigit(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "f"),
             UInt8(ascii: "A")...UInt8(ascii: "F"): true
        default: false
        }
    }
}
