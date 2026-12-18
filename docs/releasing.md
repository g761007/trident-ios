# Releasing Trident

Trident (formerly AppDeployX) ships as a Developer ID signed, notarized zip on GitHub Releases. From the first
release that contains Sparkle, the same zip is also offered by:

- **Sparkle** (in-app updates): the appcast at `https://g761007.github.io/trident-ios/appcast.xml`,
  served by GitHub Pages from this repository's `gh-pages` branch.
- **Homebrew**: the `trident-ios` cask in the `g761007/homebrew-tap` repository
  (`brew install --cask g761007/tap/trident-ios`).

Every step that publishes something (tag, GitHub release, `gh-pages` push, tap push) needs the
owner's approval. The scripts only write local files.

Signing identities, notary profiles, team IDs and Apple IDs never go into the repository, commits,
pull requests or docs: they are passed as environment variables at run time.

## One-time setup (owner only)

### 1. Sparkle EdDSA keys

The private key is created on the owner's Mac and stays in the owner's login keychain. It never
goes into a file in this repository, a log, a pull request, CI or a chat with a bot.

The Sparkle tools come with the Sparkle package. After any build that resolved packages into a
known folder (for example `scripts/release.sh`, which uses `build/release/SourcePackages`), they are in
`<SourcePackages>/artifacts/sparkle/Sparkle/bin/`. To fetch them without a full release run:

```bash
xcodebuild -resolvePackageDependencies -project Trident.xcodeproj -clonedSourcePackagesDirPath build/SourcePackages
SPARKLE_BIN=build/SourcePackages/artifacts/sparkle/Sparkle/bin
```

Then, in your own Terminal:

```bash
# Creates the key pair, stores the private key in the login keychain and prints the public key.
"$SPARKLE_BIN/generate_keys"

# Backup: exports the private key to a file. Move it into your own encrypted offline backup,
# then delete the plain file.
"$SPARKLE_BIN/generate_keys" -x sparkle-private-key-backup.txt

# Prints the public key again at any time (reads the keychain; creates nothing).
"$SPARKLE_BIN/generate_keys" -p
```

Losing the private key means installed copies can no longer be updated by Sparkle (only by a
manual install or Homebrew), so keep the backup.

### 2. Put the public key in the app

Replace the placeholder in `Config/Trident-Info.plist`:

```xml
<key>SUPublicEDKey</key>
<string>REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY</string>
```

with the public key printed by `generate_keys -p` (a 44-character base64 string ending in `=`).
The public key is not a secret; commit the change. Check that the placeholder is gone:

```bash
grep -rn REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY Config/ || echo "placeholder removed"
/usr/libexec/PlistBuddy -c 'Print SUPublicEDKey' Config/Trident-Info.plist
```

`scripts/release.sh` refuses to run while the placeholder is present, and compares the key in
the built app with `generate_keys -p` before signing.

### 3. Appcast hosting and the tap (each needs approval once)

- Create the `gh-pages` branch with only `.nojekyll` (and later `appcast.xml`) and enable GitHub
  Pages for it. `scripts/prepare-update.sh` creates `appcast.xml` on first use.
- Add `Casks/trident-ios.rb` to `g761007/homebrew-tap` (the tap already exists for other tools),
  starting from `packaging/homebrew/Casks/trident-ios.rb`.

## Each release

1. **Version.** Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in the project.
   `CURRENT_PROJECT_VERSION` (`CFBundleVersion`) must be a whole number larger than every
   build in the appcast, or Sparkle will not offer the update. Write
   `docs/release-notes/<version>.md`: it is embedded in the update prompt (markdown).
   Add the version to `CHANGELOG.md` (move the `Unreleased` entries under it, with the date).

2. **Build, sign, notarize** (owner's Mac, normal shell with the real `HOME`):

   ```bash
   DEVELOPER_ID_APPLICATION="<identity>" NOTARY_PROFILE="<profile>" scripts/release.sh
   ```

   The script archives an unsigned Release build, then signs **inside-out** with Developer ID,
   `--timestamp` and the hardened runtime, never with `--deep`:

   1. `Sparkle.framework/Versions/B/XPCServices/Installer.xpc`
   2. `Sparkle.framework/Versions/B/XPCServices/Downloader.xpc` (with `--preserve-metadata=entitlements`)
   3. `Sparkle.framework/Versions/B/Autoupdate`
   4. `Sparkle.framework/Versions/B/Updater.app`
   5. `Sparkle.framework`
   6. `Trident.app`

   Sparkle ships these parts ad-hoc signed; notarization rejects the app if any of them keeps
   that signature. The script checks that every part carries the app's team and the hardened
   runtime, then notarizes, staples and verifies, and writes `dist/Trident-<version>.zip`
   and its `.sha256`. If codesign or notarytool fails, stop and look at the error; do not change
   keychain settings to get around it.

3. **Publish the GitHub release** (approval): merge, tag the merge commit, push only the tag,
   `gh release create v<version> --verify-tag --latest --notes-file docs/release-notes/<version>.md`
   with the zip and `.sha256` as explicit paths. Check the asset's digest equals the `.sha256`.

4. **Prepare the appcast and the cask** (local only):

   ```bash
   scripts/prepare-update.sh dist/Trident-<version>.zip <gh-pages checkout> "$(brew --repository g761007/tap)"
   ```

   It downloads the published asset and stops unless it matches the `.sha256`, signs the zip
   with `sign_update` (keychain; macOS may ask to allow access) and verifies the signature,
   adds the new item to the top of `appcast.xml`, sets `version`/`sha256` in the cask and runs
   `brew style` and `brew audit --cask --strict --online`. It commits nothing.

5. **Publish the appcast** (approval; reaches every installed copy): commit and push `gh-pages`.
   GitHub Pages may take a few minutes to serve the new file.

6. **Publish the cask** (approval): commit and push the tap.

Order matters: release asset, then appcast, then cask, so nothing points at a missing file.

## Rolling back

Sparkle never downgrades. To stop a bad update from spreading, remove its `<item>` from
`appcast.xml` and push `gh-pages` (approval). Users who already updated get a fixed release with a
larger build number. For Homebrew, revert the cask commit in the tap.

## How Homebrew and Sparkle work together

The cask declares `auto_updates true`, so Homebrew leaves updating to Sparkle: a plain
`brew upgrade` only reinstalls when the installed app is older than the cask, and
`brew upgrade --greedy` always reinstalls the same signed zip. Both channels download the same
GitHub release asset.

## Frozen after 1.3.0

Sparkle only updates an app with the same bundle id and the same Team ID, and it installs into
the existing path and file name. After 1.3.0 ships, never change:

- the bundle id `io.github.g761007.trident-ios`,
- the Developer ID team that signs the app,
- `SUFeedURL` (`https://g761007.github.io/trident-ios/appcast.xml`),
- the file name `Trident.app`.

The repository is renamed from `AppDeployX` to `trident-ios` before Pages is enabled: GitHub
redirects the repository web and git URLs, but not project Pages URLs. Never create a new
repository called `AppDeployX`.

## Users of AppDeployX 1.2.0 and earlier

Those versions have no Sparkle and a different bundle id (`com.tw.AppDeployX`), so they cannot
update themselves. They install Trident once by hand (or with Homebrew); on first launch Trident
copies their settings from the old domain without changing it. Later versions arrive through
**Trident ▸ Check for Updates…**.
