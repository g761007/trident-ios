//
//  EmptyStates.swift
//  Trident
//

import SwiftUI

/// First use (spec §5, AF11): two steps; the bottom bar already reads "Choose an app → choose devices".
struct FirstRunView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Put an app on your phones in two steps").font(.title2.weight(.semibold))
            Text("Then the bar at the bottom reads “Install app → devices”: click it or press ⌘R.")
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 12) {
                StepCard(number: 1, title: String(localized: "Build once in Xcode"),
                         text: String(localized: "A device build shows up in the Apps list on the left by itself."),
                         note: String(localized: "Or drop an .app or .ipa on the window · Choose… ⌘O"))
                StepCard(number: 2, title: String(localized: "Connect an iPhone"),
                         text: String(localized: "Connect it with a cable, unlock it and tap Trust. It shows up in the Devices list on the left."),
                         note: state.isRefreshing ? String(localized: "Looking for devices…") : nil,
                         busy: state.isRefreshing)
            }
        }
    }
}

struct StepCard: View {
    let number: Int
    let title: String
    let text: String
    var note: String?
    var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(number)")
                .font(.callout.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor))
            Text(title).font(.headline)
            Text(text).fixedSize(horizontal: false, vertical: true)
            if let note {
                HStack(spacing: 6) {
                    if busy { ProgressView().controlSize(.small) }
                    Text(note).foregroundStyle(.secondary)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.secondary.opacity(0.07)))
        .accessibilityElement(children: .combine)
    }
}

/// The one orange notice when no install tool was found (AF11).
struct ToolsMissingBanner: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack {
            Label("Xcode's command line tools were not found. Installing to devices needs them.",
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            Spacer()
            Button("Open Xcode") { state.openXcode() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.orange.opacity(0.12)))
    }
}

/// Another app's batch is running while this page is shown (spec §3.1).
struct OtherBatchStrip: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if state.isInstalling, let id = state.batchBundleID, id != state.currentBundleID,
           let entry = state.roster.entry(id), let batch = state.batch {
            let c = TargetCounts.batch(batch)
            HStack {
                ProgressView().controlSize(.small)
                Text("\(entry.displayName) is installing \(c.installed + c.failed + c.cancelled)/\(c.attempted)")
                Spacer()
                Button("Show") { state.switchApp(to: id) }.buttonStyle(.link)
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.12)))
        }
    }
}

/// An .ipa is being unpacked (with Cancel), or why it could not be opened.
struct IPAStrip: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        switch state.ipaStatus {
        case nil:
            EmptyView()
        case .unpacking(let name, let fraction):
            HStack {
                ProgressView(value: fraction).progressViewStyle(.circular).controlSize(.small)
                Text(UIText.unpacking(name, fraction: fraction)).monospacedDigit().lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel") { state.cancelUnpackingByUser() }.buttonStyle(.link)
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.blue.opacity(0.12)))
        case .failed(let name, let message):
            HStack(alignment: .firstTextBaseline) {
                Label {
                    Text(verbatim: UIText.ipaFailed(name, message)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .foregroundStyle(.orange)
                Spacer()
                Button("Close") { state.cancelUnpacking() }.buttonStyle(.link)
            }
            .font(.callout)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.12)))
        }
    }
}
