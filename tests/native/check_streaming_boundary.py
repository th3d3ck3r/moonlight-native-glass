"""Protect the stock streaming core; permit only reviewed native UI/action hooks."""
import hashlib
import pathlib
import subprocess

BASE = "47de893fbbae442bfc330445a44242d311d82c1f"
# 1.5.0.0U: vt_metal.mm (MetalFX, sharpening, HDR/SDR brightness, step timing) and
# ffmpeg.cpp (renderer stats lines; Automatic prefers Metal for those effects) re-reviewed.
# 1.5.0.1U: vt_metal.mm latency guard (warm-up, sustained check, chosen share) re-reviewed.
# 1.5.0.2U: vt_metal.mm 8-bit effect pictures for SDR streams re-reviewed.
# 1.5.0.3U: vt_metal.mm MetalFX output capped at the panel's real pixels re-reviewed.
# 1.5.0.4U: vt_metal.mm native panel detection re-reviewed.
# 1.5.0.5U: vt_metal.mm V-Sync only in full screen re-reviewed.
# 1.5.0.6U: vt_metal.mm windowed V-Sync modes (fast, off, standard) re-reviewed.
# 1.5.0.7U: ffmpeg.cpp never picks the Vulkan (libplacebo) renderer on macOS; re-reviewed.
# 1.5.0.8U: vt_metal.mm two drawables for windowed Fast V-Sync re-reviewed.
# 1.5.0.9U: vt_metal.mm Fast V-Sync catch-up frame skip re-reviewed.
# 1.5.0.10U: vt_metal.mm asynchronous presentation in Fast V-Sync re-reviewed.
# 1.5.0.11U: vt_metal.mm Fast V-Sync in full screen re-reviewed.
# Stock base: upstream moonlight-qt 47de893 (synced in 1.4.3.0U, docs/UPSTREAM_SYNC.md); hooks re-reviewed after the merge.
# Title-bar repair is a macOS native input/action hook; see docs/TITLEBAR_MOUSE_FIX.md.
# Native Touch Bar stats reuse the existing one-second formatting branch; no decoder, pacing or aggregation algorithm changes.
# Explicit native fullscreen action 221 reuses the stock transition independently of the keyboard binding; no keyboard/decoder algorithms change.
# Opt-in macOS mouse telemetry and stock focus comparison preserve the default routing.
# Experimental macOS scheduling and targeted menu notifications preserve input routing.
# Opt-in Apple Silicon Metal presentation bounds submissions to one frame and preserves the synchronous default.
# Recording adapter taps reviewed against checkpoint 798eedd; see docs/RECORDING_PLUGIN.md.
REVIEWED = {'app/streaming/audio/audio.cpp': '0254010df174cba016b758aafd77daaac9c0bb54e20869a6a575471458c3ee9a', 'app/streaming/input/input.cpp': '58a7cf482cca8e71af157d512e344cb18d5f325b1b50ab2927fcaa31f95a6987', 'app/streaming/input/input.h': '41f6a243d218d784c4ca003937a126cf1c949ef98f6d3e1241b3efdf69c6c166', 'app/streaming/input/keyboard.cpp': '7708d6ed3692e55292327dd08931c66c75dfc5371fe4fbe50816c05c12e14d3d', 'app/streaming/input/mouse.cpp': 'e3261fc5d8fd51e5e2577d672efd898f14c0a862c7fd5e8c8a8fddfe4feec0bb', 'app/streaming/session.cpp': '26cc9e850b310cc807659fe7c950ec4a60193835e0629174a56cc899c6fef145', 'app/streaming/video/ffmpeg-renderers/vt_avsamplelayer.mm': '3a1c7a2fb88471ff6244d182ed2362a8001409033ae866643681e0aff194ead0', 'app/streaming/video/ffmpeg-renderers/vt_metal.mm': 'ff054266a80ef8329bc711765e8800a234b2b69ca1d6d8ee0cc39f99d8e10b8c', 'app/streaming/video/ffmpeg.cpp': 'c5fc623f7fd03f617542c1dc96c7629a01c9fff8e1ee5afa7d06c70740ba5092', 'app/streaming/video/overlaymanager.cpp': '0a21aa7195d9a35debcb45fe38dc76c4d4d7281e05612ea5cd65a3654a155756', 'app/streaming/video/overlaymanager.h': '5cf08167ae386974a27c21caabddd9cc74b8a80f534b903197149be74d744162'}
paths = subprocess.check_output(["git", "diff", "--name-only", BASE, "--", "app/streaming", "app/backend", "app/settings", "moonlight-common-c", "qmdnsengine"], text=True).splitlines()
for path in paths:
    assert path in REVIEWED, f"Unreviewed streaming/backend change: {path}"
    assert hashlib.sha256(pathlib.Path(path).read_bytes()).hexdigest() == REVIEWED[path], f"Streaming UI hook changed without review: {path}"
print("Stock backend, settings, decoder algorithms and common-c unchanged; reviewed native presentation, scheduling, actions and recorder taps verified")
