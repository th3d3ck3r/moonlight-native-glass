#pragma once

struct AVFrame;

// The computer home's header picture: the stream's last frame, saved as a
// small JPEG in ~/Library/Application Support/MoonlightLG/LastFrames when the
// stream ends. Nothing leaves the Mac; the library blurs it for display.
void nativeBackdropBegin(const char* host, int app);
void nativeBackdropFrame(const AVFrame* frame);
void nativeBackdropSave();      // the stream ends (synchronous; the engine may exit)
void nativeBackdropSnapshot();  // the stream window hides; the stream keeps running
