<p align="center"><img src="Resources/NotchGauge-Icon.png" width="128" height="128" alt="NotchGauge icon"></p>

# NotchGauge

[简体中文](README.zh-CN.md) · [Download](https://github.com/ZEH-Denia/NotchGauge/releases) · [GPL-3.0-only](LICENSE)

NotchGauge is a macOS notch dashboard for AI coding activity and usage. It brings agent tasks, remaining quotas and reset times into one place, with media controls and system status available from the same panel.

NotchGauge is independently maintained by ZEH-Denia and developed from [Duoasa’s QuotaView](https://github.com/Duoasa/QuotaView). The fork starts from [QuotaView 0.9.9 Build 3](https://github.com/Duoasa/QuotaView/commit/7c54abd0ed511dd7f39c1738db631b3c760ad303).

## What you can do

- Group tasks by project, pin sessions and choose a quiet period. Recent completion history is optional and stored locally.
- Compare observed usage with a suggested daily budget and see whether your quota is likely to last until reset. Estimates depend on verified readings and the selected agent.
- Use media controls and see volume, display brightness and keyboard backlight changes in the notch. The packaged app includes MediaRemoteAdapter for track information and playback controls.
- Use Settings → Menu Bar to hide, restore or reorder icons. Pause hiding to show them together, then turn it back on to restore the previous selection. Menu bar management requires macOS 27 or later.

## Install on macOS

Download the Universal DMG and its SHA-256 checksum from [GitHub Releases](https://github.com/ZEH-Denia/NotchGauge/releases). Open the DMG and drag NotchGauge to **Applications**.

The current Universal DMG is ad-hoc signed and has no Apple notarization ticket. If macOS says it cannot verify the developer or check the app for malicious software, confirm you downloaded the DMG from this repository and that its SHA-256 matches the release checksum. Then follow these steps.

1. Try to open NotchGauge in **Applications** and dismiss the alert.
2. Open **System Settings → Privacy & Security**, scroll to **Security**, and click **Open Anyway** for NotchGauge.
3. Click **Open** when prompted and authenticate if macOS asks.

This creates an exception for NotchGauge. [Apple Support](https://support.apple.com/en-us/102445)

### If macOS says NotchGauge is damaged

Confirm the DMG came from this repository and matches the published SHA-256 checksum. After copying the app to **Applications**, run this in Terminal. It verifies the app’s signature before removing its download quarantine flag.

```sh
codesign --verify --deep --strict "/Applications/NotchGauge.app" &&
  xattr -dr com.apple.quarantine "/Applications/NotchGauge.app"
```

Try opening NotchGauge again. If the checksum or signature check fails, download a fresh copy. Stop if macOS reports malware.

## Build from source

With Xcode and Swift 6, run the following commands from the repository root. The app targets macOS 14 or later.

```sh
xcodebuild -project QuotaView.xcodeproj -scheme QuotaView -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath .xcode-derived \
  CODE_SIGNING_ALLOWED=NO build
open .xcode-derived/Build/Products/Debug/NotchGauge.app
```

Run `swift test` with Swift 6.4 or later for the command-line test suite. To connect an existing local agent, open Settings and choose **Agent integration**. macOS may request Accessibility access for the features you enable.

## Package for distribution

Install [CMake](https://cmake.org/download/), run `python3 scripts/privacy/guard.py install-tool` to install the pinned privacy scanner, then run `./scripts/build-app.sh --preview --dmg` to build a Universal DMG and SHA-256 checksum in `dist/`. Omit `--dmg` to build a ZIP. The packaging script builds [MediaRemoteAdapter v0.9.1](https://github.com/ungive/mediaremote-adapter/tree/v0.9.1) from pinned source, includes its BSD 3-Clause license, and verifies the packaged app and widget.

Release and preview downloads use ad-hoc signing and carry no Apple notarization ticket. Distribution uses the `com.zeh.notchgauge` bundle ID. Users on 1.0.2 Build 2 or earlier need to manually install 1.1.0 or a later release from GitHub Releases. Checks are manual by default. In Settings > About, choose to check at launch, daily, or weekly. Daily and weekly checks run at the selected local time while the app is running. Weekly checks also let you pick the day. Automatic download and installation are off by default and can be enabled separately for scheduled or launch checks.

Preview builds keep the release update channel disabled. For an ad-hoc signed release DMG, use `./scripts/build-app.sh --adhoc --dmg`. On the Mac holding the NotchGauge update key, run `swift package resolve` and `./scripts/generate-appcast.sh dist v1.1.0`, substituting the current tag. For releases approved for in-app distribution, upload `appcast.xml`, the matching archive with its original name, and its checksum to the same release after verifying the code signatures, checksum, and Sparkle EdDSA signatures. The feed uses the DMG when available and otherwise uses the ZIP.

## Upstream and license

Upstream work is copyright © 2026 Duoasa. NotchGauge continues under the [GNU General Public License, version 3 only](LICENSE). Historical [MIT license notices](LICENSES/MIT.txt) and separately licensed components and assets retain their original terms.

Fork changes through 2026-12-05 include the NotchGauge name and icon, menu bar management, wider agent quota integration, and media and system status in the notch.
