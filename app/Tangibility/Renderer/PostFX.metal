#include <metal_stdlib>
using namespace metal;

struct Params {
    float4 hazeDensity;   // xyz haze colour, w fog density
    float4 misc;          // x bloom strength, y threshold, z proj[2][2], w proj[3][2]
    float4 misc2;         // x time, y vignette, z saturation, w direction (0 = horizontal, 1 = vertical)
};

constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
constexpr sampler nearestClamp(coord::normalized, address::clamp_to_edge, filter::nearest);

// Quarter-resolution bright pass: four bilinear taps = a 4x4 box, soft threshold.
kernel void bright_down(texture2d<float> src [[texture(0)]],
                        texture2d<float, access::write> dst [[texture(1)]],
                        constant Params &p [[buffer(0)]],
                        uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float2 o = 1.0 / float2(src.get_width(), src.get_height());
    float3 c = 0;
    for (int y = -1; y <= 1; y += 2)
        for (int x = -1; x <= 1; x += 2)
            c += src.sample(linearClamp, uv + float2(x, y) * o).rgb;
    c *= 0.25;
    float m = max(c.r, max(c.g, c.b));
    float k = smoothstep(p.misc.y, p.misc.y + 0.2, m);
    dst.write(float4(c * k, 1), gid);
}

kernel void down2(texture2d<float> src [[texture(0)]],
                  texture2d<float, access::write> dst [[texture(1)]],
                  uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float2 o = 1.0 / float2(src.get_width(), src.get_height());
    float3 c = 0;
    for (int y = -1; y <= 1; y += 2)
        for (int x = -1; x <= 1; x += 2)
            c += src.sample(linearClamp, uv + float2(x, y) * o).rgb;
    dst.write(float4(c * 0.25, 1), gid);
}

// 9-tap gaussian (linear-sampled), direction chosen in params.
kernel void blur(texture2d<float> src [[texture(0)]],
                 texture2d<float, access::write> dst [[texture(1)]],
                 constant Params &p [[buffer(0)]],
                 uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float2 px = 1.0 / float2(src.get_width(), src.get_height());
    float2 dir = p.misc2.w < 0.5 ? float2(px.x, 0) : float2(0, px.y);
    const float off[3] = {0.0, 1.3846153846, 3.2307692308};
    const float w[3] = {0.2270270270, 0.3162162162, 0.0702702703};
    float3 c = src.sample(linearClamp, uv).rgb * w[0];
    for (int i = 1; i < 3; i++) {
        c += src.sample(linearClamp, uv + dir * off[i] * 1.6).rgb * w[i];
        c += src.sample(linearClamp, uv - dir * off[i] * 1.6).rgb * w[i];
    }
    dst.write(float4(c, 1), gid);
}

kernel void composite(texture2d<float> src [[texture(0)]],
                      texture2d<float> depth [[texture(1)]],
                      texture2d<float> bloomA [[texture(2)]],
                      texture2d<float> bloomB [[texture(3)]],
                      texture2d<float, access::write> dst [[texture(4)]],
                      constant Params &p [[buffer(0)]],
                      uint2 gid [[thread_position_in_grid]]) {
    if (gid.x >= dst.get_width() || gid.y >= dst.get_height()) return;
    float2 uv = (float2(gid) + 0.5) / float2(dst.get_width(), dst.get_height());
    float3 c = src.sample(nearestClamp, uv).rgb;

    // aerial haze from depth (works for standard and reversed-Z projections)
    float d = depth.sample(nearestClamp, uv).r;
    float dist = -p.misc.w / (d + p.misc.z);
    if (dist > 0.1 && dist < 3000.0) {
        float f = 1.0 - exp(-dist * p.hazeDensity.w);
        c = mix(c, p.hazeDensity.xyz, clamp(f, 0.0, 0.85));
    }

    float3 bloom = bloomA.sample(linearClamp, uv).rgb * 0.85 + bloomB.sample(linearClamp, uv).rgb * 1.1;
    c += bloom * p.misc.x;

    // grade: gentle saturation lift and vignette
    float l = dot(c, float3(0.2126, 0.7152, 0.0722));
    c = mix(float3(l), c, p.misc2.z);
    float2 q = uv - 0.5;
    c *= 1.0 - p.misc2.y * dot(q, q) * 1.6;
    dst.write(float4(c, 1), gid);
}
