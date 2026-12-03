#pragma once
// Crimson Glass colors for the native stream panels, overlays and Touch Bar.
// One place for the engine side; keep in step with NativeCrimsonTheme.swift.
#import <AppKit/AppKit.h>

static inline NSColor* nativeThemeAccent() { return [NSColor colorWithSRGBRed:0.95 green:0.19 blue:0.32 alpha:1]; }
static inline NSColor* nativeThemeSurface(CGFloat alpha) { return [NSColor colorWithSRGBRed:0.045 green:0.025 blue:0.035 alpha:alpha]; }
static inline NSColor* nativeThemeWash(CGFloat alpha) { return [NSColor colorWithSRGBRed:0.20 green:0.025 blue:0.065 alpha:alpha]; }
static inline NSColor* nativeThemeControl() { return [NSColor colorWithSRGBRed:0.12 green:0.035 blue:0.055 alpha:1]; }
// The accent for either appearance: Crimson, or the Mac's own accent color.
static inline NSColor* nativeThemeAccentFor(BOOL crimson) { return crimson ? nativeThemeAccent() : NSColor.controlAccentColor; }
