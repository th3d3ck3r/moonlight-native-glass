#pragma once

// Renderer statistics for the stats overlay and Touch Bar: MetalFX upscaling
// state and sizes, sharpening, and per-step GPU times of the Metal renderer.
// The Metal renderer reports; FFmpegVideoDecoder::stringifyVideoStats appends
// the lines below to the stream statistics. Thread-safe.

enum NativeUpscaleState {
    NativeUpscaleOff = 0,       // the setting is off: no Upscaling line
    NativeUpscaleActive,        // MetalFX is upscaling
    NativeUpscaleNotNeeded,     // the video area is not larger than the stream
    NativeUpscaleResizing,      // standard scaling while the window is resized
    NativeUpscalePaused,        // the latency guard paused it for this stream
    NativeUpscaleUnavailable,   // this Mac cannot run MetalFX
    NativeUpscaleFailed,        // MetalFX could not start
};

// Convert: decoded video to colour. Upscale: MetalFX. Output: drawing the
// picture to the window, with sharpening and brightness, and any overlay.
enum NativeRenderStage { NativeRenderConvert = 0, NativeRenderUpscale, NativeRenderOutput, NativeRenderStageCount };

// A new stream. frameBudgetMs is one frame at the stream's frame rate.
void nativeRenderStatsBegin(double frameBudgetMs, int sharpnessPercent);
void nativeRenderStatsSetUpscale(NativeUpscaleState state, int inWidth, int inHeight, int outWidth, int outHeight, bool hdr);
// GPU time of one renderer step for one frame, in milliseconds.
void nativeRenderStatsStage(NativeRenderStage stage, double milliseconds);
// Time from handing a frame to macOS until it was on screen, in milliseconds.
void nativeRenderStatsPresent(double milliseconds);
// Smoothed upscale time (ms) and how many frames it covers, for the latency guard.
double nativeRenderStatsUpscaleAverage(int* frames);
// Appends the renderer lines; returns the bytes written (0 when there is nothing to show).
int nativeRenderStatsFormat(char* output, int length);
