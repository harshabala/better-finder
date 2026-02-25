#include <metal_stdlib>
using namespace metal;

struct VertexIn {
    float2 position;
    float2 texCoord;
    float4 color;
    float4 clipRect;
};

struct VertexOut {
    float4 position [[position]];
    float2 texCoord;
    float4 color;
    float2 screenPos;
    float4 clipRect;
};

struct Uniforms {
    float2 viewportSize;
};

vertex VertexOut list_vertex(const device VertexIn* vertices [[buffer(0)]],
                             constant Uniforms& uniforms [[buffer(1)]],
                             uint vid [[vertex_id]]) {
    VertexOut out;
    float2 pos = vertices[vid].position;
    float2 ndc;
    ndc.x = (pos.x / uniforms.viewportSize.x) * 2.0 - 1.0;
    ndc.y = 1.0 - (pos.y / uniforms.viewportSize.y) * 2.0;

    out.position = float4(ndc, 0.0, 1.0);
    out.texCoord = vertices[vid].texCoord;
    out.color = vertices[vid].color;
    out.screenPos = vertices[vid].position;
    out.clipRect = vertices[vid].clipRect;
    return out;
}

fragment float4 list_fragment(VertexOut in [[stage_in]],
                              texture2d<float> tex [[texture(0)]],
                              sampler smp [[sampler(0)]]) {
    float2 p = in.screenPos;
    float4 clip = in.clipRect;
    if (p.x < clip.x || p.x > (clip.x + clip.z) || p.y < clip.y || p.y > (clip.y + clip.w)) {
        discard_fragment();
    }
    float4 sample = tex.sample(smp, in.texCoord);
    return sample * in.color;
}
