//
//  CheckIDsSheet.swift
//  Trident
//

import SwiftUI

/// "Check Device IDs…": the user pastes IDs, Trident says what they are. The clipboard is never
/// read by itself, and nothing typed here is kept.
struct CheckIDsSheet: View {
    @EnvironmentObject var state: AppState
    @State var text = ""

    var body: some View {
        let entries = DeviceIDCheck.entries(in: text)
        VStack(alignment: .leading, spacing: 10) {
            Text("Check Device IDs").font(.title3.weight(.semibold))
            Text("Paste one or more device IDs. A name next to an ID is fine.").foregroundStyle(.secondary)
            TextEditor(text: $text)
                .font(.body.monospaced())
                .frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.secondary.opacity(0.3)))
                .accessibilityLabel(Text("Device IDs"))
            if !entries.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(entries, id: \.self) { row($0) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 360)     // four entries with all their notes
                .fixedSize(horizontal: false, vertical: entries.count < 5)
            }
            HStack {
                Spacer()
                Button("Done") { state.isCheckingIDs = false }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 520)
    }

    private func row(_ entry: DeviceIDCheck) -> some View {
        let isID = if case .deviceID = entry { true } else { false }
        return VStack(alignment: .leading, spacing: 1) {
            Label { Text(verbatim: entry.text).font(.body.monospaced()).lineLimit(1).truncationMode(.middle) } icon: {
                Image(systemName: isID ? "checkmark.circle" : "exclamationmark.triangle").foregroundStyle(isID ? .green : .orange)
            }
            ForEach(state.notes(on: entry), id: \.self) {
                Text(verbatim: $0).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
