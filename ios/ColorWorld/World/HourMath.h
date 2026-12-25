// 白天、晚霞、夜里，看到的颜色怎么变（几点由 DayLight.swift 算，存在光照图的蓝和透明两格里，见 ToonShared.h 的 toonHour）。
// 和 LushMath.h 一样，只用 Metal 和 GLSL 都认得的写法，浏览器里能原样画出来看。颜色都是 sRGB 数值。
// 孩子的颜色最要紧：整体变暗、偏一点蓝，不换色相，红的夜里还是红的；没涂的白纸多暗一点，她涂过的就更显眼。
#ifndef HOUR_MATH
#define HOUR_MATH

/// night 夜里几成，glow 晚霞几成，own 自己会发光几成（月亮、星星）。白天（两个都是 0）原样返回。
static float3 hourSeen(float3 seen, float3 at, float night, float glow, float own)
{
    float far = length(at), high = at.y / max(far, 0.001);
    float sky = step(45.0, far);                               // 天空球在 60 米远，别的都在 25 米以内
    float white = smoothstep(0.55, 0.95, min(seen.r, min(seen.g, seen.b)));

    // 晚霞：东西只暖一点；天空近地平线是桃色，往上是淡紫，她涂的天空还看得出来
    float up = smoothstep(-0.35, 0.15, high);
    float3 dusk = seen * mix(float3(1.05, 0.93, 0.85), float3(1.0, 0.92, 0.94), sky);
    dusk = mix(dusk, mix(float3(1.0, 0.76, 0.60), float3(0.86, 0.72, 0.95), up), sky * mix(0.72, 0.52, up));
    float3 c = mix(seen, dusk, glow);

    float3 dim = mix(float3(0.66, 0.70, 0.93), float3(0.46, 0.52, 0.78), white);
    dim = mix(dim, mix(float3(0.38, 0.42, 0.66), float3(0.18, 0.22, 0.46), smoothstep(-0.35, 0.4, high)), sky);
    c = mix(c, c * dim, night);
    return mix(c, seen, own);
}

#endif
