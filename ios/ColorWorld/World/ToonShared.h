#ifndef TOON_SHARED
#define TOON_SHARED
#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;
#include "HourMath.h"
#include "RippleMath.h"

// 奶白黏土着色的几步，Toon.metal 和 Lush.metal 共用。

// 查提前算好的光（LightVolume.swift）：x 是晒不晒得到太阳，y 是看得到多少天。
// 岛上空切成 120×56×120 格，56 层铺成 8 列 7 行。和 playground/src/toon.js 的 stored 是同一段。
static float2 stored(texture2d<half> volume, float3 p)
{
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    float3 res = float3(120.0, 56.0, 120.0);
    float2 tiles = float2(8.0, 7.0);
    float3 q = (p - float3(-7.5, -1.0, -7.5)) / float3(15.0, 7.0, 15.0) * res;
    if (any(q < 0.0) || any(q > res)) { return float2(1.0); }
    float2 cell = clamp(q.xz, float2(0.5), res.xz - 0.5);
    float y = clamp(q.y - 0.5, 0.0, res.y - 1.0), low = floor(y), high = min(low + 1.0, res.y - 1.0);
    float2 a = float2(volume.sample(s, (float2(fmod(low, tiles.x), floor(low / tiles.x)) * res.xz + cell) / (tiles * res.xz), level(0.0)).rg);
    float2 b = float2(volume.sample(s, (float2(fmod(high, tiles.x), floor(high / tiles.x)) * res.xz + cell) / (tiles * res.xz), level(0.0)).rg);
    return mix(a, b, y - low);
}

/// 现在几点：光照图的蓝是白天有多亮（1 白天、0 夜里），透明是 1 减晚霞几成。整张图都一样，查一点就够（DayLight.swift 填的）。
/// own：自己发光几成，夜里不变暗（Toon.glowOwn 给月亮、星星做的记号）。画板的小预览不能调这个，那里永远是白天。
static float3 toonHour(texture2d<half> volume, float3 seen, float3 at, float own)
{
    constexpr sampler s(filter::nearest);
    float4 now = float4(volume.sample(s, float2(0.5), level(0.0)));
    return hourSeen(seen, at, 1.0 - now.b, 1.0 - now.a, own);
}
/// 记号：绿的是自己发光；白的（远处化进空气里）和黑的（不化）都不是。
static float toonOwn(realitykit::surface_parameters params)
{
    float3 mark = float3(params.material_constants().emissive_color());
    return step(0.5, mark.g - mark.r);
}

/// 孩子那张纸上这一点的颜色，还没换算。
static half3 toonSheet(realitykit::surface_parameters params, texture2d<half> sheet)
{
    // 斜着看的草地、小路、屋顶不糊成一片，和试玩版 paper.js 的 anisotropy 一样
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge, max_anisotropy(4));
    float2 uv = params.geometry().uv0();
    uv.y = 1.0 - uv.y;
    return sheet.sample(s, uv).rgb;
}

// 换画：旧的那张放在 clearcoat 贴图里，specular 的 scale 是记号（Lush.swift 的 keepOld、blend 填的）：
//   0 平常，没有旧画；0 到 0.5 是旧画整张还剩几成的一半；1 是新画正从她下笔的地方一圈圈晕开。
/// uv 是纸上哪里（从左上角数），ripple 是中心和走到第几步。now 和 old 是从贴图读出来的颜色。
static half3 toonMelt(half3 now, half3 old, float told, float2 uv, float3 ripple)
{
    if (told <= 0.75) { return mix(now, old, half(min(told * 2.0, 1.0))); }
    float share = rippleShare(uv, ripple);
    // 半透的那一圈按画纸上的数值混，和直接画在纸上一样
    float3 a = pow(max(float3(old), 0.0), 1.0 / 2.2), b = pow(max(float3(now), 0.0), 1.0 / 2.2);
    return half3(pow(mix(a, b, share), 2.2));
}
static half3 toonMelt(realitykit::surface_parameters params, float3 ripple)
{
    half3 now = toonSheet(params, params.textures().base_color());
    float told = params.material_constants().specular_scale();
    if (told <= 0.0) { return now; }
    float2 uv = params.geometry().uv0();
    return toonMelt(now, toonSheet(params, params.textures().clearcoat()), told, float2(uv.x, 1.0 - uv.y), ripple);
}

/// 第一步：贴图上的颜色（sRGB），没涂的褪成奶白。base 是 toonSheet 取的。
static float3 toonPaper(realitykit::surface_parameters params, half3 base)
{
    base *= half3(params.material_constants().base_color_tint());
    float3 seen = pow(max(float3(base), 0.0), 1.0 / 2.2);
    float3 at = params.geometry().world_position();

    // 还没涂的：白纸换成奶白的底色，墨线跟着变浅。xyz 是底色（sRGB），w 是褪掉几成颜色，0 就是原色
    float4 quiet = params.uniforms().custom_parameter();
    if (quiet.w > 0.0) {
        float grey = dot(seen, float3(0.299, 0.587, 0.114));
        // 旁边涂好的东西把颜色染过来一点（贴图是预乘的，15 米见方，中心在原点）；树和房子只染到根，岛外不染
        float2 spot = at.xz / 15.0 + 0.5;
        constexpr sampler field(filter::linear, address::clamp_to_edge);
        float4 wash = float4(params.textures().custom().sample(field, spot));
        wash *= 0.62 * (1.0 - smoothstep(0.25, 1.3, at.y)) * step(-0.4, at.y) * step(abs(spot.x - 0.5), 0.5) * step(abs(spot.y - 0.5), 0.5);
        float3 tone = quiet.xyz * (1.0 - wash.a) + mix(wash.rgb, float3(wash.a), 0.4);
        seen = mix(seen, mix(tone * 0.72, tone, grey), saturate(quiet.w));
    }
    return seen;
}

static float3 toonPaper(realitykit::surface_parameters params) { return toonPaper(params, toonSheet(params, params.textures().base_color())); }

/// 第二步的后半：lit 是晒到几成太阳，hollow 是缝隙里的暗要乘的颜色。
static float3 toonShade(realitykit::surface_parameters params, float3 seen, float glint, float lit, float3 hollow)
{
    float3 at = params.geometry().world_position();
    float4 quiet = params.uniforms().custom_parameter();
    float3 n = normalize(params.geometry().normal());
    float3 v = normalize(params.geometry().view_direction());
    float3 l = normalize(float3(-0.62, 0.8, 0.42));
    // 画板的小预览在很远的下方，那里到处都亮
    bool isStage = at.y < -100.0;
    float3 plain = seen;
    float up = n.y * 0.5 + 0.5;
    float sun = smoothstep(-0.15, 0.75, dot(n, l)) * lit;
    float3 shade = mix(mix(float3(0.74, 0.70, 0.78), float3(0.83, 0.835, 0.92), up), float3(1.045, 1.02, 0.98), sun);
    shade += 0.12 * up * pow(1.0 - saturate(dot(n, v)), 3.0);
    shade += glint;
    seen *= shade * hollow;

    // 远处和岛底下的云慢慢化进空气里，近景才跳得出来；涂好的只化一点，孩子的颜色不发白
    float mist = isStage ? 0.0 : saturate(float(params.material_constants().emissive_color().r));
    float far = max(smoothstep(8.0, 17.0, length(at.xz)) * 0.3, (1.0 - smoothstep(-3.2, -0.5, at.y)) * 0.7);
    seen = mix(seen, float3(0.80, 0.87, 0.97), far * mist * mix(0.25, 1.0, saturate(quiet.w)));
    // 天空球（60 米远，别的东西都在 25 米以内）不是黏土：她涂的颜色原样发亮，不分向光背光，不然背光那边又暗又紫。
    // 没涂的（褪掉六成颜色）和以前一样
    float sky = isStage || length(at) < 45.0 ? 0.0 : 1.0 - saturate(quiet.w / 0.6);
    return mix(seen, plain, sky);
}

/// 从提前算好的光里查出 toonShade 要的两样。
static float toonLit(float2 light) { return smoothstep(0.08, 0.92, light.x); }
static float3 toonHollow(float2 light) { return mix(float3(0.62, 0.56, 0.68), float3(1.0), smoothstep(0.05, 0.72, light.y)); }

/// 第二步：打光、化进空气里。glint 是额外的闪光（水面用），平常是 0。
static float3 toonLight(realitykit::surface_parameters params, float3 seen, float glint)
{
    float3 at = params.geometry().world_position(), n = normalize(params.geometry().normal());
    float2 light = at.y < -100.0 ? float2(1.0) : stored(params.textures().emissive_color(), at + n * 0.14);
    return toonShade(params, seen, glint, toonLit(light), toonHollow(light));
}

/// 最后一步：交给 RealityKit。
static void toonOutput(realitykit::surface_parameters params, float3 seen)
{
    // RealityView 的曝光会把发光色整体压暗（实测白纸只剩 sRGB 214/255，约线性 0.67），这里补回来，白纸才是白的
    half3 color = half3(pow(max(seen, 0.0), 2.2)) * half(1.49);
    params.surface().set_base_color(half3(0.0));
    params.surface().set_emissive_color(color);
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}

// 描边外壳：镜头凑近时往里收，线在屏幕上不会越来越粗。只收不放，远看和原来一样。
// 外壳每个点的 uv0.x 是它沿法线的反方向外扩了多少米（外壳的法线朝里，所以加上法线就是往里收）；
// 细线条（法线朝外的小管子）写负的半径；0 表示不动。
static float3 inkShrink(realitykit::geometry_parameters params)
{
    float width = params.geometry().uv0().x;
    if (abs(width) < 1e-5) { return float3(0.0); }
    float3 normal = params.geometry().normal();
    float size = length(normal);
    if (size < 1e-4) { return float3(0.0); }
    float4x4 toView = params.uniforms().model_to_view();
    // 苹果文档的例子写的是「向量 × 矩阵」，和 Metal 平常的「矩阵 × 向量」相反。
    // 仿射矩阵的平移只会在最后一列或最后一行：在最后一行就先转置，两种排法都算得对
    if (any(float3(toView[0].w, toView[1].w, toView[2].w) != 0.0)) { toView = transpose(toView); }
    float3 view = (toView * float4(params.geometry().model_position(), 1.0)).xyz;
    // 模型有缩放时（例如大鸟小鸟），外扩的宽度跟着缩放
    float scale = max(length(toView[0].xyz), 1e-4);
    float world = abs(width) * scale;
    float wanted = params.uniforms().custom_parameter().x * max(-view.z, 0.0);
    float shrink = 1.0 - clamp(wanted / world, -0.5, 1.0);      // 负的是要收没的线：缩到表面里面去
    return normal / size * width * shrink;
}

#endif
