# Troubleshooting

When an install fails, the row says what went wrong and what to do; the full tool output is in the log (⌥⌘L). Back to the [README](../README.md).

| Message | What to do |
|---------|------------|
| *&lt;device&gt; doesn't trust this Mac* | Unlock the device, tap **Trust** when asked (or pair it in Xcode > Devices and Simulators), then refresh (⇧⌘R). |
| *Developer Mode is off on &lt;device&gt;* | Turn it on in Settings > Privacy & Security > Developer Mode, restart the device, then try again. |
| *This build's provisioning profile doesn't include &lt;device&gt;* | Add the device to the profile and rebuild, or use a build whose profile includes it. See the next row. |
| *&lt;device&gt; is not in the app's provisioning profile* (orange tag, before installing) | Click the tag, then **Register This Device…**: it copies the device ID and opens Apple's registration page. After registering, update the profile (Xcode does it with automatic signing) and build again. Registering needs the Account Holder or Admin role; otherwise right-click the device, choose **Copy Name and ID** and send it to someone who has it. |
| *A profile already includes this device: build again* (orange tag) | The build still has the old profile inside, but a newer one on this Mac includes the device. Click the tag to see its name, then build again in Xcode. With manual signing, choose that profile first. |
| *&lt;device&gt; is locked* | Unlock the device and try again. |
| *The provisioning profile or signing certificate has expired* | Renew the profile or certificate, rebuild, then try again. |
| *Not enough storage on &lt;device&gt;* | Free up space on the device and try again. |
| *&lt;device&gt; was not found* | Check the USB cable and that the device is unlocked, then refresh. |
| *Can't reach &lt;device&gt; over Wi-Fi* / *The Wi-Fi install … timed out* | Keep the device unlocked, awake and on the same network as this Mac, or connect it with a USB cable. |
| *&lt;simulator&gt; is not running* | Start the simulator in Xcode or the Simulator app, then refresh devices (⇧⌘R). |
| *Needs a simulator build* / *Needs a device build* (row, before installing) | The chosen build is the other kind. Click **Use Simulator Build** (or **Use Device Build**), or build for that destination in Xcode (⌘B). |
| *Xcode's command line tools were not found* | Install Xcode (provides devicectl), or run `brew install ios-deploy`. |
| *Can't find a build of &lt;app&gt;* | The build was cleaned or built to another folder: build again, or choose the `.app` or `.ipa` (⌘O). |
| *This build is signed for the App Store or TestFlight* (orange tag, before installing) | Such a build can't be installed directly. Export it again for Release Testing (Ad Hoc) or Debugging (Development). |
| *Couldn't open &lt;file&gt;.ipa* | The reason follows in the same line. For *damaged*, *not signed* or *no provisioning profile*, export the `.ipa` again. For *a simulator build*, drop the `.app` of that build instead. *Not opened for safety* means the file would write or point outside its own folder, or is absurdly large: don't use it unless you know where it comes from. See [Installing an .ipa](usage.md#installing-an-ipa). |

If a message isn't recognized, Trident shows the tool's own message; press **Copy** in the log to share the full output.

**Simulators.** `simctl` reports errors as plain text, so for a simulator Trident only recognizes *is not running* and *Not enough storage*. Any other simctl error shows simctl's own message line as the row's title, never advice meant for a physical device (cable, pairing, provisioning profile); the full output is in the log.

**No simulators listed.** Trident lists only simulators that are already running (booted) and never starts one. If `simctl` doesn't answer within 15 seconds, Trident stops it and the log says *simctl … did not finish within 15 s and was stopped*; physical devices are still listed. This usually means the Simulator service is stuck: quit and reopen the Simulator app (or restart the Mac), then refresh devices (⇧⌘R).

A device skipped by a check before installing (orange tag) is not an install failure: click the tag to read why. See *Checks before installing* in [Using Trident](usage.md#what-trident-does-for-you).
