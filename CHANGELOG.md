# Changelog

All notable changes to Trident (called AppDeployX up to 1.2.0) are listed here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). Dates are the
GitHub release dates. The full notes for each version are in
[docs/release-notes](docs/release-notes), and downloads are on
[GitHub Releases](https://github.com/g761007/trident-ios/releases).

## [Unreleased]

## [1.6.0] - 2026-12-31

Build 8. [Release notes](docs/release-notes/1.6.0.md).

### Added

- Right-click a device to copy its ID, or its name and ID, also while it is not connected. For several checked devices, copy or export the file Apple takes for registering multiple devices.
- **Register This Device…** on the orange tag of a device that is not in the provisioning profile: copies the ID and opens Apple's registration page.
- The orange tag says so when a newer profile on this Mac already includes the device, with the name of that profile and the advice to build again.
- **Device Info…**: model, iOS version, ID, and whether each app's profile includes the device and until when it is valid.
- **Deploy ▸ Check Device IDs…**: paste IDs to check their form, the current app's profile and whether Trident knows the device.

### Fixed

- After building again at the same path, the provisioning profile of the new build is used. Until now Trident kept the one of the build before, so a device added to the profile was still skipped until the build was chosen again.

## [1.5.0] - 2026-12-30

Build 7. [Release notes](docs/release-notes/1.5.0.md).

### Added

- Xcode archives are listed with the other builds of an app, marked *Archive* with their date. The location set in Xcode is used, and a new archive shows up by itself. Archives have their own limit of three per app, so they and DerivedData builds never push each other out.
- Install an `.ipa`: drop it on the window or choose it with ⌘O. It is unpacked into a temporary folder of Trident's own and checked first; files that would land outside that folder, links that point outside the app, damaged files and absurd sizes are refused. Only `.ipa` files for devices are taken; for a simulator, drop the `.app`.
- A build signed for the App Store or TestFlight is stopped before installing, with the kind of export to use instead.

### Changed

- **Choose .app…** is now **Choose .app or .ipa…**.
- An app whose bundle identifier holds spaces, Chinese or other non-English letters, or symbols other than hyphens, underscores and periods, or starts with a hyphen, could usually be installed on a simulator before. It is now stopped, and Trident says why. App names (also when they come from the name of a folder) are shown without control characters and cut at 100 characters.

## [1.4.1] - 2026-12-22

Build 6. [Release notes](docs/release-notes/1.4.1.md).

### Changed

- New log lines wait while the mouse is held down to select text, and the log does not follow new lines while selected text is on screen.

### Fixed

- New log lines no longer freeze the window during an install. Known issue: it can still stutter briefly when an install starts or ends on each device.
- The log stays in place when it is scrolled up; it follows new lines again once it is back at the end.

## [1.4.0] - 2026-12-18

Build 5. [Release notes](docs/release-notes/1.4.0.md).

### Added

- Install to booted iOS Simulators. Simulators that are already running are listed after physical devices, marked **Simulator**, with their model and iOS version. Install and *Launch after install* work as on a device. Trident never starts, shuts down or erases a simulator.
- Simulator builds of each app are found in DerivedData (`*-iphonesimulator/*.app`) next to device builds, and are marked *Simulator* in the title and the build menu.
- One kind of build per install: with a device build chosen, checked simulators are skipped, and with a simulator build, checked phones are skipped. **Use Simulator Build** / **Use Device Build** switches the build in one click.
- Build kind icons in the sidebar, the build menu and the **+** menu show whether an app has a device build, a simulator build or both.
- Simulators install one at a time in their own queue, within the same limit of 3 installs at the same time.

### Changed

- A device that needs the other kind of build is shown in grey with a neutral icon, not orange.
- Traditional Chinese: the device list is titled 「裝置」, and a simulator row says 「模擬器上：…」 instead of 「手機上：…」.

### Fixed

- simctl errors never show advice meant for a physical device (cable, pairing, provisioning profile); unknown errors show simctl's own message.
- After a device-build install where a phone failed, choosing the simulator build no longer offers a Retry that would do nothing.
- A stuck Simulator service no longer stops the device list from refreshing: each `simctl list` call is stopped after 15 seconds.
- A device row with no status text no longer shrinks and moves to the centre.

## [1.3.0] - 2026-12-12

Build 4. [Release notes](docs/release-notes/1.3.0.md).

AppDeployX is renamed **Trident**, with a new icon and the bundle id `io.github.g761007.trident-ios`. AppDeployX 1.2 cannot update itself: install Trident once by hand or with Homebrew.

### Added

- On first launch, Trident copies the AppDeployX 1.2 settings without changing them. `ForceBackend` is not copied.
- Apps in the sidebar with fixed ⌘1–⌘9 numbers; a removed app leaves its number empty.
- Each app remembers its last batch: choosing an app checks the devices it was last installed to, and the table header says where the checks came from, with **Revert to last batch**.
- A batch's results show on that app's page only; another app's Install button waits while one app installs.
- The build is read from disk right before installing; if Xcode built a new version after a failure, Retry says so first and each device shows its actual build.
- One status line in the bottom bar, ordered by importance, with counts that add up.
- Each device shows its model under its name.
- Traditional Chinese interface.
- In-app updates with Sparkle (**Trident ▸ Check for Updates…**, waits for a running install before relaunching) and the Homebrew cask `g761007/tap/trident-ios`.
- Menu **Deploy**: Install (⌘R), Retry Failed (⌥⌘R), Cancel All (⌘.), Switch App (⌘K), App 1–9, Refresh Devices (⇧⌘R).

### Changed

- Install Anyway applies to one device, one app and one build; a new build turns the check back on.
- New layout: the app's page with its build menu and device table, the log as a drawer above the bottom bar (⌥⌘L, was ⇧⌘L), and a sidebar that can be hidden.
- The recent builds keep the newest 3 builds of each app. When an app's build is gone, the header shows the last build Trident saw.

### Removed

- **Install Again** (choosing the app and pressing Install does the same).
- The new-build banner (the header updates in place and says *Just built*).
- The recent-apps list (the sidebar replaces it).

## [1.2.0] - 2026-12-11

Released as AppDeployX 1.2.0, build 3. [Release notes](docs/release-notes/1.2.0.md).

### Added

- Install to several devices at once, up to 3 at a time; a device that isn't ready is skipped instead of stopping the batch. Cancel one device or all (⌘.).
- Batch results: one row per device and a summary line, the same error explained once, **Retry Failed**, **Retry** per device, **Launch All** and **Copy Summary**.
- **Install Again** (⌘R) for the last batch's app and devices.
- Device groups.
- Recent Xcode builds from DerivedData, with extra search folders.
- A banner when Xcode finishes a newer build of the chosen app. Nothing is installed automatically.
- Checks before installing: minimum iOS version, device family, provisioning profile devices and expiry, with **Install anyway**.
- A notification when a batch finishes in the background, with the failed count on the Dock icon.
- Hidden setting `MaxConcurrentInstalls` (default 3).

### Changed

- New layout: sidebar with groups and devices, the app and its results on the right, the log in a drawer (⇧⌘L).
- The app card shows the version, bundle id and build time.
- Log lines about a device start with its name, and the log can show one device only.

## [1.1.0] - 2026-12-11

Released as AppDeployX 1.1.0, build 2. [Release notes](docs/release-notes/1.1.0.md).

### Added

- Devices are listed and apps installed with `xcrun devicectl`; `ios-deploy` is optional and only used for devices devicectl can't install on (iOS 16 and earlier).
- Wi-Fi devices, tagged **Wi-Fi** or **USB**.
- Clear results under the Install button, with the cause and next step for common failures.
- Launch after install (devicectl devices).
- **Choose…** button next to the drop zone.
- The log is selectable and has a **Copy** button.
- The release zip is signed with Developer ID and notarized.

### Changed

- Install is the default button and shows why it is disabled.
- Non-.app drops are rejected.
- Cancelling shows "cancelled" instead of a failure.
- Refresh is locked while installing, and the selected device stays selected after a refresh.
- One window only; closing it quits the app.

## 1.0

AppDeployX 1.0 has no tag, GitHub release or release notes. The app's first commit
(2025-11-19) has version 1.0 (build 1) and installs `.app` bundles with `ios-deploy` over USB.

[Unreleased]: https://github.com/g761007/trident-ios/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/g761007/trident-ios/releases/tag/v1.6.0
[1.5.0]: https://github.com/g761007/trident-ios/releases/tag/v1.5.0
[1.4.1]: https://github.com/g761007/trident-ios/releases/tag/v1.4.1
[1.4.0]: https://github.com/g761007/trident-ios/releases/tag/v1.4.0
[1.3.0]: https://github.com/g761007/trident-ios/releases/tag/v1.3.0
[1.2.0]: https://github.com/g761007/trident-ios/releases/tag/v1.2.0
[1.1.0]: https://github.com/g761007/trident-ios/releases/tag/v1.1.0
