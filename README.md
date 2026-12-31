<p align="center">
  <img src="docs/images/icon.png" width="96" height="96" alt="Trident app icon">
</p>

<h1 align="center">Trident for iOS</h1>

<p align="center">
  <b>The right build, on the right iPhones. One keystroke.</b><br>
  A Mac app that installs your Xcode builds on real iPhones and iPads, over USB or Wi-Fi.
</p>

<p align="center">English · <a href="README.zh-TW.md">繁體中文</a></p>

<p align="center">
  <a href="https://github.com/g761007/trident-ios/releases/latest"><img src="https://img.shields.io/github/v/release/g761007/trident-ios" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-blue" alt="macOS 26 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-yellow" alt="MIT License"></a>
  <img src="https://img.shields.io/badge/Developer%20ID-notarized-brightgreen" alt="Signed with Developer ID and notarized">
</p>

<p align="center"><i>Formerly AppDeployX.</i></p>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/AF01-en-dark.png">
  <img src="docs/images/AF01-en-light.png" alt="Trident with the app Lumen, build 318, about to be installed on two test devices, Test A and Test B">
</picture>

<p align="center"><sub>Sample data: the apps and devices in this screenshot are made up.</sub></p>

```bash
brew install --cask g761007/tap/trident-ios
```

**[Download for Mac](https://github.com/g761007/trident-ios/releases/latest)** · Free · MIT · Signed and notarized

- **Always know what goes where.** The bottom bar names the exact build and the devices it will go to, before you press Install.
- **Check as many devices as you like.** Up to 3 install at the same time and the rest wait their turn. One device failing never stops the others.
- **Problems caught before installing.** iOS too old, device missing from the provisioning profile, expired profile, iPhone-only app on an iPad.
- **Results you can act on.** Each device shows what happened, why, and what to do next. Retry notices when Xcode has built something newer.

## Why Trident

Getting a fresh build onto a few test devices usually means switching destinations in Xcode, running again for each device, and then wondering which build each phone actually has.

Trident keeps that loop in one place. Every app you build in Xcode while Trident is open, for a device or a simulator, shows up in the sidebar under a fixed shortcut (⌘1–⌘9). Each app remembers the devices you installed it to last time, so the next install is one keystroke (⌘R). The bottom bar always reads like a sentence: this build, to these devices.

When something is off, Trident says so before installing, not after a failed run. If you know better, *Install anyway* applies to that one device, app and build only. Nothing installs unless you press Install.

Trident uses Apple's `xcrun devicectl`, which comes with Xcode, with `ios-deploy` as an optional fallback for iOS 16 and earlier.

## How it works

1. **Build in Xcode** while Trident is open. Trident picks up the new build (device or simulator) and marks it *Just built*.
2. **Pick the app** in the sidebar (⌘1–⌘9). Its devices from last time are checked again.
3. **Install** (⌘R). Each device shows its result, and you can retry the ones that failed.

## Features

- **Which build goes where:** the bottom bar names the build and devices; results stay on their app's page. [More](docs/usage.md#what-trident-does-for-you)
- **Several devices at once:** any number of devices; up to 3 install at the same time and the rest queue ([adjustable](docs/advanced-settings.md#installs-at-the-same-time)). `ios-deploy` devices, Wi-Fi devices and simulators install one at a time. [More](docs/usage.md#what-trident-does-for-you)
- **Checks before installing:** minimum iOS, iPhone or iPad, provisioning profile devices and expiry, with *Install anyway* per device, app and build. [More](docs/usage.md#what-trident-does-for-you)
- **Clear results:** one row per device with the cause of a failure and the next step. [Troubleshooting](docs/troubleshooting.md)
- **Retry with the newer build:** if Xcode built again, the Retry button shows the new build number first. [More](docs/usage.md#how-to-use)
- **Builds found for you:** the newest device and simulator builds in DerivedData, the newest archives in Xcode's Archives folder, plus folders you add. [More](docs/usage.md#where-trident-finds-builds)
- **Takes an `.ipa` too:** drop one on the window or choose it with ⌘O, for example the one your fastlane lane exports. [More](docs/usage.md#installing-an-ipa)
- **USB and Wi-Fi:** Wi-Fi installs are slower and stop after 10 minutes. [More](docs/usage.md#wi-fi-devices)
- **iOS Simulators:** simulators that are already running are listed after your devices and take a simulator build of the same app. [More](#ios-simulators)
- **Keyboard first:** ⌘1–⌘9, ⌘R, ⌥⌘R and more. [Shortcuts](docs/usage.md#keyboard-shortcuts)
- **English and Traditional Chinese** interface, with VoiceOver labels.

## iOS Simulators

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/SIM01-en-dark.png">
  <img src="docs/images/SIM01-en-light.png" alt="Trident with a simulator build of Orbit Notes chosen: two iOS Simulators are checked, and three test devices are shown in grey with a Use Device Build link">
</picture>

<p align="center"><sub>Sample data: the apps, devices and simulators in this screenshot are made up.</sub></p>

- **Running simulators only.** Simulators that are already running (booted) are listed after your devices, marked *Simulator*. Trident never starts, shuts down or erases a simulator: start one in Xcode or the Simulator app, and it shows up when you come back to Trident.
- **A simulator needs a simulator build.** Build the app with a simulator as the run destination. Trident finds those builds in DerivedData next to your device builds.
- **One kind of build per install.** With a simulator build chosen, your devices are skipped, and with a device build, the simulators are. Those rows turn grey (nothing is wrong with them) and offer **Use Device Build** or **Use Simulator Build**, which switches the build in one click.
- **See which builds an app has.** Small icons under the app's ⌘ number, and in the build menu, show whether there is a device build (a phone), a simulator build (a Mac with a phone), or both.
- **Their own queue.** One simulator installs at a time, alongside your devices, within the same limit of 3 at the same time.

More: [iOS Simulators in Using Trident](docs/usage.md#ios-simulators).

## Requirements

| Component | Requirement |
|----------|-------------|
| macOS | 26.0 or later (Apple Silicon or Intel) |
| Xcode | Required: provides `xcrun devicectl` and builds the `.app` bundles you install |
| ios-deploy | Optional: only for devices devicectl can't install on (iOS 16 and earlier), USB only. [Setup](docs/advanced-settings.md#ios-deploy-ios-16-and-earlier) |
| Devices | Physical iPhone / iPad over USB or Wi-Fi, paired with this Mac (you tapped **Trust**), with Developer Mode on; or an iOS Simulator that is already running |
| App bundle | A device build (`.app`, an Xcode archive or an `.ipa`) signed with a provisioning profile that includes the device (Development, Ad Hoc or Enterprise, not App Store or TestFlight); a simulator build for simulators |

Trident is a Developer ID app, not on the Mac App Store. It runs without the App Sandbox because it runs `xcrun devicectl` and `ios-deploy`, reads `.app` bundles and `.ipa` files anywhere on disk and watches DerivedData and Archives.

## Install & updates

- **Homebrew** (from the developer's own tap, not the main Homebrew repository):

  ```bash
  brew install --cask g761007/tap/trident-ios
  ```

  Naming the cask in full tells Homebrew to trust this one cask from the tap. Remove it with `brew uninstall --cask trident-ios` (add `--zap` to also delete its settings, including any AppDeployX 1.2 settings on this Mac).
- **Download:** get `Trident-<version>.zip` and `Trident-<version>.zip.sha256` from [GitHub Releases](https://github.com/g761007/trident-ios/releases/latest). Optionally check it with `shasum -a 256 -c Trident-<version>.zip.sha256` (it prints `OK`), unzip, and move `Trident.app` to Applications. The app is signed with Developer ID and notarized, and is a universal build (Apple Silicon and Intel).
- **Updates** (from 1.3 on): choose **Trident ▸ Check for Updates…**. On its second launch Trident asks whether it may check automatically; it never installs an update without asking, and waits for a running install to finish before it relaunches. Updates are signed (Sparkle EdDSA).

## Upgrading from AppDeployX

Trident 1.3 is the next version of AppDeployX, with a new name and a new bundle id. AppDeployX 1.2 cannot update itself, so install Trident once by hand or with Homebrew. On first launch Trident copies your AppDeployX settings and leaves AppDeployX unchanged (only `brew uninstall --cask --zap trident-ios` also deletes them). Details: [Upgrading from AppDeployX 1.2](docs/upgrading-from-appdeployx.md).

## Docs

- [Using Trident](docs/usage.md): step by step, keyboard shortcuts, Wi-Fi devices, iOS Simulators, where builds come from
- [Troubleshooting](docs/troubleshooting.md): what each install message means and what to do
- [Advanced settings](docs/advanced-settings.md): ios-deploy, forcing an install tool, installs at the same time
- [Upgrading from AppDeployX 1.2](docs/upgrading-from-appdeployx.md)
- [Building from source](docs/building.md): build, test, release script, project structure
- Release notes: [1.6.0](docs/release-notes/1.6.0.md) (copy and register device IDs, "build again" hint), [1.5.0](docs/release-notes/1.5.0.md) (builds from Xcode archives and `.ipa` files), [1.4.1](docs/release-notes/1.4.1.md) (log updates no longer freeze the window during installs), [1.4.0](docs/release-notes/1.4.0.md) (install to booted iOS Simulators; simulator builds and build kind icons), [1.3.0](docs/release-notes/1.3.0.md) (renamed to Trident; app sidebar with fixed ⌘ numbers; per-app last batch; build checked before retry; Traditional Chinese; in-app updates and Homebrew), [1.2.0](docs/release-notes/1.2.0.md) and [1.1.0](docs/release-notes/1.1.0.md) (as AppDeployX), [changelog](CHANGELOG.md), [all downloads](https://github.com/g761007/trident-ios/releases)

## FAQ

**Is it free?**
Yes. Trident is free and open source under the MIT License.

**Is this affiliated with Apple?**
No. Trident is an independent project. It uses `xcrun devicectl`, which comes with Xcode.

**Does it install anything automatically?**
No. Nothing is installed until you press Install (⌘R). App updates are never installed without asking.

## Feedback

Found a bug or have an idea? [Open an issue](https://github.com/g761007/trident-ios/issues). If an install failed, press **Copy** in the log and include the output; remove device names or anything else you don't want to share.

## License

MIT. See [LICENSE](LICENSE).

Thanks to [ios-deploy](https://github.com/ios-control/ios-deploy), which this app started on and still uses for older devices.
