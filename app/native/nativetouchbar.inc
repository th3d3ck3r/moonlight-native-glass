// Compiled with nativetitlebar.mm. Touch Bar actions use the existing SDL queue;
// no decoder, frame-pacing, mouse tracking or recorder ownership lives here.
#include "nativestreamstats.h"
#include "touchbarhistory.h"
#import <objc/message.h>
#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>

static NSColor* touchAccent() {
    return nativeThemeAccentFor(crimsonEnabled());
}
static NSColor* touchSurface() {
    return crimsonEnabled() ? nativeThemeControl() : [NSColor colorWithWhite:.13 alpha:1];
}
static NSImage* touchSymbol(NSString* name) {
    NSImage* image=[NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithPointSize:15 weight:NSFontWeightMedium]];
}
// The physical Touch Bar substitutes its own NSButtonCell metrics. Draw the
// compact content ourselves inside a native button so its font/padding agree
// with our width budget on both a real bar and preview fixtures.
@interface MLTouchButton : NSButton
@end
@implementation MLTouchButton
- (BOOL)isFlipped { return YES; }
- (NSSize)intrinsicContentSize { return NSMakeSize(74,30); }
- (void)drawRect:(NSRect)dirty {
    NSColor* background=self.bezelColor ?: touchSurface();
    [(self.cell.highlighted ? [background blendedColorWithFraction:.2 ofColor:NSColor.whiteColor] : background) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:6 yRadius:6] fill];
    NSFont* font=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    CGFloat textWidth=[self.title sizeWithAttributes:@{NSFontAttributeName:font}].width;
    CGFloat icon=self.image ? 15 : 0,gap=icon && self.title.length ? 5 : 0;
    CGFloat total=MIN(self.bounds.size.width-12,textWidth+icon+gap);
    CGFloat x=(self.bounds.size.width-total)/2;
    if (self.image) {
        NSColor* tint=self.contentTintColor ?: touchAccent();
        NSImage* image=[self.image imageWithSymbolConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:tint]];
        [image drawInRect:NSMakeRect(x,(self.bounds.size.height-15)/2,15,15) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:self.enabled ? 1 : .4 respectFlipped:YES hints:nil];
        x+=icon+gap;
    }
    NSMutableParagraphStyle* paragraph=[[[NSMutableParagraphStyle alloc] init] autorelease];
    paragraph.lineBreakMode=NSLineBreakByTruncatingTail;
    [self.title drawInRect:NSMakeRect(x,(self.bounds.size.height-14)/2,total-icon-gap,14)
        withAttributes:@{NSFontAttributeName:font,NSForegroundColorAttributeName:[NSColor.whiteColor colorWithAlphaComponent:self.enabled ? 1 : .4],NSParagraphStyleAttributeName:paragraph}];
}
@end

static NSButton* touchButton(NSString* title,NSString* symbol,id target,SEL action,CGFloat width) {
    NSButton* button=[MLTouchButton buttonWithTitle:title target:target action:action];
    button.image=touchSymbol(symbol); button.imagePosition=NSImageLeft;
    button.font=[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightMedium];
    [button.heightAnchor constraintEqualToConstant:30].active=YES;
    button.bezelColor=touchSurface();
    button.contentTintColor=touchAccent(); button.lineBreakMode=NSLineBreakByTruncatingTail;
    NSLayoutConstraint* constraint=[button.widthAnchor constraintEqualToConstant:width];
    constraint.identifier=@"MoonlightLG.TouchWidth"; constraint.active=YES;
    return button;
}

// Stream metrics come first, in the order of the history prefixes below.
enum MLTouchMetric { TouchFPS,TouchRTT,TouchBitrate,TouchDecode,TouchHost,TouchQueue,TouchRender,
    TouchDrops,TouchJitter,TouchRenderFPS,TouchConvert,TouchUpscale,TouchOutput,TouchPresent,
    TouchCPU,TouchRAM,TouchGPU,TouchRX,TouchTX,TouchMetricCount };
// Statistics pages: Live, Video, Time, Render, FX (MetalFX), Drops, Mac, I/O.
static const NSInteger kTouchStatPages=8, kTouchFXPage=4;
@interface MLTouchDashboard : NSView {
    MLHardwareReading previous;
    double previousTime;
    BOOL havePrevious,busy;
    std::array<mlg::TouchBarHistory,TouchMetricCount> histories;
    double historyStreamUpdated;
    unsigned historyRevision, copiedHistoryRevision;
    std::shared_ptr<const StreamTelemetry> streamTelemetry;
}
@property(nonatomic,assign) BOOL active;
@property(nonatomic,assign) BOOL inlineMode;
@property(nonatomic,assign) CGFloat moonCenter;
@property(nonatomic,assign) NSInteger page;
- (BOOL)upscalingHidden;
@property(nonatomic,assign) NSInteger connectionState;
@property(nonatomic,copy) NSArray* cards;
@property(nonatomic,copy) NSString* streamText;
@property(nonatomic,copy) NSString* devicesText;
@property(nonatomic,assign) double streamUpdated;
@property(nonatomic,assign) double cpu;
@property(nonatomic,assign) double ram;
@property(nonatomic,assign) double gpu;
@property(nonatomic,assign) double rx;
@property(nonatomic,assign) double tx;
- (void)sample;
- (void)refreshCards;
- (void)applyStreamTelemetry:(const std::shared_ptr<const StreamTelemetry>&)snapshot;
- (void)copyHardwareFrom:(MLTouchDashboard*)source;
- (NSArray*)cardFrames;
- (NSString*)displayValueForCard:(NSUInteger)index width:(CGFloat)width;
- (void)recordStreamHistory;
- (NSInteger)graphMetricForLabel:(NSString*)label;
@end
@implementation MLTouchDashboard
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.moonCenter=-1; self.active=YES; self.cpu=self.ram=self.gpu=self.rx=self.tx=-1;
        historyStreamUpdated=-1;
        self.identifier=@"TouchDashboard"; self.streamText=@""; self.devicesText=@"No controller connected";
        NSLayoutConstraint* constraint=[self.widthAnchor constraintGreaterThanOrEqualToConstant:350];
        constraint.identifier=@"MoonlightLG.TouchWidth"; constraint.active=YES;
        [self setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:NSLayoutPriorityDefaultHigh forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self.heightAnchor constraintEqualToConstant:30].active=YES;
        [self refreshCards];
    }
    return self;
}
- (BOOL)isFlipped { return YES; }
- (NSView*)hitTest:(NSPoint)point { return self.inlineMode ? nil : [super hitTest:point]; }
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; if (self.inlineMode) [self refreshCards]; }
- (NSSize)intrinsicContentSize { return NSMakeSize(350,30); }
- (NSString*)metric:(NSString*)prefix fallback:(NSString*)fallback {
    // Never present a sample as current once the source stops updating.
    if (!streamTelemetry || !self.streamText.length || NSProcessInfo.processInfo.systemUptime-self.streamUpdated>4) return fallback;
    for (const auto& row:streamTelemetry->rows) {
        NSString* label=[NSString stringWithUTF8String:row.label.c_str()];
        NSString* value=[NSString stringWithUTF8String:row.value.c_str()];
        if ([label hasPrefix:prefix]) return value;
        // The engine embeds codec metadata in its Video stream row; it does
        // not publish a separate Video codec row. Keep the source unchanged.
        if ([prefix isEqual:@"Video codec"] && [label isEqual:@"Video stream"]) {
            NSRange start=[value rangeOfString:@"(Codec: " options:NSBackwardsSearch];
            if (start.location!=NSNotFound && [value hasSuffix:@")"]) {
                NSUInteger offset=NSMaxRange(start);
                NSString* codec=[value substringWithRange:NSMakeRange(offset,value.length-offset-1)];
                if (codec.length) return codec;
            }
        }
    }
    return fallback;
}
// MetalFX state from the Upscaling row: "MetalFX 1920×1080 → 3456×1944", or a reason.
- (NSString*)upscaleMode {
    NSString* row=[self metric:@"Upscaling" fallback:@""];
    if (!row.length) return @"Off";
    if ([row containsString:@"→"]) return @"MetalFX";
    if ([row containsString:@"not needed"]) return @"Not needed";
    if ([row containsString:@"waiting"]) return @"Resizing";
    if ([row containsString:@"paused"]) return @"Paused";
    if ([row containsString:@"unavailable"]) return @"Unavailable";
    if ([row containsString:@"failed"]) return @"Failed";
    return row;
}
// "1080p → 1944p" from the sizes in the Upscaling row ("MetalFX 1920×1080 → 3456×1944 · HDR").
- (NSString*)upscaleSize {
    NSArray* sides=[[self metric:@"Upscaling" fallback:@""] componentsSeparatedByString:@"→"];
    if (sides.count!=2) return @"—";
    NSCharacterSet* space=NSCharacterSet.whitespaceCharacterSet;
    NSArray* from=[[[sides[0] stringByTrimmingCharactersInSet:space] componentsSeparatedByString:@" "].lastObject componentsSeparatedByString:@"×"];
    NSArray* to=[[[sides[1] stringByTrimmingCharactersInSet:space] componentsSeparatedByString:@" "].firstObject componentsSeparatedByString:@"×"];
    if (from.count!=2 || to.count!=2) return @"—";
    return [NSString stringWithFormat:@"%@p → %@p",from[1],to[1]];
}
- (BOOL)upscalingHidden {
    NSUserDefaults* shared=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Overlay"] autorelease];
    return [[shared arrayForKey:@"hiddenStats"] containsObject:@"upscaling"];
}
- (void)refreshCards {
    [self recordStreamHistory];
    // A missing field in a fresh snapshot is not a stale stream. In particular,
    // host encode timing is optional and must not masquerade as old telemetry.
    BOOL stale=self.streamText.length && NSProcessInfo.processInfo.systemUptime-self.streamUpdated>4;
    NSString* missing=!self.streamText.length ? @"Waiting for data" : stale ? @"Stale" : @"Not reported";
    NSString* fullNetworkLatency=nil;
    if (self.inlineMode) {
        fullNetworkLatency=[self metric:@"Average network latency" fallback:missing];
        NSString* compactNetworkLatency=[[fullNetworkLatency componentsSeparatedByString:@" ("] firstObject];
        NSString* bitrate=[self metric:@"Bitrate" fallback:missing];
        bitrate=[[bitrate componentsSeparatedByString:@","] firstObject];
        NSMutableArray* cards=[NSMutableArray arrayWithArray:@[
            @[(self.connectionState==2 ? ([[self upscaleMode] isEqual:@"MetalFX"] ? @"FPS · FX" : @"FPS") : [NSString stringWithFormat:@"FPS · %@",@[@"Idle",@"Connecting",@"Connected",@"Poor link",@"Disconnected"][MIN(4,MAX(0,self.connectionState))]]),[self metric:@"Incoming frame rate" fallback:missing]],
            @[@"NETWORK RTT",compactNetworkLatency],
            @[@"BITRATE",bitrate]]];
        if (self.bounds.size.width>=840) {
            [cards addObject:@[@"DECODE",[self metric:@"Average decoding time" fallback:missing]]];
            [cards addObject:@[@"DROPS",[self metric:@"Frames dropped by" fallback:missing]]];
        }
        if (self.bounds.size.width>=620) {
            [cards addObject:@[@"MAC CPU",self.cpu<0 ? @"Sampling…" : [NSString stringWithFormat:@"%.0f%%",self.cpu]]];
            [cards addObject:@[@"MAC RAM",self.ram<0 ? @"Unavailable" : [NSString stringWithFormat:@"%.1f GB",self.ram/100.*NSProcessInfo.processInfo.physicalMemory/1073741824.]]];
            [cards addObject:@[@"MAC GPU",self.gpu<0 ? @"Unavailable" : [NSString stringWithFormat:@"%.0f%%",self.gpu]]];
        }
        if (self.moonCenter>=0 && cards.count==3)
            [cards addObject:@[@"STATE",@[@"Idle",@"Connecting",@"Connected",@"Poor link",@"Disconnected"][MIN(4,MAX(0,self.connectionState))]]];
        self.cards=cards;
    } else switch (self.page) {
        case 0: self.cards=@[@[@"INCOMING FPS",[self metric:@"Incoming frame rate" fallback:missing]],
                            @[@"NETWORK RTT",[self metric:@"Average network latency" fallback:missing]],
                            @[@"BITRATE",[self metric:@"Bitrate" fallback:missing]]]; break;
        case 1: self.cards=@[@[@"VIDEO",[self metric:@"Video stream" fallback:missing]],
                            @[@"CODEC",[self metric:@"Video codec" fallback:missing]],
                            @[@"HOST LATENCY",[self metric:@"Host processing latency" fallback:missing]]]; break;
        case 2: self.cards=@[@[@"DECODE",[self metric:@"Average decoding time" fallback:missing]],
                            @[@"FRAME QUEUE",[self metric:@"Average frame queue delay" fallback:missing]],
                            @[@"RENDER TIME",[self metric:@"Average rendering time" fallback:missing]]]; break;
        // Render: the Metal renderer's steps ("—" with another renderer).
        case 3: self.cards=@[@[@"CONVERT",[[[self metric:@"Average convert time" fallback:@"—"] componentsSeparatedByString:@" ("] firstObject]],
                            @[@"OUTPUT",[self metric:@"Average output time" fallback:@"—"]],
                            @[@"PRESENT",[self metric:@"Average present time" fallback:@"—"]]]; break;
        // FX: MetalFX upscaling.
        case 4: self.cards=@[@[@"MODE",[self upscaleMode]],
                            @[@"SIZE",[self upscaleSize]],
                            @[@"UPSCALE",[[[self metric:@"Average upscaling time" fallback:@"—"] componentsSeparatedByString:@" ("] firstObject]]]; break;
        case 5: self.cards=@[@[@"NETWORK DROPS",[self metric:@"Frames dropped by" fallback:missing]],
                            @[@"JITTER DROPS",[self metric:@"Frames dropped due" fallback:missing]],
                            @[@"RENDER FPS",[self metric:@"Rendering frame rate" fallback:missing]]]; break;
        case 6: self.cards=@[@[@"LOCAL CPU",self.cpu<0 ? @"Sampling…" : [NSString stringWithFormat:@"%.0f%%",self.cpu]],
                            @[@"LOCAL RAM",self.ram<0 ? @"Unavailable" : [NSString stringWithFormat:@"%.1f / %.0f GB",self.ram/100.*NSProcessInfo.processInfo.physicalMemory/1073741824.,NSProcessInfo.processInfo.physicalMemory/1073741824.]],
                            @[@"LOCAL GPU",self.gpu<0 ? @"Unavailable" : [NSString stringWithFormat:@"%.0f%%",self.gpu]]]; break;
        default: {
            NSArray* thermal=@[@"Normal",@"Warm",@"High",@"Critical"];
            self.cards=@[@[@"LOCAL NETWORK",self.rx<0 ? @"Sampling…" : [NSString stringWithFormat:@"↓%.1f ↑%.1f MB/s",self.rx,self.tx]],
                         @[@"THERMAL",thermal[MIN(3,MAX(0,(NSInteger)NSProcessInfo.processInfo.thermalState))]],
                         @[@"CONTROLLERS",self.devicesText ?: @"None"]]; break;
        }
    }
    NSMutableArray* spoken=[NSMutableArray array];
    for (NSArray* card in self.cards) [spoken addObject:[card componentsJoinedByString:@": "]];
    if (fullNetworkLatency && ![fullNetworkLatency isEqual:[[fullNetworkLatency componentsSeparatedByString:@" ("] firstObject]])
        [spoken addObject:[@"Network latency detail: " stringByAppendingString:fullNetworkLatency]];
    if (!self.inlineMode && self.page==1) [spoken addObject:@"Host latency is reported only when supplied by the streaming host; codec identifies the negotiated video format"];
    [self setAccessibilityLabel:[spoken componentsJoinedByString:@"; "]];
    self.needsDisplay=YES;
}
- (void)applyStreamTelemetry:(const std::shared_ptr<const StreamTelemetry>&)snapshot {
    if (streamTelemetry==snapshot) return;
    streamTelemetry=snapshot;
    self.streamText=snapshot ? ([NSString stringWithUTF8String:snapshot->text.c_str()] ?: @"") : @"";
    self.streamUpdated=snapshot ? snapshot->updated : 0;
}
- (void)copyHardwareFrom:(MLTouchDashboard*)source {
    self.cpu=source.cpu; self.ram=source.ram; self.gpu=source.gpu; self.rx=source.rx; self.tx=source.tx;
    if (copiedHistoryRevision!=source->historyRevision) {
        histories=source->histories; historyStreamUpdated=source->historyStreamUpdated;
        copiedHistoryRevision=source->historyRevision;
    }
}
- (void)sample {
    if (!self.active || busy) return;
    busy=YES;
    dispatch_async(hardwareSamplingQueue(), ^{
        const auto sample=sharedHardwareSample();
        const auto current=sample.reading;
        const double now=sample.time;
        dispatch_async(dispatch_get_main_queue(), ^{
            busy=NO; if (!self.active) return;
            double elapsed=now-previousTime;
            self.cpu=self.rx=self.tx=-1;
            if (havePrevious && elapsed>0) {
                if (current.cpuValid && previous.cpuValid && current.cpuTotal>previous.cpuTotal && current.cpuBusy>=previous.cpuBusy)
                    self.cpu=MIN(100.,100.*double(current.cpuBusy-previous.cpuBusy)/double(current.cpuTotal-previous.cpuTotal));
                if (current.networkValid && previous.networkValid && current.received>=previous.received && current.sent>=previous.sent) {
                    self.rx=(current.received-previous.received)/elapsed/1000000.; self.tx=(current.sent-previous.sent)/elapsed/1000000.;
                }
            }
            previous=current; previousTime=now; havePrevious=YES;
            self.ram=current.memory<0 ? -1 : current.memory/double(NSProcessInfo.processInfo.physicalMemory)*100.; self.gpu=current.gpu;
            histories[TouchCPU].append(now,self.cpu); histories[TouchRAM].append(now,self.ram);
            histories[TouchGPU].append(now,self.gpu); histories[TouchRX].append(now,self.rx); histories[TouchTX].append(now,self.tx);
            ++historyRevision;
            [self refreshCards];
        });
    });
}
- (void)recordStreamHistory {
    if (!streamTelemetry || !self.streamText.length || self.streamUpdated<=historyStreamUpdated ||
        NSProcessInfo.processInfo.systemUptime-self.streamUpdated>4) return;
    historyStreamUpdated=self.streamUpdated;
    static const char* prefixes[]={"Incoming frame rate","Average network latency","Bitrate","Average decoding time",
        "Host processing latency","Average frame queue delay","Average rendering time","Frames dropped by",
        "Frames dropped due","Rendering frame rate",
        // Metal renderer steps (app/native/nativerenderstats.cpp).
        "Average convert time","Average upscaling time","Average output time","Average present time"};
    ++historyRevision;
    const auto& rows=streamTelemetry->rows;
    for (int metric=0;metric<TouchCPU;++metric) {
        double value=NAN;
        for (const auto& row:rows) if (row.label.rfind(prefixes[metric],0)==0) {
            // Reuse validated telemetry parsing, including host min/max/average.
            value=row.number;
            break;
        }
        histories[metric].append(self.streamUpdated,value);
    }
}
- (NSInteger)graphMetricForLabel:(NSString*)label {
    if ([label hasPrefix:@"FPS"] || [label isEqual:@"INCOMING FPS"]) return TouchFPS;
    NSDictionary* metrics=@{@"NETWORK RTT":@(TouchRTT),@"BITRATE":@(TouchBitrate),@"DECODE":@(TouchDecode),
        @"HOST LATENCY":@(TouchHost),@"FRAME QUEUE":@(TouchQueue),@"RENDER TIME":@(TouchRender),
        @"DROPS":@(TouchDrops),@"NETWORK DROPS":@(TouchDrops),@"JITTER DROPS":@(TouchJitter),@"RENDER FPS":@(TouchRenderFPS),
        @"CONVERT":@(TouchConvert),@"UPSCALE":@(TouchUpscale),@"OUTPUT":@(TouchOutput),@"PRESENT":@(TouchPresent),
        @"MAC CPU":@(TouchCPU),@"LOCAL CPU":@(TouchCPU),@"MAC RAM":@(TouchRAM),@"LOCAL RAM":@(TouchRAM),
        @"MAC GPU":@(TouchGPU),@"LOCAL GPU":@(TouchGPU),@"LOCAL NETWORK":@(TouchRX)};
    NSNumber* metric=metrics[label]; return metric ? metric.integerValue : -1;
}
// Keep drawing and accessibility/layout QA on the same cell geometry. The
// Control Strip can resize this view between frames; no minimum card width may
// push a measurement outside the allocation or across the central moon gap.
- (NSArray*)cardFrames {
    NSMutableArray* frames=[NSMutableArray arrayWithCapacity:self.cards.count];
    CGFloat width=self.bounds.size.width/MAX((NSUInteger)1,self.cards.count);
    for (NSUInteger i=0;i<self.cards.count;++i) {
        NSRect cell=NSMakeRect(i*width,0,MAX(0,width-4),MIN(30,self.bounds.size.height));
        if (self.moonCenter>=0 && self.cards.count>=3) {
            NSUInteger leftCount=self.cards.count/2,rightCount=self.cards.count-leftCount;
            CGFloat left=(self.moonCenter-48)/MAX((NSUInteger)1,leftCount)-4;
            CGFloat right=(self.bounds.size.width-self.moonCenter-48)/MAX((NSUInteger)1,rightCount)-4;
            CGFloat w=MAX(0,MIN(115,MIN(left,right)));
            CGFloat x=i<leftCount ? self.moonCenter-48-leftCount*(w+4)+4+i*(w+4) : self.moonCenter+48+(i-leftCount)*(w+4);
            cell=NSMakeRect(x,0,w,MIN(30,self.bounds.size.height));
        }
        [frames addObject:[NSValue valueWithRect:NSIntersectionRect(self.bounds,cell)]];
    }
    return frames;
}
- (NSString*)displayValueForCard:(NSUInteger)index width:(CGFloat)width {
    NSString* value=self.cards[index][1];
    if (width<70 && [self.cards[index][0] isEqual:@"MODE"])
        return @{@"MetalFX":@"FX",@"Paused":@"Pause",@"Not needed":@"Idle",@"Resizing":@"Wait",@"Unavailable":@"N/A",@"Failed":@"Fail"}[value] ?: value;
    if (!self.inlineMode || width>=70) return value;
    if ([value isEqual:@"Waiting for data"]) return @"Wait";
    if ([value isEqual:@"Not reported"]) return @"N/R";
    if ([value isEqual:@"Stale"]) return value;
    if (index==3) return @[@"Idle",@"Link",@"Live",@"Poor",@"Off"][MIN(4,MAX(0,self.connectionState))];
    if (index==0) return [NSString stringWithFormat:@"%.0f",value.doubleValue];
    if (index==1 && value.doubleValue>=1000) return [NSString stringWithFormat:@"%.1fs",value.doubleValue/1000.];
    return [[value stringByReplacingOccurrencesOfString:@" Mbps" withString:@"M"] stringByReplacingOccurrencesOfString:@" " withString:@""];
}
- (void)drawRect:(NSRect)dirty {
    if (self.moonCenter<0) { [NSColor.blackColor setFill]; NSRectFill(self.bounds); }
    NSArray* frames=[self cardFrames];
    for (NSUInteger i=0;i<self.cards.count;++i) {
        NSRect cell=[frames[i] rectValue];
        if (NSIsEmptyRect(cell) || cell.size.width<=10) continue;
        [touchSurface() setFill];
        [[NSBezierPath bezierPathWithRoundedRect:cell xRadius:5 yRadius:5] fill];
        NSInteger metric=[self graphMetricForLabel:self.cards[i][0]];
        if (metric>=0) {
            const double now=NSProcessInfo.processInfo.systemUptime;
            auto scale=histories[metric].range(now);
            BOOL network=metric==TouchRX;
            if (network) scale.include(histories[TouchTX].range(now));
            scale=scale.padded();
            // Draw only inside this existing card, under its unchanged value.
            NSRect plot=NSMakeRect(NSMinX(cell)+4,NSMinY(cell)+14,MAX(1,cell.size.width-8),12);
            [NSGraphicsContext saveGraphicsState];
            [[NSBezierPath bezierPathWithRoundedRect:cell xRadius:5 yRadius:5] addClip];
            for (int line=0;line<(network ? 2 : 1);++line) {
                NSBezierPath* graph=[NSBezierPath bezierPath];
                for (auto point:histories[line ? TouchTX : metric].points(now,scale)) {
                    NSPoint p=NSMakePoint(NSMinX(plot)+point.x*plot.size.width,NSMaxY(plot)-point.y*plot.size.height);
                    if (point.move) [graph moveToPoint:p]; else [graph lineToPoint:p];
                }
                [[(line ? NSColor.whiteColor : touchAccent()) colorWithAlphaComponent:.5] setStroke];
                graph.lineWidth=1; [graph stroke];
            }
            [NSGraphicsContext restoreGraphicsState];
        }
        NSMutableParagraphStyle* paragraph=[[[NSMutableParagraphStyle alloc] init] autorelease]; paragraph.lineBreakMode=NSLineBreakByTruncatingTail;
        NSString* label=self.inlineMode && cell.size.width<70 && i<2 ? (i==0 ? @"FPS" : @"RTT") : self.cards[i][0];
        [label drawInRect:NSInsetRect(NSMakeRect(cell.origin.x,1,cell.size.width,10),5,0) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:8 weight:NSFontWeightSemibold],NSForegroundColorAttributeName:touchAccent(),NSParagraphStyleAttributeName:paragraph}];
        [[self displayValueForCard:i width:cell.size.width] drawInRect:NSInsetRect(NSMakeRect(cell.origin.x,12,cell.size.width,17),5,0) withAttributes:@{NSFontAttributeName:[NSFont monospacedDigitSystemFontOfSize:11 weight:NSFontWeightSemibold],NSForegroundColorAttributeName:[self valueColorForCard:i],NSParagraphStyleAttributeName:paragraph}];
    }
}
// The overlay's warning colours (Settings → Overlay → Warning Colors), for MetalFX.
- (NSColor*)valueColorForCard:(NSUInteger)index {
    NSString* label=self.cards[index][0];
    if (![label isEqual:@"UPSCALE"] && ![label isEqual:@"MODE"]) return NSColor.whiteColor;
    NSUserDefaults* shared=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Overlay"] autorelease];
    if ([shared objectForKey:@"statsWarnings"] && ![shared boolForKey:@"statsWarnings"]) return NSColor.whiteColor;
    if ([label isEqual:@"MODE"]) return [self.cards[index][1] isEqual:@"Paused"] ? NSColor.systemOrangeColor : NSColor.whiteColor;
    if (streamTelemetry) for (const auto& row:streamTelemetry->rows) if (row.label=="Average upscaling time") {
        const int level=NativeStreamStats::warningLevel(row);
        return level==2 ? NSColor.systemRedColor : (level==1 ? NSColor.systemOrangeColor : NSColor.whiteColor);
    }
    return NSColor.whiteColor;
}
- (void)dealloc { self.active=NO; [_cards release]; [_streamText release]; [_devicesText release]; [super dealloc]; }
@end

@interface MLTouchStatsButton : NSButton
@property(nonatomic,retain) MLTouchDashboard* dashboard;
@end
@implementation MLTouchStatsButton
- (BOOL)isOpaque { return NO; }
- (void)drawRect:(NSRect)dirty {
    // The dashboard draws its own cards. NSButtonCell must not paint a bezel
    // or background across the transparent moon region behind this tap target.
}
- (NSSize)intrinsicContentSize { return NSMakeSize(350,30); }
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; self.dashboard.frame=self.bounds; }
- (void)dealloc { [_dashboard release]; [super dealloc]; }
@end

// One item owns the pager and measurements. AppKit cannot drop the dashboard
// independently when a segmented control's Touch Bar metrics grow on hardware.
@interface MLTouchInfoPanel : NSView
@property(nonatomic,retain) MLTouchDashboard* dashboard;
@property(nonatomic,retain) NSButton* previous;
@property(nonatomic,retain) NSButton* next;
@property(nonatomic,retain) NSTextField* pageLabel;
@end
@implementation MLTouchInfoPanel
- (NSSize)intrinsicContentSize { return NSMakeSize(430,30); }
- (void)setFrameSize:(NSSize)size {
    [super setFrameSize:size];
    self.previous.frame=NSMakeRect(0,0,30,30);
    self.pageLabel.frame=NSMakeRect(34,7,50,17);
    self.next.frame=NSMakeRect(88,0,30,30);
    self.dashboard.frame=NSMakeRect(126,0,MAX(1,size.width-126),30);
}
- (void)dealloc { [_dashboard release]; [_previous release]; [_next release]; [_pageLabel release]; [super dealloc]; }
@end

// One native item owns the animated surface and the unchanged controls. This
// path is used only when the packaged Swift renderer is loaded. Runners or older
// helpers without it keep the established native-only layout below.
static char touchSurfaceKey;
static char touchNavigationKey;
static NSString* const touchSurfaceID=@"touch.surface";
@interface MLTouchSurface : NSView
@property(nonatomic,assign) MLStreamTitlebar* owner;
@property(nonatomic,retain) NSView* artwork;
@property(nonatomic,retain) NSScrollView* scroll;
@property(nonatomic,retain) NSView* document;
@property(nonatomic,retain) NSView* moonTarget;
@property(nonatomic,copy) NSArray* identifiers;
@property(nonatomic,copy) NSArray* controls;
@property(nonatomic,assign) BOOL arranging;
@property(nonatomic,assign) BOOL moonGapAvailable;
@property(nonatomic,assign) BOOL centerOnLayout;
@property(nonatomic,assign) CGFloat lastViewportWidth;
@property(nonatomic,assign) CGFloat lastContentWidth;
- (void)showItems:(NSArray*)identifiers;
- (void)updateArtwork;
@end
@interface MLStreamTitlebar (TouchSurface)
- (void)touchSurfaceNavigate:(NSButton*)sender;
- (void)touchRestoreControlStrip:(id)sender;
@end
@implementation MLTouchSurface
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self=[super initWithFrame:frame])) {
        self.wantsLayer=YES; self.layer.backgroundColor=NSColor.blackColor.CGColor;
        for (NSString* name in @[NSViewFrameDidChangeNotification,NSViewBoundsDidChangeNotification])
            [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(ancestorGeometryChanged:) name:name object:nil];
        self.translatesAutoresizingMaskIntoConstraints=NO;
        [self.heightAnchor constraintEqualToConstant:30].active=YES;
        [self.widthAnchor constraintGreaterThanOrEqualToConstant:320].active=YES;
        [self setContentHuggingPriority:50 forOrientation:NSLayoutConstraintOrientationHorizontal];
        [self setContentCompressionResistancePriority:50 forOrientation:NSLayoutConstraintOrientationHorizontal];
        Class bridge=NSClassFromString(@"MLTouchBarAnimationBridge");
        self.artwork=[[[bridge alloc] initWithFrame:self.bounds] autorelease];
        if (self.artwork) [self addSubview:self.artwork];
        self.scroll=[[[NSScrollView alloc] initWithFrame:self.bounds] autorelease];
        self.scroll.drawsBackground=NO; self.scroll.borderType=NSNoBorder;
        self.scroll.hasHorizontalScroller=YES; self.scroll.horizontalScroller.controlSize=NSControlSizeMini;
        self.scroll.scrollerStyle=NSScrollerStyleOverlay; self.scroll.autohidesScrollers=YES;
        self.scroll.contentView.drawsBackground=NO; self.scroll.horizontalScrollElasticity=NSScrollElasticityAllowed;
        self.document=[[[NSView alloc] initWithFrame:self.bounds] autorelease];
        self.scroll.documentView=self.document; [self addSubview:self.scroll];
        self.moonTarget=[[[NSView alloc] initWithFrame:NSZeroRect] autorelease];
        NSPressGestureRecognizer* press=[[[NSPressGestureRecognizer alloc] initWithTarget:self action:@selector(moonPressed:)] autorelease];
        press.minimumPressDuration=.5; [self.moonTarget addGestureRecognizer:press];
        [self.moonTarget setAccessibilityElement:YES];
        [self.moonTarget setAccessibilityLabel:@"Hold moon to restore the system Control Strip"];
        [self addSubview:self.moonTarget];
    } return self;
}
// A finite intrinsic width makes NSTouchBar treat the surface as a small
// centered control. A flexible item consumes the app area assigned by AppKit.
- (NSSize)intrinsicContentSize { return NSMakeSize(NSViewNoIntrinsicMetric,30); }
- (void)showItems:(NSArray*)identifiers {
    if ([self.identifiers isEqualToArray:identifiers]) return;
    self.identifiers=identifiers;
    for (NSView* view in self.controls) [view removeFromSuperview];
    NSMutableArray* controls=[NSMutableArray array];
    for (NSString* identifier in identifiers) {
        NSTouchBarItem* item=[self.owner.streamTouchBar itemForIdentifier:identifier]; NSView* view=nil;
        if ([item isKindOfClass:NSPopoverTouchBarItem.class]) {
            NSButton* button=(NSButton*)[(NSPopoverTouchBarItem*)item collapsedRepresentation];
            button.target=self.owner; button.action=@selector(touchSurfaceNavigate:); view=button;
        } else if ([item isKindOfClass:NSCustomTouchBarItem.class]) view=[(NSCustomTouchBarItem*)item view];
        else if ([item isKindOfClass:NSSliderTouchBarItem.class]) view=(NSView*)[(NSSliderTouchBarItem*)item view];
        if (!view) continue;
        // This composed canvas owns geometry. Standalone item width budgets
        // must not expand compact controls back over the artwork or neighbors.
        for (NSLayoutConstraint* c in view.constraints)
            if ([c.identifier isEqual:@"MoonlightLG.TouchWidth"] && c.firstAttribute==NSLayoutAttributeWidth) c.active=NO;
        if ([view isKindOfClass:MLTouchStatsButton.class])
            for (NSLayoutConstraint* c in ((MLTouchStatsButton*)view).dashboard.constraints)
                if ([c.identifier isEqual:@"MoonlightLG.TouchWidth"]) c.active=NO;
        if ([identifier isEqual:@"touch.back"] || [identifier isEqual:@"touch.home"]) {
            [(NSButton*)view setTarget:self.owner]; [(NSButton*)view setAction:@selector(touchSurfaceNavigate:)];
        }
        view.translatesAutoresizingMaskIntoConstraints=YES;
        [controls addObject:view]; [self.document addSubview:view];
    }
    self.controls=controls;
    self.centerOnLayout=YES; self.needsLayout=YES; [self layoutSubtreeIfNeeded];
}
- (void)setFrameSize:(NSSize)size { [super setFrameSize:size]; self.needsLayout=YES; }
- (void)viewDidMoveToSuperview {
    [super viewDidMoveToSuperview];
    for (NSView* ancestor=self.superview;ancestor;ancestor=ancestor.superview) {
        ancestor.postsFrameChangedNotifications=YES; ancestor.postsBoundsChangedNotifications=YES;
    }
    self.needsLayout=YES;
}
- (void)ancestorGeometryChanged:(NSNotification*)note {
    NSView* changed=note.object;
    if (changed!=self && [changed isKindOfClass:NSView.class] && [self isDescendantOf:changed] && !self.arranging)
        self.needsLayout=YES;
}
- (void)viewDidMoveToWindow { [super viewDidMoveToWindow]; self.needsLayout=YES; [self updateArtwork]; }
- (void)viewDidHide { [super viewDidHide]; [self updateArtwork]; }
- (void)viewDidUnhide { [super viewDidUnhide]; self.needsLayout=YES; [self updateArtwork]; }
- (void)layout {
    [super layout]; if (self.arranging) return; self.arranging=YES;
    NSRect viewport=NSIntersectionRect(self.visibleRect,self.bounds); if (NSIsEmptyRect(viewport)) viewport=self.bounds;
    self.artwork.frame=viewport;
    NSMutableArray* widths=[NSMutableArray array]; CGFloat total=0;
    for (NSView* view in self.controls) {
        CGFloat width=MAX(30,view.intrinsicContentSize.width);
        for (NSLayoutConstraint* c in view.constraints) if ([c.identifier isEqual:@"MoonlightLG.TouchWidth"] && c.firstAttribute==NSLayoutAttributeWidth && !c.secondItem) width=c.relation==NSLayoutRelationEqual ? c.constant : MAX(width,c.constant);
        if ([view isKindOfClass:MLTouchInfoPanel.class]) width=MAX(width,476);
        [widths addObject:@(width)]; total+=width;
    }
    total+=MAX(0,(NSInteger)widths.count-1)*6;
    self.owner.touchInlineDashboard.moonCenter=-1;
    self.owner.touchDashboard.moonCenter=-1;
    BOOL main=self.owner.touchLiveStats && [self.identifiers isEqualToArray:@[@"touch.capture",@"touch.info",@"touch.more"]];
    // Set the final viewport once. Temporarily widening it to the full row
    // clamps NSClipView's scroll origin and loses the user's metrics position.
    self.scroll.frame=viewport;
    BOOL audioPage=[self.identifiers containsObject:@"touch.volume"];
    for (NSUInteger i=0;i<self.controls.count;++i) {
        NSView* view=self.controls[i]; NSView* parent=audioPage ? self : self.document;
        if (view.superview!=parent) [parent addSubview:view];
    }
    CGFloat gap=96,leftWidth=0,rightWidth=0,balance=CGFLOAT_MAX; NSUInteger split=1;
    for (NSUInteger candidate=1;candidate<widths.count;++candidate) {
        CGFloat left=0,right=0;
        for (NSUInteger i=0;i<widths.count;++i) { if (i<candidate) left+=[widths[i] doubleValue]+(i ? 6 : 0); else right+=[widths[i] doubleValue]+(i>candidate ? 6 : 0); }
        if (MAX(left,right)<balance) { balance=MAX(left,right); split=candidate; leftWidth=left; rightWidth=right; }
    }
    if (widths.count<2) { leftWidth=total; rightWidth=0; }
    CGFloat contentWidth=MAX(viewport.size.width,2*MAX(leftWidth,rightWidth)+gap);
    self.document.frame=NSMakeRect(0,0,contentWidth,30);
    CGFloat x=MAX(0,contentWidth/2-gap/2-leftWidth);
    for (NSUInteger i=0;i<self.controls.count;++i) {
        NSView* view=self.controls[i]; CGFloat width=[widths[i] doubleValue];
        if (i==split) x=contentWidth/2+gap/2;
        view.frame=NSMakeRect(x,0,width,30); x+=width+6;
    }
    if ([self.identifiers containsObject:@"touch.volume"] && self.controls.count==4) {
        self.scroll.hidden=YES;
        CGFloat mid=NSMidX(viewport), left=viewport.origin.x, right=NSMaxX(viewport);
        for (NSView* view in self.controls) if (view.superview!=self) [self addSubview:view];
        NSView* back=self.controls[0]; NSView* mute=self.controls[1];
        NSView* volume=self.controls[2]; NSView* percent=self.controls[3];
        back.frame=NSMakeRect(left,0,36,30);
        mute.frame=NSMakeRect(left+42,0,MAX(30,MIN(74,mid-48-left-42)),30);
        volume.frame=NSMakeRect(mid+48,0,MAX(1,right-mid-48-54-6),30);
        volume.wantsLayer=YES; volume.layer.masksToBounds=YES;
        percent.frame=NSMakeRect(right-54,0,54,30);
        for (NSLayoutConstraint* c in self.owner.touchVolume.slider.constraints)
            if ([c.identifier isEqual:@"MoonlightLG.TouchWidth"]) c.active=NO;
        for (NSLayoutConstraint* c in percent.constraints)
            if ([c.identifier isEqual:@"MoonlightLG.TouchWidth"]) c.active=NO;
        self.moonTarget.frame=NSMakeRect(mid-48,0,96,30);
        self.moonGapAvailable=YES;
        self.arranging=NO; [self updateArtwork]; return;
    }
    self.scroll.hidden=NO;
    // The live readout owns three cells. Reserve its central moon space inside
    // the readout instead of forcing all three measurements to one side.
    if (main && self.controls.count==3) {
        NSView* capture=self.controls[0]; NSView* info=self.controls[1]; NSView* more=self.controls[2];
        BOOL compact=viewport.size.width<620;
        CGFloat leading=compact ? 36 : 84, trailing=compact ? 36 : 98;
        capture.frame=NSMakeRect(0,0,leading,30); more.frame=NSMakeRect(viewport.size.width-trailing,0,trailing,30);
        if (compact) { ((NSButton*)capture).title=@""; ((NSButton*)more).title=@""; }
        info.frame=NSMakeRect(leading+6,0,MAX(1,viewport.size.width-leading-trailing-12),30);
        MLTouchDashboard* dashboard=((MLTouchStatsButton*)info).dashboard;
        dashboard.moonCenter=viewport.size.width/2-(leading+6);
        [dashboard refreshCards];
        self.document.frame=NSMakeRect(0,0,viewport.size.width,30);
        self.moonTarget.frame=NSMakeRect(viewport.origin.x+viewport.size.width/2-48,0,96,30);
        self.moonGapAvailable=YES;
    } else if ([self.identifiers isEqualToArray:@[@"touch.home",@"touch.detail"]] && self.controls.count==2 && viewport.size.width>=620) {
        NSView* home=self.controls[0]; MLTouchInfoPanel* panel=(MLTouchInfoPanel*)self.controls[1];
        home.frame=NSMakeRect(0,0,36,30); panel.frame=NSMakeRect(42,0,viewport.size.width-42,30);
        panel.dashboard.moonCenter=viewport.size.width/2-168;
        self.document.frame=NSMakeRect(0,0,viewport.size.width,30);
        self.moonTarget.frame=NSMakeRect(viewport.origin.x+viewport.size.width/2-48,0,96,30);
        self.moonGapAvailable=YES;
    } else {
        self.moonGapAvailable=contentWidth<=viewport.size.width;
        self.moonTarget.frame=NSMakeRect(viewport.origin.x+viewport.size.width/2-48,0,96,30);
    }
    self.scroll.wantsLayer=YES;
    CAShapeLayer* mask=[CAShapeLayer layer]; CGMutablePathRef path=CGPathCreateMutable();
    CGPathAddRect(path,NULL,self.scroll.bounds);
    CGPathAddRect(path,NULL,NSMakeRect(viewport.size.width/2-48,0,96,30));
    mask.frame=self.scroll.bounds; mask.path=path; mask.fillRule=kCAFillRuleEvenOdd; self.scroll.layer.mask=mask;
    CGPathRelease(path);
    CGFloat documentWidth=self.document.frame.size.width;
    BOOL changed=self.centerOnLayout || fabs(self.lastViewportWidth-viewport.size.width)>.5 || fabs(self.lastContentWidth-documentWidth)>.5;
    if (changed) {
        NSPoint origin=self.scroll.contentView.bounds.origin;
        origin.x=MAX(0,(documentWidth-viewport.size.width)/2); origin.y=0;
        [self.scroll.contentView scrollToPoint:origin]; [self.scroll reflectScrolledClipView:self.scroll.contentView];
    }
    self.centerOnLayout=NO; self.lastViewportWidth=viewport.size.width; self.lastContentWidth=documentWidth;
    self.arranging=NO; [self updateArtwork];
}
- (void)updateArtwork {
    NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass"] autorelease];
    self.moonTarget.hidden=!self.moonGapAvailable || ![preferences boolForKey:@"touchBarFullWidth"];
    BOOL active=self.owner && !self.owner.touchInvalidating && self.owner.window.visible && self.owner.window.keyWindow && NSApp.active && ![self isHiddenOrHasHiddenAncestor];
    SEL selector=NSSelectorFromString(@"setPresentationActive:");
    if ([self.artwork respondsToSelector:selector]) ((void(*)(id,SEL,BOOL))objc_msgSend)(self.artwork,selector,active);
    TitleState copy; { std::lock_guard<std::mutex> lock(stateMutex); copy=state; }
    selector=NSSelectorFromString(@"showConnectionState:");
    if ([self.artwork respondsToSelector:selector]) ((void(*)(id,SEL,NSInteger))objc_msgSend)(self.artwork,selector,(NSInteger)copy.connection);
}
- (void)moonPressed:(NSPressGestureRecognizer*)gesture {
    if (gesture.state==NSGestureRecognizerStateBegan) [self.owner touchRestoreControlStrip:gesture];
}
- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    SEL selector=NSSelectorFromString(@"setPresentationActive:");
    if ([self.artwork respondsToSelector:selector]) ((void(*)(id,SEL,BOOL))objc_msgSend)(self.artwork,selector,NO);
    [_artwork release]; [_scroll release]; [_document release]; [_moonTarget release]; [_identifiers release]; [_controls release]; [super dealloc];
}
@end

// NSTouchBar owns the actual controls. The same views are rendered by the
// regression fixture for layout QA on runners without physical Touch Bar hardware.
// Same optional system-modal AppKit selectors as the frontend. This changes
// presentation only for the active owner and never writes system preferences.
static char touchPresentationFailureKey;
static BOOL touchPresentFullWidth(NSTouchBar* bar) {
    SEL show=NSSelectorFromString(@"presentSystemModalTouchBar:placement:systemTrayItemIdentifier:");
    SEL hide=NSSelectorFromString(@"dismissSystemModalTouchBar:");
    if (!bar || ![NSTouchBar respondsToSelector:show] || ![NSTouchBar respondsToSelector:hide]) return NO;
    BOOL attemptedShow=NO;
    @try {
        // Resolve the actual controls before asking AppKit to replace the normal
        // presentation. An empty or unresolved bar must never cover system UI.
        NSUInteger content=0;
        for (NSTouchBarItemIdentifier identifier in bar.defaultItemIdentifiers) {
            if ([identifier isEqual:NSTouchBarItemIdentifierFlexibleSpace] ||
                [identifier isEqual:NSTouchBarItemIdentifierFixedSpaceSmall] ||
                [identifier isEqual:NSTouchBarItemIdentifierFixedSpaceLarge]) continue;
            NSTouchBarItem* item=[bar itemForIdentifier:identifier];
            if (!item) return NO;
            if ([item isKindOfClass:NSCustomTouchBarItem.class] && ![(NSCustomTouchBarItem*)item view]) return NO;
            if ([item isKindOfClass:NSPopoverTouchBarItem.class] && ![(NSPopoverTouchBarItem*)item collapsedRepresentation]) return NO;
            ++content;
        }
        if (!content) return NO;
        attemptedShow=YES;
        ((void(*)(id,SEL,NSTouchBar*,long long,id))objc_msgSend)(NSTouchBar.class,show,bar,1,nil);
        return YES;
    } @catch (NSException* error) {
        // A private SPI may exist but reject this runtime. Release any partial
        // presentation and leave the normal window-owned controls attached.
        if (attemptedShow) {
            @try { ((void(*)(id,SEL,NSTouchBar*))objc_msgSend)(NSTouchBar.class,hide,bar); }
            @catch (NSException* ignored) { (void)ignored; }
        }
        NSLog(@"MoonlightLG: full-width presentation unavailable (%@); keeping app controls.",error.name);
        return NO;
    }
}
static void touchDismissFullWidth(NSTouchBar* bar) {
    SEL hide=NSSelectorFromString(@"dismissSystemModalTouchBar:");
    if (!bar || ![NSTouchBar respondsToSelector:hide]) return;
    @try { ((void(*)(id,SEL,NSTouchBar*))objc_msgSend)(NSTouchBar.class,hide,bar); }
    @catch (NSException* error) { NSLog(@"MoonlightLG: full-width dismissal unavailable (%@).",error.name); }
}
static BOOL touchOwnsControls(MLStreamTitlebar* owner) {
    return owner.window && !owner.touchInvalidating && (owner.window.touchBar==owner.streamTouchBar ||
        (owner.touchFullWidthPresented && owner.window.touchBar==nil));
}
static BOOL touchWantsFullWidth(MLStreamTitlebar* owner) {
    NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass"] autorelease];
    [preferences synchronize];
    return !owner.touchInvalidating && [preferences boolForKey:@"touchBarFullWidth"] && owner.streamTouchBar && touchOwnsControls(owner) && owner.window.visible && owner.window.keyWindow && NSApp.active;
}
@implementation MLStreamTitlebar (TouchBar)
- (void)updateTouchPresentation {
    [(MLTouchSurface*)objc_getAssociatedObject(self.streamTouchBar,&touchSurfaceKey) updateArtwork];
    if (self.touchPresentationUpdating) return;
    BOOL wanted=touchWantsFullWidth(self);
    if (!wanted) objc_setAssociatedObject(self,&touchPresentationFailureKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (wanted && [objc_getAssociatedObject(self,&touchPresentationFailureKey) boolValue]) return;
    if (wanted==self.touchFullWidthPresented) return;
    self.touchPresentationUpdating=YES;
    if (wanted) {
        self.touchFullWidthPresented=YES;
        // A bar must have one AppKit presentation host at a time. Keep our
        // strong streamTouchBar property as the action/cleanup owner while the
        // system-modal host owns the views; never share its view tree with the
        // ordinary responder host (a physical Touch Bar blackout trigger).
        if (self.window.touchBar==self.streamTouchBar) self.window.touchBar=nil;
        if (!touchPresentFullWidth(self.streamTouchBar)) {
            self.touchFullWidthPresented=NO;
            if (self.window && !self.window.touchBar) self.window.touchBar=self.streamTouchBar;
            // Do not retry a rejected private presentation on every stats tick.
            objc_setAssociatedObject(self,&touchPresentationFailureKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (touchWantsFullWidth(self)) {
                NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass"] autorelease];
                [preferences setBool:NO forKey:@"touchBarFullWidth"];
                [preferences setBool:YES forKey:@"touchBarFullWidthUnavailable"]; [preferences synchronize];
                [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.moonlight-stream.NativeGlass.touchBarPresentationChanged" object:nil userInfo:nil deliverImmediately:YES];
            }
        } else {
            NSTouchBar* expected=self.streamTouchBar;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.3*NSEC_PER_SEC)),dispatch_get_main_queue(), ^{
                if (self.streamTouchBar!=expected || !self.touchFullWidthPresented || !touchWantsFullWidth(self)) return;
                MLTouchSurface* surface=objc_getAssociatedObject(expected,&touchSurfaceKey);
                // Only the composed renderer path requires this structural
                // acceptance check. Hardware pixels remain an owner test.
                if (surface && [expected.defaultItemIdentifiers containsObject:touchSurfaceID] && (!surface.window || [surface isHiddenOrHasHiddenAncestor] || NSIsEmptyRect(surface.visibleRect) || surface.bounds.size.width<320 || !surface.controls.count)) {
                    NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass"] autorelease];
                    [preferences setBool:NO forKey:@"touchBarFullWidth"];
                    [preferences setBool:YES forKey:@"touchBarFullWidthUnavailable"]; [preferences synchronize];
                    [self updateTouchPresentation];
                    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.moonlight-stream.NativeGlass.touchBarPresentationChanged" object:nil userInfo:nil deliverImmediately:YES];
                }
            });
        }
    } else {
        self.touchFullWidthPresented=NO; touchDismissFullWidth(self.streamTouchBar);
        if (self.window && !self.window.touchBar) self.window.touchBar=self.streamTouchBar;
    }
    self.touchPresentationUpdating=NO;
    MLTouchSurface* surface=objc_getAssociatedObject(self.streamTouchBar,&touchSurfaceKey);
    surface.needsLayout=YES;
    // React once to a real focus/preference change emitted during presentation.
    // An unsupported selector must not cause recursive retries.
    if (wanted!=touchWantsFullWidth(self)) [self updateTouchPresentation];
}
- (void)touchPresentationChanged:(NSNotification*)notification {
    objc_setAssociatedObject(self,&touchPresentationFailureKey,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self updateTouchPresentation];
}

- (NSTouchBar*)touchBarWithItems:(NSArray*)identifiers {
    NSTouchBar* bar=[[[NSTouchBar alloc] init] autorelease]; bar.delegate=self;
    bar.defaultItemIdentifiers=identifiers;
    return bar;
}
- (void)installTouchBar {
    self.touchButtons=[NSMutableDictionary dictionary]; self.touchPopovers=[NSMutableArray array];
    self.touchDashboard=[[[MLTouchDashboard alloc] initWithFrame:NSMakeRect(0,0,350,30)] autorelease];
    NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Overlay"] autorelease];
    self.touchLiveStats=[preferences objectForKey:@"touchBarLiveStats"] ? [preferences boolForKey:@"touchBarLiveStats"] : YES;
    self.touchInlineDashboard=[[[MLTouchDashboard alloc] initWithFrame:NSMakeRect(0,0,350,30)] autorelease];
    self.touchInlineDashboard.inlineMode=YES;
    self.previousTouchBar=self.window.touchBar;
    self.streamTouchBar=[self touchBarWithItems:self.touchLiveStats ? @[@"touch.capture",@"touch.info",@"touch.more"] : @[@"touch.info",@"touch.capture",@"touch.audio",@"touch.record",@"touch.replay",@"touch.more"]];
    if (NSClassFromString(@"MLTouchBarAnimationBridge")) {
        self.streamTouchBar.defaultItemIdentifiers=@[touchSurfaceID];
        [self.streamTouchBar itemForIdentifier:touchSurfaceID];
    }
    self.window.touchBar=self.streamTouchBar;
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(touchPresentationChanged:) name:@"com.moonlight-stream.NativeGlass.touchBarPresentationChanged" object:nil];
    [self updateTouchPresentation];
    self.touchTimer=[NSTimer timerWithTimeInterval:1 target:self selector:@selector(touchTick:) userInfo:nil repeats:YES];
    [[NSRunLoop mainRunLoop] addTimer:self.touchTimer forMode:NSRunLoopCommonModes];
    [self refreshTouchBar];
}
- (void)touchTick:(NSTimer*)timer {
    [self updateTouchPresentation];
    if (!self.window || !self.window.visible || !NSApp.active || !self.window.keyWindow) return;
    // Local sampling only; the streaming engine still owns the stats cadence.
    [self.touchDashboard sample]; [self refreshTouchBarReadings];
}
// Keep secondary pages inside the one Controls popover. Presenting a second
// NSPopoverTouchBarItem from its expanded bar can dismiss both on hardware.
// Change only the existing bar's items: do not replace the owning bar/popover.
- (NSArray*)touchControlItems {
    return @[@"touch.audio",@"touch.record",@"touch.replay",@"touch.stats",@"touch.window",@"touch.disconnect"];
}
- (NSTouchBar*)touchControlsBar {
    NSPopoverTouchBarItem* controls=(NSPopoverTouchBarItem*)[self.streamTouchBar itemForIdentifier:@"touch.more"];
    return controls.popoverTouchBar;
}
- (void)touchShowControls:(NSButton*)sender {
    if (!touchOwnsControls(self)) return;
    NSPopoverTouchBarItem* controls=(NSPopoverTouchBarItem*)[self.streamTouchBar itemForIdentifier:@"touch.more"];
    controls.popoverTouchBar.defaultItemIdentifiers=[self touchControlItems];
    [self refreshTouchBar];
    [controls showPopover:sender];
}
- (void)touchNavigate:(NSButton*)sender {
    if (!touchOwnsControls(self) || !sender.enabled) return;
    NSArray* items=[sender.identifier isEqual:@"touch.audio"] ? @[@"touch.back",@"touch.mute",@"touch.volume",@"touch.volumeLabel"] :
        [sender.identifier isEqual:@"touch.window"] ? @[@"touch.back",@"touch.hardware",@"touch.fullscreen",@"touch.controls",@"touch.hide"] : [self touchControlItems];
    [self touchControlsBar].defaultItemIdentifiers=items;
    [self refreshTouchBar];
}
- (void)touchSurfaceNavigate:(NSButton*)sender {
    if (!touchOwnsControls(self) || !sender.enabled) return;
    NSArray* items=nil;
    if ([sender.identifier isEqual:@"touch.info"]) items=@[@"touch.home",@"touch.detail"];
    else if ([sender.identifier isEqual:@"touch.audio"]) items=@[@"touch.back",@"touch.mute",@"touch.volume",@"touch.volumeLabel"];
    else if ([sender.identifier isEqual:@"touch.window"]) items=@[@"touch.back",@"touch.hardware",@"touch.fullscreen",@"touch.controls",@"touch.hide"];
    else if ([sender.identifier isEqual:@"touch.home"]) items=self.touchLiveStats ? @[@"touch.capture",@"touch.info",@"touch.more"] : @[@"touch.info",@"touch.capture",@"touch.audio",@"touch.record",@"touch.replay",@"touch.more"];
    else items=@[@"touch.home",@"touch.audio",@"touch.record",@"touch.replay",@"touch.stats",@"touch.window",@"touch.disconnect"];
    NSTouchBar* expected=self.streamTouchBar;
    MLTouchSurface* surface=objc_getAssociatedObject(expected,&touchSurfaceKey);
    NSUInteger revision=[objc_getAssociatedObject(self,&touchNavigationKey) unsignedIntegerValue]+1;
    objc_setAssociatedObject(self,&touchNavigationKey,@(revision),OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Leave the AppKit button/tracking callback before changing its view tree.
    // Captured objects stay alive through the queued transition; close/detach
    // invalidates the owner and the bar identity prevents late-session writes.
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.touchInvalidating || self.streamTouchBar!=expected || !touchOwnsControls(self) ||
            [objc_getAssociatedObject(self,&touchNavigationKey) unsignedIntegerValue]!=revision) return;
        [surface showItems:items]; [self refreshTouchBar];
    });
}
- (void)touchRestoreControlStrip:(id)sender {
    NSUserDefaults* preferences=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass"] autorelease];
    [preferences setBool:NO forKey:@"touchBarFullWidth"]; [preferences synchronize];
    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.moonlight-stream.NativeGlass.touchBarPresentationChanged" object:nil userInfo:nil deliverImmediately:YES];
    [self updateTouchPresentation];
}
- (NSTouchBarItem*)touchBar:(NSTouchBar*)bar makeItemForIdentifier:(NSTouchBarItemIdentifier)identifier {
    if ([identifier isEqual:touchSurfaceID]) {
        NSCustomTouchBarItem* item=[[[NSCustomTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
        MLTouchSurface* surface=[[[MLTouchSurface alloc] initWithFrame:NSMakeRect(0,0,685,30)] autorelease];
        surface.owner=self; item.view=surface; item.visibilityPriority=1000;
        objc_setAssociatedObject(bar,&touchSurfaceKey,surface,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [surface showItems:self.touchLiveStats ? @[@"touch.capture",@"touch.info",@"touch.more"] : @[@"touch.info",@"touch.capture",@"touch.audio",@"touch.record",@"touch.replay",@"touch.more"]];
        return item;
    }
    if ([identifier isEqual:@"touch.home"]) {
        NSCustomTouchBarItem* item=[[[NSCustomTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
        NSButton* button=touchButton(@"",@"xmark.circle.fill",self,@selector(touchSurfaceNavigate:),36);
        button.identifier=identifier; button.toolTip=@"Back to live stream Touch Bar";
        self.touchButtons[identifier]=button; item.view=button; return item;
    }
    if ([identifier isEqual:@"touch.back"] || (self.touchLiveStats && (([identifier isEqual:@"touch.audio"] || [identifier isEqual:@"touch.window"]) && bar!=self.streamTouchBar))) {
        NSCustomTouchBarItem* item=[[[NSCustomTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
        BOOL back=[identifier isEqual:@"touch.back"],audio=[identifier isEqual:@"touch.audio"];
        SEL action=back && bar==self.streamTouchBar && objc_getAssociatedObject(bar,&touchSurfaceKey) ? @selector(touchSurfaceNavigate:) : @selector(touchNavigate:);
        NSButton* button=touchButton(back ? @"" : audio ? @"Audio" : @"Window",back ? @"chevron.left" : audio ? @"speaker.wave.2.fill" : @"display",self,action,back ? 36 : audio ? 66 : 80);
        button.identifier=identifier; button.toolTip=back ? @"Back to Touch Bar Controls" : audio ? @"Adjust local playback volume and mute" : @"Stream window actions";
        [button setAccessibilityLabel:button.toolTip];
        self.touchButtons[identifier]=button; item.view=button;
        [self refreshTouchBar]; return item;
    }
    if ([identifier isEqual:@"touch.info"] || [identifier isEqual:@"touch.audio"] || [identifier isEqual:@"touch.more"] || [identifier isEqual:@"touch.window"]) {
        NSPopoverTouchBarItem* item=[[[NSPopoverTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
        BOOL info=[identifier isEqual:@"touch.info"],audio=[identifier isEqual:@"touch.audio"];
        BOOL window=[identifier isEqual:@"touch.window"];
        item.visibilityPriority=info ? 1000 : 500;
        item.collapsedRepresentationLabel=info ? @"Live Status" : audio ? @"Audio" : window ? @"Window" : self.touchLiveStats ? @"Controls" : @"More";
        item.collapsedRepresentationImage=touchSymbol(info ? @"moon.fill" : audio ? @"speaker.wave.2.fill" : @"ellipsis.circle");
        NSButton* button;
        if (info && self.touchLiveStats) {
            MLTouchStatsButton* stats=[[[MLTouchStatsButton alloc] initWithFrame:NSMakeRect(0,0,350,30)] autorelease];
            stats.title=@""; stats.bordered=NO; stats.target=item; stats.action=@selector(showPopover:);
            stats.dashboard=self.touchInlineDashboard; [stats addSubview:self.touchInlineDashboard];
            NSLayoutConstraint* constraint=[stats.widthAnchor constraintGreaterThanOrEqualToConstant:350];
            constraint.identifier=@"MoonlightLG.TouchWidth"; constraint.active=YES;
            [stats.heightAnchor constraintEqualToConstant:30].active=YES;
            [stats setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
            button=stats;
        } else button=touchButton(item.collapsedRepresentationLabel,info ? @"moon.fill" : audio ? @"speaker.wave.2.fill" : window ? @"display" : @"slider.horizontal.3",item,@selector(showPopover:),info ? 116 : (!audio && self.touchLiveStats && !window) ? 98 : window ? 80 : 66);
        button.identifier=identifier; item.collapsedRepresentation=button;
        self.touchButtons[identifier]=button; [self.touchPopovers addObject:item]; item.showsCloseButton=YES;
        item.popoverTouchBar=[self touchBarWithItems:info ? @[@"touch.detail"] : audio ? @[@"touch.mute",@"touch.volume",@"touch.volumeLabel"] : window ? @[@"touch.hardware",@"touch.fullscreen",@"touch.controls",@"touch.hide"] : self.touchLiveStats ? [self touchControlItems] : @[@"touch.stats",@"touch.hardware",@"touch.fullscreen",@"touch.controls",@"touch.hide",@"touch.disconnect"]];
        if (self.touchLiveStats && [identifier isEqual:@"touch.more"]) { button.target=self; button.action=@selector(touchShowControls:); }
        [self refreshTouchBar]; return item;
    }
    if ([identifier isEqual:@"touch.volume"]) {
        NSSliderTouchBarItem* item=[[[NSSliderTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
        item.minimumSliderWidth=20; item.slider.minValue=0; item.slider.maxValue=1; item.slider.continuous=YES;
        item.slider.doubleValue=nativePlaybackVolume(); item.slider.trackFillColor=touchAccent(); item.target=self; item.action=@selector(touchVolume:);
        NSLayoutConstraint* constraint=[item.slider.widthAnchor constraintGreaterThanOrEqualToConstant:220];
        constraint.identifier=@"MoonlightLG.TouchWidth"; constraint.active=YES;
        [item.slider setAccessibilityLabel:@"Local playback volume; recording audio unchanged"];
        self.touchVolume=item; return item;
    }
    NSCustomTouchBarItem* item=[[[NSCustomTouchBarItem alloc] initWithIdentifier:identifier] autorelease];
    if ([identifier isEqual:@"touch.volumeLabel"]) {
        NSTextField* label=[NSTextField labelWithString:@"100%"];
        label.font=[NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightSemibold];
        label.textColor=NSColor.whiteColor; label.alignment=NSTextAlignmentCenter;
        NSLayoutConstraint* constraint=[label.widthAnchor constraintEqualToConstant:74];
        constraint.identifier=@"MoonlightLG.TouchWidth"; constraint.active=YES;
        [label setAccessibilityLabel:@"Playback volume percentage"];
        self.touchVolumeText=label; item.view=label;
    }
    else if ([identifier isEqual:@"touch.detail"]) {
        MLTouchInfoPanel* panel=[[[MLTouchInfoPanel alloc] initWithFrame:NSMakeRect(0,0,430,30)] autorelease];
        panel.identifier=identifier; panel.dashboard=self.touchDashboard;
        // This dashboard is manually laid out inside a single Touch Bar item.
        // Its standalone minimum-width constraint must not compete with its parent.
        for (NSLayoutConstraint* constraint in self.touchDashboard.constraints)
            if ([constraint.identifier isEqual:@"MoonlightLG.TouchWidth"]) constraint.active=NO;
        panel.previous=touchButton(@"",@"chevron.left",self,@selector(touchPage:),30);
        panel.next=touchButton(@"",@"chevron.right",self,@selector(touchPage:),30);
        panel.previous.identifier=@"touch.page.previous"; panel.next.identifier=@"touch.page.next";
        panel.previous.toolTip=@"Previous statistics page"; panel.next.toolTip=@"Next statistics page";
        self.touchButtons[panel.previous.identifier]=panel.previous; self.touchButtons[panel.next.identifier]=panel.next;
        panel.pageLabel=[NSTextField labelWithString:@"Live"];
        panel.pageLabel.font=[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
        panel.pageLabel.textColor=NSColor.whiteColor; panel.pageLabel.alignment=NSTextAlignmentCenter;
        self.touchPageLabel=panel.pageLabel;
        for (NSView* child in @[panel.previous,panel.pageLabel,panel.next,panel.dashboard]) [panel addSubview:child];
        NSLayoutConstraint* width=[panel.widthAnchor constraintGreaterThanOrEqualToConstant:430];
        width.identifier=@"MoonlightLG.TouchWidth"; width.active=YES;
        [panel.heightAnchor constraintEqualToConstant:30].active=YES;
        [panel setContentHuggingPriority:NSLayoutPriorityDefaultLow forOrientation:NSLayoutConstraintOrientationHorizontal];
        item.visibilityPriority=1000; item.view=panel; [panel setFrameSize:NSMakeSize(430,30)];
    } else {
        NSDictionary* titles=@{@"touch.capture":@"Capture",@"touch.record":@"Record",@"touch.replay":@"Replay",@"touch.stats":@"Stats",@"touch.hardware":@"Monitor",@"touch.fullscreen":@"Full Screen",@"touch.controls":@"Controls",@"touch.hide":@"Hide",@"touch.disconnect":@"Disconnect",@"touch.mute":@"Mute",@"touch.volumeLabel":@"100%"};
        NSDictionary* symbols=@{@"touch.capture":@"cursorarrow",@"touch.record":@"record.circle",@"touch.replay":@"arrow.counterclockwise",@"touch.stats":@"chart.xyaxis.line",@"touch.hardware":@"cpu",@"touch.fullscreen":@"arrow.up.left.and.arrow.down.right",@"touch.controls":@"slider.horizontal.3",@"touch.hide":@"eye.slash",@"touch.disconnect":@"power",@"touch.mute":@"speaker.slash.fill",@"touch.volumeLabel":@"speaker.wave.2"};
        CGFloat width=[identifier isEqual:@"touch.capture"] || [identifier isEqual:@"touch.hardware"] ? 84 : [identifier isEqual:@"touch.stats"] ? 90 : [identifier isEqual:@"touch.controls"] ? 94 : [identifier isEqual:@"touch.record"] ? 98 : [identifier isEqual:@"touch.disconnect"] ? 100 : [identifier isEqual:@"touch.fullscreen"] ? 100 : 74;
        NSButton* button=touchButton(titles[identifier] ?: identifier,symbols[identifier] ?: @"circle",self,@selector(touchAction:),width);
        button.identifier=identifier; self.touchButtons[identifier]=button; item.view=button;
    }
    [self refreshTouchBar]; return item;
}
- (void)touchPage:(NSButton*)sender {
    if (!touchOwnsControls(self)) return;
    const NSInteger step=[sender.identifier isEqual:@"touch.page.previous"] ? kTouchStatPages-1 : 1;
    self.touchDashboard.page=(self.touchDashboard.page+step)%kTouchStatPages;
    // The FX page follows the overlay's Upscaling switch (Settings → Overlay).
    if (self.touchDashboard.page==kTouchFXPage && [self.touchDashboard upscalingHidden])
        self.touchDashboard.page=(self.touchDashboard.page+step)%kTouchStatPages;
    [self refreshTouchBar];
}
- (void)touchVolume:(NSSliderTouchBarItem*)sender {
    if (!touchOwnsControls(self)) return;
    nativePlaybackSetVolume(sender.slider.floatValue);
    NSUserDefaults* defaults=[[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Overlay"] autorelease];
    [defaults setFloat:nativePlaybackVolume() forKey:@"playbackVolume"];
    [self updateDetails]; [self refreshTouchBar];
}
- (void)touchAction:(NSButton*)sender {
    if (!touchOwnsControls(self) || !sender.enabled) return;
    NSString* name=sender.identifier;
    // Explicit UI commands must not depend on whether the matching keyboard
    // shortcut is enabled. The stream keeps ownership of all state changes.
    TitleState copy; { std::lock_guard<std::mutex> lock(stateMutex); copy=state; }
    NSDictionary* actions=@{@"touch.capture":@(copy.captured ? 202 : 201),@"touch.record":@217,@"touch.replay":@219,@"touch.stats":@(copy.statistics ? 208 : 203),@"touch.mute":@207,@"touch.fullscreen":@221,@"touch.controls":@100,@"touch.hide":@200,@"touch.disconnect":@12};
    if ([name isEqual:@"touch.hardware"]) [self perform:hardwareID anchor:nil];
    else if (actions[name]) nativeOverlayPerformAction([actions[name] intValue]);
    if ([name isEqual:@"touch.hide"] || [name isEqual:@"touch.disconnect"])
        for (NSPopoverTouchBarItem* popover in self.touchPopovers) [popover dismissPopover:nil];
}
- (void)refreshTouchBarReadings {
    if (!self.streamTouchBar) return;
    TitleState copy; { std::lock_guard<std::mutex> lock(stateMutex); copy=state; }
    [self.touchDashboard applyStreamTelemetry:copy.telemetry];
    self.touchDashboard.devicesText=self.controllerCount ? [NSString stringWithFormat:@"%lu · %@",(unsigned long)self.controllerCount,powerDescription(self.batteryLevel)] : @"None connected";
    [self.touchDashboard refreshCards];
    self.touchInlineDashboard.connectionState=(NSInteger)copy.connection;
    [self.touchInlineDashboard applyStreamTelemetry:copy.telemetry];
    self.touchInlineDashboard.devicesText=self.touchDashboard.devicesText;
    [self.touchInlineDashboard copyHardwareFrom:self.touchDashboard]; [self.touchInlineDashboard refreshCards];
    NSButton* info=self.touchButtons[@"touch.info"];
    NSString* fps=[self.touchDashboard metric:@"Incoming frame rate" fallback:@""];
    if (!self.touchLiveStats) {
        info.title=copy.connection==NativeConnectionState::Connected ? (fps.length ? [NSString stringWithFormat:@"%.0f FPS",fps.doubleValue] : @"Connected") : @[@"Idle",@"Connecting",@"Connected",@"Poor link",@"Disconnected"][(NSInteger)copy.connection];
        info.image=touchSymbol(copy.connection==NativeConnectionState::Poor || copy.connection==NativeConnectionState::Disconnected ? @"exclamationmark.circle" : @"moon.fill");
    }
    info.toolTip=[NSString stringWithFormat:@"%@ · Stream measurements, decoding, local hardware and controllers",connectionDescription(copy.connection)];
    if (self.touchLiveStats) [info setAccessibilityLabel:[NSString stringWithFormat:@"%@; %@; tap for more stream information",connectionDescription(copy.connection),self.touchInlineDashboard.accessibilityLabel]];
    else [info setAccessibilityLabel:info.toolTip.length ? [NSString stringWithFormat:@"%@ · %@",info.title,info.toolTip] : info.title];
}
- (void)refreshTouchBar {
    if (!self.streamTouchBar) return;
    TitleState copy; { std::lock_guard<std::mutex> lock(stateMutex); copy=state; }
    for (NSButton* button in self.touchButtons.allValues) { button.bezelColor=touchSurface(); button.contentTintColor=touchAccent(); }
    NSButton* capture=self.touchButtons[@"touch.capture"]; capture.title=copy.captured ? @"Release" : @"Capture";
    capture.image=touchSymbol(copy.captured ? @"cursorarrow.motionlines" : @"cursorarrow");
    capture.bezelColor=copy.captured ? [touchAccent() colorWithAlphaComponent:.45] : [NSColor colorWithWhite:.13 alpha:1];
    capture.contentTintColor=copy.captured ? NSColor.whiteColor : touchAccent();
    NSButton* audio=self.touchButtons[@"touch.audio"];
    audio.title=copy.muted ? @"Muted" : [NSString stringWithFormat:@"%.0f%%",nativePlaybackVolume()*100];
    audio.image=touchSymbol(copy.muted ? @"speaker.slash.fill" : @"speaker.wave.2.fill");
    NSButton* record=self.touchButtons[@"touch.record"];
    record.title=copy.recording ? [NSString stringWithFormat:@"%llu:%02llu",(unsigned long long)(copy.seconds/60),(unsigned long long)(copy.seconds%60)] : copy.recorderFailed ? @"Rec error" : copy.recorder ? @"Record" : @"Rec off";
    record.image=touchSymbol(copy.recording ? @"stop.circle.fill" : copy.recorderFailed ? @"exclamationmark.circle" : @"record.circle");
    record.enabled=copy.recorder; record.toolTip=[NSString stringWithUTF8String:copy.recordingMessage.c_str()];
    record.bezelColor=copy.recording ? [touchAccent() colorWithAlphaComponent:.7] : [NSColor colorWithWhite:.13 alpha:1];
    record.contentTintColor=copy.recording ? NSColor.whiteColor : touchAccent();
    NSButton* replay=self.touchButtons[@"touch.replay"];
    replay.title=copy.saving ? @"Saving" : copy.replayReady ? @"Save" : copy.buffering ? @"Buffer" : @"Replay";
    replay.enabled=copy.recorder && copy.replayReady && !copy.saving;
    replay.image=touchSymbol(copy.saving ? @"hourglass" : @"arrow.counterclockwise");
    if (self.touchLiveStats) {
        NSButton* controls=self.touchButtons[@"touch.more"];
        controls.title=copy.recording ? [NSString stringWithFormat:@"REC %llu:%02llu",(unsigned long long)(copy.seconds/60),(unsigned long long)(copy.seconds%60)] : copy.saving ? @"Saving" : copy.recorderFailed ? @"Rec error" : @"Controls";
        controls.image=touchSymbol(copy.recording ? @"record.circle.fill" : @"slider.horizontal.3");
        controls.bezelColor=copy.recording ? [touchAccent() colorWithAlphaComponent:.7] : touchSurface();
        controls.contentTintColor=copy.recording ? NSColor.whiteColor : touchAccent();
    }
    self.touchButtons[@"touch.stats"].title=copy.statistics ? @"Stats on" : @"Stats off";
    self.touchButtons[@"touch.hardware"].title=self.hardware ? @"Hide Mac" : @"Monitor";
    self.touchButtons[@"touch.mute"].title=copy.muted ? @"Unmute" : @"Mute";
    self.touchVolumeText.stringValue=[NSString stringWithFormat:@"%.0f%%",nativePlaybackVolume()*100];
    NSArray* pageNames=@[@"Live",@"Video",@"Time",@"Render",@"FX",@"Drops",@"Mac",@"I/O"];
    self.touchPageLabel.stringValue=pageNames[MIN(kTouchStatPages-1,MAX(0,self.touchDashboard.page))];
    [self.touchPageLabel setAccessibilityLabel:[NSString stringWithFormat:@"Statistics page %ld of %ld: %@",(long)self.touchDashboard.page+1,(long)kTouchStatPages,self.touchPageLabel.stringValue]];
    if (self.touchVolume) { self.touchVolume.slider.doubleValue=nativePlaybackVolume(); self.touchVolume.slider.trackFillColor=touchAccent(); }
    for (NSString* key in self.touchButtons) {
        NSButton* button=self.touchButtons[key];
        [button setAccessibilityLabel:button.toolTip.length ? [NSString stringWithFormat:@"%@ · %@",button.title,button.toolTip] : button.title];
    }
    for (NSButton* button in self.touchButtons.allValues) button.needsDisplay=YES;
    [(MLTouchSurface*)objc_getAssociatedObject(self.streamTouchBar,&touchSurfaceKey) updateArtwork];
    [self refreshTouchBarReadings];
}
- (void)invalidateTouchBar {
    self.touchInvalidating=YES;
    [(MLTouchSurface*)objc_getAssociatedObject(self.streamTouchBar,&touchSurfaceKey) updateArtwork];
    if (self.touchFullWidthPresented) {
        self.touchFullWidthPresented=NO; touchDismissFullWidth(self.streamTouchBar);
        if (self.window && !self.window.touchBar) self.window.touchBar=self.streamTouchBar;
    }
    [self.touchTimer invalidate]; self.touchTimer=nil; self.touchDashboard.active=NO; self.touchInlineDashboard.active=NO;
    for (NSPopoverTouchBarItem* item in self.touchPopovers) { [item dismissPopover:nil]; item.popoverTouchBar.delegate=nil; }
    for (NSButton* button in self.touchButtons.allValues) { button.target=nil; button.action=NULL; }
    self.touchVolume.target=nil; self.touchVolume.action=NULL;
    self.touchPageLabel=nil;
    if (self.window.touchBar==self.streamTouchBar) self.window.touchBar=self.previousTouchBar;
    ((MLTouchSurface*)objc_getAssociatedObject(self.streamTouchBar,&touchSurfaceKey)).owner=nil;
    self.streamTouchBar.delegate=nil; self.streamTouchBar=nil; self.previousTouchBar=nil;
    self.touchButtons=nil; self.touchPopovers=nil; self.touchDashboard=nil; self.touchInlineDashboard=nil; self.touchVolume=nil; self.touchVolumeText=nil;
}
@end
