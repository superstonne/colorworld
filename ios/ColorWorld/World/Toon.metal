#include "ToonShared.h"

// 奶白黏土（第 3 版）：孩子的画（贴图）× 暖色的太阳、偏蓝紫的背光面、树荫和缝隙里的暗，远处化进空气里。
// 颜色全程按 sRGB 数值算，和试玩版一致，最后才换成线性。描边由模型里的反向外壳（ink 材质）负责。
[[visible]]
void toonSurface(realitykit::surface_parameters params)
{
    float3 seen = toonLight(params, toonPaper(params), 0.0), at = params.geometry().world_position();
    if (at.y > -100.0) { seen = toonHour(params.textures().emissive_color(), seen, at, toonOwn(params)); }
    toonOutput(params, seen);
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
