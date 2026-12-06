#include "nativerenderstats.h"
#include <cstdio>
#include <cstdarg>
#include <mutex>

namespace {
std::mutex lock;
NativeUpscaleState upscale = NativeUpscaleOff;
int inW = 0, inH = 0, outW = 0, outH = 0;
bool hdrStream = false;
int sharpness = 0;
double budgetMs = 1000.0 / 60;
// Smoothed (exponential moving average) times; < 0 means never measured.
double stageMs[NativeRenderStageCount] = {-1, -1, -1};
int stageFrames[NativeRenderStageCount] = {0, 0, 0};
double presentMs = -1;
double pausedMs = -1;  // the upscaling time that made the guard pause it
constexpr double smoothing = 0.1;

void smooth(double& average, double sample) { average = average < 0 ? sample : average + (sample - average) * smoothing; }

// Appends with snprintf; false when the buffer is full.
bool append(char* output, int length, int& offset, const char* format, ...) __attribute__((format(printf, 4, 5)));
bool append(char* output, int length, int& offset, const char* format, ...) {
    if (offset >= length) return false;
    va_list args; va_start(args, format);
    const int written = vsnprintf(output + offset, length - offset, format, args);
    va_end(args);
    if (written < 0 || written >= length - offset) { output[offset] = 0; return false; }
    offset += written;
    return true;
}
}

void nativeRenderStatsBegin(double frameBudgetMs, int sharpnessPercent) {
    std::lock_guard<std::mutex> guard(lock);
    upscale = NativeUpscaleOff; inW = inH = outW = outH = 0; hdrStream = false;
    sharpness = sharpnessPercent < 0 ? 0 : (sharpnessPercent > 100 ? 100 : sharpnessPercent);
    budgetMs = frameBudgetMs > 0 ? frameBudgetMs : 1000.0 / 60;
    for (int i = 0; i < NativeRenderStageCount; i++) { stageMs[i] = -1; stageFrames[i] = 0; }
    presentMs = -1; pausedMs = -1;
}

void nativeRenderStatsSetUpscale(NativeUpscaleState state, int inWidth, int inHeight, int outWidth, int outHeight, bool hdr) {
    std::lock_guard<std::mutex> guard(lock);
    if (state == NativeUpscalePaused) pausedMs = stageMs[NativeRenderUpscale];
    if (state != NativeUpscaleActive) { stageMs[NativeRenderUpscale] = -1; stageFrames[NativeRenderUpscale] = 0; }
    upscale = state; inW = inWidth; inH = inHeight; outW = outWidth; outH = outHeight; hdrStream = hdr;
}

void nativeRenderStatsStage(NativeRenderStage stage, double milliseconds) {
    if (stage < 0 || stage >= NativeRenderStageCount || !(milliseconds >= 0) || milliseconds > 1000) return;
    std::lock_guard<std::mutex> guard(lock);
    smooth(stageMs[stage], milliseconds);
    stageFrames[stage]++;
}

void nativeRenderStatsPresent(double milliseconds) {
    if (!(milliseconds >= 0) || milliseconds > 1000) return;
    std::lock_guard<std::mutex> guard(lock);
    smooth(presentMs, milliseconds);
}

double nativeRenderStatsUpscaleAverage(int* frames) {
    std::lock_guard<std::mutex> guard(lock);
    if (frames) *frames = stageFrames[NativeRenderUpscale];
    return stageMs[NativeRenderUpscale];
}

int nativeRenderStatsFormat(char* output, int length) {
    if (!output || length <= 0) return 0;
    std::lock_guard<std::mutex> guard(lock);
    int offset = 0;
    output[0] = 0;
    const char* hdr = hdrStream ? " · HDR" : "";
    switch (upscale) {
    case NativeUpscaleOff: break;
    case NativeUpscaleActive:
        append(output, length, offset, "Upscaling: MetalFX %d×%d → %d×%d%s\n", inW, inH, outW, outH, hdr); break;
    case NativeUpscaleNotNeeded:
        append(output, length, offset, "Upscaling: MetalFX not needed (window ≤ stream)\n"); break;
    case NativeUpscaleResizing:
        append(output, length, offset, "Upscaling: MetalFX waiting for the resize (standard scaling)\n"); break;
    case NativeUpscalePaused:
        if (pausedMs >= 0)
            append(output, length, offset, "Upscaling: MetalFX paused (%.2f ms, %.0f%% of frame; standard scaling)\n",
                   pausedMs, pausedMs / budgetMs * 100);
        else
            append(output, length, offset, "Upscaling: MetalFX paused (too slow, standard scaling)\n");
        break;
    case NativeUpscaleUnavailable:
        append(output, length, offset, "Upscaling: MetalFX unavailable on this Mac\n"); break;
    case NativeUpscaleFailed:
        append(output, length, offset, "Upscaling: MetalFX failed to start (standard scaling)\n"); break;
    }
    if (upscale == NativeUpscaleActive && stageMs[NativeRenderUpscale] >= 0)
        append(output, length, offset, "Average upscaling time: %.2f ms (%.0f%% of frame)\n",
               stageMs[NativeRenderUpscale], stageMs[NativeRenderUpscale] / budgetMs * 100);
    if (sharpness > 0) append(output, length, offset, "Sharpening: %d%%\n", sharpness);
    if (stageMs[NativeRenderConvert] >= 0) append(output, length, offset, "Average convert time: %.2f ms\n", stageMs[NativeRenderConvert]);
    if (stageMs[NativeRenderOutput] >= 0) append(output, length, offset, "Average output time: %.2f ms\n", stageMs[NativeRenderOutput]);
    if (presentMs >= 0) append(output, length, offset, "Average present time: %.2f ms\n", presentMs);
    return offset;
}
