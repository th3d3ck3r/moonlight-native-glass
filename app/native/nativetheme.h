#pragma once
// Theme colors and appearance for the stream panels, overlays and Touch Bar.
// The app's side is macos-native/Sources/NativeCrimsonTheme.swift; both read
// the shared preference suite com.moonlight-stream.NativeGlass.Overlay:
//   crimsonGlass     Crimson Glass on/off
//   themeAccent      Moonlight theme accent: "system" or crimson/sapphire/emerald/amber/violet
//   themeAppearance  Moonlight theme appearance: "system", "light" or "dark"
#import <AppKit/AppKit.h>

static inline NSColor* nativeThemeAccent() { return [NSColor colorWithSRGBRed:0.95 green:0.19 blue:0.32 alpha:1]; }
static inline NSColor* nativeThemeSurface(CGFloat alpha) { return [NSColor colorWithSRGBRed:0.045 green:0.025 blue:0.035 alpha:alpha]; }
static inline NSColor* nativeThemeWash(CGFloat alpha) { return [NSColor colorWithSRGBRed:0.20 green:0.025 blue:0.065 alpha:alpha]; }
static inline NSColor* nativeThemeControl() { return [NSColor colorWithSRGBRed:0.12 green:0.035 blue:0.055 alpha:1]; }
/// Dark heads-up surface for statistics and hardware panels over video.
static inline NSColor* nativeThemeHUD(BOOL crimson, CGFloat alpha) {
    return crimson ? nativeThemeSurface(alpha) : [NSColor colorWithWhite:0.07 alpha:alpha];
}

// Per translation unit: each file that draws themed panels calls
// nativeThemeReload() when it loads settings or receives a theme change.
struct NativeThemeState { int appearance = 0; NSInteger accent = -1; };
static inline NativeThemeState& nativeThemeState() { static NativeThemeState state; return state; }
static inline void nativeThemeReload(NSUserDefaults* defaults) {
    NSString* mode = [defaults stringForKey:@"themeAppearance"];
    nativeThemeState().appearance = [mode isEqualToString:@"light"] ? 1 : ([mode isEqualToString:@"dark"] ? 2 : 0);
    NSString* accent = [defaults stringForKey:@"themeAccent"];
    NSUInteger index = accent ? [@[@"crimson", @"sapphire", @"emerald", @"amber", @"violet"] indexOfObject:accent] : NSNotFound;
    nativeThemeState().accent = index == NSNotFound ? -1 : (NSInteger)index;
}
/// The Moonlight theme's chosen accent (same values as NativeCrimsonTheme.accents), or nil for the Mac's.
static inline NSColor* nativeThemeCustomAccent() {
    switch (nativeThemeState().accent) {
    case 0: return nativeThemeAccent();
    case 1: return [NSColor colorWithSRGBRed:0.22 green:0.48 blue:0.96 alpha:1];
    case 2: return [NSColor colorWithSRGBRed:0.16 green:0.74 blue:0.47 alpha:1];
    case 3: return [NSColor colorWithSRGBRed:0.98 green:0.66 blue:0.16 alpha:1];
    case 4: return [NSColor colorWithSRGBRed:0.60 green:0.40 blue:0.96 alpha:1];
    default: return nil;
    }
}
/// The accent for either theme: crimson, or the Moonlight accent (the Mac's by default).
static inline NSColor* nativeThemeAccentFor(BOOL crimson) {
    if (crimson) return nativeThemeAccent();
    NSColor* custom = nativeThemeCustomAccent();
    return custom ? custom : NSColor.controlAccentColor;
}
/// Crimson Glass is always dark; Moonlight follows Settings → Appearance (nil = system).
static inline NSAppearance* nativeThemeAppearance(BOOL crimson) {
    if (crimson || nativeThemeState().appearance == 2) return [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    return nativeThemeState().appearance == 1 ? [NSAppearance appearanceNamed:NSAppearanceNameAqua] : nil;
}
