#ifndef COAT_SHARED
#define COAT_SHARED
#include "ToonShared.h"

// 动物的毛和眼珠。模型里贴图坐标的小数部分是「在涂色纸上哪里」，整数部分带着画法要的数，见 ios/tools/fur.py 的开头。
// 顶点着色（Toon.metal 的 furGeometry、eyeGeometry）把两样拆开：小数写回 uv0，整数的放在 custom_attribute。
// 和电脑上看样子用的 playground/tools/fur-page.js 是同一套算式。

/// 一根毛：根部颜色深一点，尖上亮一点，每根深浅不一样。颜色还是她涂的。
/// custom_attribute 的 x 是多亮（根 0、尖 1），y 是第几种深浅（0 到 7）；8 是胡子，9 是闭着的眼睛那条弯线。
static float3 furSeen(realitykit::surface_parameters params, float3 seen)
{
    float2 tip = params.geometry().custom_attribute().xy;
    seen *= mix(0.80, 1.05, tip.x) * (0.95 + 0.1 * tip.y / 7.0);
    seen = mix(seen, float3(1.0), 0.05 * tip.x);
    if (tip.y > 7.5) { seen = tip.y > 8.5 ? float3(0.16, 0.12, 0.13) : float3(1.0, 0.98, 0.95); }
    return seen;
}

/// 眼珠：棕色的虹膜、黑瞳孔、映着天的两个亮点。她在眼睛上画过的颜色也要看得见。
/// custom_attribute 的 xy 是在眼珠上哪里（-1 到 1），zw 是眼睛在纸上半宽、半高。own 是纸上这一点的颜色（sRGB）。
static float3 eyeSeen(realitykit::surface_parameters params, float3 own)
{
    float4 ball = params.geometry().custom_attribute();
    float2 b = ball.xy, uv = params.geometry().uv0(), paper = float2(uv.x, 1.0 - uv.y);
    float2 mid = paper - float2(b.x, -b.y) * ball.zw;
    float3 iris = float3(0.30, 0.17, 0.09), n = normalize(params.geometry().normal()), v = normalize(params.geometry().view_direction()), r = reflect(-v, n);
    float d = length(b), a = atan2(b.y, b.x), open = smoothstep(0.47, 0.58, d);
    // open 是 0 在瞳孔里，1 在虹膜上
    float3 c = iris * mix(0.5, 1.7, 1.0 - smoothstep(-0.8, 0.7, b.y)) * (0.9 + 0.1 * sin(a * 34.0) * smoothstep(0.3, 0.7, d));
    c = mix(c, iris * 0.18, smoothstep(0.74, 0.97, d));
    c = mix(float3(0.035, 0.028, 0.035), c, open);
    // 眼睛上的颜色和旁边一圈不一样，才是她特意画的；整只涂成一个颜色时，眼睛还是眼睛
    float hue = max(own.r, max(own.g, own.b)) - min(own.r, min(own.g, own.b)), other = 0.0;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    for (int i = 0; i < 6; i++) {
        float t = float(i) * 1.0472;
        float3 near = float3(params.textures().base_color().sample(s, mid + float2(cos(t), sin(t)) * ball.zw * 1.35, level(0.0)).rgb);
        other += step(0.12, distance(own, pow(max(near, 0.0), 1.0 / 2.2)));
    }
    c = mix(c, own * mix(0.45, 1.0, open), 0.9 * smoothstep(0.12, 0.3, hue) * step(3.5, other));
    c += float3(0.55, 0.75, 1.0) * smoothstep(0.1, 0.95, r.y) * 0.16 + float3(0.5) * pow(1.0 - saturate(dot(n, v)), 4.0) * 0.35;
    c = mix(c, float3(1.0), 1.0 - smoothstep(0.20, 0.27, length((b - float2(0.3, 0.42)) / float2(1.0, 1.1))));
    c = mix(c, float3(1.0), 0.75 * (1.0 - smoothstep(0.08, 0.13, length(b - float2(-0.34, -0.42)))));
    return c;
}

#endif
