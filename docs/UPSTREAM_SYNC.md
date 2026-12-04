# Moonlight upstream sync

MoonlightLG merges [moonlight-stream/moonlight-qt](https://github.com/moonlight-stream/moonlight-qt) `master` into `main` with real merge commits, so later syncs only bring new commits.

| MoonlightLG | Upstream base | Notes |
|---|---|---|
| 1.0–1.4.2.0U | `de2467e` (v6.2.0, Oct 4 2026) | Fork point |
| 1.4.3.0U | `47de893` (Dec 3 2026) | 100 commits; crypto-agility commits after it (`6e650c1`…`141ac1a`) left for a later sync |

## Conflicts resolved in 1.4.3.0U

- `app/streaming/video/overlaymanager.cpp`: upstream's `QReadLocker` on the overlay renderer lock comes first, then our native overlay hook, so its renderer call is covered by the same lock.
- `app/streaming/session.cpp`: our `m_Window = nativeConnectionWindow()` stays before upstream's new `getWindowDimensions(desiredWidth, desiredHeight, onlyPixelPerfect, …)` call.
- `app/streaming/input/input.cpp`, `app/streaming/video/ffmpeg.cpp`: our native includes kept alongside upstream's include clean-up.
- Upstream AppImage and Windows/macOS Qt workflows stay removed; MoonlightLG builds with its own scripts.
- `moonlight-common-c` moves to upstream's pin.

`tests/native/check_streaming_boundary.py` uses the new base. The reviewed files are the same eleven as before; their fingerprints were re-recorded after the merge.

## Next sync

`git fetch https://github.com/moonlight-stream/moonlight-qt master`, review the new commits, `git merge` into a branch, resolve, update the boundary base and fingerprints, bump the version, and record it here.
