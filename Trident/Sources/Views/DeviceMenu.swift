//
//  DeviceMenu.swift
//  Trident
//

import SwiftUI

/// The context menu of a device, in the table and in the sidebar: its ID, and what Apple needs to
/// register it. A simulator can't be registered, so it has its ID only.
struct DeviceMenuItems: View {
    @EnvironmentObject var state: AppState
    let deviceID: String

    var body: some View {
        if let id = state.copyableID(deviceID) {
            Button("Copy Device ID") { state.copyToPasteboard(id) }
        }
        if let device = state.registrable(deviceID) {
            let devices = state.registrableDevices(clicked: deviceID)
            Button("Copy Name and ID") { state.copyToPasteboard(device.nameAndID) }
            Divider()
            Button(UIText.copyForApple(devices.count)) { state.copyToPasteboard(DeviceRegistration.appleFile(devices)) }
            Button(UIText.exportForApple(devices.count)) { state.exportForApple(devices) }
            Button("Open Apple's Registration Page") { state.openURL(DeviceRegistration.pageURL) }
            Divider()
            Button("Device Info…") { state.showDeviceInfo(deviceID) }
        }
    }
}
