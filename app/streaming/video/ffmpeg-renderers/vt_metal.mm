#include "native/nativeoverlay.h"
#include "native/nativerenderstats.h"
// Nasty hack to avoid conflict between AVFoundation and
// libavutil both defining AVMediaType
#define AVMediaType AVMediaType_FFmpeg
#include "vt.h"
#include "pacer/pacer.h"
#undef AVMediaType

#include <SDL_syswm.h>
#include <Limelight.h>
#include <mutex>
#include <algorithm>
#include <atomic>
#include <memory>
#include "streaming/session.h"
#include "streaming/streamutils.h"
#include "path.h"

#import <Cocoa/Cocoa.h>
#import <VideoToolbox/VideoToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <dispatch/dispatch.h>
#import <Metal/Metal.h>
#import <MetalKit/MetalKit.h>
#import <MetalFX/MetalFX.h>

extern "C" {
    #include <libavutil/pixdesc.h>
}

#include <QtGlobal>

#include <math.h>

struct CscParams
{
    simd_half3x3 matrix;
    simd_half3 offsets;
};

struct ParamBuffer
{
    CscParams cscParams;
    simd_half2 chromaOffset;
    simd_half1 bitnessScaleFactor;
};

struct Vertex
{
    simd_float4 position;
    simd_float2 texCoord;
};

// MoonlightLG: matches OutputParams in vt_renderer.metal.
struct OutputParams
{
    simd_float2 sourceTexel;
    float sharpness;
    float gain;
};

// The whole target, for drawing the stream-size picture before upscaling.
static const Vertex kFullTargetVertices[] =
{
    { { -1.0f, -1.0f, 0.0f, 1.0f }, { 0.0f, 1.0f } },
    { { -1.0f,  1.0f, 0.0f, 1.0f }, { 0.0f, 0.0f } },
    { {  1.0f, -1.0f, 0.0f, 1.0f }, { 1.0f, 1.0f } },
    { {  1.0f,  1.0f, 0.0f, 1.0f }, { 1.0f, 0.0f } },
};

#define MAX_VIDEO_PLANES 3

class VTMetalRenderer;

@interface DisplayLinkDelegate : NSObject <CAMetalDisplayLinkDelegate>

- (id)initWithRenderer:(VTMetalRenderer *)renderer;

@end

class VTMetalRenderer : public VTBaseRenderer
{
public:
    VTMetalRenderer(bool hwAccel)
        : VTBaseRenderer(RendererType::VTMetal),
          m_HwAccel(hwAccel),
          m_Window(nullptr),
          m_HwContext(nullptr),
          m_MetalLayer(nullptr),
          m_MetalDisplayLink(nullptr),
          m_LatestUnrenderedFrame(nullptr),
          m_FrameLock(SDL_CreateMutex()),
          m_FrameReady(SDL_CreateCond()),
          m_TextureCache(nullptr),
          m_CscParamsBuffer(nullptr),
          m_VideoVertexBuffer(nullptr),
          m_OverlayTextures{},
          m_OverlayLock(0),
          m_VideoPipelineState(nullptr),
          m_OverlayPipelineState(nullptr),
          m_ShaderLibrary(nullptr),
          m_CommandQueue(nullptr),
          m_SwMappingTextures{},
          m_MetalView(nullptr),
          m_LastFrameWidth(-1),
          m_LastFrameHeight(-1),
          m_LastDrawableWidth(-1),
          m_LastDrawableHeight(-1)
    {
    }

    virtual ~VTMetalRenderer() override
    { @autoreleasepool {
        // Stop the display link and free associated state
        stopDisplayLink();
        av_frame_free(&m_LatestUnrenderedFrame);
        SDL_DestroyCond(m_FrameReady);
        SDL_DestroyMutex(m_FrameLock);

        if (m_HwContext != nullptr) {
            av_buffer_unref(&m_HwContext);
        }

        if (m_CscParamsBuffer != nullptr) {
            [m_CscParamsBuffer release];
        }

        if (m_VideoVertexBuffer != nullptr) {
            [m_VideoVertexBuffer release];
        }

        if (m_VideoPipelineState != nullptr) {
            [m_VideoPipelineState release];
        }

        for (int i = 0; i < Overlay::OverlayMax; i++) {
            if (m_OverlayTextures[i] != nullptr) {
                [m_OverlayTextures[i] release];
            }
        }

        for (int i = 0; i < MAX_VIDEO_PLANES; i++) {
            if (m_SwMappingTextures[i] != nullptr) {
                [m_SwMappingTextures[i] release];
            }
        }

        if (m_OverlayPipelineState != nullptr) {
            [m_OverlayPipelineState release];
        }

        [m_ConvertPipelineState release];
        [m_OutputPipelineState release];
        releaseEffectTextures();

        if (m_ShaderLibrary != nullptr) {
            [m_ShaderLibrary release];
        }

        if (m_CommandQueue != nullptr) {
            [m_CommandQueue release];
        }

        if (m_TextureCache != nullptr) {
            CFRelease(m_TextureCache);
        }

        if (m_MetalView != nullptr) {
            SDL_Metal_DestroyView(m_MetalView);
        }
    }}

    bool updateVideoRegionSizeForFrame(AVFrame* frame)
    {
        int drawableWidth, drawableHeight;
        SDL_Metal_GetDrawableSize(m_Window, &drawableWidth, &drawableHeight);

        // Check if anything has changed since the last vertex buffer upload
        if (m_VideoVertexBuffer &&
                frame->width == m_LastFrameWidth && frame->height == m_LastFrameHeight &&
                drawableWidth == m_LastDrawableWidth && drawableHeight == m_LastDrawableHeight) {
            // Nothing to do
            return true;
        }

        // The render worker updates geometry while the main run loop presents.
        std::lock_guard<std::mutex> lock(m_PresentationMutex);
        drainAsyncPresentation();

        // Determine the correct scaled size for the video region
        SDL_Rect src, dst;
        src.x = src.y = 0;
        src.w = frame->width;
        src.h = frame->height;
        dst.x = dst.y = 0;
        dst.w = drawableWidth;
        dst.h = drawableHeight;
        StreamUtils::scaleSourceToDestinationSurface(&src, &dst);

        // Convert screen space to normalized device coordinates
        SDL_FRect renderRect;
        StreamUtils::screenSpaceToNormalizedDeviceCoords(&dst, &renderRect, drawableWidth, drawableHeight);

        Vertex verts[] =
        {
            { { renderRect.x, renderRect.y, 0.0f, 1.0f }, { 0.0f, 1.0f } },
            { { renderRect.x, renderRect.y+renderRect.h, 0.0f, 1.0f }, { 0.0f, 0} },
            { { renderRect.x+renderRect.w, renderRect.y, 0.0f, 1.0f }, { 1.0f, 1.0f} },
            { { renderRect.x+renderRect.w, renderRect.y+renderRect.h, 0.0f, 1.0f }, { 1.0f, 0} },
        };

        [m_VideoVertexBuffer release];
        auto bufferOptions = MTLCPUCacheModeWriteCombined | MTLResourceStorageModeManaged;
        m_VideoVertexBuffer = [m_MetalLayer.device newBufferWithBytes:verts length:sizeof(verts) options:bufferOptions];
        if (!m_VideoVertexBuffer) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "Failed to create video vertex buffer");
            return false;
        }

        m_LastFrameWidth = frame->width;
        m_LastFrameHeight = frame->height;
        m_LastDrawableWidth = drawableWidth;
        m_LastDrawableHeight = drawableHeight;

        // MoonlightLG: the upscaled picture matches the video area exactly. A new
        // area waits until the window stops changing before MetalFX is rebuilt.
        if (dst.w != m_VideoAreaWidth || dst.h != m_VideoAreaHeight) {
            // Only a real resize waits; the first frame upscales at once.
            if (m_VideoAreaWidth != 0) m_VideoAreaChangedUs = LiGetMicroseconds();
            m_VideoAreaWidth = dst.w;
            m_VideoAreaHeight = dst.h;
            releaseUpscaler();
        }

        return true;
    }

    int getFramePlaneCount(AVFrame* frame)
    {
        if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            return CVPixelBufferGetPlaneCount((CVPixelBufferRef)frame->data[3]);
        }
        else {
            return av_pix_fmt_count_planes((AVPixelFormat)frame->format);
        }
    }

    int getBitnessScaleFactor(AVFrame* frame)
    {
        if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            // VideoToolbox frames never require scaling
            return 1;
        }
        else {
            const AVPixFmtDescriptor* formatDesc = av_pix_fmt_desc_get((AVPixelFormat)frame->format);
            if (!formatDesc) {
                // This shouldn't be possible but handle it anyway
                SDL_assert(formatDesc);
                return 1;
            }

            // This assumes plane 0 is exclusively the Y component
            SDL_assert(formatDesc->comp[0].step == 1 || formatDesc->comp[0].step == 2);
            return pow(2, (formatDesc->comp[0].step * 8) - formatDesc->comp[0].depth);
        }
    }

    bool updateColorSpaceForFrame(AVFrame* frame)
    {
        if (!hasFrameFormatChanged(frame) && !m_HdrMetadataChanged) {
            return true;
        }

        int colorspace = getFrameColorspace(frame);
        CGColorSpaceRef newColorSpace;
        ParamBuffer paramBuffer;

        // Stop the display link before changing the Metal layer
        stopDisplayLink();

        // MoonlightLG: SDR brightness above 100% draws SDR video in an extended
        // range colour space, so an EDR display can show it brighter than SDR white.
        const bool sdrStream = colorspace != COLORSPACE_REC_2020;
        m_SdrBoost = sdrStream && m_SdrGain > 1.01f && m_EdrHeadroom > 1.01;
        m_HdrStream = colorspace == COLORSPACE_REC_2020 && frame->color_trc == AVCOL_TRC_SMPTE2084;
        // SDR pictures between the steps are 8-bit, like the window: half the memory
        // MetalFX reads and writes. SDR brightness is applied after, in the output step.
        m_EffectFormat = sdrStream ? MTLPixelFormatBGRA8Unorm : MTLPixelFormatRGBA16Float;
        if (m_SdrBoost) {
            m_MetalLayer.wantsExtendedDynamicRangeContent = YES;
        }

        switch (colorspace) {
        case COLORSPACE_REC_709:
            m_MetalLayer.colorspace = newColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceITUR_709);
            m_MetalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
            break;
        case COLORSPACE_REC_2020:
            m_MetalLayer.pixelFormat = MTLPixelFormatBGR10A2Unorm;
            if (frame->color_trc == AVCOL_TRC_SMPTE2084) {
                // https://developer.apple.com/documentation/metal/hdr_content/using_color_spaces_to_display_hdr_content
                m_MetalLayer.colorspace = newColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceITUR_2100_PQ);
            }
            else {
                m_MetalLayer.colorspace = newColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceITUR_2020);
            }
            break;
        default:
        case COLORSPACE_REC_601:
            m_MetalLayer.colorspace = newColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            m_MetalLayer.pixelFormat = MTLPixelFormatBGRA8Unorm;
            break;
        }
        if (m_SdrBoost) {
            CGColorSpaceRelease(newColorSpace);
            m_MetalLayer.colorspace = newColorSpace = CGColorSpaceCreateWithName(kCGColorSpaceExtendedSRGB);
            m_MetalLayer.pixelFormat = MTLPixelFormatRGBA16Float;
        }

        std::array<float, 9> cscMatrix;
        std::array<float, 3> yuvOffsets;
        std::array<float, 2> chromaOffset;
        getFramePremultipliedCscConstants(frame, cscMatrix, yuvOffsets);
        getFrameChromaCositingOffsets(frame, chromaOffset);

        paramBuffer.cscParams.matrix = simd_matrix(simd_make_half3(cscMatrix[0], cscMatrix[3], cscMatrix[6]),
                                                   simd_make_half3(cscMatrix[1], cscMatrix[4], cscMatrix[7]),
                                                   simd_make_half3(cscMatrix[2], cscMatrix[5], cscMatrix[8]));
        paramBuffer.cscParams.offsets = simd_make_half3(yuvOffsets[0],
                                                        yuvOffsets[1],
                                                        yuvOffsets[2]);
        paramBuffer.chromaOffset = simd_make_half2(chromaOffset[0],
                                                   chromaOffset[1]);

        // Set the EDR metadata for HDR10 to enable OS tonemapping.
        // MoonlightLG: HDR paper white sets the reference white (203 nits unless
        // changed); a peak limit replaces the host's mastering brightness.
        const float paperWhite = m_PaperWhite > 0 ? (float)m_PaperWhite : 203.0f;
        if (frame->color_trc == AVCOL_TRC_SMPTE2084 && m_PeakLimit > 0) {
            m_MetalLayer.EDRMetadata = [CAEDRMetadata HDR10MetadataWithMinLuminance:0.005f
                                                                       maxLuminance:(float)m_PeakLimit
                                                                 opticalOutputScale:paperWhite];
        }
        else if (frame->color_trc == AVCOL_TRC_SMPTE2084 && m_MasteringDisplayColorVolume != nullptr) {
            m_MetalLayer.EDRMetadata = [CAEDRMetadata HDR10MetadataWithDisplayInfo:(__bridge NSData*)m_MasteringDisplayColorVolume
                                                                       contentInfo:(__bridge NSData*)m_ContentLightLevelInfo
                                                                opticalOutputScale:paperWhite];
        }
        else {
            m_MetalLayer.EDRMetadata = nullptr;
        }

        paramBuffer.bitnessScaleFactor = getBitnessScaleFactor(frame);

        // The CAMetalLayer retains the CGColorSpace
        CGColorSpaceRelease(newColorSpace);

        // Create the new colorspace parameter buffer for our fragment shader
        [m_CscParamsBuffer release];
        auto bufferOptions = MTLCPUCacheModeWriteCombined | MTLResourceStorageModeManaged;
        m_CscParamsBuffer = [m_MetalLayer.device newBufferWithBytes:(void*)&paramBuffer length:sizeof(paramBuffer) options:bufferOptions];
        if (!m_CscParamsBuffer) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "Failed to create CSC parameters buffer");
            return false;
        }

        int planes = getFramePlaneCount(frame);
        SDL_assert(planes == 2 || planes == 3);

        MTLRenderPipelineDescriptor *pipelineDesc = [[MTLRenderPipelineDescriptor new] autorelease];
        pipelineDesc.vertexFunction = [[m_ShaderLibrary newFunctionWithName:@"vs_draw"] autorelease];
        pipelineDesc.fragmentFunction = [[m_ShaderLibrary newFunctionWithName:planes == 2 ? @"ps_draw_biplanar" : @"ps_draw_triplanar"] autorelease];
        pipelineDesc.colorAttachments[0].pixelFormat = m_MetalLayer.pixelFormat;
        [m_VideoPipelineState release];
        m_VideoPipelineState = [m_MetalLayer.device newRenderPipelineStateWithDescriptor:pipelineDesc error:nullptr];
        if (!m_VideoPipelineState) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "Failed to create video pipeline state");
            return false;
        }

        pipelineDesc = [[MTLRenderPipelineDescriptor new] autorelease];
        pipelineDesc.vertexFunction = [[m_ShaderLibrary newFunctionWithName:@"vs_draw"] autorelease];
        pipelineDesc.fragmentFunction = [[m_ShaderLibrary newFunctionWithName:@"ps_draw_rgb"] autorelease];
        pipelineDesc.colorAttachments[0].pixelFormat = m_MetalLayer.pixelFormat;
        pipelineDesc.colorAttachments[0].blendingEnabled = YES;
        pipelineDesc.colorAttachments[0].rgbBlendOperation = MTLBlendOperationAdd;
        pipelineDesc.colorAttachments[0].alphaBlendOperation = MTLBlendOperationAdd;
        pipelineDesc.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
        pipelineDesc.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorSourceAlpha;
        pipelineDesc.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        pipelineDesc.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
        [m_OverlayPipelineState release];
        m_OverlayPipelineState = [m_MetalLayer.device newRenderPipelineStateWithDescriptor:pipelineDesc error:nullptr];
        if (!m_OverlayPipelineState) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "Failed to create overlay pipeline state");
            return false;
        }

        // MoonlightLG effects: convert into a stream-size picture, then draw it
        // (MetalFX-upscaled or not) to the window with sharpening and gain.
        [m_ConvertPipelineState release]; m_ConvertPipelineState = nil;
        [m_OutputPipelineState release]; m_OutputPipelineState = nil;
        releaseEffectTextures();
        m_EffectsPath = (m_UpscaleWanted && !m_UpscaleBlocked) || m_Sharpness > 0 || m_SdrBoost;
        if (m_EffectsPath) {
            pipelineDesc = [[MTLRenderPipelineDescriptor new] autorelease];
            pipelineDesc.vertexFunction = [[m_ShaderLibrary newFunctionWithName:@"vs_draw"] autorelease];
            pipelineDesc.fragmentFunction = [[m_ShaderLibrary newFunctionWithName:planes == 2 ? @"ps_draw_biplanar" : @"ps_draw_triplanar"] autorelease];
            pipelineDesc.colorAttachments[0].pixelFormat = m_EffectFormat;
            m_ConvertPipelineState = [m_MetalLayer.device newRenderPipelineStateWithDescriptor:pipelineDesc error:nullptr];

            pipelineDesc = [[MTLRenderPipelineDescriptor new] autorelease];
            pipelineDesc.vertexFunction = [[m_ShaderLibrary newFunctionWithName:@"vs_draw"] autorelease];
            pipelineDesc.fragmentFunction = [[m_ShaderLibrary newFunctionWithName:@"ps_draw_output"] autorelease];
            pipelineDesc.colorAttachments[0].pixelFormat = m_MetalLayer.pixelFormat;
            m_OutputPipelineState = [m_MetalLayer.device newRenderPipelineStateWithDescriptor:pipelineDesc error:nullptr];

            if (!m_ConvertPipelineState || !m_OutputPipelineState) {
                // Keep streaming on the standard path rather than failing the stream.
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "MoonlightLG: effect pipelines unavailable; using standard rendering");
                m_EffectsPath = false;
                m_SdrBoost = false;
                if (m_UpscaleWanted) { m_UpscaleBlocked = true; setUpscaleState(NativeUpscaleFailed); }
            }
        }

        m_HdrMetadataChanged = false;
        return true;
    }

    id<MTLTexture> mapPlaneForSoftwareFrame(AVFrame* frame, int planeIndex)
    {
        const AVPixFmtDescriptor* formatDesc = av_pix_fmt_desc_get((AVPixelFormat)frame->format);
        if (!formatDesc) {
            // This shouldn't be possible but handle it anyway
            SDL_assert(formatDesc);
            return nil;
        }

        SDL_assert(planeIndex < MAX_VIDEO_PLANES);

        NSUInteger planeWidth = planeIndex ? AV_CEIL_RSHIFT(frame->width, formatDesc->log2_chroma_w) : frame->width;
        NSUInteger planeHeight = planeIndex ? AV_CEIL_RSHIFT(frame->height, formatDesc->log2_chroma_h) : frame->height;

        // Recreate the texture if the plane size changes
        if (m_SwMappingTextures[planeIndex] && (m_SwMappingTextures[planeIndex].width != planeWidth ||
                                                m_SwMappingTextures[planeIndex].height != planeHeight)) {
            [m_SwMappingTextures[planeIndex] release];
            m_SwMappingTextures[planeIndex] = nil;
        }

        if (!m_SwMappingTextures[planeIndex]) {
            MTLPixelFormat metalFormat;

            switch (formatDesc->comp[planeIndex].step) {
            case 1:
                metalFormat = MTLPixelFormatR8Unorm;
                break;
            case 2:
                metalFormat = MTLPixelFormatR16Unorm;
                break;
            default:
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                             "Unhandled plane step: %d (plane: %d)",
                             formatDesc->comp[planeIndex].step,
                             planeIndex);
                SDL_assert(false);
                return nil;
            }

            auto texDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:metalFormat
                                                                              width:planeWidth
                                                                             height:planeHeight
                                                                          mipmapped:NO];
            texDesc.cpuCacheMode = MTLCPUCacheModeWriteCombined;
            texDesc.storageMode = MTLStorageModeManaged;
            texDesc.usage = MTLTextureUsageShaderRead;

            m_SwMappingTextures[planeIndex] = [m_MetalLayer.device newTextureWithDescriptor:texDesc];
            if (!m_SwMappingTextures[planeIndex]) {
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                             "Failed to allocate software frame texture");
                return nil;
            }
        }

        [m_SwMappingTextures[planeIndex] replaceRegion:MTLRegionMake2D(0, 0, planeWidth, planeHeight)
                                           mipmapLevel:0
                                             withBytes:frame->data[planeIndex]
                                           bytesPerRow:frame->linesize[planeIndex]];

        return m_SwMappingTextures[planeIndex];
    }

    bool createTexturesFromFrame(AVFrame* frame, std::array<CVMetalTextureRef, MAX_VIDEO_PLANES>& cvMetalTextures)
    {
        SDL_assert(frame->format == AV_PIX_FMT_VIDEOTOOLBOX);

        CVPixelBufferRef pixBuf = reinterpret_cast<CVPixelBufferRef>(frame->data[3]);
        size_t planes = getFramePlaneCount(frame);

        // Create Metal textures for the planes of the CVPixelBuffer
        for (size_t i = 0; i < planes; i++) {
            MTLPixelFormat fmt;

            switch (CVPixelBufferGetPixelFormatType(pixBuf)) {
            case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange:
            case kCVPixelFormatType_444YpCbCr8BiPlanarVideoRange:
            case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange:
            case kCVPixelFormatType_444YpCbCr8BiPlanarFullRange:
                fmt = (i == 0) ? MTLPixelFormatR8Unorm : MTLPixelFormatRG8Unorm;
                break;

            case kCVPixelFormatType_420YpCbCr10BiPlanarFullRange:
            case kCVPixelFormatType_444YpCbCr10BiPlanarFullRange:
            case kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange:
            case kCVPixelFormatType_444YpCbCr10BiPlanarVideoRange:
                fmt = (i == 0) ? MTLPixelFormatR16Unorm : MTLPixelFormatRG16Unorm;
                break;

            default:
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                             "Unknown pixel format: %x",
                             CVPixelBufferGetPixelFormatType(pixBuf));
                return false;
            }

            CVReturn err = CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, m_TextureCache, pixBuf, nullptr, fmt,
                                                                     CVPixelBufferGetWidthOfPlane(pixBuf, i),
                                                                     CVPixelBufferGetHeightOfPlane(pixBuf, i),
                                                                     i,
                                                                     &cvMetalTextures[i]);
            if (err != kCVReturnSuccess) {
                for (size_t j = 0; j < i; j++) {
                    CFRelease(cvMetalTextures[j]);
                }
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                             "CVMetalTextureCacheCreateTextureFromImage() failed: %d",
                             err);
                return false;
            }
        }

        return true;
    }

    bool testRenderFrame(AVFrame *frame) override
    { @autoreleasepool {
        if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            std::array<CVMetalTextureRef, MAX_VIDEO_PLANES> cvMetalTextures;
            size_t planes = getFramePlaneCount(frame);
            SDL_assert(planes <= MAX_VIDEO_PLANES);

            // Test that we can actually create Metal textures from the CVPixelBufferRef
            if (!createTexturesFromFrame(frame, cvMetalTextures)) {
                return false;
            }

            for (size_t i = 0; i < planes; i++) {
                CFRelease(cvMetalTextures[i]);
            }
        }
        else {
            // Mapping software frames should always work
        }

        return true;
    }}

    // Caller frees frame after we return
    void renderFrameIntoDrawable(AVFrame* frame, id<CAMetalDrawable> drawable,
                                 bool asyncPresentation = false, bool measureGpuWait = false)
    { @autoreleasepool {
        std::array<CVMetalTextureRef, MAX_VIDEO_PLANES> cvMetalTextures;
        size_t planes = getFramePlaneCount(frame);
        SDL_assert(planes <= MAX_VIDEO_PLANES);

        if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            if (!createTexturesFromFrame(frame, cvMetalTextures)) {
                return;
            }
        }

        // MoonlightLG: MetalFX, sharpening or SDR brightness take the effects path.
        if (m_EffectsPath && m_ConvertPipelineState && m_OutputPipelineState && ensureConvertTexture(frame)) {
            renderEffectsIntoDrawable(frame, drawable, cvMetalTextures, planes, asyncPresentation, measureGpuWait);
            return;
        }

        // Prepare a render pass to render into the next drawable
        auto renderPassDescriptor = [MTLRenderPassDescriptor renderPassDescriptor];
        renderPassDescriptor.colorAttachments[0].texture = drawable.texture;
        renderPassDescriptor.colorAttachments[0].loadAction = MTLLoadActionClear;
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
        renderPassDescriptor.colorAttachments[0].storeAction = MTLStoreActionStore;
        auto commandBuffer = [m_CommandQueue commandBuffer];
        auto renderEncoder = [commandBuffer renderCommandEncoderWithDescriptor:renderPassDescriptor];

        // Bind textures and buffers then draw the video region
        [renderEncoder setRenderPipelineState:m_VideoPipelineState];
        bindVideoPlanes(renderEncoder, commandBuffer, frame, cvMetalTextures, planes);
        [renderEncoder setFragmentBuffer:m_CscParamsBuffer offset:0 atIndex:0];
        [renderEncoder setVertexBuffer:m_VideoVertexBuffer offset:0 atIndex:0];
        [renderEncoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];

        encodeOverlays(renderEncoder);

        [renderEncoder endEncoding];

        // MoonlightLG: renderer timing (convert, then time until on screen).
        measureStage(commandBuffer, NativeRenderConvert);
        measurePresent(drawable);

        // Flip to the newly rendered buffer
        [commandBuffer presentDrawable:drawable];
        [commandBuffer commit];
        finishPresentation(commandBuffer, frame, asyncPresentation, measureGpuWait);
    }}

    // Binds the frame's planes; VideoToolbox textures are freed when the GPU is done.
    void bindVideoPlanes(id<MTLRenderCommandEncoder> renderEncoder, id<MTLCommandBuffer> commandBuffer, AVFrame* frame,
                         std::array<CVMetalTextureRef, MAX_VIDEO_PLANES>& cvMetalTextures, size_t planes)
    {
        if (frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
            for (size_t i = 0; i < planes; i++) {
                [renderEncoder setFragmentTexture:CVMetalTextureGetTexture(cvMetalTextures[i]) atIndex:i];
            }
            std::array<CVMetalTextureRef, MAX_VIDEO_PLANES> textures = cvMetalTextures;
            [commandBuffer addCompletedHandler:^(id<MTLCommandBuffer>) {
                // Free textures after completion of rendering per CVMetalTextureCache requirements
                for (size_t i = 0; i < planes; i++) {
                    CFRelease(textures[i]);
                }
            }];
        }
        else {
            for (size_t i = 0; i < planes; i++) {
                [renderEncoder setFragmentTexture:mapPlaneForSoftwareFrame(frame, i) atIndex:i];
            }
        }
    }

    void encodeOverlays(id<MTLRenderCommandEncoder> renderEncoder)
    {
        // Now draw any overlays that are enabled
        for (int i = 0; i < Overlay::OverlayMax; i++) {
            id<MTLTexture> overlayTexture = nullptr;

            // Try to acquire a reference on the overlay texture
            SDL_AtomicLock(&m_OverlayLock);
            overlayTexture = [m_OverlayTextures[i] retain];
            SDL_AtomicUnlock(&m_OverlayLock);

            if (overlayTexture) {
                SDL_FRect renderRect = {};
                if (i == Overlay::OverlayStatusUpdate) {
                    // Bottom Left
                    renderRect.x = 0;
                    renderRect.y = 0;
                }
                else if (i == Overlay::OverlayDebug) {
                    // Top left
                    renderRect.x = 0;
                    renderRect.y = m_LastDrawableHeight - overlayTexture.height;
                }

                renderRect.w = overlayTexture.width;
                renderRect.h = overlayTexture.height;

                // Convert screen space to normalized device coordinates
                StreamUtils::screenSpaceToNormalizedDeviceCoords(&renderRect, m_LastDrawableWidth, m_LastDrawableHeight);

                Vertex verts[] =
                {
                    { { renderRect.x, renderRect.y, 0.0f, 1.0f }, { 0.0f, 1.0f } },
                    { { renderRect.x, renderRect.y+renderRect.h, 0.0f, 1.0f }, { 0.0f, 0} },
                    { { renderRect.x+renderRect.w, renderRect.y, 0.0f, 1.0f }, { 1.0f, 1.0f} },
                    { { renderRect.x+renderRect.w, renderRect.y+renderRect.h, 0.0f, 1.0f }, { 1.0f, 0} },
                };

                [renderEncoder setRenderPipelineState:m_OverlayPipelineState];
                [renderEncoder setFragmentTexture:overlayTexture atIndex:0];
                [renderEncoder setVertexBytes:verts length:sizeof(verts) atIndex:0];
                [renderEncoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:SDL_arraysize(verts)];

                [overlayTexture release];
            }
        }

    }

    void finishPresentation(id<MTLCommandBuffer> commandBuffer, AVFrame* frame, bool asyncPresentation, bool measureGpuWait)
    {
        if (asyncPresentation) {
            // The display link owns this frame until the command completes.
            // The completion handler above owns the plane textures.
            m_InFlightCommand = [commandBuffer retain];
            m_InFlightFrame = frame;
        }
        else {
            const uint64_t start = measureGpuWait ? LiGetMicroseconds() : 0;
            [commandBuffer waitUntilCompleted];
            if (measureGpuWait) {
                const uint64_t wait = LiGetMicroseconds() - start;
                if (wait > m_MaxGpuWaitUs) m_MaxGpuWaitUs = wait;
            }
        }
    }

    // ---------------------------------------------------------------- MoonlightLG effects

    void renderEffectsIntoDrawable(AVFrame* frame, id<CAMetalDrawable> drawable,
                                   std::array<CVMetalTextureRef, MAX_VIDEO_PLANES>& cvMetalTextures, size_t planes,
                                   bool asyncPresentation, bool measureGpuWait)
    {
        // Decided first: readying MetalFX can replace the picture we convert into.
        const bool upscale = prepareUpscale(frame);

        // 1. Convert: the decoded frame to colour, at stream size.
        auto convertPass = [MTLRenderPassDescriptor renderPassDescriptor];
        convertPass.colorAttachments[0].texture = m_ConvertTexture;
        convertPass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        convertPass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> convertBuffer = [m_CommandQueue commandBuffer];
        id<MTLRenderCommandEncoder> encoder = [convertBuffer renderCommandEncoderWithDescriptor:convertPass];
        [encoder setRenderPipelineState:m_ConvertPipelineState];
        bindVideoPlanes(encoder, convertBuffer, frame, cvMetalTextures, planes);
        [encoder setFragmentBuffer:m_CscParamsBuffer offset:0 atIndex:0];
        [encoder setVertexBytes:kFullTargetVertices length:sizeof(kFullTargetVertices) atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        [encoder endEncoding];
        measureStage(convertBuffer, NativeRenderConvert);
        [convertBuffer commit];

        // 2. Upscale: MetalFX to the exact video area, when it is larger.
        id<MTLTexture> source = m_ConvertTexture;
        if (upscale) {
            if (@available(macOS 13.0, *)) {
                id<MTLFXSpatialScaler> scaler = (id<MTLFXSpatialScaler>)m_Scaler;
                id<MTLCommandBuffer> upscaleBuffer = [m_CommandQueue commandBuffer];
                scaler.colorTexture = m_ConvertTexture;
                scaler.outputTexture = m_UpscaledTexture;
                scaler.inputContentWidth = frame->width;
                scaler.inputContentHeight = frame->height;
                [scaler encodeToCommandBuffer:upscaleBuffer];
                measureStage(upscaleBuffer, NativeRenderUpscale);
                [upscaleBuffer commit];
                source = m_UpscaledTexture;
            }
        }

        // 3. Output: draw to the window with sharpening and gain, then overlays.
        auto outputPass = [MTLRenderPassDescriptor renderPassDescriptor];
        outputPass.colorAttachments[0].texture = drawable.texture;
        outputPass.colorAttachments[0].loadAction = MTLLoadActionClear;
        outputPass.colorAttachments[0].clearColor = MTLClearColorMake(0.0, 0.0, 0.0, 0.0);
        outputPass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLCommandBuffer> outputBuffer = [m_CommandQueue commandBuffer];
        encoder = [outputBuffer renderCommandEncoderWithDescriptor:outputPass];
        OutputParams params;
        params.sourceTexel = simd_make_float2(1.0f / source.width, 1.0f / source.height);
        params.sharpness = m_Sharpness / 100.0f;
        // Values are gamma-encoded (extended sRGB), so a linear gain g is g^(1/2.2).
        params.gain = m_SdrBoost ? powf(m_SdrGain, 1.0f / 2.2f) : 1.0f;
        [encoder setRenderPipelineState:m_OutputPipelineState];
        [encoder setFragmentTexture:source atIndex:0];
        [encoder setFragmentBytes:&params length:sizeof(params) atIndex:0];
        [encoder setVertexBuffer:m_VideoVertexBuffer offset:0 atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
        encodeOverlays(encoder);
        [encoder endEncoding];
        measureStage(outputBuffer, NativeRenderOutput);
        measurePresent(drawable);
        [outputBuffer presentDrawable:drawable];
        [outputBuffer commit];

        // The queue runs the three in order, so the output finishing means all did.
        finishPresentation(outputBuffer, frame, asyncPresentation, measureGpuWait);
        checkUpscaleBudget();
    }

    // GPU time of one step, reported when the GPU finishes it.
    static void measureStage(id<MTLCommandBuffer> commandBuffer, NativeRenderStage stage)
    {
        [commandBuffer addCompletedHandler:^(id<MTLCommandBuffer> buffer) {
            if (buffer.status == MTLCommandBufferStatusCompleted && buffer.GPUEndTime > buffer.GPUStartTime) {
                nativeRenderStatsStage(stage, (buffer.GPUEndTime - buffer.GPUStartTime) * 1000.0);
            }
        }];
    }

    // Time from handing the frame to macOS until it is on screen.
    static void measurePresent(id<CAMetalDrawable> drawable)
    {
        const CFTimeInterval handedOver = CACurrentMediaTime();
        [drawable addPresentedHandler:^(id<MTLDrawable> presented) {
            if (presented.presentedTime > handedOver) {
                nativeRenderStatsPresent((presented.presentedTime - handedOver) * 1000.0);
            }
        }];
    }

    bool ensureConvertTexture(AVFrame* frame)
    {
        if (m_ConvertTexture && (int)m_ConvertTexture.width == frame->width && (int)m_ConvertTexture.height == frame->height &&
                m_ConvertTexture.pixelFormat == m_EffectFormat) {
            return true;
        }
        [m_ConvertTexture release];
        auto desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:m_EffectFormat
                                                                       width:frame->width
                                                                      height:frame->height
                                                                   mipmapped:NO];
        desc.storageMode = MTLStorageModePrivate;
        desc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
        m_ConvertTexture = [m_MetalLayer.device newTextureWithDescriptor:desc];
        // A new stream size needs a new upscaler.
        releaseUpscaler();
        return m_ConvertTexture != nil;
    }

    // Decides this frame's upscaling and readies MetalFX; true when it upscales.
    bool prepareUpscale(AVFrame* frame)
    {
        if (!m_UpscaleWanted || m_UpscaleBlocked) {
            return false;
        }
        // On a scaled ("More Space") display macOS draws more pixels than the panel
        // has and shrinks them; MetalFX stops at the panel's real pixels instead.
        const int targetWidth = (int)lround(m_VideoAreaWidth * m_PanelScale);
        const int targetHeight = (int)lround(m_VideoAreaHeight * m_PanelScale);
        if (targetWidth <= frame->width || targetHeight <= frame->height) {
            releaseUpscaler();
            setUpscaleState(NativeUpscaleNotNeeded);
            return false;
        }
        if (m_Scaler == nil) {
            // While the window is being resized, keep standard scaling.
            if (LiGetMicroseconds() - m_VideoAreaChangedUs < 300000) {
                setUpscaleState(NativeUpscaleResizing);
                return false;
            }
            if (!createUpscaler(frame->width, frame->height, targetWidth, targetHeight)) {
                m_UpscaleBlocked = true;
                setUpscaleState(NativeUpscaleFailed);
                return false;
            }
        }
        setUpscaleState(NativeUpscaleActive, frame->width, frame->height, targetWidth, targetHeight);
        return true;
    }

    bool createUpscaler(int inWidth, int inHeight, int outWidth, int outHeight)
    {
        if (@available(macOS 13.0, *)) {
            MTLFXSpatialScalerDescriptor* desc = [[MTLFXSpatialScalerDescriptor new] autorelease];
            desc.inputWidth = inWidth;
            desc.inputHeight = inHeight;
            desc.outputWidth = outWidth;
            desc.outputHeight = outHeight;
            desc.colorTextureFormat = m_EffectFormat;
            desc.outputTextureFormat = m_EffectFormat;
            // The converted picture is gamma (SDR) or PQ (HDR) encoded.
            desc.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
            id<MTLFXSpatialScaler> scaler = [desc newSpatialScalerWithDevice:m_MetalLayer.device];
            if (!scaler) {
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION, "MoonlightLG: MetalFX spatial scaler could not be created");
                return false;
            }
            if (scaler.colorTextureUsage & ~(MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead)) {
                // The converted picture must also allow what MetalFX needs to read it.
                auto convertDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:m_EffectFormat
                                                                                      width:inWidth height:inHeight mipmapped:NO];
                convertDesc.storageMode = MTLStorageModePrivate;
                convertDesc.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead | scaler.colorTextureUsage;
                [m_ConvertTexture release];
                m_ConvertTexture = [m_MetalLayer.device newTextureWithDescriptor:convertDesc];
            }
            auto outputDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:m_EffectFormat
                                                                                 width:outWidth height:outHeight mipmapped:NO];
            outputDesc.storageMode = MTLStorageModePrivate;
            outputDesc.usage = scaler.outputTextureUsage | MTLTextureUsageShaderRead;
            m_UpscaledTexture = [m_MetalLayer.device newTextureWithDescriptor:outputDesc];
            if (!m_UpscaledTexture || !m_ConvertTexture) {
                [scaler release];
                [m_UpscaledTexture release]; m_UpscaledTexture = nil;
                return false;
            }
            m_Scaler = scaler;
            SDL_Log("MoonlightLG: MetalFX upscaling %dx%d to %dx%d%s", inWidth, inHeight, outWidth, outHeight, m_HdrStream ? " (HDR)" : "");
            return true;
        }
        return false;
    }

    // How V-Sync works (Settings > Video > Latency > V-Sync Mode), in a window
    // and in full screen alike:
    //  - Fast (default): still synced, so no tearing, but each frame is drawn as
    //    soon as it arrives instead of waiting for the display link's callback,
    //    with two drawables so fewer finished frames queue up.
    //  - Off in a window: as Fast, but not synced while windowed (lowest delay
    //    there, may tear); full screen stays Fast.
    //  - Standard: the display link, as in stock Moonlight.
    // Window and full screen are checked every 15 frames.
    void applyWindowedSync()
    {
        if (!m_UserVsync || m_WindowedSync == WindowedSync::Standard || m_MetalView == nullptr) return;
        if (m_SyncCheckFrames++ % 15 != 0) return;
        NSWindow* window = ((__bridge NSView*)m_MetalView).window;
        const bool fullscreen = (window && (window.styleMask & NSWindowStyleMaskFullScreen)) ||
                                (SDL_GetWindowFlags(m_Window) & SDL_WINDOW_FULLSCREEN);
        const bool skipLink = true;
        const BOOL sync = fullscreen || m_WindowedSync == WindowedSync::Fast;
        if (m_SkipDisplayLink == skipLink && m_MetalLayer.displaySyncEnabled == sync) return;
        stopDisplayLink();
        m_SkipDisplayLink = skipLink;
        m_MetalLayer.displaySyncEnabled = sync;
        // Fast: two drawables instead of three, so at most one finished frame
        // waits for the display behind the one on screen.
        m_MetalLayer.maximumDrawableCount = (skipLink && sync) ? 2 : 3;
        SDL_Log("MoonlightLG: %s: %s", fullscreen ? "full screen" : "window",
                sync ? "fast V-Sync, frames drawn on arrival" : "V-Sync off");
    }

    // The display's real pixels over the pixels macOS draws for it: below 1 on a
    // scaled mode such as "More Space" (2560 wide panel, 3360 drawn), else 1.
    static double panelScale(NSScreen* screen)
    {
        if (!screen) return 1.0;
        NSNumber* number = screen.deviceDescription[@"NSScreenNumber"];
        const CGDirectDisplayID display = number ? number.unsignedIntValue : CGMainDisplayID();
        NSDictionary* options = @{(__bridge id)kCGDisplayShowDuplicateLowResolutionModes: @YES};
        CFArrayRef modes = CGDisplayCopyAllDisplayModes(display, (__bridge CFDictionaryRef)options);
        // HiDPI modes report their drawn pixels (3360 for More Space), so the
        // panel is the mode macOS flags as native; failing that, the widest
        // mode drawn at one pixel per point.
        constexpr uint32_t kNativeModeFlag = 0x02000000; // kDisplayModeNativeFlag
        size_t nativeWidth = 0, widestOneToOne = 0;
        if (modes) {
            for (CFIndex i = 0; i < CFArrayGetCount(modes); i++) {
                auto mode = (CGDisplayModeRef)CFArrayGetValueAtIndex(modes, i);
                const size_t pixels = CGDisplayModeGetPixelWidth(mode);
                if (CGDisplayModeGetIOFlags(mode) & kNativeModeFlag) nativeWidth = std::max(nativeWidth, pixels);
                if (pixels == CGDisplayModeGetWidth(mode)) widestOneToOne = std::max(widestOneToOne, pixels);
            }
            CFRelease(modes);
        }
        if (nativeWidth == 0) nativeWidth = widestOneToOne;
        const double drawnWidth = screen.frame.size.width * screen.backingScaleFactor;
        if (nativeWidth == 0 || drawnWidth <= 0) return 1.0;
        const double scale = std::min(1.0, (double)nativeWidth / drawnWidth);
        if (scale < 0.999) SDL_Log("MoonlightLG: display draws %.0f pixels wide for a %zu-pixel panel; MetalFX upscales to the panel", drawnWidth, nativeWidth);
        return scale;
    }

    // Latency guard: pause MetalFX for this stream when it stays above the chosen
    // share of a frame (Settings > Video > If MetalFX Is Slow). The first frames
    // are skipped while the GPU warms up and raises its clocks, and one slow
    // moment is not enough: it must stay slow for about two seconds.
    void checkUpscaleBudget()
    {
        if (m_Scaler == nil || m_UpscaleBlocked || m_GuardShare <= 0) return;
        int frames = 0;
        const double average = nativeRenderStatsUpscaleAverage(&frames);
        if (frames < kGuardWarmupFrames || average <= m_FrameBudgetMs * m_GuardShare) {
            m_OverBudgetFrames = 0;
            return;
        }
        if (++m_OverBudgetFrames < kGuardSustainedFrames) return;
        SDL_Log("MoonlightLG: MetalFX paused, %.2f ms per frame is over %.0f%% of %.2f ms",
                average, m_GuardShare * 100, m_FrameBudgetMs);
        m_UpscaleBlocked = true;
        releaseUpscaler();
        setUpscaleState(NativeUpscalePaused);
    }
    static constexpr int kGuardWarmupFrames = 180;
    static constexpr int kGuardSustainedFrames = 120;

    void setUpscaleState(NativeUpscaleState state, int inWidth = 0, int inHeight = 0, int outWidth = 0, int outHeight = 0)
    {
        if (state == m_UpscaleState && inWidth == m_ReportedIn[0] && inHeight == m_ReportedIn[1] &&
                outWidth == m_ReportedOut[0] && outHeight == m_ReportedOut[1]) {
            return;
        }
        m_UpscaleState = state;
        m_ReportedIn[0] = inWidth; m_ReportedIn[1] = inHeight;
        m_ReportedOut[0] = outWidth; m_ReportedOut[1] = outHeight;
        nativeRenderStatsSetUpscale(state, inWidth, inHeight, outWidth, outHeight, m_HdrStream);
    }

    void releaseUpscaler()
    {
        [m_Scaler release]; m_Scaler = nil;
        [m_UpscaledTexture release]; m_UpscaledTexture = nil;
    }

    void releaseEffectTextures()
    {
        releaseUpscaler();
        [m_ConvertTexture release]; m_ConvertTexture = nil;
    }

    // Caller frees frame after we return
    virtual void renderFrame(AVFrame* frame) override
    { @autoreleasepool {
        // Handle changes to the frame's colorspace from last time we rendered
        if (!updateColorSpaceForFrame(frame)) {
            // Trigger the main thread to recreate the decoder
            SDL_Event event;
            event.type = SDL_RENDER_DEVICE_RESET;
            SDL_PushEvent(&event);
            return;
        }

        // MoonlightLG: no V-Sync wait while the stream is in a window.
        applyWindowedSync();

        // Handle changes to the video size or drawable size
        if (!updateVideoRegionSizeForFrame(frame)) {
            // Trigger the main thread to recreate the decoder
            SDL_Event event;
            event.type = SDL_RENDER_DEVICE_RESET;
            SDL_PushEvent(&event);
            return;
        }

        // Start the display link if necessary
        startDisplayLink();

        if (hasDisplayLink()) {
            // Move the buffers into a new AVFrame
            AVFrame* newFrame = av_frame_alloc();
            av_frame_move_ref(newFrame, frame);

            // Replace any existing unrendered frame with this new one
            // and signal the CAMetalDisplayLink callback
            AVFrame* oldFrame = nullptr;
            SDL_LockMutex(m_FrameLock);
            if (m_LatestUnrenderedFrame != nullptr) {
                oldFrame = m_LatestUnrenderedFrame;
            }
            m_LatestUnrenderedFrame = newFrame;
            SDL_UnlockMutex(m_FrameLock);
            SDL_CondSignal(m_FrameReady);

            av_frame_free(&oldFrame);
        }
        else {
            // MoonlightLG Fast V-Sync: frames drawn on arrival can get one frame
            // ahead of the display (two arriving in one refresh) and then stay a
            // frame behind for good. When a finished frame has been waiting the
            // whole time for about half a second, skip one frame to catch up.
            const bool fastSync = m_SkipDisplayLink && m_MetalLayer.displaySyncEnabled;
            if (fastSync) {
                if (m_WaitingPresents->load() >= 2) {
                    if (++m_BehindFrames >= 30) {
                        m_BehindFrames = 0;
                        SDL_Log("MoonlightLG: Fast V-Sync skipped a frame to catch up with the display");
                        return;
                    }
                }
                else {
                    m_BehindFrames = 0;
                }
            }

            // Render to the next drawable right now when CAMetalDisplayLink is not in use
            id<CAMetalDrawable> drawable = [m_MetalLayer nextDrawable];
            if (drawable == nullptr) {
                return;
            }

            if (fastSync) {
                // Counts frames handed to macOS and not yet shown (shown or dropped).
                std::shared_ptr<std::atomic<int>> waiting = m_WaitingPresents;
                waiting->fetch_add(1);
                [drawable addPresentedHandler:^(id<MTLDrawable>) { waiting->fetch_sub(1); }];
            }

            // Asynchronous Metal Presentation (Settings > Advanced) in Fast mode:
            // don't wait for the GPU here. The frame is kept until the next one
            // arrives, by which time its GPU work is long done.
            if (fastSync && m_AsyncWanted && m_HwAccel && frame->format == AV_PIX_FMT_VIDEOTOOLBOX) {
                std::lock_guard<std::mutex> lock(m_PresentationMutex);
                drainAsyncPresentation();
                AVFrame* kept = av_frame_clone(frame);
                if (kept) {
                    renderFrameIntoDrawable(kept, drawable, true);
                    if (m_InFlightFrame != kept) av_frame_free(&kept);
                    return;
                }
            }

            renderFrameIntoDrawable(frame, drawable);
        }
    }}

    id<MTLDevice> getMetalDevice() {
        if (qgetenv("VT_FORCE_METAL") == "0") {
            SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION,
                        "Avoiding Metal renderer due to VT_FORCE_METAL=0 override.");
            return nullptr;
        }

        NSArray<id<MTLDevice>> *devices = [MTLCopyAllDevices() autorelease];
        if (devices.count == 0) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "No Metal device found!");
            return nullptr;
        }

        // First, try to find a low power (Intel) or unified memory (Apple Silicon) GPU
        for (id<MTLDevice> device in devices) {
            if (device.isLowPower || device.hasUnifiedMemory) {
                return device;
            }
        }

        // Next, we'll just try to pick something internal to the system
        for (id<MTLDevice> device in devices) {
            if (!device.isRemovable) {
                return device;
            }
        }

        // Use the system-default device
        return [MTLCreateSystemDefaultDevice() autorelease];
    }

    virtual bool initialize(PDECODER_PARAMETERS params) override
    { @autoreleasepool {
        int err;

        m_Window = params->window;
        m_FrameRateRange = CAFrameRateRangeMake(params->frameRate, params->frameRate, params->frameRate);

        // MoonlightLG effects for this stream; all off unless the frontend set them.
        m_UpscaleWanted = qgetenv("MOONLIGHTLG_UPSCALING") == "metalfx";
        m_Sharpness = qBound(0, qEnvironmentVariableIntValue("MOONLIGHTLG_SHARPNESS"), 100);
        const int sdrPercent = qEnvironmentVariableIntValue("MOONLIGHTLG_SDR_BRIGHTNESS");
        m_SdrGain = sdrPercent > 100 ? qMin(sdrPercent, 400) / 100.0f : 1.0f;
        m_PaperWhite = qBound(0, qEnvironmentVariableIntValue("MOONLIGHTLG_HDR_PAPER_WHITE"), 1000);
        m_PeakLimit = qBound(0, qEnvironmentVariableIntValue("MOONLIGHTLG_HDR_PEAK"), 10000);
        m_FrameBudgetMs = params->frameRate > 0 ? 1000.0 / params->frameRate : 1000.0 / 60;
        const QByteArray guard = qgetenv("MOONLIGHTLG_UPSCALE_GUARD");
        m_GuardShare = guard == "never" ? 0.0 : (guard == "strict" ? 0.15 : 0.40);
        m_OverBudgetFrames = 0;

        id<MTLDevice> device = getMetalDevice();
        if (!device) {
            m_InitFailureReason = InitFailureReason::NoSoftwareSupport;
            return false;
        }

        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION,
                    "Selected Metal device: %s",
                    device.name.UTF8String);

        if (m_HwAccel && !checkDecoderCapabilities(device, params)) {
            return false;
        }

        err = av_hwdevice_ctx_create(&m_HwContext,
                                     AV_HWDEVICE_TYPE_VIDEOTOOLBOX,
                                     nullptr,
                                     nullptr,
                                     0);
        if (err < 0) {
            SDL_LogWarn(SDL_LOG_CATEGORY_APPLICATION,
                        "av_hwdevice_ctx_create() failed for VT decoder: %d",
                        err);
            m_InitFailureReason = InitFailureReason::NoSoftwareSupport;
            return false;
        }

        // Create the Metal texture cache for our CVPixelBuffers
        NSDictionary *textureAttributes = @{
            // NB: kCVMetalTextureUsage is documented as if it's a key used in the
            // cacheAttributes dictionary, but it is actually for textureAttributes
            // (as confirmed by Metal Validation failures for incorrect usages).
            (__bridge NSString *)kCVMetalTextureUsage: @(MTLTextureUsageShaderRead)
        };

        err = CVMetalTextureCacheCreate(kCFAllocatorDefault,
                                        nullptr,
                                        device,
                                        (__bridge CFDictionaryRef)textureAttributes,
                                        &m_TextureCache);

        if (err != kCVReturnSuccess) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "CVMetalTextureCacheCreate() failed: %d",
                         err);
            return false;
        }

        // Compile our shaders
        QString shaderSource = QString::fromUtf8(Path::readDataFile("vt_renderer.metal"));
        m_ShaderLibrary = [device newLibraryWithSource:shaderSource.toNSString() options:nullptr error:nullptr];
        if (!m_ShaderLibrary) {
            SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                         "Failed to compile shaders");
            return false;
        }

        // Create a command queue for submission
        m_CommandQueue = [device newCommandQueue];

        // Add the Metal view to the window if we're not in test-only mode
        //
        // NB: Test-only renderers may be created on a non-main thread, so
        // we don't want to touch the view hierarchy in that context.
        if (!params->testOnly) {
            m_MetalView = SDL_Metal_CreateView(m_Window);
            if (!m_MetalView) {
                SDL_LogError(SDL_LOG_CATEGORY_APPLICATION,
                             "SDL_Metal_CreateView() failed: %s",
                             SDL_GetError());
                return false;
            }

            m_MetalLayer = (CAMetalLayer*)SDL_Metal_GetLayer(m_MetalView);

            // Choose a device
            m_MetalLayer.device = device;

            // Allow EDR content if we're streaming in a 10-bit format
            m_MetalLayer.wantsExtendedDynamicRangeContent = !!(params->videoFormat & VIDEO_FORMAT_MASK_10BIT);

            // Allow tearing if V-Sync is off (also requires direct display path)
            m_MetalLayer.displaySyncEnabled = params->enableVsync;
            m_UserVsync = params->enableVsync;
            m_AsyncWanted = qgetenv("MOONLIGHTLG_ASYNC_METAL_PRESENTATION") == "1";
            const QByteArray windowed = qgetenv("MOONLIGHTLG_WINDOWED_SYNC");
            m_WindowedSync = windowed == "standard" ? WindowedSync::Standard :
                             (windowed == "off" ? WindowedSync::Off : WindowedSync::Fast);
            m_SkipDisplayLink = false;
            m_SyncCheckFrames = 0;

            // MoonlightLG effects: the stream's statistics, the display's EDR
            // headroom (SDR brightness) and whether this Mac can run MetalFX.
            NSScreen* screen = NSScreen.mainScreen;
            m_EdrHeadroom = screen ? screen.maximumPotentialExtendedDynamicRangeColorComponentValue : 1.0;
            m_PanelScale = qgetenv("MOONLIGHTLG_UPSCALE_TARGET") == "window" ? 1.0 : panelScale(screen);
            nativeRenderStatsBegin(m_FrameBudgetMs, m_Sharpness);
            if (m_UpscaleWanted) {
                bool supported = false;
                if (@available(macOS 13.0, *)) {
                    supported = NSClassFromString(@"MTLFXSpatialScalerDescriptor") != nil &&
                                [MTLFXSpatialScalerDescriptor supportsDevice:device];
                }
                if (!supported) {
                    SDL_Log("MoonlightLG: MetalFX is not available on this Mac; using standard scaling");
                    m_UpscaleBlocked = true;
                    setUpscaleState(NativeUpscaleUnavailable);
                }
            }
            if (m_UpscaleWanted || m_Sharpness > 0 || m_SdrGain > 1.0f || m_PaperWhite > 0 || m_PeakLimit > 0) {
                SDL_Log("MoonlightLG: picture effects: MetalFX %s, sharpness %d%%, SDR brightness %.0f%%, HDR paper white %d, HDR peak %d",
                        m_UpscaleWanted ? (m_UpscaleBlocked ? "unavailable" : "on") : "off",
                        m_Sharpness, m_SdrGain * 100, m_PaperWhite, m_PeakLimit);
            }
        }

        return true;
    }}

    virtual void notifyOverlayUpdated(Overlay::OverlayType type) override
    { @autoreleasepool {
        SDL_Surface* newSurface = Session::get()->getOverlayManager().getUpdatedOverlaySurface(type);
        bool overlayEnabled = Session::get()->getOverlayManager().isOverlayEnabled(type) && !nativeOverlayConfigured();
        if (newSurface == nullptr && overlayEnabled) {
            // The overlay is enabled and there is no new surface. Leave the old texture alone.
            return;
        }

        SDL_AtomicLock(&m_OverlayLock);
        auto oldTexture = m_OverlayTextures[type];
        m_OverlayTextures[type] = nullptr;
        SDL_AtomicUnlock(&m_OverlayLock);

        [oldTexture release];

        // If the overlay is disabled, we're done
        if (!overlayEnabled) {
            SDL_FreeSurface(newSurface);
            return;
        }

        // Create a texture to hold our pixel data
        SDL_assert(!SDL_MUSTLOCK(newSurface));
        SDL_assert(newSurface->format->format == SDL_PIXELFORMAT_ARGB8888);
        auto texDesc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                          width:newSurface->w
                                                                         height:newSurface->h
                                                                      mipmapped:NO];
        texDesc.cpuCacheMode = MTLCPUCacheModeWriteCombined;
        texDesc.storageMode = MTLStorageModeManaged;
        texDesc.usage = MTLTextureUsageShaderRead;
        auto newTexture = [m_MetalLayer.device newTextureWithDescriptor:texDesc];

        // Load the pixel data into the new texture
        [newTexture replaceRegion:MTLRegionMake2D(0, 0, newSurface->w, newSurface->h)
                      mipmapLevel:0
                        withBytes:newSurface->pixels
                      bytesPerRow:newSurface->pitch];

        // The surface is no longer required
        SDL_FreeSurface(newSurface);
        newSurface = nullptr;

        SDL_AtomicLock(&m_OverlayLock);
        m_OverlayTextures[type] = newTexture;
        SDL_AtomicUnlock(&m_OverlayLock);
    }}

    virtual bool prepareDecoderContext(AVCodecContext* context, AVDictionary**) override
    {
        if (m_HwAccel) {
            context->hw_device_ctx = av_buffer_ref(m_HwContext);
        }

        SDL_LogInfo(SDL_LOG_CATEGORY_APPLICATION,
                    "Using Metal renderer with %s decoding",
                    m_HwAccel ? "hardware" : "software");

        return true;
    }

    void startDisplayLink()
    {
        if (@available(macOS 14, *)) {
            if (m_MetalDisplayLink != nullptr || m_SkipDisplayLink || !m_MetalLayer.displaySyncEnabled || !isAppleSilicon()) {
                return;
            }

            std::lock_guard<std::mutex> lock(m_PresentationMutex);
            m_AsyncPresentation = m_HwAccel && qgetenv("MOONLIGHTLG_ASYNC_METAL_PRESENTATION") == "1";
            m_LogPresentation = qEnvironmentVariableIntValue("MOONLIGHTLG_MOUSE_DIAGNOSTICS") != 0;
            m_MetalDisplayLink = [[CAMetalDisplayLink alloc] initWithMetalLayer:m_MetalLayer];
            m_MetalDisplayLink.preferredFrameLatency = 1.0f;
            m_MetalDisplayLink.preferredFrameRateRange = m_FrameRateRange;
            m_MetalDisplayLink.delegate = [[DisplayLinkDelegate alloc] initWithRenderer:this];
            [m_MetalDisplayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
            if (m_AsyncPresentation || m_LogPresentation) {
                SDL_Log("MoonlightLG: Apple Silicon Metal presentation is %s", m_AsyncPresentation ? "asynchronous" : "synchronous");
            }
        }
    }

    void stopDisplayLink()
    {
        if (@available(macOS 14, *)) {
            std::lock_guard<std::mutex> lock(m_PresentationMutex);
            if (m_MetalDisplayLink == nullptr) {
                return;
            }

            [m_MetalDisplayLink invalidate];
            m_MetalDisplayLink = nullptr;
            drainAsyncPresentation();
            logPresentationTiming(true);
        }
    }

    bool hasDisplayLink()
    {
        if (@available(macOS 14, *)) {
            if (m_MetalDisplayLink != nullptr) {
                return true;
            }
        }

        return false;
    }

    int getDecoderColorspace() override
    {
        // macOS seems to handle Rec 601 best
        return COLORSPACE_REC_601;
    }

    int getDecoderCapabilities() override
    {
        return CAPABILITY_REFERENCE_FRAME_INVALIDATION_HEVC |
               CAPABILITY_REFERENCE_FRAME_INVALIDATION_AV1;
    }

    int getRendererAttributes() override
    {
        // Metal supports HDR output
        return RENDERER_ATTRIBUTE_HDR_SUPPORT;
    }

    bool isPixelFormatSupported(int videoFormat, AVPixelFormat pixelFormat) override
    {
        if (m_HwAccel) {
            return pixelFormat == AV_PIX_FMT_VIDEOTOOLBOX;
        }
        else {
            if (pixelFormat == AV_PIX_FMT_VIDEOTOOLBOX) {
                // VideoToolbox frames are always supported
                return true;
            }
            else {
                // Otherwise it's supported if we can map it
                const int expectedPixelDepth = (videoFormat & VIDEO_FORMAT_MASK_10BIT) ? 10 : 8;
                const int expectedLog2ChromaW = (videoFormat & VIDEO_FORMAT_MASK_YUV444) ? 0 : 1;
                const int expectedLog2ChromaH = (videoFormat & VIDEO_FORMAT_MASK_YUV444) ? 0 : 1;

                const AVPixFmtDescriptor* formatDesc = av_pix_fmt_desc_get(pixelFormat);
                if (!formatDesc) {
                    // This shouldn't be possible but handle it anyway
                    SDL_assert(formatDesc);
                    return false;
                }

                int planes = av_pix_fmt_count_planes(pixelFormat);
                return (planes == 2 || planes == 3) &&
                       formatDesc->comp[0].depth == expectedPixelDepth &&
                       formatDesc->log2_chroma_w == expectedLog2ChromaW &&
                       formatDesc->log2_chroma_h == expectedLog2ChromaH;
            }
        }
    }

    bool notifyWindowChanged(PWINDOW_STATE_CHANGE_INFO info) override
    {
        auto unhandledStateFlags = info->stateChangeFlags;

        // We can always handle size changes
        unhandledStateFlags &= ~WINDOW_STATE_CHANGE_SIZE;

        // We can handle monitor changes
        unhandledStateFlags &= ~WINDOW_STATE_CHANGE_DISPLAY;

        // If nothing is left, we handled everything
        return unhandledStateFlags == 0;
    }

    void drainAsyncPresentation()
    {
        if (!m_InFlightCommand) return;
        [m_InFlightCommand waitUntilCompleted];
        releaseAsyncPresentation();
    }

    void releaseAsyncPresentation()
    {
        [m_InFlightCommand release];
        m_InFlightCommand = nil;
        av_frame_free(&m_InFlightFrame);
    }

    void logPresentationTiming(bool final = false)
    {
        if (!m_LogPresentation) return;
        const uint64_t now = LiGetMicroseconds();
        if (m_TimingIntervalStart == 0) m_TimingIntervalStart = now;
        if (!final && now - m_TimingIntervalStart < 1000000) return;
        if (m_DisplayUpdates) {
            SDL_Log("MoonlightLG: Metal timing t_us=%llu async=%d callbacks=%u submitted=%u busy=%u max_frame_wait_us=%llu max_gpu_wait_us=%llu",
                    (unsigned long long)now, m_AsyncPresentation, m_DisplayUpdates, m_DisplayedFrames, m_BusyDrawables,
                    (unsigned long long)m_MaxFrameWaitUs, (unsigned long long)m_MaxGpuWaitUs);
        }
        m_TimingIntervalStart = final ? 0 : now;
        m_DisplayUpdates = m_DisplayedFrames = m_BusyDrawables = 0;
        m_MaxFrameWaitUs = m_MaxGpuWaitUs = 0;
    }

    void renderLatestFrameOnDrawable(CAMetalDisplayLink* link, id<CAMetalDrawable> drawable,
                                     CFTimeInterval targetTimestamp) API_AVAILABLE(macos(14.0))
    {
        // A resize, color-space change, or shutdown may be draining the GPU
        // on the render worker. Never wait for that worker on the input loop.
        std::unique_lock<std::mutex> lock(m_PresentationMutex, std::try_to_lock);
        if (!lock.owns_lock() || link != m_MetalDisplayLink) return;
        if (m_LogPresentation) ++m_DisplayUpdates;
        if (m_InFlightCommand) {
            if (m_InFlightCommand.status < MTLCommandBufferStatusCompleted) {
                // Keep the latest frame queued without blocking the input run loop.
                if (m_LogPresentation) ++m_BusyDrawables;
                logPresentationTiming();
                return;
            }
            releaseAsyncPresentation();
        }

        AVFrame* frame = nullptr;

        // Determine how long we can wait depending on how long our CAMetalDisplayLink
        // says we have until the next frame needs to be rendered. We will wait up to
        // half the per-frame interval for a new frame to become available.
        int waitTimeMs = ((targetTimestamp - CACurrentMediaTime()) * 1000) / 2;
        if (waitTimeMs < 0) {
            logPresentationTiming();
            return;
        }

        // Wait for a new frame to be ready
        const uint64_t start = m_LogPresentation ? LiGetMicroseconds() : 0;
        SDL_LockMutex(m_FrameLock);
        if (m_LatestUnrenderedFrame != nullptr || SDL_CondWaitTimeout(m_FrameReady, m_FrameLock, waitTimeMs) == 0) {
            frame = m_LatestUnrenderedFrame;
            m_LatestUnrenderedFrame = nullptr;
        }
        SDL_UnlockMutex(m_FrameLock);

        if (m_LogPresentation) {
            const uint64_t wait = LiGetMicroseconds() - start;
            if (wait > m_MaxFrameWaitUs) m_MaxFrameWaitUs = wait;
        }

        // Render a frame if we got one in time.
        if (frame != nullptr) {
            if (m_LogPresentation) ++m_DisplayedFrames;
            renderFrameIntoDrawable(frame, drawable,
                                    m_AsyncPresentation && frame->format == AV_PIX_FMT_VIDEOTOOLBOX,
                                    m_LogPresentation);
            if (m_InFlightFrame != frame) av_frame_free(&frame);
        }
        logPresentationTiming();
    }

private:
    bool m_HwAccel;
    std::mutex m_PresentationMutex;
    bool m_AsyncPresentation = false;
    bool m_LogPresentation = false;
    id<MTLCommandBuffer> m_InFlightCommand = nil;
    AVFrame* m_InFlightFrame = nullptr;
    uint64_t m_TimingIntervalStart = 0;
    uint64_t m_MaxFrameWaitUs = 0;
    uint64_t m_MaxGpuWaitUs = 0;
    unsigned m_DisplayUpdates = 0;
    unsigned m_DisplayedFrames = 0;
    unsigned m_BusyDrawables = 0;
    SDL_Window* m_Window;
    AVBufferRef* m_HwContext;
    CAMetalLayer* m_MetalLayer;
    CAMetalDisplayLink* m_MetalDisplayLink API_AVAILABLE(macos(14.0));
    CAFrameRateRange m_FrameRateRange;
    AVFrame* m_LatestUnrenderedFrame;
    SDL_mutex* m_FrameLock;
    SDL_cond* m_FrameReady;
    CVMetalTextureCacheRef m_TextureCache;
    id<MTLBuffer> m_CscParamsBuffer;
    id<MTLBuffer> m_VideoVertexBuffer;
    id<MTLTexture> m_OverlayTextures[Overlay::OverlayMax];
    SDL_SpinLock m_OverlayLock;
    id<MTLRenderPipelineState> m_VideoPipelineState;
    id<MTLRenderPipelineState> m_OverlayPipelineState;
    id<MTLLibrary> m_ShaderLibrary;
    id<MTLCommandQueue> m_CommandQueue;
    id<MTLTexture> m_SwMappingTextures[MAX_VIDEO_PLANES];
    SDL_MetalView m_MetalView;
    int m_LastFrameWidth;
    int m_LastFrameHeight;
    int m_LastDrawableWidth;
    int m_LastDrawableHeight;

    // MoonlightLG effects (Settings → Video → Upscaling and Picture), passed by
    // the frontend as MOONLIGHTLG_* environment variables for this stream.
    bool m_UpscaleWanted = false;     // MetalFX upscaling on
    int m_Sharpness = 0;              // 0–100
    float m_SdrGain = 1.0f;           // SDR brightness on EDR displays (1 = 100%)
    int m_PaperWhite = 0;             // HDR reference white in nits (0 = 203)
    int m_PeakLimit = 0;              // HDR peak brightness limit in nits (0 = host's)
    double m_EdrHeadroom = 1.0;       // the display's potential EDR headroom
    double m_FrameBudgetMs = 1000.0 / 60;
    bool m_UserVsync = false;         // V-Sync chosen in Settings
    bool m_AsyncWanted = false;       // Asynchronous Metal Presentation chosen in Settings
    enum class WindowedSync { Fast, Off, Standard };
    WindowedSync m_WindowedSync = WindowedSync::Fast; // V-Sync in a window (Settings > Video)
    bool m_SkipDisplayLink = false;   // windowed: draw frames as they arrive
    std::shared_ptr<std::atomic<int>> m_WaitingPresents = std::make_shared<std::atomic<int>>(0);
    int m_BehindFrames = 0;           // consecutive frames with one already waiting
    int m_SyncCheckFrames = 0;
    double m_PanelScale = 1.0;        // MetalFX output over the video area (scaled displays)
    double m_GuardShare = 0.40;       // pause above this share of a frame; 0 = never
    int m_OverBudgetFrames = 0;       // consecutive frames over the guard
    bool m_EffectsPath = false;       // convert → (upscale) → output, instead of one pass
    bool m_SdrBoost = false;
    bool m_HdrStream = false;
    // Converted and upscaled pictures: 8-bit for SDR, 16-bit float for HDR (PQ).
    MTLPixelFormat m_EffectFormat = MTLPixelFormatRGBA16Float;
    bool m_UpscaleBlocked = false;    // unavailable, failed or paused for this stream
    id<MTLRenderPipelineState> m_ConvertPipelineState = nil;
    id<MTLRenderPipelineState> m_OutputPipelineState = nil;
    id<MTLTexture> m_ConvertTexture = nil;   // stream size
    id<MTLTexture> m_UpscaledTexture = nil;  // video area size
    id m_Scaler = nil;                       // id<MTLFXSpatialScaler>
    int m_VideoAreaWidth = 0;
    int m_VideoAreaHeight = 0;
    uint64_t m_VideoAreaChangedUs = 0;
    NativeUpscaleState m_UpscaleState = NativeUpscaleOff;
    int m_ReportedIn[2] = {0, 0};
    int m_ReportedOut[2] = {0, 0};
};

@implementation DisplayLinkDelegate {
    VTMetalRenderer* _renderer;
}

- (id)initWithRenderer:(VTMetalRenderer *)renderer {
    _renderer = renderer;
    return self;
}

- (void)metalDisplayLink:(CAMetalDisplayLink *)link
             needsUpdate:(CAMetalDisplayLinkUpdate *)update API_AVAILABLE(macos(14.0)) {
    _renderer->renderLatestFrameOnDrawable(link, update.drawable, update.targetTimestamp);
}

@end

IFFmpegRenderer* VTMetalRendererFactory::createRenderer(bool hwAccel) {
    return new VTMetalRenderer(hwAccel);
}
