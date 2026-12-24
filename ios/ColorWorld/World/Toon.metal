#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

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

// 奶白黏土（第 3 版）：孩子的画（贴图）× 暖色的太阳、偏蓝紫的背光面、树荫和缝隙里的暗，远处化进空气里。
// 颜色全程按 sRGB 数值算，和试玩版一致，最后才换成线性。描边由模型里的反向外壳（ink 材质）负责。
[[visible]]
void toonSurface(realitykit::surface_parameters params)
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 uv = params.geometry().uv0();
    uv.y = 1.0 - uv.y;
    half3 base = params.textures().base_color().sample(s, uv).rgb;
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

    float3 n = normalize(params.geometry().normal());
    float3 v = normalize(params.geometry().view_direction());
    float3 l = normalize(float3(-0.62, 0.8, 0.42));
    // 画板的小预览在很远的下方，那里到处都亮
    bool isStage = at.y < -100.0;
    float2 light = isStage ? float2(1.0) : stored(params.textures().emissive_color(), at + n * 0.14);
    float up = n.y * 0.5 + 0.5;
    float sun = smoothstep(-0.15, 0.75, dot(n, l)) * smoothstep(0.08, 0.92, light.x);
    float3 shade = mix(mix(float3(0.74, 0.70, 0.78), float3(0.83, 0.835, 0.92), up), float3(1.045, 1.02, 0.98), sun);
    shade += 0.12 * up * pow(1.0 - saturate(dot(n, v)), 3.0);
    seen *= shade * mix(float3(0.62, 0.56, 0.68), float3(1.0), smoothstep(0.05, 0.72, light.y));

    // 远处和岛底下的云慢慢化进空气里，近景才跳得出来；涂好的只化一点，孩子的颜色不发白
    float mist = isStage ? 0.0 : saturate(float(params.material_constants().emissive_color().r));
    float far = max(smoothstep(8.0, 17.0, length(at.xz)) * 0.3, (1.0 - smoothstep(-3.2, -0.5, at.y)) * 0.7);
    seen = mix(seen, float3(0.80, 0.87, 0.97), far * mist * mix(0.25, 1.0, saturate(quiet.w)));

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
[[visible]]
void inkGeometry(realitykit::geometry_parameters params)
{
    float width = params.geometry().uv0().x;
    if (abs(width) < 1e-5) { return; }
    float3 normal = params.geometry().normal();
    float size = length(normal);
    if (size < 1e-4) { return; }
    float4x4 toView = params.uniforms().model_to_view();
    // 苹果文档的例子写的是「向量 × 矩阵」，和 Metal 平常的「矩阵 × 向量」相反。
    // 仿射矩阵的平移只会在最后一列或最后一行：在最后一行就先转置，两种排法都算得对
    if (any(float3(toView[0].w, toView[1].w, toView[2].w) != 0.0)) { toView = transpose(toView); }
    float3 view = (toView * float4(params.geometry().model_position(), 1.0)).xyz;
    // 模型有缩放时（例如大鸟小鸟），外扩的宽度跟着缩放
    float scale = max(length(toView[0].xyz), 1e-4);
    float world = abs(width) * scale;
    float wanted = params.uniforms().custom_parameter().x * max(-view.z, 0.0);
    float shrink = 1.0 - saturate(wanted / world);
    params.geometry().set_model_position_offset(normal / size * width * shrink);
}

// 描边的颜色：醒目的是深紫灰，没涂的背景是浅灰（都是线性值），补上和卡通着色相同的曝光。
[[visible]]
void inkSurface(realitykit::surface_parameters params)
{
    params.surface().set_base_color(half3(0.0));
    float soft = saturate(params.uniforms().custom_parameter().y);
    float3 ink = mix(float3(0.087, 0.052, 0.066), float3(0.471, 0.414, 0.375), soft);
    params.surface().set_emissive_color(half3(ink) * half(1.49));
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}
