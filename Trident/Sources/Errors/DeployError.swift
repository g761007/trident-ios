//
//  DeployError.swift
//  Trident
//

import Foundation

/// A failure shown to the user: a short title, what to do next, and the raw tool output.
nonisolated struct DeployError: Error, Equatable, Sendable {
    enum Kind: Sendable, Equatable {
        case notPaired
        case developerModeOff
        case deviceNotInProfile
        case deviceLocked
        case profileExpired
        case insufficientSpace
        case deviceNotFound
        case wifiUnreachable
        case wifiTimeout
        case simulatorNotRunning
        case toolMissing
        case unknown
    }

    let kind: Kind
    let title: String
    let recovery: String
    /// Raw tool output or error chain, always written to the log.
    let raw: String
}
