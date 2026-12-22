# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project

Trident (formerly AppDeployX; repository `g761007/trident-ios`) is a macOS SwiftUI utility that installs `.app` bundles onto one or several physical iOS devices at once over USB or Wi-Fi, and onto booted iOS Simulators. It drives Apple's `xcrun devicectl` (primary, ships with Xcode) and falls back to `ios-deploy` (optional, `brew install ios-deploy`, USB only) for devices devicectl can't install on; simulators go through `xcrun simctl`. One app target, one unit test target (`TridentTests`, Swift Testing). The only Swift package is Sparkle (in-app updates), pinned to an exact version; `Package.resolved` is committed. Interface: English (development language) and Traditional Chinese.

## Build & Test

```bash
# Debug build
xcodebuild -project Trident.xcodeproj -scheme Trident -configuration Debug build

# Unit tests (no device needed; all tool output comes from fixtures; the scheme runs them in English)
xcodebuild test -project Trident.xcodeproj -scheme Trident -destination 'platform=macOS'

# Signed + notarized release zip into dist/ (identity and profile only via env vars)
DEVELOPER_ID_APPLICATION=... NOTARY_PROFILE=... scripts/release.sh

# After the GitHub release is live: appcast item + cask update in local checkouts (never pushes)
scripts/prepare-update.sh dist/Trident-<version>.zip <gh-pages checkout> <tap checkout>
```

Full release process, Sparkle keys, approvals and what is frozen after 1.3.0: `docs/releasing.md`.

The shared scheme is committed (`xcshareddata/xcschemes/Trident.xcscheme`; its TestAction sets `language = "en"`). There is no lint configuration. Verifying real installs needs a paired iPhone/iPad; never put device UDIDs in commits or fixtures (fixtures are de-identified, example apps are fictional: Lumen, Tidepool, Orbit Notes, Quill).

Checking the interface without a device: Debug builds accept `-UIFixture AF01` … `AF15` (mockups in `docs/design/1.3/`) and `SIM01` (phones and simulators, a simulator build chosen; the README simulator screenshots), plus `-UIFixtureAppearance dark` and `-AppleLanguages "(zh-Hant)"`. Fixtures use a throwaway settings store and never list devices, scan builds, start Sparkle or install. Launch the binary with `DEVELOPER_DIR=/nonexistent -ApplePersistenceIgnoreState YES` as extra safety.

## Project settings that matter

- `ENABLE_APP_SANDBOX = NO` is required: the app spawns `xcrun devicectl` and `ios-deploy`, reads arbitrary `.app` bundles, and opens DerivedData. Do not enable the sandbox. Hardened runtime is on; no entitlements are needed for spawning child processes.
- `MACOSX_DEPLOYMENT_TARGET = 26.0`, `SWIFT_VERSION = 5.0`, `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor` (mark pure types `nonisolated` so tests and background work can use them).
- Bundle ids: Release `io.github.g761007.trident-ios`, Debug `io.github.g761007.trident-ios.debug` (development never shares settings with an installed Trident), tests `io.github.g761007.trident-ios.tests`. After 1.3.0 ships the Release bundle id, Team ID, `SUFeedURL` and the file name `Trident.app` are frozen (Sparkle cannot update across a change).
- `Trident/` and `TridentTests/` are `PBXFileSystemSynchronizedRootGroup`s: new files are picked up without editing `project.pbxproj`. Files in `TridentTests/Fixtures/` are bundled as test resources (load them with `Fixture`).
- Version: `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in the pbxproj. `CURRENT_PROJECT_VERSION` is Sparkle's version: a whole number that must grow every release.
- `INFOPLIST_FILE = Config/Trident-Info.plist` is merged into the generated Info.plist (`GENERATE_INFOPLIST_FILE` stays on). It holds `SUFeedURL` and `SUPublicEDKey`; it must stay outside the synchronized `Trident/` group, or it is copied as a resource too. `SUPublicEDKey` holds the owner's real Sparkle public key (it must match `generate_keys -p`, which `scripts/release.sh` checks). If it is ever reset to the placeholder `REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY`, the updater is not started and `scripts/release.sh` refuses to run.
- Sparkle EdDSA private key: owner's login keychain only. Never run `generate_keys` (except the owner), never read, export or store the private key anywhere.
- Strings: `Trident/Resources/Localizable.xcstrings` (en + zh-Hant). Command-line builds do not add new keys to the catalog; `TranslationCoverageTests` compares the keys the build extracted (`*.stringsdata`) with the catalog and fails on a missing zh-Hant translation or mismatched format arguments. Format glue such as `"%@ · %@"` is marked `shouldTranslate: false`. Log lines stay English.

## Architecture

`Trident/Sources/`:

- `TridentApp.swift` — single `Window` scene (no File > New Window), `DeployCommands` (Deploy menu: ⌘R, ⌥⌘R, ⌘., ⌘K, ⌘1–9, ⇧⌘R), `SidebarCommands`, ⌥⌘L, ⌘O; `AppDelegate` quits when the last window closes. `AppState.forLaunch()` returns a UI fixture in Debug when asked.
- `AppState.swift` (`ObservableObject`, main actor) — the app's observable object: stored state, persistence through `SettingsStore`, refresh, log buffering. The log lines are in a second one, `LogStore`, so that a new line redraws the log drawer only. Behaviour in `AppState+Apps` (roster, switching, ⌘ slots), `+Batch` (install/retry/cancel, records, overrides), `+Groups`, `+Builds`, `+Status` (rows, counts, status line). Created as a `@StateObject` and injected via `.environmentObject`.
- `BatchEngine.swift` (main actor) — runs a batch: one `Task` per device, `AsyncLimiter` slots, serial lanes, cancel one/all, rerun, launch; publishes `BatchRun` to `AppState` via `onChange`.
- `ContentView.swift` — `NavigationSplitView` (sidebar 180–260, default 196) and `DetailView`. `Views/` — `SidebarView` (apps with ⌘ numbers, devices), `AppHeaderView` (build menu), `DeviceTableView` (header counts and basis, rows, preflight popover), `LogDrawer` (+ `LogTextView`), `TargetBarView` (device/group menu, `StatusLineView`, the one prominent button), `EmptyStates`.
- `Model/` — pure, unit tested: `AppRoster` (fixed ⌘ slots: highest ever + 1, never reused), `AppBatchRecord` (per-app last batch), `TargetRules`, `OverrideRules` (Install Anyway per device × app × build), `RetryRules` + `TargetCounts`, `StatusLine` (4 levels), `BuildIdentity`, `BatchPlanner`, `Preflight`, `InstallGate`, `InstallPhase`, `BatchModels`, `Device`, `DeviceGroup`/`GroupRules`, `LastBatch` (1.2 format, migration only), `ProvisioningProfile`, `AppBundleInfo` (+ `BuildPlatform`: device or simulator build).
- `Settings/` — `SettingsStore` (injectable `UserDefaults`; throwaway suites for tests and the test host), `LegacyImport` (one-time copy from `com.tw.AppDeployX`, read only), `SettingsMigration` (1.2 → per-app model, `SettingsSchemaVersion` 2).
- `Strings/UIText.swift` — interface text built in code. `Debug/UIFixtures.swift` — Debug-only fixtures.
- `Builds/` — `BuildScanner` (fixed-depth DerivedData scan of `*-iphoneos` and `*-iphonesimulator`, newest 3 per bundle id and platform), `BuildWatcher` (FSEvents).
- `Backend/` — `DeviceBackend` protocol; `DevicectlBackend`; `IOSDeployBackend`; `SimctlBackend`; `BackendSelector` (pure); `ProcessRunner`; `AsyncLimiter` (actor); `ProfileReader` (`security cms -D`).
- `Errors/` — `DeployError` (kind, title, recovery, raw) and `ErrorTranslator` (rules tagged verified / binary / GUESSED).
- `Updates/Updater.swift` — `AppUpdater` (owns `SPUStandardUpdaterController`, started only with a real public key and never in the test host or fixtures), `UpdaterDelegate` + `RelaunchGate` (an update's relaunch waits for a running batch), and the `CheckForUpdatesView` menu item. Keep Sparkle code out of the views.

Key flows:

- **Processes** — every tool call goes through `ProcessRunner.run`, which streams output and terminates the process when the calling `Task` is cancelled. Cancelling a device = cancelling its job `Task` in `BatchEngine`.
- **Apps and targets** — the sidebar roster is the list of apps (bundle ids) in the order added; apps built after launch join it unless the user removed them. Choosing an app replaces every check with that app's last batch (offline devices included), else the group remembered for it, else nothing. **Nothing is ever checked or installed automatically.** Results show only on their own app's page.
- **Batch** — ⌘R re-reads the build on disk, then `BatchPlanner.plan` turns checked devices into `.queued` or `.skipped(reason, canOverride)` jobs: `InstallGate.deviceBlockReason` and `InstallGate.platformBlockReason` (not overridable) then `Preflight` (min iOS, device family, profile devices/expiry; overridable per device × app × build). `BatchEngine` runs queued jobs, at most `MaxConcurrentInstalls` (default 3) at once; ios-deploy devices, Wi-Fi devices and simulators each run one at a time. When it ends, the attempted devices become the app's record and installed ones go to the "On device" history. Retry compares the build first; a newer build is installed as a new batch merged into the record (mixed builds).
- **devicectl** — always `--json-output <temp file>`; never parse its terminal text. Only the non-deprecated `properties` object is read. Listed: physical iOS devices that are `connected` (wired or `localNetwork`) or `disconnected` + `localNetwork` with the `connectdevice` capability (Wi-Fi on demand). On-demand Wi-Fi devices get a `device info details --timeout 20` pre-connect that must report the `installapp` capability; Wi-Fi installs use `--timeout 600`. devicectl's minimum `--timeout` is 5.
- **ios-deploy** — `-c -j -t 3` (concatenated JSON objects, USB only) and `--id <udid> --bundle <path> --no-wifi`. No launch support.
- **Backend choice** — `BackendSelector.merge`: devicectl when it can install and iOS ≥ 17; otherwise ios-deploy if it sees the device; ios-deploy-only devices are added; simulators are appended; output is sorted USB first, simulators last. Hidden override: `defaults write io.github.g761007.trident-ios ForceBackend ios-deploy|devicectl` (Wi-Fi devices stay listed but blocked under ios-deploy; simulators are never affected).
- **Simulators (simctl)** — `simctl list devices booted --json` plus `list runtimes --json` (version, platform) and `list devicetypes --json` (`productFamily`, model name); never parse the runtime identifier (keys such as `iOS-27-2-iPhone19-4` exist). Only booted, available iOS simulators; `ConnectionType.simulator`, `BackendKind.simctl`. devicectl also lists simulators (`hardware.reality = simulated`); its filter keeps dropping them so none is listed twice. Install `simctl install <udid> <app>`, launch `simctl launch --terminate-running-process`; no JSON errors, so `ErrorTranslator.translate(simctlOutput:)` matches text ("Invalid device" verified); of the device rules only "not enough space" applies, anything else is `.unknown` with simctl's message line (never profile, cable or pairing advice). simctl has no timeout option: each `simctl list` runs with `ProcessRunner.run(timeout: 15)`, which terminates it and throws `ProcessTimeoutError` (logged; phones still refresh, no simulators listed). Trident never boots or shuts down simulators. Coming to the front calls `refreshSimulators()` (simulators only). One kind of build per batch: a build's platform comes from Info.plist `DTPlatformName` / `CFBundleSupportedPlatforms`, else the folder suffix; a mismatched device is skipped (not overridable) and the row and status line offer "Use Simulator Build" / "Use Device Build". An ended batch of the other kind than the chosen build is not the page's batch (`pageBatch`), so it offers no Retry.
- **State** — `InstallPhase.reduce` drives each device's row; once the user cancels a job (`didCancel`), its end state is always `.cancelled`. A launch failure keeps the install `.succeeded` with `launch: .failed`.
- **Logging** — `appendLog(_:device:)` buffers `LogLine`s on a private serial `logQueue`; a 0.1 s delayed flush moves them to `LogStore.lines` (`AppState.logStore`, last 2,000 lines). Device lines are prefixed `[name] ` and filterable. Background code logs through `AppState.logSink` / `logSink(for:)`, never by changing `logStore`. Never show the log in a SwiftUI `Text`: it lays out all lines for every new one (0.8 s at 2,000). `LogTextView` wraps an `NSTextView` that adds new lines at the end and removes the oldest at the start; line numbers (`LogStore.firstNumber`) tell it which. It follows new lines only while the end is showing and no selected text is on screen; otherwise the text on screen and the selection stay in place. It uses TextKit 1 with `allowsNonContiguousLayout` and lays out every line at once: TextKit 2 hung in an endless loop when old lines were removed, and estimated heights make the text jump.
- **Updates** — Sparkle with its defaults: asks about automatic checks on the second launch, never installs silently. Feed: `https://g761007.github.io/trident-ios/appcast.xml` (`gh-pages`). `scripts/release.sh` signs Sparkle inside-out (Installer.xpc, Downloader.xpc with `--preserve-metadata=entitlements`, Autoupdate, Updater.app, the framework, then the app; never `--deep`). The Homebrew cask `trident-ios` (`packaging/homebrew/`, published in the owner's tap) uses `auto_updates true`.
- **Persistence** — `UserDefaults` through `SettingsStore`: `AppRoster`, `AppBatchRecords`, `InstallHistory`, `CurrentAppBundleID`, `CheckedDeviceIDs`, `LastAppBundlePath`, `DeviceGroups`, `BuildSearchFolders`, `RemovedBundleIDs`, `LaunchAfterInstall`, `LogDrawerShown`, `LogDrawerHeight`, `SettingsSchemaVersion`, `LegacyImportDone`, optional `ForceBackend` and `MaxConcurrentInstalls`. 1.2 keys (`LastTargetsByBundleID`, `RecentAppBundlePaths`, `LastBatch`) are only read by the migration. UDIDs live only there, never in summaries, fixtures or commits.
