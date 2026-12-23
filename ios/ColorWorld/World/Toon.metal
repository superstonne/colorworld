#include <metal_stdlib>
#include <RealityKit/RealityKit.h>
using namespace metal;

// 卡通着色（第 2 版，白纸画风）：孩子的画（贴图）× 很浅的冷灰明暗，边缘稍暗一点。
// 不加暖色、不在边缘压黑：描边由模型里的反向外壳（ink 材质）负责。和 Blender 预览是同一条公式。
// 不受场景灯光影响，任何角度看都一样干净。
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

    float h = dot(n, l) * 0.5 + 0.5;
    float3 shade = mix(float3(0.76, 0.78, 0.86), float3(1.0), smoothstep(0.10, 0.80, h));
    shade *= 1.0 - 0.13 * pow(1.0 - saturate(dot(n, v)), 2.2);
    half3 color = base * half3(shade);
    // RealityView 的曝光会把发光色整体压暗（实测白纸只剩 sRGB 214/255，约线性 0.67），这里补回来，白纸才是白的
    color *= half(1.49);

    params.surface().set_base_color(half3(0.0));
    params.surface().set_emissive_color(color);
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}
