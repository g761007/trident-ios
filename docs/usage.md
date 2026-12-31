# Using Trident

This page covers the everyday workflow: apps, devices, installing, results, device IDs, keyboard shortcuts, Wi-Fi devices, iOS Simulators and where Trident looks for builds. Back to the [README](../README.md).

## How to use

1. **Apps** (sidebar, top): every app you build in Xcode while Trident runs appears here, numbered ⌘1–⌘9 in the order it was added. You can also drop an `.app` or [`.ipa`](#installing-an-ipa) on the window or choose **File ▸ Choose .app or .ipa…** (⌘O). The numbers never move: removing an app (right-click ▸ **Remove from List**) leaves its number empty, and pressing an empty number only beeps and says so.
2. **Choose an app** (click, ⌘1–⌘9, or ⌘K to move to the list). Its page shows the build (with a build menu for Debug, Release, archives and other folders) and one row per device. The checks become **that app's last batch**: the devices you installed it to last time, connected or not. An app you never installed starts with nothing checked.
3. **Check devices** in the table, or pick a group in the device menu of the bottom bar (**Save Checked Devices as Group…** makes one). The table header shows the counts and where the checks come from (*Based on Lumen's last batch*, *Edited · Revert*).
4. **Install** with the button in the bottom bar or ⌘R. It reads the build on disk at that moment, installs to the checked devices that are ready, and skips the rest with the reason in their row. The second line of the bottom bar tells you what to look at first (orange = warning).
5. **Results stay on the app's page.** Retry a failed device (⌥⌘R retries all failed); if Xcode built a new version meanwhile, the buttons say *Retry → (319)* before you press them. Cancel one device or all (⌘.).
6. **Log** (⌥⌘L or the toolbar): a drawer above the bottom bar, filterable by device. Hide the sidebar with ⌃⌘S.

Nothing is ever installed automatically.

## What Trident does for you

- **Which build goes where:** results belong to their app's page; switching apps replaces the checks with that app's last batch; the bottom bar names the exact build and devices; ⌘ numbers are fixed.
- **Several devices at once:** up to 3 installs at the same time (`ios-deploy` devices, Wi-Fi devices and simulators one at a time). One device failing never stops the others. To change the limit, see [Advanced settings](advanced-settings.md#installs-at-the-same-time).
- **Checks before installing:** iOS older than the app's minimum, iPhone-only app on an iPad (or the reverse), device missing from the provisioning profile, expired profile, a build signed for the App Store or TestFlight. Click the orange tag to read why; **Install anyway** applies to that device, that app and that build only, and a new build turns the check back on.
- **Clear results:** one row per device with the installed build, the cause of a failure and the next step; counts that always add up ("3 devices: 2 installed · 1 skipped"); a notification when a batch finishes while you are in another app. When an install fails, see [Troubleshooting](troubleshooting.md).
- **On device:** each row shows what Trident last installed on that device ("On device: Lumen (317) · yesterday").
- **Accessibility:** VoiceOver labels, and announcements when the target changes.
- **Language:** the interface is in English and Traditional Chinese.

## Device IDs and registration

Right-click a device in the table or in the sidebar:

- **Copy Device ID** copies its UDID, also for a device that is not connected now. A simulator has this item only.
- **Copy Name and ID** copies both on one line, for the person who manages your developer account.
- **Copy for Apple Registration** and **Export for Apple Registration…** give the tab-separated text Apple takes under *Register multiple devices* (device ID, name and platform, with a header row). On a checked device they cover every checked device, and the menu says how many; on an unchecked one, that device only. Simulators are left out.
- **Open Apple's Registration Page** opens the page in your browser. Trident never signs in and registers nothing by itself.
- **Device Info…** shows the model, iOS version and ID, and what the provisioning profile of each app in the list says: whether it includes this device, and until when it is valid. It looks at the build the sidebar shows. An `.ipa` can only be read while its app is chosen.

**When a device is not in the profile,** click its orange tag. **Register This Device…** copies the ID and opens Apple's page: paste it there. If checked devices are missing too, **Export These … Devices…** puts them and the one you clicked into one file, to be uploaded on the same site under *Register Multiple Devices*. Devices that are not checked are left out, because every registered device uses up one of the places in your account. After registering, update the provisioning profile and build again.

**When a new profile includes the device,** the tag changes to *A profile already includes this device: build again*. Trident reads the profiles Xcode keeps on this Mac (it never changes or downloads them) and says so only for a valid profile that is newer than the one in the build, for the same app, team and kind (development or distribution), and managed in the same way (by Xcode's automatic signing or by you). A wildcard profile counts only when the build uses the same wildcard App ID. If any of this can't be read, the tag keeps asking you to register the device. Click the tag to see the name of the profile. Trident can't tell whether the next build will install: with manual signing, for example, you have to choose that profile in Xcode first.

**Deploy ▸ Check Device IDs…** takes IDs you paste and says whether each has the form of a device ID, what the current app's profile says about it (in the same words as the table), and whether Trident knows the device. Trident never reads the clipboard by itself.

Device IDs are not written to Trident's own log lines. The output of Apple's tools, which the log also shows, can contain them.

## Keyboard shortcuts

| Shortcut | Action |
|----------|--------|
| ⌘1–⌘9 | Choose the app with that number |
| ⌘K | Move to the app list |
| ⌘O | Choose an `.app` or `.ipa` (**File ▸ Choose .app or .ipa…**) |
| ⌘R | Install |
| ⌥⌘R | Retry all failed devices |
| ⌘. | Cancel all |
| ⇧⌘R | Refresh devices |
| ⌥⌘L | Show or hide the log |
| ⌃⌘S | Show or hide the sidebar |

## Wi-Fi devices

- A device paired for network use (Xcode > Devices and Simulators > Connect via network) shows up as **Wi-Fi** when it is reachable.
- Before installing, Trident opens the connection (up to 20 seconds); if the device can't be reached you get a clear message. Wi-Fi installs are slower and stop after 10 minutes. `ios-deploy` is USB only.

## iOS Simulators

- Simulators that are already running (booted) are listed after your devices, marked **Simulator**, with their iOS version and model. Trident does not start or shut down simulators: start one in Xcode or the Simulator app.
- When Trident comes to the front it lists the running simulators again (devices are left alone), so a simulator you just started shows up by itself. ⇧⌘R refreshes everything.
- A simulator needs a **simulator build** (built with a simulator as the run destination, `*-iphonesimulator/*.app`); a device needs a device build. One install uses one build, so with a device build chosen, checked simulators are skipped, and the other way round. The row says so in grey (nothing is wrong with the device) and, with the bottom bar for checked ones, offers **Use Simulator Build** (or **Use Device Build**) when the app has one; otherwise the row says how to make one.
- Before you choose a build, small icons show which kinds an app has: a phone for a device build, a Mac with a phone for a simulator build. They sit under the app's ⌘ number in the list and before each build in the build menu (and in the **+** menu). The title also marks a chosen simulator build (*Debug · Simulator*). *Launch after install* works on simulators too and closes a running copy of the app first.
- Simulators install one at a time (their own queue), alongside your devices and within the same limit of installs at the same time.
- No simulator listed, or a simulator error you don't recognize: see [Troubleshooting](troubleshooting.md).

## Where Trident finds builds

- The newest device builds (`*-iphoneos/*.app`) and simulator builds (`*-iphonesimulator/*.app`) of each app in DerivedData, plus folders you add from the build menu. Simulator builds never push an app's device builds out of the list.
- The newest archives of each app in Xcode's Archives folder (or the location set in Xcode ▸ Settings ▸ Locations), marked *Archive* with their date. **Product ▸ Archive** and `fastlane` (`build_ios_app`) put the build they export there, while DerivedData can still hold an older one. An archive shows up by itself once it is finished. Only iOS apps that are signed are listed. An archive signed for the App Store or TestFlight can't be installed directly: you can still choose it, but Trident never suggests it as the newer build and only uses it by itself when the app has no other build.
- Up to three device builds, three simulator builds and three archives per app are listed, each with their own limit, newest first.
- A rebuilt app updates in place and is marked *Just built*.
- An app's bundle identifier may hold only letters, digits, hyphens, underscores and periods, and must not start with a hyphen. Xcode warns about other characters but builds the app, and a simulator may accept it; Trident does not. Such an app is not added to the list; if it is in the list from an earlier version, its page says why it can't be installed.
- You can always drop an `.app` or `.ipa` on the window or choose it with ⌘O. Trident does not search your project folders for `.ipa` files.

## Installing an .ipa

1. Drop the `.ipa` on the window, or choose it with ⌘O. A strip above the page shows the progress; **Cancel** stops it. Install is not available until it is done, so the build you see is the one that gets installed.
2. The app opens on its page with the build marked *.ipa*. Check the devices and install as usual.

- **It must be signed for direct install:** Development (*Debugging*), Ad Hoc (*Release Testing*) or Enterprise, with the device in its provisioning profile. An `.ipa` for the App Store or TestFlight can't be installed directly; Trident says so before installing. Trident never signs an app again.
- **It must be for devices.** An `.ipa` with a simulator build is not opened: a simulator app runs on your Mac itself, so Trident does not take one from a file that may come from anywhere. To install on a simulator, drop the `.app` of the simulator build.
- **The app remembers the `.ipa`,** not a copy of it. When you export to the same file again, Trident unpacks the new one when you come back to it or press Install, and shows the new build number first. If the `.ipa` is gone for a while, the page shows the app's newest other build; when the file is there again, Trident goes back to it in the same way. An `.ipa` that could not be opened is not tried again by itself until the file changes; ⌘R (when the page has no other build) or choosing the file again does it.
- **The unpacked copy is temporary.** It is in Trident's own folder in `~/Library/Caches`, and is deleted when you choose another app or build, or quit Trident. If Trident crashed, a later launch deletes what was left.
- **An `.ipa` is checked before it is opened.** Trident only unpacks it and never runs anything in it. It refuses files that would be written outside their folder, links that point outside the app, damaged or password-protected files, files that unpack to more than 4 GB or 100,000 files and folders or are packed suspiciously tightly, an `Info.plist` or provisioning profile over 4 MB, and an `.ipa` that does not hold exactly one iOS app.
