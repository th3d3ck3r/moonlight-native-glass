## 🌙 MoonlightLG 1.3.11.0 · Crimson Glass

- ⚡ **Smoother streams with overlays open.** Statistics, status, controls, the hardware monitor and the stream title bar now use solid surfaces while streaming. Glass blur over live video was redrawn for every frame and could cause stutter. Prefer the glass look? Turn on **Settings → Overlay → Glass Effects Over the Stream**.
- 🎬 **Seekable recordings.** Hosts send very few keyframes, so long **Original Stream Quality** recordings were slow to seek. When you stop a recording, MoonlightLG now re-saves it in the background with a keyframe every 2 seconds. While you are still streaming it runs at a gentle pace so the stream keeps priority; the original file is replaced only after the new one is verified. Turn it off in **Settings → Recording → Make Recordings Seekable**.
- 🛠️ **Build it yourself without Xcode.** Double-click **Build MoonlightLG.command** in the source: it checks Apple's Command Line Tools, downloads Qt into the project folder and builds the app.
- 🍎 **Apple Silicon only.** MoonlightLG now builds for Apple Silicon Macs only.
- 🧹 Removed leftover code and unused build jobs.

### 📦 Downloads

Use the Apple Silicon ZIP on **macOS 15 or later**. The assets include complete corresponding source, dependency sources and notices, and SHA-256 checksums.

Stable build **70** was built from `2570b4206e50a8cf6336681b629bcc6ec22b6ec2`. [macOS validation](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/47051433938) · [Xcode validation](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/47051434165)
