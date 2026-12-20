#include <metal_stdlib>
using namespace metal;

struct FullscreenVertexOut {
    float4 position [[position]];
    float2 uv;
};

vertex FullscreenVertexOut pulseEdgeFullscreenVertex(uint vertexID [[vertex_id]]) {
    const float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    float2 position = positions[vertexID];
    FullscreenVertexOut out;
    out.position = float4(position, 0.0, 1.0);
    out.uv = float2(position.x * 0.5 + 0.5, 0.5 - position.y * 0.5);
    return out;
}

struct TestPatternUniforms {
    float time;
    float pulse;
    float2 resolution;
};

// POC-01 self-test: a transparent overlay with a cyan guide outline, a moving
// low-opacity scan band, and a center ring. The desktop remains visible through
// every transparent pixel, proving that this is an overlay rather than a
// re-rendered desktop.
fragment float4 pulseEdgeTestPatternFragment(
    FullscreenVertexOut in [[stage_in]],
    constant TestPatternUniforms &uniforms [[buffer(0)]]
) {
    float aspect = uniforms.resolution.x / max(uniforms.resolution.y, 1.0);
    float2 p = float2(in.uv.x * aspect, in.uv.y);
    float2 center = float2(aspect * 0.5, 0.5);

    float2 halfExtent = float2(aspect * 0.36, 0.32);
    float radius = 0.04;
    float2 q = abs(p - center) - (halfExtent - float2(radius));
    float sdf = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;

    float guide = 1.0 - smoothstep(0.0004, 0.0014, abs(sdf));

    float scanY = fract(uniforms.time * 0.11);
    float band = exp(-pow((in.uv.y - scanY) / 0.035, 2.0));
    float inside = 1.0 - smoothstep(-0.001, 0.001, sdf);
    float movingBand = band * inside * (0.025 + 0.08 * uniforms.pulse);

    float radiusFromCenter = length(p - center);
    float ringRadius = 0.022 + 0.018 * uniforms.pulse;
    float ring = 1.0 - smoothstep(0.0004, 0.0014, abs(radiusFromCenter - ringRadius));

    float alpha = clamp(guide * (0.20 + 0.72 * uniforms.pulse) + movingBand + ring * 0.72, 0.0, 1.0);
    float3 cyan = float3(0.0, 0.92, 1.0);
    // CAMetalLayer uses premultiplied alpha, so output color is already scaled.
    return float4(cyan * alpha, alpha);
}

// POC-02 negative test: cover the whole display with an unmistakable opaque
// magenta. Captured frames must never contain this color because the overlay's
// own window is excluded from the SCContentFilter.
fragment float4 pulseEdgeSolidMagentaFragment(FullscreenVertexOut in [[stage_in]]) {
    return float4(1.0, 0.0, 1.0, 1.0);
}
