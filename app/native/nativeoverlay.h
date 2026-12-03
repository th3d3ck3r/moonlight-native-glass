#pragma once
#include <SDL.h>
// Native presentation only. No video-layer or timing ownership.
bool nativeOverlayPresent(int type, bool enabled, const char* text);
void nativeOverlayAttach(void* window, const char* token);
void nativeOverlayDetach();
void nativeOverlayInitializeActions();
Uint32 nativeOverlayEventType();
void nativeOverlaySetControlsVisible(bool visible);
bool nativeOverlayControlsVisible();
// Temporary local cursor ownership while Control Center is open.
void nativeOverlayBeginControlsInput(SDL_Window* window);
void nativeOverlayEndControlsInput();
// Re-establish SDL's mouse focus after an AppKit child panel is dismissed.
void nativeOverlayRestoreStreamFocus(SDL_Window* window);
bool nativeOverlayConfigured();
// Measurement-only publication: never toggles or opens an on-screen overlay.
void nativeOverlayPresentStatistics(const char* text);
int nativeOverlayShortcut(const SDL_KeyboardEvent* event);
// Blur and Liquid Glass over live video are re-rendered for every video frame
// and stop macOS from presenting the stream directly, which causes dropped
// frames. Stream overlays use solid surfaces unless the user opts into glass
// (Settings > Overlay > Glass Effects Over the Stream). Latched when a stream window attaches.
bool nativeOverlayUsesGlass();
bool nativeOverlayConsumeKeyRelease(bool& consumed, Uint8 state);

// Queue an existing action on SDL's main event loop; never call input from AppKit.
bool nativeOverlayPerformAction(int action, Uint32 requestID = 0);

// Main-thread presentation: passive during host capture; local graph toggle on release.
void nativeOverlaySetCaptureState(bool captured);
