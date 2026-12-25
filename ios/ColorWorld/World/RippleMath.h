// 颜色从她下笔的地方一圈圈晕开：纸上每一点，新画占几成。新旧两张画都在显卡里，中间只改「走到第几步」这一个数。
// 和 HourMath.h 一样，只用 Metal 和 GLSL 都认得的写法，浏览器里能原样跑；Ripple.swift 里有同样的一份，改了要一起改。
#ifndef RIPPLE_MATH
#define RIPPLE_MATH

/// 第 n 步（1 到 9）的圈有多大，1 是到最远的那个纸角。开头快，后来慢。
static float rippleReach(float n) { float left = 1.0 - n / 10.0; return 1.0 - left * left; }

/// 第 n 步画完时，离中心 d 的地方还剩几成旧画。外面淡淡的一圈先到，每一步盖上去 45%，圈里全是新的。
static float rippleLeft(float d, float n)
{
    if (n < 0.5) { return 1.0; }
    if (n > 9.5) { return 0.0; }
    float left = 1.0 - smoothstep(-0.0015, 0.0015, rippleReach(n) - d);
    for (int k = 1; k < 10; k++) {
        float ring = smoothstep(-0.0015, 0.0015, rippleReach(float(k)) * 1.1 - d);
        left *= 1.0 - 0.45 * ring * step(float(k), n + 0.5);
    }
    return left;
}

/// at 是纸上哪里（0 到 1，从左上角数），told 的 xy 是中心，z 是走到第几步（0 到 10，中间的小数是两步之间）。返回新画占几成。
static float rippleShare(float2 at, float3 told)
{
    float2 page = float2(4.0, 3.0), c = told.xy;
    float far = length(max(c, 1.0 - c) * page), d = length((at - c) * page) / far;
    float n = floor(told.z), k = told.z - n;
    return 1.0 - mix(rippleLeft(d, n), rippleLeft(d, n + 1.0), k * k * (3.0 - 2.0 * k));
}

#endif
