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

    // 还没涂的背景：白纸换成淡灰的底色，墨线跟着变浅。xyz 是底色（sRGB），w 是褪掉几成颜色，0 就是原色
    float4 quiet = params.uniforms().custom_parameter();
    if (quiet.w > 0.0) {
        float3 seen = pow(max(float3(base), 0.0), 1.0 / 2.2);
        float grey = dot(seen, float3(0.299, 0.587, 0.114));
        // 旁边涂好的东西把颜色染过来一点（贴图是预乘的，15 米见方，中心在原点）；树和房子只染到根，岛外不染
        float3 at = params.geometry().world_position();
        float2 spot = at.xz / 15.0 + 0.5;
        constexpr sampler field(filter::linear, address::clamp_to_edge);
        float4 wash = float4(params.textures().custom().sample(field, spot));
        wash *= 0.62 * (1.0 - smoothstep(0.25, 1.3, at.y)) * step(-0.4, at.y) * step(abs(spot.x - 0.5), 0.5) * step(abs(spot.y - 0.5), 0.5);
        float3 tone = quiet.xyz * (1.0 - wash.a) + mix(wash.rgb, float3(wash.a), 0.4);
        seen = mix(seen, mix(tone * 0.66, tone, grey), saturate(quiet.w));
        base = half3(pow(seen, 2.2));
    }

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
    float3 ink = mix(float3(0.033, 0.027, 0.047), float3(0.214, 0.214, 0.296), soft);
    params.surface().set_emissive_color(half3(ink) * half(1.49));
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}
