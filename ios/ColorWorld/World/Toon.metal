#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

// 卡通着色：孩子的画（贴图）+ 三层分明的明暗 + 轮廓处加深成描边 + 一点轮廓光。
// 和 Blender 审稿图的 A 画风一致：暖色主光从左上前方来。不受场景灯光影响，任何角度看都一样干净。
[[visible]]
void toonSurface(realitykit::surface_parameters params)
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    float2 uv = params.geometry().uv0();
    uv.y = 1.0 - uv.y;
    half3 base = params.textures().base_color().sample(s, uv).rgb;
    base *= half3(params.material_constants().base_color_tint());

    float3 n = normalize(params.geometry().normal());
    float3 v = normalize(params.geometry().view_direction());
    float3 l = normalize(float3(-0.45, 0.82, 0.55));

    float d = dot(n, l);
    // 三层明暗：亮面、过渡、暗面，边界稍微柔一点，不出锯齿
    float lit = mix(0.80, 1.0, smoothstep(0.25, 0.32, d));
    lit = mix(0.64, lit, smoothstep(-0.18, -0.10, d));

    float facing = saturate(dot(n, v));
    float rim = pow(1.0 - facing, 3.0) * 0.10;
    float edge = smoothstep(0.80, 0.93, 1.0 - facing);

    half3 warm = half3(1.0, 0.97, 0.92);
    half3 color = base * half(lit) * warm + half(rim);
    color = mix(color, half3(0.11, 0.11, 0.12), half(edge * 0.9));

    params.surface().set_base_color(half3(0.0));
    params.surface().set_emissive_color(color);
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}
