<div align="center">

![MoonlightLG](readme-assets/images/moonlightlg-banner.svg)

# 🌙 MoonlightLG

### Your games. Your Mac. A native interface.

**1.4.1.5 · Crimson Glass · Apple Silicon · Moonlight Qt 6.2.0**

[![Download](https://img.shields.io/badge/Download-1.4.1.5-crimson)](https://github.com/th3d3ck3r/moonlight-native-glass/releases/tag/moonlightlg-v1.4.1.5)
![macOS](https://img.shields.io/badge/macOS-15%2B-silver)
![Apple Silicon](https://img.shields.io/badge/Apple_Silicon-arm64-blue)
![Updates](https://img.shields.io/badge/Updates-Manual-8A2BE2)
[![License](https://img.shields.io/badge/License-GPLv3-blue)](https://github.com/th3d3ck3r/moonlight-native-glass/blob/moonlightlg-v1.4.1.5/LICENSE)

A native macOS client for Sunshine and compatible GameStream hosts, including VibePollo.
A near-black **Crimson Glass** interface, deep-red accents, native navigation, and the Moonlight streaming engine underneath.

[📦 Download](#-download) · [✨ Features](#-features) · [🖼️ Screenshots](#-screenshots) · [🚀 Install](#-install-and-connect) · [🎛️ Controls](#-stream-controls) · [🛠️ Build](#-build-from-source)

</div>

🎬 This release adds a **Recordings** library, one shared window for the library and streams, and much more customization in **Settings → Appearance**, **Library** and **Overlay**.

## 📦 Download

### 🌙 MoonlightLG 1.4.1.5

| Your Mac | Package |
|---|---|
| 🍎 **Apple Silicon — M1 and newer** | [**Download Apple Silicon-only ZIP**](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.4.1.5/MoonlightLG-1.4.1.5-arm64.zip) |

[📝 Release notes](https://github.com/th3d3ck3r/moonlight-native-glass/releases/tag/moonlightlg-v1.4.1.5) · [🔐 SHA-256 checksums](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.4.1.5/SHA256SUMS.txt) · [📚 Changelog](https://github.com/th3d3ck3r/moonlight-native-glass/blob/main/CHANGELOG.md) · [Earlier releases](https://github.com/th3d3ck3r/moonlight-native-glass/releases)

**Requires macOS 15 or later.** Apple Silicon-only includes arm64 code throughout the app, bundled engine, frameworks, and plugins. This release delivers the Apple Silicon-only package; earlier Intel/Universal packages remain in [release history](https://github.com/th3d3ck3r/moonlight-native-glass/releases).

## ✨ Features

| | What you get |
|---|---|
| 🫧 **Native macOS interface** | Sidebar, toolbar, game cards, pairing sheets, and native Settings. Liquid Glass on macOS 26+, with standard native styling on macOS 15. |
| 🌑 **Crimson Glass** | Near-black surfaces, crimson accents, matching moon artwork, and rounded controls. Turn it off in Appearance for Light, Dark or Match System with an accent color of your choice. |
| 🎨 **Customization** | App icon, startup animation and animation speed in **Appearance**. Favorites, sorting, card size, the computer to open at launch, and what happens when a stream ends in **Library**. |
| 🪟 **One window** | The library and the stream share one window: the stream opens where the library is and keeps that size, and the library returns where the stream was. |
| 🛰️ **Apollo connection screen** | Watch the spacecraft reach the moon, follow real connection status, and choose **Continue to Stream** when ready. |
| 🎮 **Game library** | Host discovery, manual addresses, pairing, artwork, search, favorites, launch, wake, rename, hide/show games, and host-game quit actions. |
| 🎛️ **Stream controls** | Native title controls, input capture/release, fullscreen controls, playback volume/mute, and menu bar access. |
| 🎛️ **Native Touch Bar** | Library, Apollo and stream controls; crimson volume slider, six statistics pages and auto-scaling three-minute graphs. Optional full width is off by default and restores the system Control Strip on focus loss. |
| 📊 **Stream statistics** | Crimson Glass cards, original stream readings, and optional rolling sparklines. Choose which readings appear, with warning colors for latency and dropped frames. |
| 🖥️ **Local hardware monitor** | CPU, memory, network, thermal status, and GPU data where available. Adjust its position, size, opacity, metrics, and refresh cadence. |
| 🎬 **Recording & replay** | Optional recording/replay plugin with Original Stream Quality and hardware-encoding options. Enable it in Recording settings before a stream. |
| 🎞️ **Recordings library** | Clips in the library sidebar, grouped by host and game, with thumbnails, search, built-in playback, trimming without re-encoding, Keep, and optional Auto-Cleanup. |
| 🔊 **Independent playback audio** | Local volume and mute controls preserve the recorder's source audio. |
| 🌙 **Menu bar companion** | Reopen the library, restore an existing stream, open Settings, or quit. |
| 📦 **Manual updates** | Install a newer package when you choose. |

## 🖼️ Screenshots

| 🌑 Crimson Glass library | 🎛️ Stream controls |
|---|---|
| ![MoonlightLG Crimson Glass library](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.3.10.3/main-dark.png) | ![MoonlightLG native stream controls](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.3.10.3/overlay-controls-dark.png) |

<details>
<summary>🚀 Startup, Settings, and About</summary>

![MoonlightLG startup](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.3.10.3/native-startup-warp.png)
![MoonlightLG video settings](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.3.10.3/settings-video.png)
![MoonlightLG About](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.3.10.3/about-dark.png)

</details>

*Captured from the 1.3.10.3 app with sample hosts; new screenshots come with the next release. These images show the interface; they are not streaming benchmarks.*

## 🚀 Install and connect

1. Download the package for your Mac and extract the ZIP.
2. Quit any running copy, then move **MoonlightLG.app** into **Applications**, replacing the previous copy if you are updating.
3. Open MoonlightLG. Packages are ad-hoc signed and verified, but not Developer ID signed or notarized. If macOS blocks opening, use **System Settings → Privacy & Security → Open Anyway**.
4. Allow **Local Network** access. Discover your host or add its address, then pair it in MoonlightLG.
5. Choose a game or Desktop. When the Apollo screen says Connected, click **Continue to Stream**.

Updating MoonlightLG preserves its existing preference and pairing identities. Pairing is separate from stock Moonlight and Enhanced clients.

<details>
<summary>🔐 Verify a download</summary>

Download `SHA256SUMS.txt` alongside the ZIP. For the Apple Silicon package, open that folder in Terminal and run:

```bash
shasum -a 256 MoonlightLG-1.4.1.5-arm64.zip
```

Compare the result with the matching filename in `SHA256SUMS.txt`.

</details>

## 🎛️ Stream controls

| Default shortcut | Action |
|---|---|
| **Control–Option–Shift–Q** | Hide the stream window while keeping the session connected |
| **Control–Option–Shift–O** | Show or hide stream controls |
| **Control–Option–Shift–B** | Disconnect without quitting the host game |
| **Start + Select + L1 + R1** | Controller disconnect shortcut |

Closing a windowed stream hides it. Click its game card, **Resume Stream**, or the menu bar moon to bring it back. Shortcuts can be customized in Settings. **Disconnect and Exit** also quits the host game.

## 🆕 In 1.4.1.5

- 🎞️ Browse, play and trim your recordings in the new **Recordings** section of the library sidebar. New clips are named after the host, game and date.
- 🪟 Use one window for the library and streams. A windowed stream keeps the library's size and place, also after leaving fullscreen.
- 🎨 Choose Light, Dark or Match System, an accent color, the app icon, startup animation and animation speed in **Settings → Appearance**.
- ⭐ Pin favorite games, sort games, resize cards and pick the computer to open at launch in **Settings → Library**.
- 📊 Choose which statistics appear, with warning colors, opacity and the controls bar position, in **Settings → Overlay**.
- 🎞️ Pick frame rate and bitrate from presets in **Settings → Video**, or check **Custom** for exact values.
- ⚡ Seek quickly in long Original Stream Quality recordings, with smoother play while overlays are open.
- ⚙️ Search all settings, restore defaults per section, and export or import everything.

## 🧪 Validation and compatibility

Release packages are built from the tagged source and published only after the automated tests, a signature check, and a check that every bundled Mach-O file contains exactly the arm64 slice. Every uploaded file is downloaded again and checked against `SHA256SUMS.txt` before the release goes public.

The bundled engine is **Moonlight Qt 6.2.0**. Codec, HDR, hardware decoding, controller, and recording support depend on your Mac and host. CI does not measure live-host latency or establish streaming correctness on every physical Mac. Physical Touch Bar gestures, graph legibility, guarded private full-width APIs, long recording playback, HDR, surround audio and live-host performance still require on-device acceptance.

For a problem report, include your Mac model, macOS version, host software, window mode, and what happened. **Open Engine Logs** is available from the app menu. [🐛 Report an issue](https://github.com/th3d3ck3r/moonlight-native-glass/issues).

## 🛠️ Build from source

### Easiest: one double-click

1. Install Apple's **Command Line Tools** with the macOS 26 SDK: run `xcode-select --install` in Terminal, or let the script open the installer for you. The full Xcode app is **not** needed.
2. Unzip the source package into a folder whose path has **no spaces** (for example `~/Developer/MoonlightLG`).
3. Right-click **Build MoonlightLG.command** → **Open** (the first time only; macOS asks because the script was downloaded).

The script checks macOS, the Command Line Tools and their SDK, the compilers and free disk space. Xcode's Metal and asset compilers are not part of the Command Line Tools, so the build uses the compiled animations and artwork in `prebuilt/visual-resources` (from the 1.3.10.3 release, verified against the current sources); if you have Xcode, it compiles them from source instead. On the first run it downloads a private Python and Qt 6.11.2 into `build/xcode-dependencies` (about 1.5 GB, nothing installed system-wide), uses the Moonlight dependency package bundled in `deps/`, builds for your Mac, and shows the finished `MoonlightLG.app` in Finder. Later builds reuse the downloads. A full log is saved to `build/build-log.txt`.

### Manually

Use the Command Line Tools for Xcode 26 (or Xcode 26+), Qt 6.11.2, and Python 3.10+:

```bash
git clone --recurse-submodules --branch moonlightlg-v1.4.1.5 https://github.com/th3d3ck3r/moonlight-native-glass.git
cd moonlight-native-glass
bash scripts/build-native-macos.sh arm64
```

Open **MoonlightLG.xcodeproj** for the main app, Startup Preview, and UI Preview schemes. The app and corresponding source archive are built from the commit the release tag points to. Development happens on `main`; each release is a tag.

## 💛 Credits & license

**About MoonlightLG → Licenses & Notices** opens the bundled offline copyright and license texts. **Corresponding Source** opens the complete release source package, including application submodules and pinned dependency source archives.

[📦 Corresponding source](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.4.1.5/MoonlightLG-1.4.1.5-source.tar.gz) · [📜 Third-party notices](https://github.com/th3d3ck3r/moonlight-native-glass/releases/download/moonlightlg-v1.4.1.5/THIRD_PARTY_NOTICES.txt)

Built on [Moonlight Qt](https://github.com/moonlight-stream/moonlight-qt) and [moonlight-common-c](https://github.com/moonlight-stream/moonlight-common-c), with a native SwiftUI/AppKit frontend. Original copyright and license attribution are retained.

The computer home layout (artwork header, main action and Apps section) is inspired by [Moonlight macOS Enhanced](https://github.com/skyhua0224/moonlight-macos-enhanced) by skyhua0224. It is MoonlightLG's own SwiftUI implementation; no code was copied.

[GPL-3.0 license](https://github.com/th3d3ck3r/moonlight-native-glass/blob/moonlightlg-v1.4.1.5/LICENSE)

This software is based in part on the work of the FreeType Team.
This software is based in part on the work of the Independent JPEG Group.
