#include "ToonShared.h"

// 奶白黏土（第 3 版）：孩子的画（贴图）× 暖色的太阳、偏蓝紫的背光面、树荫和缝隙里的暗，远处化进空气里。
// 颜色全程按 sRGB 数值算，和试玩版一致，最后才换成线性。描边由模型里的反向外壳（ink 材质）负责。
// 晕开时中心在 roughness、metallic 的 scale 里，走到第几步（÷ 10）在 clearcoat 的 scale 里；平常这三个不用。
[[visible]]
void toonSurface(realitykit::surface_parameters params)
{
    float3 ripple = float3(params.material_constants().roughness_scale(), params.material_constants().metallic_scale(), params.material_constants().clearcoat_scale() * 10.0);
    float3 seen = toonLight(params, toonPaper(params, toonMelt(params, ripple)), 0.0), at = params.geometry().world_position();
    if (at.y > -100.0) { seen = toonHour(params.textures().emissive_color(), seen, at, toonOwn(params)); }
    toonOutput(params, seen);
}

/// 描边外壳按距离收细，见 ToonShared.h 的 inkShrink。
[[visible]]
void inkGeometry(realitykit::geometry_parameters params)
{
    params.geometry().set_model_position_offset(inkShrink(params));
}

// 描边的颜色：醒目的是深紫灰，没涂的背景是浅灰（都是线性值），补上和卡通着色相同的曝光。
[[visible]]
void inkSurface(realitykit::surface_parameters params)
{
    params.surface().set_base_color(half3(0.0));
    float soft = saturate(params.uniforms().custom_parameter().y);
    float3 ink = mix(float3(0.087, 0.052, 0.066), float3(0.471, 0.414, 0.375), soft);
    // 新画面里涂好的东西：线细一点、暖一点。这三个数是 sRGB (0.36, 0.25, 0.23) 经过 LushMath.h 的 lushSend 算出来的
    ink = mix(ink * 1.49, float3(0.136, 0.082, 0.070), saturate(params.uniforms().custom_parameter().z));
    // 夜里线也跟着暗，不然浅灰的线会亮过它描的东西。这里的 ink 是线性值，先换成 sRGB 再算
    float3 at = params.geometry().world_position();
    if (at.y > -100.0) {
        float3 seen = pow(max(ink, 0.0), 1.0 / 2.2);
        ink = pow(max(toonHour(params.textures().emissive_color(), seen, at, 0.0), 0.0), 2.2);
    }
    params.surface().set_emissive_color(half3(ink));
    params.surface().set_roughness(1.0);
    params.surface().set_metallic(0.0);
}
