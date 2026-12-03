#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#include "nativeoverlay.h"
#include "nativetitlebar.h"
#include "nativetheme.h"
#include <SDL_syswm.h>
#include <atomic>
#include <mutex>
#include <array>
#include <cstring>

static NSString* const suite = @"com.moonlight-stream.NativeGlass.Overlay";
static BOOL crimsonAppearance = YES;
static void reloadCrimsonAppearance(NSUserDefaults* defaults) {
    crimsonAppearance = [defaults objectForKey:@"crimsonGlass"] ? [defaults boolForKey:@"crimsonGlass"] : YES;
    nativeThemeReload(defaults);
}
static BOOL crimsonEnabled() { return crimsonAppearance; }
static BOOL glassOverlays = NO;
bool nativeOverlayUsesGlass() { return glassOverlays; }
static NSColor* solidSurfaceColor(BOOL crimson, BOOL opaque) {
    NSColor* base = crimson ? nativeThemeSurface(1) : NSColor.windowBackgroundColor;
    return [base colorWithAlphaComponent:opaque ? 1 : 0.86];
}
static NSString* const changed = @"com.moonlight-stream.NativeGlass.overlaySettingsChanged";
static NSString* const toggle = @"com.moonlight-stream.NativeGlass.toggleStreamControls";
static std::atomic<bool> configured(false);
static Uint32 actionEvent = (Uint32)-1;
struct Snapshot { bool enabled = false; char text[1024] = {}; uint64_t revision=0; };
static std::mutex snapshotMutex;
static Snapshot snapshots[2];
static bool updatePending = false;
static unsigned generation = 0;
struct Binding { SDL_Keycode key; SDL_Keymod modifiers; };
static std::mutex bindingMutex;
static std::array<Binding, 13> bindings;
static const char* defaultKeys = "qzxsmcdvlekob";
static SDL_Window* controlsWindow = nullptr;
static Uint32 controlsWindowID = 0;
static SDL_bool previousMouseGrab = SDL_FALSE;
static int previousCursor = SDL_ENABLE;
static SDL_Rect previousMouseRect = {};
static bool hadMouseRect = false;
static NSArray* titles() { return @[@"Close Stream Window", @"Release / Capture Input", @"Full Screen", @"Statistics", @"Mouse Mode", @"Cursor Visibility", @"Minimize", @"Paste Clipboard", @"Pointer Region Lock", @"Disconnect and Exit", @"Keyboard Capture", @"Show / Hide Controls"]; }
// Index 9 also quits the host game; action 12 disconnects without forcing that.
static bool pushAction(int code, Uint32 requestID = 0) { if (actionEvent == (Uint32)-1) return false; SDL_Event e = {}; e.type = actionEvent; e.user.code = code; e.user.data1 = reinterpret_cast<void*>(uintptr_t(requestID)); return SDL_PushEvent(&e) == 1; }

// Keep keyboard focus and SDL cursor confinement on the stream. Native buttons
// remain clickable, and all actions retain their configurable SDL shortcuts.
@interface MLOverlayPanel : NSPanel
@end
@implementation MLOverlayPanel
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

// Tint decoration never participates in hit testing; native controls and the
// stream retain their existing input paths.
@interface MLOverlayTintView : NSView
@end
@implementation MLOverlayTintView
- (NSView*)hitTest:(NSPoint)point { return nil; }
@end

static void applyPanelTheme(NSPanel* panel) {
    if (!panel) return;
    BOOL crimson = crimsonEnabled();
    BOOL reduce = [NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceTransparency;
    BOOL solid = reduce || !glassOverlays;
    panel.appearance = nativeThemeAppearance(crimson);
    NSView* root = panel.contentView;
    NSView* content = root;
    if (@available(macOS 26.0, *)) {
        if ([root isKindOfClass:NSGlassEffectView.class]) {
            NSGlassEffectView* glass = (NSGlassEffectView*)root;
            glass.tintColor = crimson ? [nativeThemeAccent() colorWithAlphaComponent:0.32] : nil;
            content = glass.contentView;
        }
    }
    if ([root isKindOfClass:NSVisualEffectView.class]) {
        ((NSVisualEffectView*)root).state = reduce ? NSVisualEffectStateInactive : NSVisualEffectStateActive;
    }
    // The NSPanel background is rectangular. Keep it transparent and place
    // the accessibility fallback inside the same rounded material boundary.
    panel.backgroundColor = NSColor.clearColor;
    root.wantsLayer = YES;
    root.layer.cornerRadius = 12; root.layer.masksToBounds = YES;
    root.layer.backgroundColor = solid ? solidSurfaceColor(crimson, reduce).CGColor : nullptr;
    MLOverlayTintView* wash = nil;
    for (NSView* child in content.subviews) if ([child isKindOfClass:MLOverlayTintView.class]) { wash = (MLOverlayTintView*)child; break; }
    if (!wash) {
        wash = [[[MLOverlayTintView alloc] initWithFrame:content.bounds] autorelease];
        wash.identifier = @"native-crimson-overlay-tint";
        wash.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        wash.wantsLayer = YES; wash.layer.cornerRadius = 12; wash.layer.masksToBounds = YES;
        [content addSubview:wash positioned:NSWindowBelow relativeTo:nil];
    }
    wash.frame = content.bounds; wash.hidden = !crimson;
    wash.layer.backgroundColor = (reduce ? nativeThemeSurface(1) : nativeThemeWash(0.24)).CGColor;
    wash.layer.borderColor = [nativeThemeAccent() colorWithAlphaComponent:0.5].CGColor;
    wash.layer.borderWidth = 1;
}

#include "nativestreamstats.inc"

@interface MLOverlayController : NSObject
@property(nonatomic, assign) NSWindow* parent;
@property(nonatomic, retain) NSPanel* stats;
@property(nonatomic, retain) NSPanel* status;
@property(nonatomic, retain) NSPanel* controls;
@property(nonatomic, retain) MLStreamStatsView* statsView;
@property(nonatomic, assign) BOOL captured;
@property(nonatomic, retain) NSTextField* statusText;
@property(nonatomic, retain) NSUserDefaults* defaults;
@property(nonatomic, copy) NSString* token;
@property(nonatomic, assign) BOOL showingControls;
@property(nonatomic, assign) BOOL layingOut;
- (void)refresh;
- (void)layoutPanels;
- (void)invalidate;
@end
static MLOverlayController* controller;

@implementation MLOverlayController
- (instancetype)init {
    if ((self = [super init])) {
        self.defaults = [[[NSUserDefaults alloc] initWithSuiteName:suite] autorelease];
        reloadCrimsonAppearance(self.defaults);
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidResizeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidMoveNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidChangeScreenNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidChangeBackingPropertiesNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidDeminiaturizeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidMiniaturizeNotification object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowChanged:) name:NSWindowDidChangeOcclusionStateNotification object:nil];
        [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self selector:@selector(accessibilityChanged:) name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(settingsChanged:) name:changed object:nil];
        [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(toggleControls:) name:toggle object:nil];
    }
    return self;
}
- (NSPanel*)panelWithText:(NSTextField**)field {
    NSPanel* panel = [[[MLOverlayPanel alloc] initWithContentRect:NSMakeRect(0,0,300,100) styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO] autorelease];
    panel.releasedWhenClosed = NO; panel.opaque = NO; panel.backgroundColor = NSColor.clearColor;
    panel.hasShadow = YES; panel.hidesOnDeactivate = NO; panel.ignoresMouseEvents = field != nullptr;
    panel.collectionBehavior = NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorIgnoresCycle;
    panel.becomesKeyOnlyIfNeeded = YES;
    panel.appearance = nativeThemeAppearance(crimsonEnabled());
    NSView* material;
    if (glassOverlays) {
        NSVisualEffectView* blur = [[[NSVisualEffectView alloc] initWithFrame:panel.contentView.bounds] autorelease];
        blur.material = NSVisualEffectMaterialHUDWindow; blur.blendingMode = NSVisualEffectBlendingModeBehindWindow; blur.state = NSVisualEffectStateActive;
        material = blur;
    } else {
        // Solid surface: nothing samples the video behind the panel.
        material = [[[NSView alloc] initWithFrame:panel.contentView.bounds] autorelease];
    }
    material.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; material.wantsLayer = YES; material.layer.cornerRadius = 12; material.layer.masksToBounds = YES;
    panel.contentView = material;
    NSView* container = material;
    if (@available(macOS 26.0, *)) {
        if (glassOverlays && ![NSWorkspace sharedWorkspace].accessibilityDisplayShouldReduceTransparency) {
            NSGlassEffectView* glass = [[[NSGlassEffectView alloc] initWithFrame:material.frame] autorelease];
            glass.cornerRadius = 12;
            glass.tintColor = crimsonEnabled() ? [nativeThemeAccent() colorWithAlphaComponent:0.16] : nil;
            glass.contentView = [[[NSView alloc] initWithFrame:material.frame] autorelease];
            glass.contentView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
            panel.contentView = glass; container = glass.contentView;
        }
    }
    applyPanelTheme(panel);
    if (field) {
        NSTextField* label = [NSTextField wrappingLabelWithString:@""];
        label.textColor = NSColor.labelColor; label.selectable = NO;
        [container addSubview:label]; *field = label;
    }
    return panel;
}
- (void)windowChanged:(NSNotification*)n {
    if (n.object != self.parent) return;
    // Reflow the controls, including overflow, when the stream gets narrower.
    if (self.showingControls && [n.name isEqualToString:NSWindowDidResizeNotification]) [self refresh];
    else [self layoutPanels];
}
- (void)settingsChanged:(NSNotification*)n {
    [self.defaults synchronize];
    reloadCrimsonAppearance(self.defaults);
    [self refresh];
}
- (void)accessibilityChanged:(NSNotification*)n { [self refresh]; }
- (void)toggleControls:(NSNotification*)n { if ([n.object isEqual:self.token]) pushAction(100); }
- (void)action:(NSButton*)sender { pushAction((int)sender.tag); }
- (void)dismiss:(id)sender { pushAction(101); }
- (void)refresh {
    applyPanelTheme(self.stats); applyPanelTheme(self.status);
    NSDictionary* custom = [self.defaults dictionaryForKey:@"shortcuts"];
    { std::lock_guard<std::mutex> lock(bindingMutex);
      for (int i=0;i<13;i++) {
          id stored = custom[[NSString stringWithFormat:@"%d",i]];
          NSDictionary* b = [stored isKindOfClass:NSDictionary.class] ? stored : nil;
          NSString* key = [b[@"key"] isKindOfClass:NSString.class] ? b[@"key"] : nil;
          SDL_Keycode code = key.length == 1 ? (SDL_Keycode)[key.lowercaseString characterAtIndex:0] : defaultKeys[i];
          int mods = [b[@"modifiers"] isKindOfClass:NSNumber.class] ? [b[@"modifiers"] intValue] : 7;
          if (code < 'a' || code > 'z' || (mods != 3 && mods != 7 && mods != 10 && mods != 14)) { code=defaultKeys[i]; mods=7; }
          bindings[i] = {code, (SDL_Keymod)(((mods & 1) ? KMOD_CTRL : 0) | ((mods & 2) ? KMOD_ALT : 0) | ((mods & 4) ? KMOD_SHIFT : 0) | ((mods & 8) ? KMOD_GUI : 0))};
      }
    }
    if (!self.stats) {
        self.stats=[self panelWithText:nullptr]; self.stats.ignoresMouseEvents=self.captured;
        NSView* content=self.stats.contentView;
        if (@available(macOS 26.0,*)) if ([content isKindOfClass:NSGlassEffectView.class]) content=((NSGlassEffectView*)content).contentView;
        self.statsView=[[[MLStreamStatsView alloc] initWithFrame:content.bounds] autorelease];
        self.statsView.autoresizingMask=NSViewWidthSizable | NSViewHeightSizable;
        [content addSubview:self.statsView];
    }
    [self.statsView refresh];
    self.stats.appearance=[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    if (!self.status) { NSTextField* label = nil; self.status = [self panelWithText:&label]; self.statusText = label; }
    if (self.controls) { [self.parent removeChildWindow:self.controls]; [self.controls orderOut:nil]; self.controls = nil; }
    if (self.showingControls) {
        self.controls = [self panelWithText:nullptr];
        self.controls.ignoresMouseEvents = NO;
        NSView* content = self.controls.contentView;
        if (@available(macOS 26.0, *)) { if ([content isKindOfClass:NSGlassEffectView.class]) content = ((NSGlassEffectView*)content).contentView; }
        NSArray* actions = [self.defaults arrayForKey:@"buttons"] ?: @[@2,@3,@1,@6,@7];
        CGFloat x = 10;
        NSArray* names = titles();
        NSArray* symbols = @[@"xmark.circle",@"cursorarrow",@"arrow.up.left.and.arrow.down.right",@"chart.bar",@"computermouse",@"eye",@"minus",@"doc.on.clipboard",@"rectangle.dashed",@"power",@"keyboard",@"slider.horizontal.3"];
        CGFloat available = MAX(120,self.parent.contentView.bounds.size.width - 24);
        NSMenu* overflow = [[[NSMenu alloc] initWithTitle:@"More Stream Controls"] autorelease];
        for (NSNumber* action in actions) {
            if (![action isKindOfClass:NSNumber.class]) continue;
            NSInteger i = action.integerValue; if (i<0 || i>10) continue;
            // Reserve overflow, the always-visible Disconnect button and Done.
            if (x + 40 + 154 > available) { NSMenuItem* item = [[[NSMenuItem alloc] initWithTitle:names[i] action:@selector(action:) keyEquivalent:@""] autorelease]; item.target=self; item.tag=i; [overflow addItem:item]; continue; }
            NSButton* button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbols[i] accessibilityDescription:names[i]] target:self action:@selector(action:)];
            button.bezelStyle=NSBezelStyleRounded; button.contentTintColor=nativeThemeAccentFor(crimsonEnabled()); button.tag=i; button.toolTip=names[i]; [button setAccessibilityLabel:names[i]];
            button.frame=NSMakeRect(x,8,34,30); [content addSubview:button]; x+=40;
        }
        if (overflow.numberOfItems) { NSPopUpButton* more = [[[NSPopUpButton alloc] initWithFrame:NSMakeRect(x,8,40,30) pullsDown:YES] autorelease]; [more addItemWithTitle:@"…"]; for (NSMenuItem* item in overflow.itemArray) [more.menu addItem:[[item copy] autorelease]]; [more setAccessibilityLabel:@"More Stream Controls"]; [content addSubview:more]; x+=46; }
        NSButton* disconnect = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"power" accessibilityDescription:@"Disconnect"] target:self action:@selector(action:)];
        disconnect.bezelStyle=NSBezelStyleRounded; disconnect.contentTintColor=nativeThemeAccentFor(crimsonEnabled()); disconnect.tag=12;
        disconnect.toolTip=@"Disconnect from this stream"; [disconnect setAccessibilityLabel:@"Disconnect"];
        disconnect.frame=NSMakeRect(x,8,34,30); [content addSubview:disconnect]; x+=40;
        NSButton* close = [NSButton buttonWithTitle:@"Done" target:self action:@selector(dismiss:)]; close.frame=NSMakeRect(x,8,58,30); [content addSubview:close];
        [self.controls setContentSize:NSMakeSize(x+68,46)];
    }
    [self layoutPanels];
}
- (void)setPanel:(NSPanel*)panel visible:(BOOL)visible {
    if (!panel) return;
    if (visible) {
        // Layout runs on every statistics update. Re-ordering an already
        // visible child window is a WindowServer transaction on the thread
        // that also presents video frames, so only order it in when needed.
        if (panel.parentWindow != self.parent) [self.parent addChildWindow:panel ordered:NSWindowAbove];
        if (!panel.visible) [panel orderFront:nil];
    } else {
        if (panel.parentWindow) [panel.parentWindow removeChildWindow:panel];
        if (panel.visible) [panel orderOut:nil];
    }
}
- (void)layoutPanels {
    if (!self.parent || self.layingOut) return;
    self.layingOut=YES;
    @try {
    Snapshot copy[2]; { std::lock_guard<std::mutex> lock(snapshotMutex); copy[0]=snapshots[0]; copy[1]=snapshots[1]; }
    double savedScale = [self.defaults doubleForKey:@"scale"]; CGFloat scale = savedScale > 0 ? MAX(.8,MIN(1.5,savedScale)) : 1;
    NSRect bounds = [self.parent convertRectToScreen:[self.parent.contentView bounds]];
    CGFloat width = MAX(120,MIN(510*scale,bounds.size.width-24));
    // Settings → Overlay: the controls bar sits at the bottom (default) or top.
    const BOOL controlsTop = [[self.defaults stringForKey:@"controlsPosition"] isEqualToString:@"top"];
    const CGFloat controlsBottom = self.controls && !controlsTop ? 70 : 0;
    const CGFloat reservedTop = self.controls && controlsTop ? self.controls.frame.size.height + 12 : 0;
    CGFloat reservedBottom = controlsBottom;
    if (copy[1].enabled && copy[1].text[0]) {
        NSString* status = [NSString stringWithUTF8String:copy[1].text] ?: @"";
        NSRect size = [status boundingRectWithSize:NSMakeSize(width-24*scale,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:[NSFont systemFontOfSize:13*scale weight:NSFontWeightMedium]}];
        reservedBottom = (controlsBottom ? controlsBottom : 12) + ceil(size.size.height) + 24*scale + 12;
    }
    for (int i=0;i<2;i++) {
        if (!copy[i].enabled || !copy[i].text[0]) {
            if (i==0) [self.statsView reset];
            [self setPanel:(i==0 ? self.stats : self.status) visible:NO];
            continue;
        }
        CGFloat availableHeight = MAX(0,bounds.size.height-24-(i==0 ? reservedBottom+reservedTop : 0));
        NSPanel* panel = i==0 ? self.stats : self.status;
        if (i==0) {
            self.statsView.scale=scale; self.statsView.captured=self.captured;
            self.stats.ignoresMouseEvents=self.captured;
            [self.statsView present:[NSString stringWithUTF8String:copy[0].text] ?: @"" revision:copy[0].revision];
            CGFloat available=MAX(0,availableHeight-32);
            CGFloat height=MIN([self.statsView preferredHeightForWidth:width],available);
            NSString* position=[self.defaults stringForKey:@"position"] ?: @"topLeft";
            CGFloat x=[position containsString:@"Right"] ? NSMaxX(bounds)-width-12 : NSMinX(bounds)+12;
            CGFloat y=[position hasPrefix:@"bottom"] ? NSMinY(bounds)+12+reservedBottom : NSMaxY(bounds)-height-44-reservedTop;
            NSRect frame=NSMakeRect(x,y,width,height);
            if (!NSEqualRects(panel.frame,frame)) [panel setFrame:frame display:NO];
            // Settings → Overlay → Statistics Opacity.
            double opacity=[self.defaults objectForKey:@"statsOpacity"] ? [self.defaults doubleForKey:@"statsOpacity"] : 1;
            opacity=MAX(.4,MIN(1.,opacity));
            if (fabs(panel.alphaValue-opacity)>.001) panel.alphaValue=opacity;
            self.statsView.frame=panel.contentView.bounds; [self.statsView refresh];
            [self setPanel:panel visible:self.parent.visible && !self.parent.miniaturized];
            // Theme and appearance are applied when the panel is created and
            // when settings change (refresh), not on every one-second update.
            continue;
        }
        NSTextField* label=self.statusText;
        label.stringValue=[NSString stringWithUTF8String:copy[i].text] ?: @"";
        label.font=i==0 ? [NSFont monospacedDigitSystemFontOfSize:12*scale weight:NSFontWeightRegular] : [NSFont systemFontOfSize:13*scale weight:NSFontWeightMedium];
        CGFloat padding=12*scale;
        NSRect needed=[label.stringValue boundingRectWithSize:NSMakeSize(width-2*padding,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:label.font}];
        for (int attempt=0; attempt<8 && needed.size.height+2*padding>availableHeight; attempt++) {
            CGFloat size=MAX(9,label.font.pointSize*.9);
            label.font=i==0 ? [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightRegular] : [NSFont systemFontOfSize:size weight:NSFontWeightMedium];
            needed=[label.stringValue boundingRectWithSize:NSMakeSize(width-2*padding,CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{NSFontAttributeName:label.font}];
        }
        CGFloat height=MIN(ceil(needed.size.height)+2*padding,availableHeight);
        NSRect labelFrame=NSMakeRect(padding,padding,width-2*padding,MAX(0,height-2*padding));
        if (!NSEqualRects(label.frame,labelFrame)) label.frame=labelFrame;
        NSString* position=[self.defaults stringForKey:@"position"] ?: @"topLeft";
        CGFloat x=[position containsString:@"Right"] ? NSMaxX(bounds)-width-12 : NSMinX(bounds)+12;
        CGFloat y=[position hasPrefix:@"bottom"] ? NSMinY(bounds)+12+reservedBottom : NSMaxY(bounds)-height-12;
        if (i==1) { x=NSMidX(bounds)-width/2; y=NSMinY(bounds)+(controlsBottom ? controlsBottom : 12); }
        NSRect frame=NSMakeRect(x,y,width,height);
        if (!NSEqualRects(panel.frame,frame)) [panel setFrame:frame display:NO];
        BOOL visible=self.parent.visible && !self.parent.miniaturized;
        [self setPanel:panel visible:visible];
    }
    if (self.controls) {
        NSRect frame=self.controls.frame;
        frame.origin=NSMakePoint(NSMidX(bounds)-frame.size.width/2,controlsTop ? NSMaxY(bounds)-frame.size.height-44 : NSMinY(bounds)+12);
        if (!NSEqualRects(self.controls.frame,frame)) [self.controls setFrame:frame display:NO];
        [self setPanel:self.controls visible:self.parent.visible && !self.parent.miniaturized];
    }
    } @finally { self.layingOut=NO; }
}
- (void)invalidate {
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self]; [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    self.parent = nil;
    for (NSPanel* panel in @[self.stats ?: (id)NSNull.null,self.status ?: (id)NSNull.null,self.controls ?: (id)NSNull.null]) if ((id)panel != NSNull.null) { [panel.parentWindow removeChildWindow:panel]; [panel orderOut:nil]; }
}
- (void)dealloc {
    [self invalidate];
    [_stats release]; [_status release]; [_controls release]; [_statsView release]; [_statusText release]; [_defaults release]; [_token release]; [super dealloc];
}
@end

bool nativeOverlayConfigured() { return configured.load(); }
void nativeOverlayInitializeActions() {
    // Called on the SDL main thread before any helper command producer starts.
    if (actionEvent == (Uint32)-1) {
        Uint32 base = SDL_RegisterEvents(2);
        actionEvent = base == (Uint32)-1 ? base : base + 1;
    }
}
Uint32 nativeOverlayEventType() { return actionEvent; }
bool nativeOverlayConsumeKeyRelease(bool& consumed, Uint8 state) {
    if (!consumed) return false;
    // A new non-repeated press starts a new cycle if focus loss dropped the
    // previous release (for example, after the Minimize shortcut).
    consumed = false;
    return state == SDL_RELEASED;
}
int nativeOverlayShortcut(const SDL_KeyboardEvent* event) {
    if (!configured || event->repeat || event->state != SDL_PRESSED) return -1;
    int mods = event->keysym.mod;
    int normalized = ((mods & KMOD_CTRL)?KMOD_CTRL:0)|((mods & KMOD_ALT)?KMOD_ALT:0)|((mods & KMOD_SHIFT)?KMOD_SHIFT:0)|((mods & KMOD_GUI)?KMOD_GUI:0);
    std::lock_guard<std::mutex> lock(bindingMutex);
    for (int i=0;i<13;i++) if (bindings[i].key==event->keysym.sym && bindings[i].modifiers==normalized) return i;
    return -1;
}
bool nativeOverlayPerformAction(int action, Uint32 requestID) { return pushAction(action, requestID); }
void nativeOverlayPresentStatistics(const char* text) {
    if (configured) nativeTitlebarSetStreamInformation(text);
}
bool nativeOverlayPresent(int type, bool enabled, const char* text) {
    if (!configured || type<0 || type>1) return false;
    if (type==0) { nativeTitlebarSetStatistics(enabled); if (enabled) nativeTitlebarSetStreamInformation(text); }
    std::lock_guard<std::mutex> lock(snapshotMutex); snapshots[type].enabled=enabled; ++snapshots[type].revision; SDL_strlcpy(snapshots[type].text,text ?: "",sizeof(snapshots[type].text));
    if (!updatePending) { updatePending=true; unsigned current=generation; dispatch_async(dispatch_get_main_queue(), ^{ { std::lock_guard<std::mutex> guard(snapshotMutex); if (generation!=current) return; updatePending=false; } [controller layoutPanels]; }); }
    return true;
}
void nativeOverlayAttach(void* window, const char* token) {
    if (controller && controller.parent == (NSWindow*)window) return;
    nativeOverlayDetach();
    nativeOverlayInitializeActions();
    {
        NSUserDefaults* defaults=[[[NSUserDefaults alloc] initWithSuiteName:suite] autorelease];
        glassOverlays=[defaults boolForKey:@"glassStreamOverlays"];
    }
    controller=[[MLOverlayController alloc] init]; controller.parent=(NSWindow*)window; controller.token=[NSString stringWithUTF8String:token];
    @try { [controller refresh]; nativeTitlebarAttach(window); configured=true; }
    @catch (NSException* error) { SDL_LogWarn(SDL_LOG_CATEGORY_APPLICATION, "Native overlay unavailable: %s", error.reason.UTF8String); nativeOverlayDetach(); }
}
void nativeOverlayDetach() {
    nativeOverlayEndControlsInput();
    configured=false;
    nativeTitlebarDetach(); { std::lock_guard<std::mutex> lock(snapshotMutex); generation++; updatePending=false; snapshots[0]={}; snapshots[1]={}; }
    if (actionEvent != (Uint32)-1) SDL_FlushEvent(actionEvent);
    // AppKit can retain notification targets until its current event drains.
    // Detach now rather than relying on eventual object destruction.
    [controller invalidate]; [controller release]; controller=nil;
}
void nativeOverlaySetCaptureState(bool captured) {
    if (controller.captured==captured) return;
    controller.captured=captured; controller.stats.ignoresMouseEvents=captured; controller.statsView.captured=captured;
}
bool nativeOverlayControlsVisible() { return controller.showingControls; }
void nativeOverlaySetControlsVisible(bool visible) { controller.showingControls=visible; [controller refresh]; }
void nativeOverlayBeginControlsInput(SDL_Window* window) {
    if (!window || (controlsWindow && controlsWindow != window)) return;
    if (!controlsWindow) {
        controlsWindow=window; controlsWindowID=SDL_GetWindowID(window);
        previousMouseGrab=SDL_GetWindowMouseGrab(window);
        previousCursor=SDL_ShowCursor(SDL_QUERY);
        const SDL_Rect* rect=SDL_GetWindowMouseRect(window);
        hadMouseRect=rect!=nullptr; if (rect) previousMouseRect=*rect;
    }
    // Resize/display/focus updates can replace SDL's constraints while controls
    // stay open. Reassert local ownership without overwriting the saved state.
    // Capture has already been released by the input handler. Confine the
    // visible local cursor to the whole stream, including its control panel.
    SDL_SetWindowMouseRect(window,nullptr);
    SDL_SetWindowMouseGrab(window,SDL_TRUE);
    SDL_ShowCursor(SDL_ENABLE);
}
void nativeOverlayEndControlsInput() {
    if (!controlsWindow) return;
    if (SDL_GetWindowFromID(controlsWindowID)==controlsWindow) {
        SDL_SetWindowMouseGrab(controlsWindow,previousMouseGrab);
        SDL_SetWindowMouseRect(controlsWindow,hadMouseRect ? &previousMouseRect : nullptr);
        SDL_ShowCursor(previousCursor);
    }
    controlsWindow=nullptr; controlsWindowID=0;
}
void nativeOverlayRestoreStreamFocus(SDL_Window* window) {
    if (!window || (SDL_GetWindowFlags(window) & SDL_WINDOW_HIDDEN)) return;
    SDL_SysWMinfo info; SDL_VERSION(&info.version);
    if (!SDL_GetWindowWMInfo(window,&info)) return;
    [NSApp activateIgnoringOtherApps:YES];
    [info.info.cocoa.window makeKeyAndOrderFront:nil];
    SDL_RaiseWindow(window);
    // AppKit child-window mouse tracking can leave SDL's mouse focus outside
    // the stream. Warp while relative mode is OFF so SDL updates that focus
    // before the input handler reacquires relative mode. Do not retain a panel
    // click's position as the remote cursor position.
    int width=0,height=0; SDL_GetWindowSize(window,&width,&height);
    SDL_WarpMouseInWindow(window,width/2,height/2);
    SDL_PumpEvents();
}
