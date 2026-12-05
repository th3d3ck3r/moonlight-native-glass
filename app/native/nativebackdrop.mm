#import <Foundation/Foundation.h>
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import <CoreVideo/CoreVideo.h>
#include "nativebackdrop.h"
#include "nativeapplication.h"
#include <Limelight.h>
#include <cctype>
#include <mutex>
#include <string>
extern "C" {
#include <libavutil/frame.h>
#include <libavutil/pixfmt.h>
}

namespace {
std::mutex lock;
std::string target;          // LastFrames/<host>-<app>.jpg, empty when off
CVPixelBufferRef latest = nullptr;
uint64_t firstUs = 0, keptUs = 0;
// Skip the first seconds (often black or a loading screen); keep a frame
// every two seconds, so the decoder's buffer pool is barely touched.
constexpr uint64_t settleUs = 3000000, intervalUs = 2000000;

void releaseLatest() { if (latest) { CVPixelBufferRelease(latest); latest = nullptr; } }

std::string safe(const char* value) {
    std::string out;
    for (const char* c = value; c && *c; ++c)
        if (isalnum((unsigned char)*c) || *c == '-') out += *c;
    return out;
}
}

void nativeBackdropBegin(const char* host, int app) {
    nativeSetStreamWindowHideHook(nativeBackdropSnapshot);
    std::lock_guard<std::mutex> guard(lock);
    releaseLatest(); firstUs = keptUs = 0; target.clear();
    const std::string name = safe(host);
    if (name.empty() || app <= 0) return;
    @autoreleasepool {
        // The library's switch lives in the shared suite (on unless turned off).
        NSUserDefaults* shared = [[[NSUserDefaults alloc] initWithSuiteName:@"com.moonlight-stream.NativeGlass.Overlay"] autorelease];
        if ([shared objectForKey:@"headerLastFrame"] && ![shared boolForKey:@"headerLastFrame"]) return;
        NSString* support = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject;
        if (!support) return;
        NSString* file = [NSString stringWithFormat:@"%@/MoonlightLG/LastFrames/%s-%d.jpg", support, name.c_str(), app];
        target = file.fileSystemRepresentation;
    }
}

void nativeBackdropFrame(const AVFrame* frame) {
    if (frame->format != AV_PIX_FMT_VIDEOTOOLBOX || !frame->data[3]) return;
    std::unique_lock<std::mutex> guard(lock, std::try_to_lock);
    if (!guard || target.empty()) return;
    const uint64_t now = LiGetMicroseconds();
    if (!firstUs) firstUs = now;
    if (now - firstUs < settleUs || (keptUs && now - keptUs < intervalUs)) return;
    releaseLatest();
    latest = CVPixelBufferRetain((CVPixelBufferRef)frame->data[3]);
    keptUs = now;
}

namespace {
// Writes the frame as a 960 px JPEG, then tells the library to fade its header to it.
void writeFrame(CVPixelBufferRef buffer, const std::string& path) {
    @autoreleasepool {
        CIImage* image = [CIImage imageWithCVPixelBuffer:buffer];
        const CGFloat scale = MIN(1.0, 960.0 / MAX(1.0, image.extent.size.width));
        image = [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
        CIContext* context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @NO}];
        CGColorSpaceRef sRGB = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGImageRef picture = [context createCGImage:image fromRect:CGRectIntegral(image.extent) format:kCIFormatRGBA8 colorSpace:sRGB];
        CGColorSpaceRelease(sRGB);
        if (!picture) return;
        NSURL* url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path.c_str()]];
        [[NSFileManager defaultManager] createDirectoryAtURL:url.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSURL* temporary = [url URLByAppendingPathExtension:@"tmp"];
        CGImageDestinationRef destination = CGImageDestinationCreateWithURL((CFURLRef)temporary, CFSTR("public.jpeg"), 1, nullptr);
        if (destination) {
            CGImageDestinationAddImage(destination, picture, (CFDictionaryRef)@{(id)kCGImageDestinationLossyCompressionQuality: @0.72});
            if (CGImageDestinationFinalize(destination)) {
                [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
                if ([[NSFileManager defaultManager] moveItemAtURL:temporary toURL:url error:nil])
                    [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"com.moonlight-stream.NativeGlass.backdropSaved"
                                                                                   object:nil userInfo:nil deliverImmediately:YES];
            }
            CFRelease(destination);
            [[NSFileManager defaultManager] removeItemAtURL:temporary error:nil];
        }
        CGImageRelease(picture);
    }
}
}

void nativeBackdropSave() {
    CVPixelBufferRef buffer = nullptr;
    std::string path;
    {
        std::lock_guard<std::mutex> guard(lock);
        buffer = latest; latest = nullptr; path = target; target.clear();
    }
    if (!buffer) return;
    writeFrame(buffer, path);
    CVPixelBufferRelease(buffer);
}

void nativeBackdropSnapshot() {
    CVPixelBufferRef buffer = nullptr;
    std::string path;
    {
        std::lock_guard<std::mutex> guard(lock);
        if (!latest || target.empty()) return;
        buffer = CVPixelBufferRetain(latest); path = target;
    }
    // The stream keeps running, so the picture is written off the main thread.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        writeFrame(buffer, path);
        CVPixelBufferRelease(buffer);
    });
}
