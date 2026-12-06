# MoonlightLG changelog

## 🌙 1.5.0.18U — Plain red rings

- 🔴 The startup lock-in ring and the connection shockwave are plain deep red, without the bright edge from 1.5.0.16U and 1.5.0.17U. The startup ring is a little wider and stronger than the old pink one, so it shows as a ring and not only as the flash.
- Internal build 114.

## 🌙 1.5.0.17U — Startup ring that reads red

- 🔴 The startup lock-in ring gets the same treatment as the connection shockwave: a deep red band with a thin bright edge, so it stands out from the crimson smoke instead of blending into it.
- Internal build 113.

## 🌙 1.5.0.16U — Shockwave with a hot edge

- 🔴 Deep red alone was too close to the crimson smoke to read as a ring. The connection shockwave is now a wider deep red band with a thin bright edge at its front, so it stands out like the old pink ring did, but red.
- Internal build 112.

## 🌙 1.5.0.15U — Red startup ring

- 🔴 The ring that flashes around the moon when the startup animation locks in is now deep red too, painted over the smoke like the connection shockwave. The light glow at the centre of the flash stays.
- Internal build 111.

## 🌙 1.5.0.14U — A red shockwave you can see

- 🔴 1.5.0.13U added red light to the connection shockwave, but the smoke is already crimson, so the red disappeared into it. The wave now paints over the smoke in deep red instead of adding to it, so it reads as a distinct red ring on both the dark and the bright parts. The Touch Bar's moon pulse matches.
- Internal build 110.

## 🌙 1.5.0.13U — A red shockwave

- 🔴 The ring that pulses out from the moon when a connection completes is now deep crimson red instead of pale pink, and a little brighter so it still reads on the dark smoke. The Touch Bar's moon pulse matches.
- Internal build 109.

## 🌙 1.5.0.12U — Animation quality

- 🎚️ **Settings → Appearance → Animation Quality** sets how many pixels the startup and connection animations draw before they are scaled to the window: Low (at most 960 × 600, lightest), Balanced (1280 × 800, as before), High (1920 × 1200) or Full (every pixel, heaviest). Text and buttons stay sharp at every setting.
- Internal build 108.

## 🌙 1.5.0.11U — Fast V-Sync in full screen

- ⏱️ Fast V-Sync now applies in full screen too. With Asynchronous Metal Presentation, a window measured 20–30 ms until on screen on a base M1, lower than full screen's standard V-Sync at about 31 ms.
- ⚙️ **Settings → Video → Latency → V-Sync Mode:** Fast (default, everywhere), Fast but off in a window (lowest delay there, may tear), or Standard (waits for the display's timer, as stock Moonlight).
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 107.

## 🌙 1.5.0.10U — Asynchronous presentation in a window

- ⏱️ **Asynchronous Metal Presentation** only worked with the display link, so in a window with Fast V-Sync (which draws without it) every frame still waited for the GPU. Fast mode now honours the setting too: the frame is kept until the next one arrives instead of waiting.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 106.

## 🌙 1.5.0.9U — Fast V-Sync catches up

- ⏱️ With Fast V-Sync in a window, the time until on screen sometimes jumped from about 31 ms to 47 ms and stayed there: two stream frames arrived within one display refresh, and from then on every frame waited one refresh longer. When a finished frame has been waiting the whole time for about half a second (30 frames), MoonlightLG now skips one frame, which brings it back to about 31 ms. A skipped frame is logged.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 105.

## 🌙 1.5.0.8U — Shorter queue for Fast V-Sync

- ⏱️ Fast V-Sync in a window measured about 45 ms until on screen on a base M1 (standard: 50–65 ms). It now keeps two drawables instead of three, so at most one finished frame waits behind the one on screen. Full screen and the other modes keep three.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 104.

## 🌙 1.5.0.7U — Vulkan removed on macOS

- 🗑️ The Vulkan (libplacebo on MoltenVK) renderer showed no video in MoonlightLG's stream window, only sound, and crashed on disconnect. It is no longer offered: **Settings → Video → Video Renderer** lists Automatic, Metal and AVSampleBufferDisplayLayer, and Automatic always uses Metal, which carries MetalFX, sharpening, brightness and the renderer stats. A saved Vulkan choice uses Metal too.
- 🧩 Engine change in `ffmpeg.cpp` (renderer choice), recorded in the streaming-boundary check.
- Internal build 103.

## 🌙 1.5.0.6U — Fast V-Sync in a window, without tearing

- 🩹 1.5.0.5U turned V-Sync off in a window on the belief that a window cannot tear. On Apple Silicon it can, so windowed streams tore.
- ⏱️ **V-Sync in a Window** is now a choice in **Settings → Video → Latency**:
  - **Fast** (default): still synced, so no tearing, but each frame is drawn as soon as it arrives instead of waiting for the display link's next callback.
  - **Off:** lowest delay, may tear.
  - **Standard:** the same as full screen.
- Full screen always uses standard V-Sync when Vertical Sync is on. The mode switches automatically when you enter or leave full screen.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 102.

## 🌙 1.5.0.5U — Lower latency in a window

- ⏱️ In a window, macOS already composites the stream in step with the display, so it cannot tear, and the renderer's own V-Sync wait only added delay. Vertical Sync now applies in full screen only. On a base M1 MacBook Pro the time until on screen in a window dropped from about 50–65 ms to about 7 ms with V-Sync off. It switches automatically when you enter or leave full screen.
- ⚙️ **Settings → Video → Latency → V-Sync in a Window** brings the old behaviour back (off by default).
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 101.

## 🌙 1.5.0.4U — Finding the screen's real resolution

- 🖥️ 1.5.0.3U looked for the screen's real width in the widest display mode, but HiDPI modes report the pixels macOS draws (3360 for More Space), so MetalFX still upscaled to the full drawn size. It now uses the mode macOS marks as the panel's native one, or else the widest mode drawn at one pixel per point. On a 13" MacBook Pro that is 2560.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 100.

## 🌙 1.5.0.3U — MetalFX stops at the screen's real pixels

- 🖥️ On a scaled display, macOS draws more pixels than the screen has and shrinks them. On a 13" MacBook Pro set to More Space it draws 3360 × 2100 for a 2560 × 1600 panel. MetalFX upscaled to the drawn size, so about 70% of its work was thrown away. It now upscales only to the panel's real pixels, and the output step fills the window. That is less work on every scaled mode, including the default.
- ⚙️ **Settings → Video → Upscale To:** the screen's real resolution (faster, the default) or the window's full drawn size (the old behaviour).
- The stats overlay shows the real MetalFX output size, for example `MetalFX 1920×1080 → 2560×1600`.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 99.

## 🌙 1.5.0.2U — Faster MetalFX for SDR streams

- ⚡ For streams that aren't HDR, the pictures passed between the convert, MetalFX and output steps are now 8-bit, like the window, instead of 16-bit float. MetalFX reads and writes half the memory, which matters most on base M1 and M2 GPUs. HDR streams keep 16-bit. SDR brightness is still applied in the output step, so it is unchanged.
- 🧩 Engine change in `vt_metal.mm`, recorded in the streaming-boundary check.
- Internal build 98.

## 🌙 1.5.0.1U — MetalFX pausing too early

- 🛡️ MetalFX paused itself as "too slow" almost straight away. The latency guard paused at 15% of a frame (1.25 ms at 120 fps), and judged the first second, while the GPU was still raising its clocks. It now skips the first 180 frames and pauses only if upscaling stays over the limit for about two seconds.
- ⚙️ **Settings → Video → If MetalFX Is Slow:** pause above 40% of a frame (the new default), above 15% (lowest latency, the old behaviour) or never.
- 📊 The paused line now shows the time that caused it, for example `MetalFX paused (2.40 ms, 29% of frame; standard scaling)`. Upscale time turns amber from 25% of a frame and red from 40%.
- 🧩 Engine change in `vt_metal.mm` (guard), recorded in the streaming-boundary check.
- Internal build 97.

## 🌙 1.5.0.0U — Rendering: MetalFX, sharpening, brightness and timing

Everything here is off by default and set in **Settings → Video**. It applies to the next stream and uses the Metal renderer (Automatic picks Metal while any of it is on).

- 🔍 **MetalFX upscaling** (Apple Silicon): stream at a lower resolution and the Mac upscales to the window's exact pixel size with Apple's MetalFX Spatial upscaler, at any window shape (the picture keeps its aspect ratio). Only when the window is larger than the stream; standard scaling while you resize. HDR streams are upscaled in their PQ form. Quick setup buttons stream at 1080p or 1440p.
- 🛡️ **Latency guard:** if upscaling averages more than 15% of a frame's time, MetalFX pauses for that stream and standard scaling takes over. It runs in the same frame, so frames are not held back.
- ✨ **Sharpening** (0–100%), with or without upscaling: a contrast-limited unsharp mask that adds no halos.
- ☀️ **HDR brightness:** paper white (how bright normal content in an HDR stream looks) and a peak brightness limit. Only the HDR information given to macOS changes.
- 🔆 **SDR brightness** (100–300%) for streams that aren't HDR, on displays with EDR headroom such as XDR or HDR displays.
- ⏱️ **Renderer timing:** the stats overlay shows the Upscaling state and sizes (`MetalFX 1920×1080 → 3456×1944`), upscale time with its share of the frame (amber from 10%, red from 15%), sharpening, and convert, output and present (until on screen) times. **Settings → Overlay → Upscaling and Sharpening** shows or hides the MetalFX rows.
- 🎛️ **Touch Bar:** new **Render** (convert, output, present) and **FX** (mode, size, upscale time, with warning colours) pages, eight in all; the FPS card reads **FPS · FX** while upscaling. The FX page follows the overlay's Upscaling switch.
- 🧩 Engine changes in `vt_metal.mm` (effects pipeline and timing) and `ffmpeg.cpp` (renderer stats lines; Automatic prefers Metal for these effects), recorded in the streaming-boundary check. New `app/native/nativerenderstats.cpp`, covered by the stream stats test.
- Internal build 96.

## 🌙 1.4.5.1U — Thumbnails while the stream is hidden

- 🖼️ Recordings made thumbnails and read clip details only after a disconnect. They now wait only while the stream window is on screen: hide the stream (⇧⌃⌥Q or the red button) and new clips get their thumbnail, header picture and details right away. Playback in Recordings is still paused when the stream window comes back.
- Internal build 95.

## 🌙 1.4.5.0U — Recordings header

- 🎬 Recordings opens with a header like the computer page: the shown clip's thumbnail, blurred, behind its game, host, date and length.
- 🏷️ File details where a computer shows addresses: resolution and frame rate, codec and quality, HDR, size, file name and folder, plus Replay, Kept and Recording… badges. Resolution, frame rate and codec are read once from the movie and cached.
- 🖱️ Click a clip to show it in the header (the background fades to its thumbnail); double-click or **Play** to play it. With nothing clicked, the newest clip is shown.
- ▶️ **Play**, **Show in Finder** and **…** (Rename, Share, Keep, Move to Trash) sit in the header. Group, Sort, Layout and Select move to the **Clips** heading below it.
- The computer page and Recordings share one header layout and one blur-once helper.
- Internal build 94.

## 🌙 1.4.4.4U — Header updates when you hide the stream

- 🖼️ Hiding the stream window (⇧⌃⌥Q, the red button or Close Stream Window) also saves the current frame, so the library you come back to fades its header to where the stream is. The stream keeps running; the picture is written in the background.
- Internal build 93.

## 🌙 1.4.4.3U — Header shows where you left off

- 🖼️ The header uses the newest saved frame of any app on the computer, so it always shows your latest stream. Before, a Desktop frame always won, so ending a game stream (for example with ⇧⌃⌥Q) left an older Desktop picture in place.
- Internal build 92.

## 🌙 1.4.4.2U — Header frame is actually saved

- 🐛 The last frame was saved during the session's background cleanup, which runs after the engine reports the stream finished; the engine could exit first, so no picture was saved. It is now saved as the stream loop ends, before that report.
- Internal build 91.

## 🌙 1.4.4.1U — Header updates as you disconnect

- 🖼️ The computer page's header switches to the new picture as soon as the engine saves it when you disconnect (Disconnect, or ⇧⌃⌥Q), instead of waiting for the next reload.
- 🌫️ The old picture fades into the new one (0.8 s, following the animation speed setting) instead of changing at once.
- Internal build 90.

## 🌙 1.4.4.0U — Frosted computer header

Approach from [Moonlight macOS Enhanced](https://github.com/skyhua0224/moonlight-macos-enhanced) by skyhua0224; MoonlightLG's own implementation.

- 🖼️ The computer page's header shows a frosted picture of the computer: the last frame of your most recent stream (Desktop first), else a wide Desktop picture from the host, else box art. Computers that are off show it in grey.
- 🎞️ The engine keeps a frame every two seconds after a stream settles and, when the stream ends, saves the last one as a 960 px JPEG in `~/Library/Application Support/MoonlightLG/LastFrames`. It never leaves the Mac.
- ⚡ The picture is blurred once in the background and cached, instead of a live blur while drawing. The header is about a third of the window tall and fades into the Apps section.
- ⚙️ **Settings → Library → Computer Page**: turn off **Use Last Stream Frame as Header**, or **Delete Saved Frames**. Removing a computer deletes its frames.
- Internal build 89.

## 🌙 1.4.3.1U — Lighter connection screen

- ⚡ The connection animation draws at the same bounded resolution as the startup animation (at most 1280×800 pixels, scaled to the window). The scene looks the same; a maximized Retina window no longer renders every physical pixel, so the GPU load matches startup.
- 🪟 The connection status panel uses a solid surface instead of a live blur that was redone every frame.
- ⏸️ The connection animation stops drawing while its window is minimized, hidden or fully covered.
- Internal build 88.

## 🌙 1.4.3.0U — Moonlight upstream fixes

Merges the 100 Moonlight (moonlight-qt) commits since our Oct 4 base, up to 47de893. Highlights for Mac:

- 🖱️ macOS no longer throttles the stream's mouse updates (NSApplicationUpdateCycleEnabled).
- 🖥️ Video always comes back after switching fullscreen, even when the window size stays the same.
- 🎞️ Correct V-Sync waits at high frame rates, correct dropped-frame counts in the statistics, Pacer and overlay-callback race fixes, and correct Metal texture cache settings.
- 🔐 Pairing: the pairing key is no longer cut short at a zero byte (random pairing failures), plus stricter certificate, challenge and PIN checks, and the client certificate is kept out of logs.
- 🌐 HTTP timeouts, latest moonlight-common-c protocol fixes, audio restarts if playback fails, and gamepad fixes.
- 🧩 Our native stats overlay hook now runs under Moonlight's new overlay renderer lock. The streaming-boundary check uses 47de893 as its stock base; see docs/UPSTREAM_SYNC.md.
- Internal build 87.

## 🌙 1.4.2.0U — Computer home

Layout inspired by [Moonlight macOS Enhanced](https://github.com/skyhua0224/moonlight-macos-enhanced) by skyhua0224; MoonlightLG's own SwiftUI implementation.

- 🏠 Each computer opens on a home page: its artwork blurred behind a large header with the computer's icon, name, state, stream resolution and frame rate, address and host details.
- ▶️ One main button does the right thing for the computer: **Connect to Desktop**, play the running app, **Resume** the current stream, **Pair Computer** or **Wake Computer**. Round buttons beside it open Settings and the computer's actions (details, rename, wake, quit, reorder, remove).
- 🔲 The **Apps** section has a card size slider, which replaces Card Size in Library Options. HDR games show an HDR badge.
- Internal build 86.

## 🌙 1.4.1.5 — Recordings, customization and one window

Stable release of the 1.3.12.0U–1.4.1.5U work (and the unpublished 1.3.11.0).

- 🎬 **Recordings library.** Recordings live in the library sidebar, grouped by host and game, with thumbnails, search, built-in playback, trimming without re-encoding, rename, Keep and optional Auto-Cleanup. New clips are named after the host, game and date.
- 🪟 **One window.** The library and the stream share one window: the stream opens where the library is, keeps its size when windowed (also after leaving fullscreen), and the library comes back where the stream was. A hidden stream can be resumed from its game card or **Resume Stream**.
- 🎨 **Customization.** Light, Dark or Match System with an accent color when Crimson Glass is off, app icon choice, startup animation and animation speed. Library favorites, sorting, card size, the computer to open at launch, and what happens when a stream ends.
- 📊 **Stream overlays.** Choose which statistics are shown, warning colors for latency and dropped frames, statistics opacity, and the controls bar at the top or bottom. Overlays use solid surfaces by default; glass can be turned back on.
- 🎞️ **Frame rate and bitrate presets**, with **Custom** fields for exact values.
- 🎬 **Seekable recordings.** Original Stream Quality recordings are re-saved with regular keyframes so long clips seek quickly.
- 🌌 **Clean startup.** A full-window connection screen, and no window buttons, title or seams during the startup animation.
- ⚙️ **Settings** use a sidebar with search, Restore Defaults and Export/Import.
- 📦 Stable build 85 promotes the tested 1.4.1.5U behavior.

## 🌙 1.4.1.5U — Windowed stream keeps its place

- 🪟 A windowed stream now stays the size and place of the library window. Leaving fullscreen used to drop it back to a default centered window; it now returns to where it was.
- 🔁 Bringing a hidden stream back (Show Library, then resume) opens it where the library window is now, so the two windows follow each other.
- Internal build 84.

## 🌙 1.4.1.4U — No title flash at startup

- 🪟 Fixed "MoonlightLG" flashing in the top-left corner during the startup animation: the window re-showed its title partway through and it was only hidden again a moment later. The title is now kept hidden the instant it changes.
- Internal build 83.

## 🌙 1.4.1.3U — Full-window connection screen

- 🪟 The connection screen no longer leaves an empty title bar: the scene fills the whole window, edge to edge, with the status panel floating over the bottom. The window's normal title bar returns when the stream starts.
- ✂️ Removed the "MoonlightLG" and "APOLLO RENDEZVOUS" header from the connection screen.
- Internal build 82.

## 🌙 1.4.1.2U — Startup seam, actual fix

- 🌌 Fixed the dark vertical slot through the red haze at the start of the startup animation. The haze was cleared around the moon by horizontal distance only, which made a full-height slot while the moon was small; it is now cleared in a circle around the moon. (1.4.1.1U's shader change did not address this.)
- Internal build 81.

## 🌙 1.4.1.1U — Clean startup and connection windows

- 🌌 Fixed the dark vertical seam through the smoke at the start of the startup animation (a divide-by-zero in the shader while the moon's size was still 0).
- 🪟 Fixed the dark sidebar strip and sliding game cards when the library appears after startup: the library now lays out first, then fades in.
- 🧼 The close, minimize and full-screen buttons (and the window title) are hidden during the startup animation and on the connection screen, and return with the library and when the stream starts. Cancel, Escape, ⌘W and ⌘Q still work.
- The startup/connection shader changed, so building without Xcode's Metal compiler needs the prebuilt copies refreshed (builds with Xcode's command-line tools compile it from source).
- Internal build 80.

## 🌙 1.4.1.0U — Customization

**Appearance** (Settings → Appearance)
- 🎨 With Crimson Glass off, the Moonlight theme can be **Light, Dark or Match System**, with an **accent color**: your Mac's, Crimson, Sapphire, Emerald, Amber or Violet. The accent reaches the library, Settings, recordings, the connection screen, stream controls, statistics, hardware monitor and Touch Bar.
- 🖼️ **App Icon**: Match Theme, Crimson or Moonlight (Dock icon while running).
- 🌙 **Startup Animation**: Full, Short (double speed) or Off.
- ⏩ **Animation Speed**: Normal, Fast or Off for the crossfades between the library, streams and the recordings player. Reduce Motion always turns them off.

**Library** (new Settings → Library pane, and the library's Options menu)
- ⭐ **Favorites** stay at the top of a computer's games (Control-click a game).
- 🔤 **Sort Games**: Host Order, Name or Recently Played. **Card Size**: Small, Medium or Large.
- 🖥️ **Open at Launch**: the last used computer or a chosen one.
- 🚪 **When a Stream Ends**: show the library or quit MoonlightLG (not when hiding the stream or switching hosts).

**Stream overlays** (Settings → Overlay)
- 📊 **Statistics Shown**: choose stream details, bitrate, frame rates, host latency, network latency, dropped frames and timings.
- 🟠 **Warning Colors**: amber/red for high network latency, host latency and dropped frames.
- 🔅 **Statistics Opacity**, and the **stream controls bar at the top or bottom**.

**Recording**
- 🏷️ **File Names**: Host — Game — Date, Game — Date, Game — Host — Date or Date — Game.
- 🔔 **Notify When Saved** for recordings and instant replays.
- 📌 **Keep** a clip (Control-click) and **Auto-Cleanup**: move clips older than 30/60/90 days, or the oldest beyond 50–500 GB, to the Trash. Off by default; never during a stream; kept clips are never removed.

**Consistency and cleanup**
- Remaining hard-coded colors now come from the shared theme: stream title bar buttons, volume popover, statistics panel, replay indicator, Touch Bar overflow button and About links. The volume popover no longer shows the crimson wash with Crimson Glass off.
- Theme state for the engine's panels (appearance and accent) lives in one place, nativetheme.h.
- Settings → Library & Player is now **Recordings & Player**; Export/Import also carries the new library preferences.
- Recorder plugin ABI 7 (file name order). Statistics groups and warning levels are covered by the stream statistics test.
- Internal build 79.

## 🌙 1.4.0.4U — Recording thumbnails

- 🖼️ Fixed missing thumbnails: a clip listed while it was still being finished never got its thumbnail. The library now looks again once the clip is done, and retries the thumbnail when the clip finishes writing.
- If the usual frame (3 seconds in) can't be read, the first frame is used instead.
- Internal build 78.

## 🌙 1.4.0.3U — Test fix

- 🧪 The Settings number field no longer depends on the theme file, so the "Settings number fields" test builds it on its own again. No change in the app.
- Internal build 77.

## 🌙 1.4.0.2U — Frame rate and bitrate presets

- 🎞️ **Frame rate** is a dropdown of presets (30, 60, 90, 120, 144, 240 FPS) that includes your display's refresh rate, marked "(Display)"; rates above it are labeled. A **Custom** checkbox switches to an exact number (10–480).
- 📶 **Bitrate** is a slider in Mbps, like Moonlight (0.5–150, or up to 500 with Allow Higher Bitrates), with the recommended value for your resolution and frame rate and a **Use Recommended** button. A **Custom** checkbox switches to an exact Kbps field. The slider saves when you let go.
- 🎨 Number fields in Settings use a crimson focus ring with Crimson Glass instead of the system blue ring.
- The engine still stores plain FPS and Kbps values, so existing settings, Export/Import and Adjust Bitrate with Resolution are unchanged.
- Internal build 76.

## 🌙 1.4.0.1U — Consistent sidebars

- 🎨 Settings now uses the same split view as the library: the same sidebar background, gray symbols, row spacing and Crimson selection, instead of a gray panel with blue icons and a gray highlight.
- 🔍 The settings search field uses the theme's focus color instead of the system blue ring.
- 🎬 The Recordings sidebar entry matches the computer rows: two lines (clip count and size, or "New clips") and the same status dot.
- One shared sidebar row and selection style for the library and Settings.
- Internal build 75.

## 🌙 1.4.0.0U — Recordings library

- 🎬 **Recordings** in the library sidebar, in the same window. Clips are grouped by **host, then game** (or by game or date), with thumbnails, length, size and date, a grid or list view, search and sorting. Badges show **Recording…**, **Making seekable…** with progress, **Replay** and **HDR**. The folder is watched, so new, renamed and deleted files appear on their own. A dot marks new clips saved since you last looked.
- ▶️ Built-in playback with Apple's player (scrubbing previews, speed, Picture in Picture, full screen, HDR), swapping in place with the same crossfade as streams. Command–[ goes back; Shift–Left/Right Arrow move between clips. Playback resumes where you left off.
- ✂️ **Trim** without re-encoding (instant, same quality), saved as a new copy or replacing the original. **Rename**, **Show in Finder**, **Share**, and **Move to Trash** with Undo, one clip or several at once with the space freed.
- 🏷️ New recordings are named `Host — Game — 2026-12-03 09.15.mov` and carry their host, game, date, quality and HDR inside the movie (QuickTime metadata), kept through the seekable re-save and trimming. Older files are listed under Unknown Host / Unknown Game.
- ⚙️ Settings now use a sidebar, with **search** across all settings, **Restore Defaults** for Appearance, Shortcuts, Recording and Library & Player, and **Export/Import** of all settings to a file. New **Library & Player** pane: grouping, sort, layout, open clips in the library or a separate window, autoplay, resume, end-of-clip action, trim save mode and delete confirmation.
- 🎨 One shared theme: the library, settings, connection screen, recordings, stream overlays, hardware monitor and Touch Bar read the same colors and corner sizes. With Crimson Glass off, the connection screen's button and the online dot follow your Mac's accent color; the hardware monitor's surface now matches the other stream panels.
- ⚡ Nothing in the library runs during a stream except listing the folder: no thumbnails, no movie reads. Thumbnails are cached and cleaned up after 30 days unused.
- Internal build 74.

## 🌙 1.3.13.0U — Resume a hidden stream

- ▶️ When the stream window is closed but the stream is still running, the library no longer greys everything out: the game being streamed stays clickable and brings the stream back, and a **Resume Stream** button appears in the status bar. Other games stay unavailable until that stream ends.
- Internal build 73.

## 🌙 1.3.12.1U — One-window fixes

- 🪟 No black window flash and no glimpse of the desktop when a stream starts: the connection window starts hidden, takes the library's frame, and fades in over the library, which is hidden only once it is covered.
- 🖥️ The next stream starts in the window mode the last one ended in: switch a stream to windowed (or back to fullscreen) with the hotkey or the green button, disconnect, and the next stream keeps it. Choosing **Window Mode (Next Stream)** during a stream still takes priority.
- 🛠️ Builds with newer Swift compilers (macOS 27 SDK): the library view is split into smaller pieces, and bundle architecture checks no longer depend on `lipo`.
- Internal build 72.

## 🌙 1.3.12.0U — One window

- 🪟 The library and the stream share one window. Starting a stream, the connection screen opens exactly where the library was and crossfades in while the library fades out; the stream keeps that frame (the video is scaled to fit, with black bars if the shapes differ). When the stream ends, the library crossfades back in at the stream window's position. **Open Library** during a stream and the close button swap the two in place, and **Restore Stream Window** swaps back. Fullscreen still uses macOS's own Space transition. Crossfades become instant swaps when **Reduce Motion** is on.
- 🔀 **Switch Host** in the menu bar icon's menu ends the current stream (leaving its game running) and shows the library in the same place with the other computer selected.
- 🐛 Fix the library window staying visible behind the connection window and not returning after a stream: the app forgot the library window when the startup animation finished.
- Internal build 71.

## 🌙 1.3.11.0 — Smoother overlays, seekable recordings, local builds

- ⚡ Stream overlays (statistics, status, controls, hardware monitor, stream title bar) use solid surfaces by default. Blur and Liquid Glass over live video were re-rendered for every frame and could cause stutter while an overlay was open. **Settings → Overlay → Glass Effects Over the Stream** restores glass.
- ⚡ The statistics panel no longer re-applies its theme, re-orders its window or resizes the controls panel on every one-second update.
- 🎬 Original Stream Quality recordings are re-saved as soon as recording stops, with a keyframe every 2 seconds, so long recordings seek quickly. While the stream is still running the re-save is paced to at most twice real time at background priority; after you disconnect it runs at full speed. The original file is replaced only after the new one is verified. **Settings → Recording → Make Recordings Seekable** (on by default).
- 🛠️ `Build MoonlightLG.command` builds the app locally with only Apple's Command Line Tools (no Xcode): it checks the tools, SDK and disk space, installs Qt 6.11.2 into the project folder on first run, uses the bundled Moonlight dependencies and writes a log. Without Xcode's Metal/asset compilers, the verified compiled shaders and artwork in `prebuilt/visual-resources` are used.
- 🧹 Remove the unused `nativeOverlayControlsEnabled`, the upstream Linux/Windows/Steam Link workflows, and point the remaining workflows at `main`. Old audit and plan notes moved to `docs/archive`.
- 🍎 Apple Silicon only: builds, CI and the Xcode project produce arm64 only. Intel and universal builds are removed, which roughly halves GitHub build time.
- Internal build 70.

## 🌙 1.3.10.3 — Stream responsiveness

- 🎮 Prioritize the streaming helper and its input event loop during active streams.
- ⚡ Reduce redundant stream menu and appearance refreshes. Hardware sampling runs on a background queue.
- 🍎 Add optional Asynchronous Metal Presentation on Apple Silicon. It is off by default and uses Metal, hardware decoding and Vertical Sync.
- 🖱️ Add mouse capture and Metal timing diagnostics. The M1 owner reported a modest improvement with asynchronous presentation enabled.
- 🖥️ Save a custom computer order from the library sidebar.
- 📦 Stable build 68 promotes the tested 1.3.10.3U application behavior.

## 🌙 1.3.10.3U — Stream scheduling and Apple Silicon Metal trial

- 🎮 Carry forward the active-stream activity, prioritize the native helper and SDL input thread, and release the thread override on exit.
- ⚡ Refresh stream menu state only for relevant events and cache stream appearance preferences between changes.
- 🍎 Add a default-off asynchronous Metal presentation toggle for Apple Silicon hardware decode with Vertical Sync. Mouse Diagnostics also logs Metal frame timing for comparison.
- Internal build 67.

## 🌙 1.3.10.1U — Active-stream scheduling

- 🎮 The native engine requests a latency-critical process activity while streaming. This asks macOS to avoid App Nap and timer coalescing for the active helper while preserving the separate idle sleep preference.
- The request starts when the stream window attaches after Continue and ends during teardown. Trackpad response still needs an on-device comparison.
- Internal build 65.

## 🌙 1.3.10.0U — Streaming event-thread load

- ⚡ Prepare Touch Bar measurements on a utility queue and refresh the readout independently of title-bar buttons and layout.
- 📊 Share hardware readings between the Touch Bar and Mac monitor on a serial utility queue. Skip identical recorder status refreshes and hidden overlay layout.
- Internal build 64.

## 🌙 1.3.9.0U — Trackpad capture diagnostics

- 🖱️ Add an opt-in comparison of native and stock focus behavior for relative mouse capture. The stream log reports event timing, batches, and capture changes.
- Internal build 63.

## 🌙 1.3.8.0U — Custom computer order

- 🖥️ Right-click a computer in the sidebar to move it up or down. MoonlightLG remembers the order across discovery refreshes and restarts.
- Internal build 62.

## 🌙 1.3.7.1 — Recording reliability

- 🛠️ Original Stream Quality now corrects brief duplicate or backward timestamps while preserving compressed video and keyframes.
- ⏩ Make periodic host keyframe requests opt-in for seeking. Requests are rate-limited and missed responses do not stop recording.
- 💾 Briefly retry writer backpressure on the recorder worker with bounded buffering.
- 🧾 Log recording and replay failures, timestamp repairs and experimental keyframe activity to `~/Library/Logs/MoonlightLG/recording.log`.
- 📦 Build 61 promotes the tested 1.3.7.1U recording code to stable metadata. Long HEVC seeking remains an on-device check.

## 🌙 1.3.7.1U — Source recording timestamp repair

- Keep Original Stream Quality recording through brief repeated or backward host timestamps. Preserve encoded frames and keyframes, return to host timing when it catches up, and log larger discontinuities.
- Internal build 60. Real-host recording and seeking still need acceptance.

## 🌙 1.3.7.0U — Experimental seek keyframes

- Add an off-by-default Original Stream Quality toggle that requests host keyframes at most once every 10 seconds while the recorder is keeping up. Missing responses do not fail the recording.
- Allow a short writer-readiness retry on the recorder worker for source-copy samples. Keep the ingress queue bounded and log optional requests and subsequently written keyframes to `recording.log`.
- Internal build 59, recorder ABI 5. Real-host recording and seeking still need acceptance.

## 🌙 1.3.6.2U — Recorder diagnostics

- Log recording and replay failures to `~/Library/Logs/MoonlightLG/recording.log` with the clip filename, media position for writer errors, and the writer’s error code when available.
- Internal build 58.

## 🌙 1.3.6.1U — Recording rollback

- Restore pre-build-53 Original Stream Quality recording behavior after a report that recording errors out around 30 seconds. Remove periodic host keyframe requests during active recording and retain startup/recovery requests.
- Internal build 57. Keep the Touch Bar fixes and three-minute graphs.

## 🌙 1.3.6.0 — Crimson Glass

- Promote the validated build 55 functionality to stable-labelled build 56 with no feature changes; the app is rebuilt with stable metadata rather than relabelling a U ZIP.
- Includes three-minute Touch Bar graphs, preserved layout/buttons and the build 54 Audio/Back/moon repairs.
- Publish the Apple Silicon app, complete corresponding source, checksums, notices and screenshots.
- Stable build 56 passed exact-source ARM/Intel/Universal macOS and Xcode validation. The read-only release bundle verified 107 ARM64 binaries and 36 dependency-source archives.
- GitHub Actions verified all 12 uploaded assets and marked [1.3.6.0](https://github.com/th3d3ck3r/moonlight-native-glass/releases/tag/moonlightlg-v1.3.6.0) latest. The owner approved the workflow commit as the tag target.

## 🌙 1.3.6.0U — Touch Bar stats graphs

- Add auto-scaling sparklines with a rolling three-minute history to numeric statistics cards, retaining current values and accessibility meanings.
- Preserve existing card geometry, buttons, navigation, volume slider and protected moon area in regular and full-width modes.
- Reuse existing sampling; bound history memory and leave gaps for unavailable or interrupted telemetry. Categorical status cards remain text.
- Internal build 55; physical M1 appearance remains an owner acceptance check. No publication.

## 🌙 1.3.5.6U — Touch Bar regression repair

- Build 53 was rejected after the owner found a covered moon and a crash on Back from Audio in regular mode.
- Preserve the owning canvas across Audio/Back, keep the complete native slider host outside scrolling, and defer navigation until its button callback completes.
- Restore a protected 96-point moon region on every composed page; balance compact live cards as FPS/RTT and bitrate/state.
- Clip scrolling controls away from the stationary moon and keep its restore gesture above the library scroll view.
- Remove the Mac button and system volume/brightness implementation at the owner’s request; preserve the full-width artwork allocation.
- Add composited moon visibility and repeated Audio/Back lifetime checks. Build 54; physical M1 acceptance is still required. The periodic recording-keyframe implementation is unchanged.


## 🌙 1.3.5.5U — private Touch Bar and recording refinements

- Balance the library controls and regular-mode live statistics; retain artwork and overflow access.
- Keep the crimson playback slider inside its native AppKit Touch Bar item so horizontal drags do not scroll the command row.
- Add full-width Mac volume and built-in brightness controls, runtime availability checks and a system-strip fallback.
- Request host keyframes about every two seconds during Original Stream Quality recording, with natural-keyframe suppression and separate startup recovery. Incoming video remains compressed; the recorder ABI and custom encoding path are unchanged.
- Internal build 53. No long-duration recording tests requested; physical M1 gestures/brightness and long playback remain owner acceptance limits. No publication.

## 🌙 1.3.5.4 — prepared, unpublished

- Prepare the stable-labelled Apple Silicon package, complete corresponding source and legal notices. Internal build 52; publication requires the owner’s explicit go.
- Includes the native black/crimson Touch Bar, live statistics, six detailed pages, continuous volume control, recording/replay actions and optional full-width presentation.
- Includes settings persistence, startup safety, animation/rendering refinements and the library placement correction described in the private entries below. Physical M1 layout and full-width compatibility remain hardware acceptance limits.
- Public downloads remain on 1.3.2.0 until publication.

## 1.3.5.4U — private library Touch Bar placement

- Remove physical-bar principal-item centering from the library, startup and Apollo canvases. Use the same ordinary placement as the working stream bar so the available app region is not shifted toward the Control Strip.
- Preserve the flexible canvas, animation, scrolling, shortcuts, crimson volume slider and existing full-width lifecycle. Internal build 51.
- Check normal and independent full-width bar placement in the native regressions. Physical M1 presentation still requires owner confirmation.

## 1.3.5.3U — private adaptive Touch Bar sizing

- Make the home/connection Touch Bar item flexible so AppKit gives it the available app area instead of centering a content-sized row. The animation follows that allocation in normal and full-width modes.
- Adapt stream measurements to the actual Control Strip reservation, retaining essential controls, scrolling, detailed statistics and the crimson volume slider. Keep full network-latency details accessible while the main bar uses a compact value.
- Add allocation regressions with the Control Strip hidden, shown and expanded. Internal build 50; the owner’s M1 videos identify the physical regression, while CI still cannot certify on-device presentation.

## 1.3.5.2U — private Moon pulse and Touch Bar recovery

- Remove build 48’s 1085-point fitting-width request. Layout artwork, host status, actions and overflow against the visible AppKit allocation so the system Control Strip cannot clip commands or push the moon off centre.
- Give frontend full-width presentation an independent bar and independent controls. Prepare its content before presenting, preserve animation clocks during handoff, and keep the normal window bar intact for restoration.
- Check that modal content is actually hosted after presentation; on failure restore the standard bar and turn the option off with an explanatory settings message. Preserve global, Fn and other-app preferences.
- Preflight stream controls and guard private presentation/dismissal exceptions. Preserve stream action routing, continuous volume and all existing controls, plus build 48’s boot smoothness changes.
- Adopt the supplied Moon pulse across the Touch Bar, including the finite startup sweep, connecting sweep and one-time connected shockwave. Use elapsed wall time, stop work with hidden/inactive owners, respect Reduce Motion, and lower the animation cadence during streaming. Keep the screen startup/connection artwork unchanged.
- Keep the central moon clear and commands reachable through scrolling. Pin Capture and Controls in narrow streaming allocations while measurements scroll between them. Use a short Continue label with its full accessible name so Continue, Retry and Cancel fit together at normal physical width. The menu bar moon stays a system template at idle and turns crimson only after the stream actually starts.
- Add clipped-host rendering and injected lifecycle/failure regressions. Internal build 49; physical Touch Bar and macOS-private presentation acceptance remain outside CI.

## 1.3.5.1U — private full-bar animation correction

- Startup and Apollo artwork now spans the full allocated app area, behind the existing controls. Actions dock to the right so the central moon stays readable; narrow bars retain scrolling and nonblocking taps.
- Target the M1 display’s 60 Hz for boot, bound the procedural boot effect to 1280×800 physical pixels while keeping text and layout native, and request 60 fps for smoother Touch Bar motion while retaining the supplied scene timing. Skip expensive smoke calculations only where their exact visibility mask is zero; the authored scene and assets stay intact.
- Use the full-bar still artwork while idle without a live renderer. Preserve library and stream controls, the volume bar, Reduce Motion, finite startup, focus/cleanup and the separate full-width opt-in. The system Control Strip is not changed by the artwork.
- Add actual composited 685/1085-point row render checks. Internal build 48; physical M1 cadence and Touch Bar presentation still require hardware acceptance.

## 1.3.5.0U — private Smoke accretion artwork

- Integrate the supplied cratered moon and crimson smoke GPU scenes for startup and connection, preserving finite startup, status panels, nonblocking Continue/Cancel/Retry and stream/input boundaries.
- Adapt the supplied Touch Bar animation to the existing compact host/status tile; retain readable status, commands, scrolling, optional full width, streaming statistics and the crimson volume slider. Motion stops when inactive, hidden, detached, idle or streaming, and respects Reduce Motion.
- Add supplied app and template menu artwork and README banner. Package the Metal library and artwork for the native app, connection helper and previews. Guard renderer construction against reentrant AppKit layout callbacks.
- The supplied 13-second preview is the visual reference. Main/Touch Bar GPU rendering, compact tile/glyph visibility, animation lifecycle, numeric persistence and the 12-test Xcode UI suite passed on the integration candidate before packaging. Internal build 47; physical Touch Bar rendering and live host performance require hardware acceptance beyond CI.

## 1.3.4.2U — private Touch Bar audio navigation correction

- Keep Audio and Window pages inside the existing Controls Touch Bar popover instead of opening nested popovers, which can flash back to the main bar on hardware. Add an explicit Back control; preserve the crimson volume slider, white percentage, mute and all existing actions.
- Keep the selected page through telemetry, recording and volume updates; reopening Controls starts at its main page. Add navigation and repeated volume-adjustment regressions.
- Enable the existing measured bitrate output in macOS builds and read codec metadata from the actual engine format. Distinguish missing optional measurements from stale snapshots; host encode latency remains unavailable when the host does not supply it. Internal build 46; physical Touch Bar acceptance remains outside CI.

## 1.3.4.1U — private startup correction

- Fix the build 44 launch trap while initializing Touch Bar preferences: reuse the frontend’s existing preference store and safely retain the normal bar if the engine-hosted view cannot open the shared suite. Existing saved settings and the volume bar are preserved.
- Add a regression for unavailable shared preferences and production frontend startup validation. Internal build 45; physical macOS 27.2 acceptance remains outside CI.

## 1.3.4.0U — private live Touch Bar statistics

- FPS, network RTT and bitrate appear directly on the main Touch Bar beside Capture and Controls. Wider layouts add timing, network drops and local Mac hardware readings.
- Touch Bar telemetry uses the unchanged one-second statistics calculations independently of the on-screen statistics overlay. Audio, recording/replay and window actions remain available under Controls.
- Refined Warp Arrival and Apollo animations, preserving the native Continue/Cancel controls and Touch Bar integration. Startup Preview build/run, UI Preview tests and real Qt/SDL interaction checks passed on the isolated uploaded-animation branch at a9680117 before integration. Apollo retains the uploaded 60 fps schedule.
- Correct physical Touch Bar label clipping with explicit 30-point native button drawing, bounded two-line host status and readable action widths.
- Fix the ineffective preference-only full-width option with runtime-guarded AppKit system-modal presentation scoped to the active app/window; restore legacy per-app entries and leave system preferences unchanged.
- Preserve numeric settings while typing and drain queued discovery writes during app termination, so bandwidth survives restart and reaches the next stream. Other saved preferences and automatic bitrate adjustment semantics remain intact.
- Keep host status pinned with a horizontal control strip for narrow library/connection layouts. A single detailed-statistics panel holds a compact six-page pager and visible measurements; no oversized segmented selector competes with or hides the dashboard.
- Full-width presentation reads the shared frontend preference in both app and engine-hosted Apollo, observes distributed updates, and releases ownership safely during reentrant focus/close callbacks. Unsupported persisted full width is disabled.
- Route Controls to the recognized stream action and keep Touch Bar capture/statistics/hide/fullscreen working even when their keyboard shortcuts are disabled. Fullscreen delegates to the existing operation; shortcut behavior is unchanged.
- Optional original controls layout; full-width presentation stays off by default. Internal build 44; complete macOS/Xcode validation is required before delivery. Physical Touch Bar acceptance remains outside CI.


## 1.3.3.0U — private Touch Bar build

- Native Crimson Glass Touch Bar controls for the library, Apollo connection and stream window. Stream actions share existing SDL handlers.
- Live status, capture/release, local audio/mute/volume, recording time and replay readiness; secondary controls for statistics, hardware overlay, fullscreen, stream controls, hide and disconnect.
- Six information pages: incoming FPS/RTT/bitrate, resolution/codec/host latency, decode/queue/render delays, network/jitter drops and rendering FPS, local CPU/RAM/GPU sparklines, and network/thermal/controller status. Unavailable and stale measurements are labeled.
- Optional full-width Touch Bar setting in Appearance, off by default; backs up and restores only MoonlightLG’s per-app presentation entries.
- Internal build 43. Private U artifacts delivered to the owner; stable 1.3.2.0 remains available. ARM/Intel/Universal, Xcode, both UI suites, window/Metal/sanitizer and shutdown tests passed at 989a9a0; corrected AppKit alignment-rectangle preview fixture passed at 116989f6. Physical Touch Bar behavior remains unverified by CI.


## 🌙 1.3.2.0 — stable — 2026-10-30

- Dedicated Apple Silicon-only (arm64) build for M-series Macs, alongside Intel and Universal packages. All nested Mach-O files are thinned before signing and checked for arm64-only slices.
- Includes the Continue button event-pump and timeout-recovery fixes from 1.3.1.1U, plus Crimson Glass, stream statistics and optional recording/replay.
- About now credits the original projects, shows GPL redistribution/no-warranty notices, and links to offline original licenses and corresponding source. Full source archives are attached to the release.
- Internal build 42. Apple Silicon, Intel and Universal packages, full/incremental Xcode, both UI suites, Continue/recovery, fullscreen/Metal and sanitizer checks passed. The release includes original notices for 36 source components and the complete corresponding source archive. Live-host performance and streaming on every physical Mac are not verified by CI.

## 1.3.1.1U — unreleased — 2026-10-30

- Keep Continue/Cancel mouse presses nonblocking inside the Qt/SDL-owned connection window. A press and release arriving on separate event-pump turns no longer require NSCell's nested tracking loop.
- Distinguish Continue acceptance from an opened stream window. Both the hosted Continue button and frontend Continue action use the same 15-second handoff deadline; a stalled handoff cancels the helper and restores the library with a visible error.
- Add delayed mouse-event button coverage and real-process regressions for both stalled Continue paths. Internal build 41; complete Intel/Universal packages, full/incremental Xcode, both 12-test UI suites, delayed-click/recovery, fullscreen/Metal and sanitizer checks passed at source `f1a96a3`. Live-host acceptance remains unverified.

- The general window fixture now cancels stale AppKit zoom-hover timers; dedicated green-button/fullscreen coverage remains active.

## 1.3.1.0U — unreleased — 2026-10-13

- Stream statistics now match the hardware monitor: Crimson Glass, uppercase labels, bold values and rolling one-minute sparklines. All source readings and metadata are retained.
- Persistent Graphs toggle in the panel and Overlay settings; Off gives compact value cards. Controls are click-through during host capture and share existing mouse repair when released.
- Internal build 40. Full Intel/Universal bundles, fresh/incremental Xcode, both 12-test UI suites, graph parsing/history, actual mouse/fullscreen/Metal and sanitizer checks passed. Polished On/Off previews reviewed. Intel download inspected independently; Universal passed CI bundle validation.

## 1.3.0.0U — unreleased — 2026-10-13

- Adjustable local CPU, RAM, GPU (where supported), network graphs and thermal status in a Crimson Glass overlay. Position, size, opacity, visible metrics, refresh cadence and history are remembered. Captured gameplay passes clicks through; releasing input enables adjustment.
- Speaker button opens playback volume and mute controls. PCM gain is applied only to local playback after original encoded audio reaches the recorder.
- Title actions grouped as input/control, monitoring, playback/recording, then controller/connection status. New controls use the existing mouse-up/capture restoration boundary.
- Internal build 39. Checkpoint: `checkpoints/moonlightlg-1.2.2.0U-before-hardware-volume`. Intel/Universal packages, fresh/incremental Xcode, both 12-test UI suites, native mouse/fullscreen/Metal/sanitizer and production playback-volume/recording boundary checks passed. Downloaded versions, CPU slices and checksums verified.

## 1.2.2.0U — unreleased — 2026-10-13

- Suppress native macOS title chrome behind the released command overlay after green-button fullscreen, retaining one visible stream title row.
- Faster scale-aware Apollo warp stars, preserving arrival braking and Reduce Motion.
- Playback Mute/Unmute in the title row and narrow overflow, synchronized with the existing stream menu; source recording audio stays independent.
- Mute uses the same tracked mouse-up and session/window-scoped capture restoration as the other title buttons.
- Internal build 38. Checkpoint: `checkpoints/moonlightlg-1.2.1.0U-before-title-audio`. Full Intel/Universal packages, Xcode, both 12-test UI suites, green-button fullscreen/hover, actual mute-button capture restoration, production recording-mute boundary and sanitizer checks passed. Downloaded versions/CPU slices/checksums verified.

## 1.2.1.0U — unreleased — 2026-10-13

- QuickTime-style title controls overlay the video and hide while host input is captured; releasing input shows them again. Local popups, menus and focus loss keep controls accessible.
- Fullscreen and borderless fullscreen show only the stream command overlay on release, with no native title row or drawable resize. Windowed video extends beneath the title area; capture changes do not alter window/video geometry.
- Existing shortcuts, recording, replay and mouse restoration routes are preserved. Hidden controls do not intercept clicks or allow title-area dragging. Hide animation respects Reduce Motion.
- Internal build 37. Checkpoint: `checkpoints/moonlightlg-1.2.0.2U-before-autohide`. Full Intel/Universal, Xcode, both 12-test UI suites, actual SDL mouse/Metal and sanitizer checks passed. Downloaded packages verified as 1.2.1.0U/build 37.

## 1.2.0.2U — unreleased — 2026-10-13

- Accept large fragmented source-quality keyframes instead of falsely reporting queue overload at 129 fragments. Keep 32 MB ingress bounds and use reusable, bounded fragment metadata; recorder ABI 4.
- Distinguish fragment/frame input limits, queue byte/item congestion, invalid frames and allocation failures.
- Internal build 36. Mouse fixes are owner-confirmed and unchanged. Checkpoint: `checkpoints/moonlightlg-1.2.0.1U-before-recorder-fragments`.

- Fragmented-keyframe functional and sanitizer checks, both complete macOS packages, full Xcode, both 12-test UI suites and stock platform builds passed. Downloaded package versions/architectures/checksums verified. Physical source-quality recording acceptance remains.

## 1.2.0.1U — unreleased — 2026-10-13

- Restore prior relative mouse capture after title-bar buttons, overflow menus, popup dismissal and window dragging/resizing. Explicit input release and absolute desktop mode are preserved; computer-name Control Center behavior is retained.
- Request missing host keyframes for source-quality recording/replay startup and empty-buffer recovery, with bounded retries and explicit timeout; recorder ABI 3.
- Center the final stream window on its current display after resolution changes at Continue/start.
- Internal build 35. Checkpoint: `checkpoints/moonlightlg-1.2.0.0U-before-mouse-fix`.
- Both complete macOS packages, full Xcode, both 12-test UI suites, actual SDL drag/title-bar/Control Center and shutdown sanitizer checks passed. Recorder ABI 3 functional and sanitizer checks passed. Downloaded package metadata, architectures and SHA-256 verified. Live-host keyframe response and physical mouse behavior remain owner acceptance tests; U packages remain owner-only.

## 1.2.0.0U — unreleased — 2026-10-13

- Adopt redesign.major.minor.hotfix without leading zeros or rollover at 10.
- About and package filenames use the four-component version; Apple bundle metadata keeps its required three-component format. Internal build 34.
- Recording behavior is unchanged. Existing 1.2.00U/build 33 test packages and validation evidence retain their original labels. Video library and mouse changes remain deferred.

## 1.2.00U — unreleased — 2026-10-13

- Isolated recording/replay plugin, original-stream copy, optional hardware H.264/HEVC encoding and titlebar controls.
- Recording settings, independent audio capture, bounded queues and RAM/disk buffers.
- Disabled by default. Rollback checkpoint: `checkpoints/moonlightlg-1.1.03U-before-recording`. Mouse work remains deferred.
- Internal build 33. U links remain owner-only.
- [Design and validation](docs/RECORDING_PLUGIN.md). Recorder functional/sanitizer checks, both complete packages, both 12-test UI suites, full Xcode and stock platform builds passed. Live-host performance, HDR and surround acceptance remain.

## 1.1.03U — unreleased — 2026-10-12

- Use the boot animation's golden-angle star layout in the Apollo scene, with
  sideways travel instead of radial motion and the same star styling.
- Internal build 32. U download links remain owner-only.

Both complete packages, both 12-test UI suites, production connection-window
controls, fullscreen/Metal, sanitizers and 200 shutdown cycles passed. Flight and
orbit captures were visually checked. See [audit](docs/MOONLIGHTLG_1.1.03U.md).

## 1.1.02U — unreleased — 2026-10-12

- Use native AppKit connection buttons with direct target/action callbacks and
  first-click support inside the Qt/SDL stream window.
- Test actual Continue and Cancel mouse clicks with Qt, SDL and the SwiftUI
  animation running together, including Metal and same-window handoff.
- Internal build 31. U download links remain owner-only.

Both complete packages, both 12-test UI suites, actual Qt/SDL mouse-event routing,
window ownership, fullscreen/Metal, sanitizers and 200 shutdown cycles passed.
See [audit](docs/MOONLIGHTLG_1.1.02U.md). Live-host handoff remains an owner acceptance test.

## 1.1.01U — unreleased — 2026-10-12

- Correct placement: open the actual SDL stream window before starting host/game
  lookup, show Apollo flight and connection details inside it, and retain its full
  moon orbit until Continue. Video uses that same window/content view afterward.
- Remove the production animation from the library. Keep shared Canvas previews.
- Route window Close to Cancel during connection; keep errors/Retry in the stream
  window. Add real SDL/SwiftUI owner and handoff identity regression coverage.
- Internal build 30. U build links remain owner-only.

[Native macOS](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38294786786)
and [Xcode](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38294786858)
passed, including both 12-test UI suites, real window-first helper tests, same-window
handoff/confirmation/restore, complete Intel/Universal bundles, sanitizers and 200
shutdown cycles. See [audit](docs/MOONLIGHTLG_1.1.01U.md).

## 1.1.00U — unreleased — 2026-10-12

- Add a procedural Apollo spacecraft connection scene, flight through space,
  a full-moon rendezvous and continuing orbit until Continue to Stream.
- Show actual connection stages, host/game, warnings, errors and Cancel/Retry at
  the bottom. Respect Reduce Motion; no video or new bitmap asset is added.
- Hold stream window/fullscreen/input creation and silence stream audio until
  Continue. Preserve ordinary Qt launches and deferred connection cleanup.
- Keep U download links owner-only. Internal build 29.

[Native macOS validation](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38287571187)
and [Xcode validation](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38287571088)
passed. Intel/Universal bundles, both 12-test UI suites, fullscreen/input fixtures,
sanitizers and 200 engine shutdown cycles passed. See [audit](docs/MOONLIGHTLG_1.1.00U.md).
U app download links are shared directly with the owner only.

## 1.0.00U — unreleased — 2026-10-12

The first MoonlightLG version, following native Preview 27. The repository URL
remains `th3d3ck3r/moonlight-native-glass`.

- Rebrand the app, Dock/Finder identity, menus, About, permission descriptions,
  helper display names, Xcode project/schemes, build products and current docs.
- Add MoonlightLG beneath the startup icon with a finite arrival fade; retain the
  user-edited crimson warp, centered icon, satellite motion and playback timing.
- Introduce maintained major.minor.two-digit-patch versions with U for unreleased,
  E for experimental and no suffix for stable. Packages and About share metadata.
- Migrate the existing engine-log folder to MoonlightLG safely. Existing settings,
  bundle IDs, host pairing and permission identities are retained.
- Extend rounding across the full thin title bar, including the traffic-light side,
  with a decorative background that passes mouse input through.
- Carry forward the slim stream title row, line-graph icon, stream-owned
  disconnect sheet, input fixes and safe shutdown from Previews 25–27.

U build links go directly to the owner only; no public release/download posts.
Promote deliberately to E or stable before public distribution.

Validation: [Native macOS](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38278138413),
[Xcode](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38278138968),
and [shutdown sanitizers](https://github.com/th3d3ck3r/moonlight-native-glass/actions/runs/38278138691) passed.
Both UI suites passed 11 tests. See [audit](docs/MOONLIGHTLG_1.0.00U.md).
Older previews and Experimental 24 retain their historical names.

