//
//  DeviceIDCheck.swift
//  Trident
//

import Foundation

/// One entry found in the text pasted into "Check Device IDs". Pure, unit tested.
nonisolated enum DeviceIDCheck: Hashable, Sendable {
    /// The form of an iPhone's or iPad's ID.
    case deviceID(String)
    /// A UUID: a simulator's ID or CoreDevice's own identifier, which Apple does not register.
    case otherID(String)
    /// A line without any ID.
    case notAnID(String)

    var text: String {
        switch self {
        case .deviceID(let text), .otherID(let text), .notAnID(let text): text
        }
    }

    /// Every ID in the text, each once. A line may hold a name next to its ID, as in Apple's devices
    /// file, whose header row is left out; a line without any ID is reported as it is.
    static func entries(in text: String) -> [DeviceIDCheck] {
        var seen = Set<String>()
        return text.split(whereSeparator: \.isNewline).flatMap { line -> [DeviceIDCheck] in
            let words = line.split { $0.isWhitespace || ",;:\"'，；：、（）()<>".contains($0) }.map(String.init)
            guard !words.isEmpty, !line.hasPrefix("Device ID\t") else { return [] }
            let found = words.compactMap { word -> DeviceIDCheck? in
                if DeviceID.isHardwareUDID(word) { return .deviceID(word) }
                return UUID(uuidString: word) != nil ? .otherID(word) : nil
            }
            return found.isEmpty ? AppBundleInfo.cleaned(String(line)).map { [.notAnID($0)] } ?? [] : found
        }.filter { seen.insert($0.text.uppercased()).inserted }
    }
}
