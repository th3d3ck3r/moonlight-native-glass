#include <metal_stdlib>
using namespace metal;

struct Vertex
{
    float4 position [[ position ]];
    float2 texCoords;
};

struct CscParams
{
    half3x3 matrix;
    half3 offsets;
    half2 chromaOffset;
    half bitnessScaleFactor;
};

constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);

vertex Vertex vs_draw(constant Vertex *vertices [[ buffer(0) ]], uint id [[ vertex_id ]])
{
    return vertices[id];
}

fragment half4 ps_draw_biplanar(Vertex v [[ stage_in ]],
                                constant CscParams &cscParams [[ buffer(0) ]],
                                texture2d<half> luminancePlane [[ texture(0) ]],
                                texture2d<half> chrominancePlane [[ texture(1) ]])
{
    float2 chromaOffset = float2(cscParams.chromaOffset) / float2(luminancePlane.get_width(),
                                                                  luminancePlane.get_height());
    half3 yuv = half3(luminancePlane.sample(s, v.texCoords).r,
                      chrominancePlane.sample(s, v.texCoords + chromaOffset).rg);
    yuv *= cscParams.bitnessScaleFactor;
    yuv -= cscParams.offsets;

    return half4(yuv * cscParams.matrix, 1.0h);
}

fragment half4 ps_draw_triplanar(Vertex v [[ stage_in ]],
                                 constant CscParams &cscParams [[ buffer(0) ]],
                                 texture2d<half> luminancePlane [[ texture(0) ]],
                                 texture2d<half> chrominancePlaneU [[ texture(1) ]],
                                 texture2d<half> chrominancePlaneV [[ texture(2) ]])
{
    float2 chromaOffset = float2(cscParams.chromaOffset) / float2(luminancePlane.get_width(),
                                                                  luminancePlane.get_height());
    half3 yuv = half3(luminancePlane.sample(s, v.texCoords).r,
                      chrominancePlaneU.sample(s, v.texCoords + chromaOffset).r,
                      chrominancePlaneV.sample(s, v.texCoords + chromaOffset).r);
    yuv *= cscParams.bitnessScaleFactor;
    yuv -= cscParams.offsets;

    return half4(yuv * cscParams.matrix, 1.0h);
}

fragment half4 ps_draw_rgb(Vertex v [[ stage_in ]],
                           texture2d<half> rgbTexture [[ texture(0) ]])
{
    return rgbTexture.sample(s, v.texCoords);
}

// MoonlightLG: draws the converted (and possibly MetalFX-upscaled) picture to
// the window. Optional sharpening is a contrast-limited unsharp mask: the
// result is clamped to the neighbourhood's range, so edges get crisper
// without bright or dark halos. Gain brightens SDR video on EDR displays
// (the window then uses an extended range colour space).
struct OutputParams
{
    float2 sourceTexel;  // 1 / source size in pixels
    float sharpness;     // 0 (off) to 1
    float gain;          // 1 = unchanged
};

fragment half4 ps_draw_output(Vertex v [[ stage_in ]],
                              constant OutputParams &params [[ buffer(0) ]],
                              texture2d<half> source [[ texture(0) ]])
{
    half3 color = source.sample(s, v.texCoords).rgb;
    if (params.sharpness > 0.0) {
        float2 t = params.sourceTexel;
        half3 up = source.sample(s, v.texCoords + float2(0, -t.y)).rgb;
        half3 down = source.sample(s, v.texCoords + float2(0, t.y)).rgb;
        half3 left = source.sample(s, v.texCoords + float2(-t.x, 0)).rgb;
        half3 right = source.sample(s, v.texCoords + float2(t.x, 0)).rgb;
        half3 lowest = min(color, min(min(up, down), min(left, right)));
        half3 highest = max(color, max(max(up, down), max(left, right)));
        half3 blur = (up + down + left + right) * 0.25h;
        color = clamp(color + (color - blur) * half(params.sharpness * 1.5), lowest, highest);
    }
    return half4(color * half(params.gain), 1.0h);
}
