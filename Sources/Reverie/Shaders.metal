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

// ---------------------------------------------------------------------------
// POC-01 / POC-02 diagnostic visuals
// ---------------------------------------------------------------------------

struct TestPatternUniforms {
    float time;
    float pulse;
    float2 resolution;
};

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
    return float4(cyan * alpha, alpha);
}

fragment float4 pulseEdgeSolidMagentaFragment(FullscreenVertexOut in [[stage_in]]) {
    return float4(1.0, 0.0, 1.0, 1.0);
}

// ---------------------------------------------------------------------------
// Shared colour helpers
// ---------------------------------------------------------------------------

constant float3 kLumaRec709 = float3(0.2126, 0.7152, 0.0722);

static inline float3 pulseEdgeSRGBToLinear(float3 c) {
    return pow(max(c, 0.0), float3(2.2));
}

static inline float3 pulseEdgeLinearToSRGB(float3 c) {
    return pow(saturate(c), float3(1.0 / 2.2));
}

static inline float3 pulseEdgeSoftClip(float3 x) {
    const float knee = 0.75;
    float3 over = max(x - knee, 0.0);
    return min(x, knee) + (1.0 - knee) * (1.0 - exp(-over / (1.0 - knee)));
}

// ---------------------------------------------------------------------------
// 1.2.0: local luminance adaptation. The stats map is generated from the
// captured desktop at a low resolution (detail/16) and blurred; it never
// depends on the rendered pulse, so there is no feedback-driven brightness
// pumping. Fields are ordered identically to Swift AdaptationUniforms.
// ---------------------------------------------------------------------------

struct AdaptationUniforms {
    float enabled;
    float strength;
    float darkLuma;
    float midLuma;
    float brightLuma;
    float whiteLuma;
    float contrastLow;
    float contrastHigh;
    float saturationLow;
    float saturationHigh;
    float darkEdgeGain;
    float darkBloomGain;
    float darkExposureGain;
    float darkColorGain;
    float darkHighlightGain;
    float lightEdgeGain;
    float lightBloomGain;
    float lightExposureGain;
    float lightColorGain;
    float lightHighlightGain;
    float whiteEdgeGain;
    float whiteBloomGain;
    float whiteExposureGain;
    float whiteColorGain;
    float whiteHighlightGain;
    float contrastEdgeBoost;
    float contrastBloomBoost;
    float saturationColorBoost;
};

struct AdaptationGains {
    float edge;
    float bloom;
    float exposure;
    float highlight;
    float color;
};

static inline AdaptationGains pulseEdgeAdaptationGains(
    float3 stats,
    constant AdaptationUniforms &a
) {
    AdaptationGains g = { 1.0, 1.0, 1.0, 1.0, 1.0 };
    if (a.enabled < 0.5 || a.strength <= 0.00001) {
        return g;
    }

    float localLuma = saturate(stats.r);
    float contrast = saturate(stats.g);
    float saturation = saturate(stats.b);
    float dark = 1.0 - smoothstep(a.darkLuma, a.midLuma, localLuma);
    float bright = smoothstep(a.brightLuma, a.whiteLuma, localLuma);
    float white = smoothstep(a.whiteLuma, 1.0, localLuma);
    float structure = smoothstep(a.contrastLow, a.contrastHigh, contrast);
    float colorful = smoothstep(a.saturationLow, a.saturationHigh, saturation);

    // Apply the dark and bright zone weights independently. They are disjoint
    // smoothstep zones (neutral in between) and each accumulates on identity.
    float edgeGain = 1.0;
    edgeGain = mix(edgeGain, a.darkEdgeGain, dark);
    edgeGain = mix(edgeGain, a.lightEdgeGain, bright);
    float bloomGain = 1.0;
    bloomGain = mix(bloomGain, a.darkBloomGain, dark);
    bloomGain = mix(bloomGain, a.lightBloomGain, bright);
    float exposureGain = 1.0;
    exposureGain = mix(exposureGain, a.darkExposureGain, dark);
    exposureGain = mix(exposureGain, a.lightExposureGain, bright);
    float colorGain = 1.0;
    colorGain = mix(colorGain, a.darkColorGain, dark);
    colorGain = mix(colorGain, a.lightColorGain, bright);
    float highlightGain = 1.0;
    highlightGain = mix(highlightGain, a.darkHighlightGain, dark);
    highlightGain = mix(highlightGain, a.lightHighlightGain, bright);

    edgeGain *= 1.0 + a.contrastEdgeBoost * structure * dark;
    bloomGain *= 1.0 + a.contrastBloomBoost * structure * dark;
    colorGain *= 1.0 + a.saturationColorBoost * colorful * dark;

    // Near-white SDR headroom guard. Only a fine edge rim survives; exposure,
    // highlight and Bloom are collapsed toward zero instead of trying to add
    // light that a clipped white pixel cannot represent.
    edgeGain = mix(edgeGain, a.whiteEdgeGain, white);
    bloomGain = mix(bloomGain, a.whiteBloomGain, white);
    exposureGain = mix(exposureGain, a.whiteExposureGain, white);
    colorGain = mix(colorGain, a.whiteColorGain, white);
    highlightGain = mix(highlightGain, a.whiteHighlightGain, white);

    float s = saturate(a.strength);
    g.edge = mix(1.0, edgeGain, s);
    g.bloom = mix(1.0, bloomGain, s);
    g.exposure = mix(1.0, exposureGain, s);
    g.highlight = mix(1.0, highlightGain, s);
    g.color = mix(1.0, colorGain, s);
    return g;
}

static inline float3 pulseEdgeRotateHue(float3 color, float angleRadians) {
    // Rodrigues rotation around the neutral (1,1,1)/sqrt(3) axis; a small
    // colour-offset control for the auxiliary accent, not a colour-space claim.
    const float3 axis = float3(0.57735026919, 0.57735026919, 0.57735026919);
    float cs = cos(angleRadians);
    float sn = sin(angleRadians);
    return max(color * cs + cross(axis, color) * sn
        + axis * dot(axis, color) * (1.0 - cs), 0.0);
}

struct LuminancePrefilterUniforms {
    float2 stepUV;
    float2 pad;
};

fragment float4 pulseEdgeLuminancePrefilterFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]],
    sampler sourceSampler [[sampler(0)]],
    constant LuminancePrefilterUniforms &u [[buffer(0)]]
) {
    float2 d = u.stepUV;
    float2 uvs[9] = {
        in.uv,
        in.uv + float2(d.x, 0.0), in.uv - float2(d.x, 0.0),
        in.uv + float2(0.0, d.y), in.uv - float2(0.0, d.y),
        in.uv + float2(d.x, d.y), in.uv + float2(-d.x, d.y),
        in.uv + float2(d.x, -d.y), in.uv + float2(-d.x, -d.y)
    };
    float sum = 0.0;
    float sumSquared = 0.0;
    float saturationSum = 0.0;
    for (uint i = 0; i < 9; ++i) {
        float3 c = saturate(source.sample(sourceSampler, uvs[i]).rgb);
        float l = dot(c, kLumaRec709);
        sum += l;
        sumSquared += l * l;
        float mx = max(c.r, max(c.g, c.b));
        float mn = min(c.r, min(c.g, c.b));
        saturationSum += mx > 0.0001 ? (mx - mn) / mx : 0.0;
    }
    float mean = sum / 9.0;
    float variance = max(sumSquared / 9.0 - mean * mean, 0.0);
    return float4(mean, sqrt(variance), saturationSum / 9.0, 1.0);
}

// ---------------------------------------------------------------------------
// POC-03 module 1/5: Scharr edge + luminance highlight extraction +
// source-colour-aware glow source. Output is linear HDR light in RGB and
// edge strength in A.
// ---------------------------------------------------------------------------

struct FeatureUniforms {
    float2 texelSize;
    float edgeEnabled;
    float edgeLow;
    float edgeHigh;
    float highlightEnabled;
    float highlightLow;
    float highlightHigh;
    float highlightStrength;
    float glowEnabled;
    float glowSourceMix;
    float glowSaturation;
    float glowCoolAccent;
    float glowColorRadius;
    float glowNeighborMix;
    float glowOriginalColorGain;
    float glowBackgroundInfluence;
    float glowAccentHueRadians;
    float glowAccentStrength;
    float pad2;
    AdaptationUniforms adaptation;
};

static inline float pulseEdgeSaturation(float3 color) {
    float mx = max(color.r, max(color.g, color.b));
    float mn = min(color.r, min(color.g, color.b));
    return mx > 1.0e-4 ? (mx - mn) / mx : 0.0;
}

fragment float4 pulseEdgeFeatureFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]],
    texture2d<float> luminanceStats [[texture(1)]],
    sampler sourceSampler [[sampler(0)]],
    constant FeatureUniforms &u [[buffer(0)]]
) {
    float2 uv = in.uv;
    float2 dx = float2(u.texelSize.x, 0.0);
    float2 dy = float2(0.0, u.texelSize.y);

    float3 centerSample = source.sample(sourceSampler, uv).rgb;
    float tl = dot(source.sample(sourceSampler, uv - dx - dy).rgb, kLumaRec709);
    float tc = dot(source.sample(sourceSampler, uv - dy).rgb, kLumaRec709);
    float tr = dot(source.sample(sourceSampler, uv + dx - dy).rgb, kLumaRec709);
    float ml = dot(source.sample(sourceSampler, uv - dx).rgb, kLumaRec709);
    float mr = dot(source.sample(sourceSampler, uv + dx).rgb, kLumaRec709);
    float bl = dot(source.sample(sourceSampler, uv - dx + dy).rgb, kLumaRec709);
    float bc = dot(source.sample(sourceSampler, uv + dy).rgb, kLumaRec709);
    float br = dot(source.sample(sourceSampler, uv + dx + dy).rgb, kLumaRec709);

    // 3x3 Scharr (Sobel family with better rotational symmetry).
    float gx = 3.0 * (tr - tl) + 10.0 * (mr - ml) + 3.0 * (br - bl);
    float gy = 3.0 * (bl - tl) + 10.0 * (bc - tc) + 3.0 * (br - tr);
    float magnitude = sqrt(gx * gx + gy * gy) / 16.0;
    float3 localStats = saturate(luminanceStats.sample(sourceSampler, uv).rgb);
    AdaptationGains adapt = pulseEdgeAdaptationGains(localStats, u.adaptation);
    float edge = u.edgeEnabled * smoothstep(u.edgeLow, u.edgeHigh, magnitude) * adapt.edge;

    // Rec.709 luminance highlight extraction, soft thresholds.
    float centerLuma = dot(centerSample, kLumaRec709);
    float highlight = 0.0;
    if (u.highlightEnabled > 0.5) {
        highlight = smoothstep(u.highlightLow, u.highlightHigh, centerLuma) * u.highlightStrength * adapt.highlight;
    }

    float3 sourceLinear = pulseEdgeSRGBToLinear(centerSample);
    // 1.2.0: smooth 4-diagonal weighted chroma search. Weights prefer
    // colourful neighbours that differ in luma from the centre (the classic
    // white text on a coloured fill case) instead of a hard max pick.
    float radius = max(u.glowColorRadius, 1.0);
    float2 direction = u.texelSize * radius;
    const float2 directions[4] = {
        float2(0.70710678, 0.70710678), float2(-0.70710678, 0.70710678),
        float2(0.70710678, -0.70710678), float2(-0.70710678, -0.70710678)
    };
    float centerLinearLuma = dot(sourceLinear, kLumaRec709);
    float3 weightedColor = float3(0.0);
    float weightSum = 0.0;
    for (uint i = 0; i < 4; ++i) {
        float3 candidate = pulseEdgeSRGBToLinear(
            source.sample(sourceSampler, uv + directions[i] * direction).rgb
        );
        float candidateSaturation = pulseEdgeSaturation(candidate);
        float candidateLuma = dot(candidate, kLumaRec709);
        float separation = smoothstep(0.015, 0.18, abs(candidateLuma - centerLinearLuma));
        float weight = candidateSaturation * candidateSaturation * (0.35 + 0.65 * separation);
        weightedColor += candidate * weight;
        weightSum += weight;
    }
    float3 neighborColor = weightSum > 0.00001 ? weightedColor / weightSum : sourceLinear;
    float localLuma = localStats.r;
    float backgroundBright = smoothstep(u.adaptation.brightLuma, u.adaptation.whiteLuma, localLuma);
    float neighborMix = saturate(
        u.glowNeighborMix + u.glowBackgroundInfluence * backgroundBright * (1.0 - u.glowNeighborMix)
    );
    float3 glowBase = mix(sourceLinear, neighborColor, neighborMix);

    float linearLuma = dot(glowBase, kLumaRec709);
    float3 chroma = glowBase - float3(linearLuma);
    float3 colorful = max(float3(linearLuma) + chroma * u.glowSaturation * u.glowOriginalColorGain, 0.0);
    float saturation = pulseEdgeSaturation(colorful);

    const float3 coolAccent = float3(0.0, 0.48, 1.0);
    float3 accent = pulseEdgeRotateHue(coolAccent, u.glowAccentHueRadians);
    float3 sourceGlow = colorful * u.glowSourceMix
        + accent * (u.glowCoolAccent * u.glowAccentStrength * (0.35 + 0.65 * (1.0 - saturation)));
    float3 fallbackGlow = accent * 0.80;
    float3 glowColor = (u.glowEnabled > 0.5) ? sourceGlow : fallbackGlow;

    float3 edgeLight = glowColor * edge;
    float3 highlightLight = sourceLinear * highlight;
    return float4(edgeLight + highlightLight, saturate(edge));
}

// ---------------------------------------------------------------------------
// POC-03 module 3: multi-scale bloom chain
// ---------------------------------------------------------------------------

struct DownsampleUniforms {
    float2 sourceTexelSize;
    float2 pad;
};

fragment float4 pulseEdgeBloomDownsampleFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]],
    sampler sourceSampler [[sampler(0)]],
    constant DownsampleUniforms &u [[buffer(0)]]
) {
    float2 uv = in.uv;
    float2 t = u.sourceTexelSize;
    float3 color = source.sample(sourceSampler, uv + float2(-0.5, -0.5) * t).rgb
        + source.sample(sourceSampler, uv + float2( 0.5, -0.5) * t).rgb
        + source.sample(sourceSampler, uv + float2(-0.5,  0.5) * t).rgb
        + source.sample(sourceSampler, uv + float2( 0.5,  0.5) * t).rgb;
    return float4(color * 0.25, 1.0);
}

struct BlurUniforms {
    float2 sourceTexelSize;
    float2 direction;
};

// 9-tap separable Gaussian (sigma = 2 texels). Horizontal and vertical passes
// reuse this function; each mip level naturally doubles the spatial radius.
fragment float4 pulseEdgeBloomBlurFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]],
    sampler sourceSampler [[sampler(0)]],
    constant BlurUniforms &u [[buffer(0)]]
) {
    float2 stepUV = u.sourceTexelSize * u.direction;
    float3 color = source.sample(sourceSampler, in.uv).rgb * 0.2042;
    float3 ring = source.sample(sourceSampler, in.uv + stepUV).rgb
        + source.sample(sourceSampler, in.uv - stepUV).rgb;
    color += ring * 0.1802;
    ring = source.sample(sourceSampler, in.uv + stepUV * 2.0).rgb
        + source.sample(sourceSampler, in.uv - stepUV * 2.0).rgb;
    color += ring * 0.1238;
    ring = source.sample(sourceSampler, in.uv + stepUV * 3.0).rgb
        + source.sample(sourceSampler, in.uv - stepUV * 3.0).rgb;
    color += ring * 0.0663;
    ring = source.sample(sourceSampler, in.uv + stepUV * 4.0).rgb
        + source.sample(sourceSampler, in.uv - stepUV * 4.0).rgb;
    color += ring * 0.0276;
    return float4(color, 1.0);
}

// ---------------------------------------------------------------------------
// POC-03 module 2/4/6 + overlay/full-frame composites
// ---------------------------------------------------------------------------

struct CompositeUniforms {
    float pulse;
    float featureInvW;
    float featureInvH;
    float bloom0InvW;
    float bloom0InvH;
    float bloom1InvW;
    float bloom1InvH;
    float bloom2InvW;
    float bloom2InvH;
    float bloomStrength;
    float bloomWeight0;
    float bloomWeight1;
    float bloomWeight2;
    float exposureGain;
    float edgeActivity;
    float bloomActivity;
    float exposureActivity;
    float gradeSaturation;
    float gradeTemperature;
    float gradeContrast;
    float caPixels;
    float dstWidth;
    float dstHeight;
    float bloomEnabled;
    float gradeEnabled;
    float caEnabled;
    float edgeEnabled;
    float toneScale;
    float edgeOpacity;
    float glowOpacity;
    float maxAlpha;
    float motionEnabled;
    float motionStrength;
    AdaptationUniforms adaptation;
    float hueCycleEnabled;
    float hueCycleRadians;
    float hdrOutput;
    float hdrPeakGain;
};

struct MotionAnalysisUniforms {
    float2 texelSize;
    float differenceLow;
    float differenceHigh;
    float dilationTexels;
    float pad0;
    float pad1;
    float pad2;
};

// Low-resolution luma snapshot for the single-frame motion sensor. It is only
// used to detect change; it never contributes to any displayed light or color.
fragment float4 pulseEdgeMotionLumaFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> source [[texture(0)]],
    sampler sourceSampler [[sampler(0)]]
) {
    float luma = dot(source.sample(sourceSampler, in.uv).rgb, kLumaRec709);
    return float4(luma, luma, luma, 1.0);
}

// Motion mask from current-vs-previous low-res luma. It takes the largest
// absolute difference inside a dilation radius and maps it through a soft
// threshold. No old frame is accumulated into the mask; the two luma textures
// ping-pong and are overwritten every source update.
fragment float4 pulseEdgeMotionMaskFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> currentLuma [[texture(0)]],
    texture2d<float> previousLuma [[texture(1)]],
    sampler linearSampler [[sampler(0)]],
    constant MotionAnalysisUniforms &u [[buffer(0)]]
) {
    const float invRoot2 = 0.70710678;
    const float2 directions[9] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0), float2(-1.0, 0.0),
        float2(0.0, 1.0), float2(0.0, -1.0),
        float2(invRoot2, invRoot2), float2(-invRoot2, invRoot2),
        float2(invRoot2, -invRoot2), float2(-invRoot2, -invRoot2)
    };
    float2 stepUV = u.texelSize * max(u.dilationTexels, 0.0);
    float maxDifference = 0.0;
    for (uint i = 0; i < 9; ++i) {
        float2 uv = in.uv + directions[i] * stepUV;
        float current = currentLuma.sample(linearSampler, uv).r;
        float previous = previousLuma.sample(linearSampler, uv).r;
        maxDifference = max(maxDifference, abs(current - previous));
    }
    float motion = smoothstep(u.differenceLow, u.differenceHigh, maxDifference);
    return float4(motion, motion, motion, 1.0);
}

static inline float3 pulseEdgeSampleLightCA(
    texture2d<float> lightTexture,
    sampler lightSampler,
    float2 uv,
    float2 caUV,
    float caEnabled
) {
    if (caEnabled > 0.5) {
        float r = lightTexture.sample(lightSampler, uv + caUV).r;
        float g = lightTexture.sample(lightSampler, uv).g;
        float b = lightTexture.sample(lightSampler, uv - caUV).b;
        return float3(r, g, b);
    }
    return lightTexture.sample(lightSampler, uv).rgb;
}

// Default mode: transparent overlay. It never samples the source frame for
// display; only the extracted light feature and blurred bloom layers contribute.
// Output is premultiplied BGRA for macOS WindowServer compositing.
fragment float4 pulseEdgeOverlayCompositeFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> featureTexture [[texture(0)]],
    texture2d<float> bloom0 [[texture(1)]],
    texture2d<float> bloom1 [[texture(2)]],
    texture2d<float> bloom2 [[texture(3)]],
    texture2d<float> motionMask [[texture(4)]],
    texture2d<float> luminanceStats [[texture(5)]],
    sampler linearSampler [[sampler(0)]],
    constant CompositeUniforms &u [[buffer(0)]]
) {
    float2 uv = in.uv;
    float edgeAct = saturate(u.edgeActivity);
    float bloomAct = saturate(u.bloomActivity);
    float exposureAct = saturate(u.exposureActivity);
    float maxAct = max(edgeAct, max(bloomAct, exposureAct));
    if (maxAct <= 0.00001) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }
    if (u.motionEnabled > 0.5) {
        float unstable = saturate(motionMask.sample(linearSampler, uv).r);
        float stability = 1.0 - saturate(unstable * u.motionStrength);
        edgeAct *= stability;
        bloomAct *= stability;
        exposureAct *= stability;
        maxAct *= stability;
    }
    if (maxAct <= 0.00001) {
        return float4(0.0, 0.0, 0.0, 0.0);
    }

    float2 radial = uv - 0.5;
    float3 stats = saturate(luminanceStats.sample(linearSampler, uv).rgb);
    AdaptationGains gains = pulseEdgeAdaptationGains(stats, u.adaptation);
    float localCAPixels = u.caPixels * gains.color;
    float2 caUV = float2(radial.x * localCAPixels / max(u.dstWidth, 1.0),
                         radial.y * localCAPixels / max(u.dstHeight, 1.0)) * 2.0;
    float ca = (u.caEnabled > 0.5 && localCAPixels > 0.001) ? 1.0 : 0.0;

    float4 featureCenter = featureTexture.sample(linearSampler, uv);
    float3 featureRGB = featureCenter.rgb;
    if (ca > 0.5) {
        featureRGB = float3(
            featureTexture.sample(linearSampler, uv + caUV).r,
            featureCenter.g,
            featureTexture.sample(linearSampler, uv - caUV).b
        );
    }
    float3 bloomRGB = float3(0.0);
    if (u.bloomEnabled > 0.5) {
        float3 b0 = pulseEdgeSampleLightCA(bloom0, linearSampler, uv, caUV, ca);
        float3 b1 = pulseEdgeSampleLightCA(bloom1, linearSampler, uv, caUV, ca);
        float3 b2 = pulseEdgeSampleLightCA(bloom2, linearSampler, uv, caUV, ca);
        bloomRGB = b0 * u.bloomWeight0 + b1 * u.bloomWeight1 + b2 * u.bloomWeight2;
    }

    // Overlay mode consumes ONLY the feature/bloom light layers. The source
    // texture is neither bound nor sampled by this pipeline. Per-module pulse
    // activities and the local luminance gains are applied to their own layers.
    float3 light = featureRGB * edgeAct;
    if (u.bloomEnabled > 0.5) {
        light += bloomRGB * u.bloomStrength * bloomAct * gains.bloom;
    }
    float localExposureGain = pow(max(u.exposureGain, 0.001), gains.exposure);
    light *= localExposureGain;

    // Dynamic colour grading of generated light only. The desktop pixels under
    // the transparent overlay remain untouched.
    if (u.gradeEnabled > 0.5) {
        float localSaturation = 1.0 + (u.gradeSaturation - 1.0) * gains.color;
        float localTemperature = u.gradeTemperature * gains.color;
        float luma = dot(light, kLumaRec709);
        light = max(mix(float3(luma), light, localSaturation), 0.0);
        light *= float3(1.0 + 0.20 * localTemperature, 1.0, 1.0 - 0.24 * localTemperature);
        light = max(light, 0.0);
    }
    // 1.2.10: slowly rotate only the generated light layer through hue space.
    // The desktop/source run is untouched; the neutral axis keeps white white.
    if (u.hueCycleEnabled > 0.5) {
        light = pulseEdgeRotateHue(light, u.hueCycleRadians);
    }

    // Soft shoulder so pulse-driven exposure cannot blow out the light layer.
    float3 toneMapped = 1.0 - exp(-light * u.toneScale);
    float3 encoded = pulseEdgeLinearToSRGB(toneMapped);
    if (u.gradeEnabled > 0.5) {
        encoded = saturate((encoded - 0.5) * u.gradeContrast + 0.5);
    }

    float edgeCore = saturate(featureCenter.a) * step(0.5, u.edgeEnabled);
    float edgeAlpha = edgeCore * u.edgeOpacity * edgeAct;
    float mappedLuma = dot(toneMapped, kLumaRec709);
    float glowAlpha = saturate(mappedLuma) * u.glowOpacity;
    float alpha = saturate(max(edgeAlpha, glowAlpha));
    alpha = min(alpha, u.maxAlpha * maxAct);

    // A colored overlay with too little luminance can replace bright desktop
    // pixels with a dimmer color (the old "grey haze" bug). Keep subtle glows
    // chromatic, but pull higher-opacity light toward white so the source-over
    // result can never darken a white pixel by more than ~3.5%.
    if (alpha > 0.0001) {
        float colorLuma = dot(encoded, kLumaRec709);
        float minimumSafeLuma = 1.0 - 0.035 / max(alpha, 0.02);
        float whiten = saturate((minimumSafeLuma - colorLuma) / max(1.0 - colorLuma, 0.0001));
        encoded = mix(encoded, float3(1.0, 1.0, 1.0), whiten);
    }

    if (u.hdrOutput > 0.5) {
        // 1.2.11: output linear extended-range light for the rgba16Float
        // extendedLinearSRGB EDR layer. Same SDR color at gain 1; gains >1
        // spend the display's EDR headroom on glow/edge highlights only.
        float3 hdrLinear = pow(max(encoded, 0.0), float3(2.2)) * max(u.hdrPeakGain, 1.0);
        return float4(hdrLinear * alpha, alpha);
    }
    return float4(encoded * alpha, alpha);
}

// Independent, opt-in full-frame post-processing mode (--post-process): the
// captured frame is re-rendered through grading/CA and combined with the same
// light layers. This mode deliberately trades the pure-overlay guarantee for
// global grading and therefore has its own latency measurement.
fragment float4 pulseEdgePostCompositeFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> featureTexture [[texture(0)]],
    texture2d<float> bloom0 [[texture(1)]],
    texture2d<float> bloom1 [[texture(2)]],
    texture2d<float> bloom2 [[texture(3)]],
    texture2d<float> sourceTexture [[texture(4)]],
    texture2d<float> motionMask [[texture(5)]],
    texture2d<float> luminanceStats [[texture(6)]],
    sampler linearSampler [[sampler(0)]],
    constant CompositeUniforms &u [[buffer(0)]]
) {
    float2 uv = in.uv;
    float2 radial = uv - 0.5;
    float2 caUV = float2(radial.x * u.caPixels / max(u.dstWidth, 1.0),
                         radial.y * u.caPixels / max(u.dstHeight, 1.0)) * 2.0;
    float ca = u.caEnabled;

    float3 sourceRGB;
    if (ca > 0.5) {
        float r = pow(max(sourceTexture.sample(linearSampler, uv + caUV).r, 0.0), 2.2);
        float g = pow(max(sourceTexture.sample(linearSampler, uv).g, 0.0), 2.2);
        float b = pow(max(sourceTexture.sample(linearSampler, uv - caUV).b, 0.0), 2.2);
        sourceRGB = float3(r, g, b);
    } else {
        sourceRGB = pulseEdgeSRGBToLinear(sourceTexture.sample(linearSampler, uv).rgb);
    }

    if (u.gradeEnabled > 0.5) {
        float luma = dot(sourceRGB, kLumaRec709);
        sourceRGB = max(mix(float3(luma), sourceRGB, u.gradeSaturation), 0.0);
        sourceRGB *= float3(1.0 + 0.20 * u.gradeTemperature, 1.0, 1.0 - 0.24 * u.gradeTemperature);
        sourceRGB = max(sourceRGB, 0.0);
    }

    float3 featureRGB = pulseEdgeSampleLightCA(featureTexture, linearSampler, uv, caUV, ca);
    float3 bloomRGB = float3(0.0);
    if (u.bloomEnabled > 0.5) {
        float3 b0 = pulseEdgeSampleLightCA(bloom0, linearSampler, uv, caUV, ca);
        float3 b1 = pulseEdgeSampleLightCA(bloom1, linearSampler, uv, caUV, ca);
        float3 b2 = pulseEdgeSampleLightCA(bloom2, linearSampler, uv, caUV, ca);
        bloomRGB = b0 * u.bloomWeight0 + b1 * u.bloomWeight1 + b2 * u.bloomWeight2;
    }

    float stability = 1.0;
    if (u.motionEnabled > 0.5) {
        float unstable = saturate(motionMask.sample(linearSampler, uv).r);
        stability = 1.0 - saturate(unstable * u.motionStrength);
    }
    float3 stats = saturate(luminanceStats.sample(linearSampler, uv).rgb);
    AdaptationGains gains = pulseEdgeAdaptationGains(stats, u.adaptation);
    float edgeAct = saturate(u.edgeActivity) * stability;
    float bloomAct = saturate(u.bloomActivity) * stability;
    float3 light = featureRGB * edgeAct;
    if (u.bloomEnabled > 0.5) {
        light += bloomRGB * u.bloomStrength * bloomAct * gains.bloom;
    }
    float localExposureGain = pow(max(u.exposureGain, 0.001), gains.exposure);
    float3 combined = (sourceRGB + light) * localExposureGain;
    combined = pulseEdgeSoftClip(combined);
    float3 encoded = pulseEdgeLinearToSRGB(combined);
    if (u.gradeEnabled > 0.5) {
        encoded = saturate((encoded - 0.5) * u.gradeContrast + 0.5);
    }
    return float4(encoded, 1.0);
}

// ---------------------------------------------------------------------------
// 1.2.0 diagnostic views (opt-in --debug-view; never used in normal overlay).
// They are intentionally opaque so the map is readable, and are not part of
// the zero-pulse transparency path.
// ---------------------------------------------------------------------------

struct DebugViewUniforms {
    float mode;
    float bloomStrength;
    float bloomWeight0;
    float bloomWeight1;
    float bloomWeight2;
    AdaptationUniforms adaptation;
};

fragment float4 pulseEdgeDebugViewFragment(
    FullscreenVertexOut in [[stage_in]],
    texture2d<float> luminanceStats [[texture(0)]],
    texture2d<float> featureTexture [[texture(1)]],
    texture2d<float> bloom0 [[texture(2)]],
    texture2d<float> bloom1 [[texture(3)]],
    texture2d<float> bloom2 [[texture(4)]],
    texture2d<float> motionMask [[texture(5)]],
    sampler linearSampler [[sampler(0)]],
    constant DebugViewUniforms &u [[buffer(0)]]
) {
    int mode = int(u.mode + 0.5);
    float3 stats = saturate(luminanceStats.sample(linearSampler, in.uv).rgb);
    if (mode == 0) {
        return float4(stats.rrr, 1.0);
    }
    if (mode == 1) {
        float dark = 1.0 - smoothstep(u.adaptation.darkLuma, u.adaptation.midLuma, stats.r);
        float bright = smoothstep(u.adaptation.brightLuma, u.adaptation.whiteLuma, stats.r);
        float white = smoothstep(u.adaptation.whiteLuma, 1.0, stats.r);
        float structure = smoothstep(u.adaptation.contrastLow, u.adaptation.contrastHigh, stats.g);
        return float4(dark, structure, saturate(max(bright, white)), 1.0);
    }
    if (mode == 2) {
        return float4(featureTexture.sample(linearSampler, in.uv).aaa, 1.0);
    }
    float3 bloomRGB = bloom0.sample(linearSampler, in.uv).rgb * u.bloomWeight0
        + bloom1.sample(linearSampler, in.uv).rgb * u.bloomWeight1
        + bloom2.sample(linearSampler, in.uv).rgb * u.bloomWeight2;
    if (mode == 3) {
        float l = dot(1.0 - exp(-bloomRGB * max(u.bloomStrength, 0.0)), kLumaRec709);
        return float4(l, l, l, 1.0);
    }
    if (mode == 4) {
        float3 light = featureTexture.sample(linearSampler, in.uv).rgb
            + bloomRGB * u.bloomStrength;
        float3 tone = 1.0 - exp(-max(light, 0.0));
        return float4(pulseEdgeLinearToSRGB(tone), 1.0);
    }
    float m = saturate(motionMask.sample(linearSampler, in.uv).r);
    return float4(m, m, m, 1.0);
}
