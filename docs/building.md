# Building Trident from source

Back to the [README](../README.md).

## Build and test

Open `Trident.xcodeproj` in Xcode (macOS 26 SDK) and run the `Trident` scheme, or build from the command line:

```bash
xcodebuild -project Trident.xcodeproj -scheme Trident -configuration Debug build
```

Unit tests (Swift Testing; no device needed; runs in English):

```bash
xcodebuild test -project Trident.xcodeproj -scheme Trident -destination 'platform=macOS'
```

Debug builds use the bundle id `io.github.g761007.trident-ios.debug`, so development never touches the settings of an installed Trident. Debug builds can also show the interface with made-up apps and devices (no device is touched): launch the binary with `-UIFixture AF01` (AF01–AF15, see `docs/design/1.3/`), optionally `-UIFixtureAppearance dark` and `-AppleLanguages "(zh-Hant)"`.

## Release (signed and notarized)

```bash
DEVELOPER_ID_APPLICATION="<identity name or SHA-1>" NOTARY_PROFILE="<notarytool profile>" scripts/release.sh
```

The script archives a Release build, signs Sparkle inside-out and then the app with Developer ID and the hardened runtime, notarizes and staples it, and writes `Trident-<version>.zip` with a SHA-256 file to `dist/` (gitignored). Identity and notary profile come only from environment variables. Sparkle keys, the appcast, the Homebrew cask and the release order are in [releasing.md](releasing.md).

## Why there is no App Sandbox

Trident runs without the App Sandbox: it runs `xcrun devicectl` and `ios-deploy`, reads `.app` bundles and `.ipa` files anywhere on disk and watches DerivedData and Archives. It is a Developer ID app, not for the Mac App Store.

## Project structure

```
Trident/Sources/
 ├─ TridentApp.swift, DeployCommands.swift  // Single window, menus (Deploy, ⌘1–9, ⌥⌘L…)
 ├─ AppState*.swift               // State and persistence; +Apps, +Batch, +Groups, +Builds, +Status
 ├─ BatchEngine.swift             // Runs a batch: concurrency limit, cancel, retry, launch
 ├─ ContentView.swift, Views/     // Sidebar, app header, device table, log drawer, target bar, empty states
 ├─ Model/                        // AppRoster (⌘ slots), AppBatchRecord, TargetRules, OverrideRules,
 │                                // RetryRules, StatusLine, BatchPlanner, Preflight, InstallPhase, Device…
 ├─ Settings/                     // SettingsStore, LegacyImport (from AppDeployX 1.2), SettingsMigration
 ├─ Strings/UIText.swift          // Interface text built in code
 ├─ Builds/                       // BuildScanner (DerivedData), ArchiveScanner, BuildWatcher (FSEvents), IPAUnpacker
 ├─ Backend/                      // devicectl and ios-deploy backends, ProcessRunner, AsyncLimiter
 ├─ Errors/                       // DeployError, ErrorTranslator
 ├─ Updates/                      // Sparkle updater, relaunch gate, Check for Updates…
 └─ Debug/UIFixtures.swift        // Debug-only interface fixtures
Trident/Resources/Localizable.xcstrings  // English and Traditional Chinese
TridentTests/                     // Unit tests and de-identified fixtures
Config/Trident-Info.plist         // Sparkle feed URL and public key
scripts/, packaging/homebrew/, docs/
```
