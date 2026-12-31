//
//  DeviceInfoSheet.swift
//  Trident
//

import SwiftUI

/// "Device Info…": the device, and what each app's profile says about it.
struct DeviceInfoSheet: View {
    @EnvironmentObject var state: AppState
    let info: DeviceInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(info.name).font(.title3.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                if let device = info.device {
                    if let model = device.model ?? device.kind?.rawValue { fact("Model", model) }
                    fact("iOS", device.osVersion)
                } else {
                    fact("Status", String(localized: "Not connected"))
                }
                fact("Device ID", info.id)
            }
            Divider()
            Text("Is it in each app's provisioning profile?").font(.headline)
            if let apps = info.apps {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(apps) { DeviceAppRow(app: $0) }
                        if apps.isEmpty { Text("No apps in the list yet.").foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: apps.count < 6)
            } else {
                ProgressView().controlSize(.small)
            }
            HStack {
                Spacer()
                Button("Done") { state.deviceInfo = nil }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 480)
    }

    private func fact(_ title: LocalizedStringKey, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value).textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct DeviceAppRow: View {
    let app: DeviceAppInfo

    var body: some View {
        let status = UIText.profileStatus(app.status)
        HStack(alignment: .top, spacing: 8) {
            AppIconTile(name: app.name, bundleID: app.id, size: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: [app.name, app.versionText].compactMap { $0 }.joined(separator: " ")).fontWeight(.medium)
                Text(status.text)
                    .font(.callout)
                    .foregroundStyle(status.isWarning ? Color.orange : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
