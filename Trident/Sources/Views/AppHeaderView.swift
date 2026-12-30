//
//  AppHeaderView.swift
//  Trident
//

import SwiftUI
import UniformTypeIdentifiers

/// The app's title row: icon, name, "Just built" / "Not installed yet", one line of facts,
/// the build menu and "Show in Finder".
struct AppHeaderView: View {
    @EnvironmentObject var state: AppState
    let entry: AppEntry
    @State private var isChoosingApp = false
    @State private var isChoosingFolder = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AppIconTile(name: entry.displayName, bundleID: entry.id, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.displayName)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                    if state.justBuilt, let date = state.appInfo?.buildDate {
                        Badge(text: String(localized: "Just built · \(date.formatted(.relative(presentation: .named)))"), color: .blue)
                    } else if state.currentRecord == nil, state.appInfo != nil {
                        Badge(text: String(localized: "Not installed yet"), color: .secondary)
                    }
                }
                Text(meta)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            buildMenu
            Button {
                state.showInFinder(entry.id)
            } label: {
                Image(systemName: "folder")
            }
            .disabled(state.appURL == nil)
            .help(Text("Show in Finder"))
            .accessibilityLabel(Text("Show in Finder"))
        }
        .fileImporter(isPresented: $isChoosingApp, allowedContentTypes: AppState.openableTypes) { result in
            if case .success(let url) = result { state.selectApp(url, source: "chooser") }
        }
        .fileImporter(isPresented: $isChoosingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result { state.addBuildFolder(url) }
        }
    }

    /// "4.2.0 (318) · Debug · built 11:58 · com.example.lumen"; when the build is gone,
    /// "Last: 1.0 (7) · Debug · 2 wk ago · path no longer exists".
    private var meta: String {
        guard let info = state.appInfo else {
            if case .badBundleID = state.buildState { return AppBundleInfo.cleaned(entry.id) ?? "" }
            if let last = entry.lastSeen { return UIText.lastSeenMeta(last) }
            return entry.id
        }
        var parts = [info.versionText].compactMap { $0 }
        if let config = configuration { parts.append(config) }
        if let date = info.buildDate {
            parts.append(String(localized: "built \(AppRow.when(date))"))
        }
        parts.append(info.bundleIdentifier)
        return parts.joined(separator: " · ")
    }

    /// "Debug", or "Debug · Simulator" for a simulator build.
    private var configuration: String? {
        guard let config = state.appURL.flatMap(LastSeenBuild.configuration(of:)) else { return nil }
        return state.appInfo?.platform == .simulator ? Self.withSimulatorMark(config) : config
    }

    static func withSimulatorMark(_ configuration: String) -> String {
        configuration + " · " + String(localized: "Simulator")
    }

    private var buildMenuTitle: String {
        if state.appURL == nil, state.isUnpacking { return String(localized: "Unpacking…") }
        if case .badBundleID = state.buildState { return String(localized: "Choose another build") }
        guard case .ready(let build) = state.buildState else { return String(localized: "Build not found") }
        if let configuration { return String(localized: "Build \(build) · \(configuration)") }
        return String(localized: "Build \(build)")
    }

    /// "✓ 4.2.0 (318) · Debug · Simulator · 5 min ago"; the icon before it shows the kind of build.
    private func menuItemText(_ build: BuildCandidate) -> String {
        let isCurrent = build.appURL.standardizedFileURL == state.appURL?.standardizedFileURL
        let config = build.platform == .simulator ? Self.withSimulatorMark(build.configuration) : build.configuration
        return "\(isCurrent ? "✓ " : "")\(build.info.versionText ?? "") · \(config) · \(UIText.buildDate(build))"
    }

    private var buildMenu: some View {
        let builds = state.builds(of: entry.id)
        let missing = state.buildState == .missing && !state.isUnpacking
        return Menu {
            Section("Builds of \(entry.displayName)") {
                ForEach(builds) { build in
                    Button {
                        state.selectApp(build.appURL, source: "build menu")
                    } label: {
                        Label { Text(verbatim: menuItemText(build)) } icon: { Image(systemName: BuildKindIcons.symbol(build.platform)) }
                    }
                    .accessibilityLabel(Text(verbatim: UIText.buildKind(build.platform) + ", " + menuItemText(build)))
                }
            }
            Button("Choose .app or .ipa…") { isChoosingApp = true }
            Divider()
            Button("Add Build Folder…") { isChoosingFolder = true }
            if !state.extraBuildFolders.isEmpty {
                Menu("Remove Build Folder") {
                    ForEach(state.extraBuildFolders, id: \.self) { path in
                        Button(AppBundleInfo.visible(path)) { state.removeBuildFolder(path) }
                    }
                }
            }
        } label: {
            Text(buildMenuTitle)
        }
        .fixedSize()
        .overlay {
            if missing { RoundedRectangle(cornerRadius: 6).stroke(.orange, lineWidth: 1.5) }
        }
        .help(Text("Choose another build"))
        .accessibilityLabel(Text(state.appInfo.map { String(localized: "Build: \($0.versionText ?? "") \(configuration ?? ""), click to choose another build") }
                                 ?? String(localized: "Build not found, click to choose a build")))
    }
}

/// Small coloured capsule ("Just built", "Not installed yet", "Mixed builds").
struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }
}

/// Small icons for the kinds of build an app has (a phone: device build; a Mac with a phone:
/// simulator build), so the kind shows before a build is chosen.
struct BuildKindIcons: View {
    let platforms: Set<BuildPlatform>

    static func symbol(_ platform: BuildPlatform) -> String {
        platform == .simulator ? "macbook.and.iphone" : "iphone"
    }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(BuildPlatform.allCases.filter(platforms.contains), id: \.self) { platform in
                Image(systemName: Self.symbol(platform))
                    .help(Text(UIText.buildKind(platform)))
            }
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
}
