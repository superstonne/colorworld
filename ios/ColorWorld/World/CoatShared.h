#ifndef COAT_SHARED
#define COAT_SHARED
#include "ToonShared.h"

// 动物的毛、皮肤和眼珠。模型里贴图坐标的小数部分是「在涂色纸上哪里」，整数部分带着画法要的数，见 ios/tools/fur.py 的开头。
// 顶点着色（Toon.metal 的 furGeometry、peltGeometry、eyeGeometry）把两样拆开：小数写回 uv0，整数的放在 custom_attribute。
// 和电脑上看样子用的 playground/tools/fur-page.js 是同一套算式，两边要一起改。
//
// 毛的 custom_attribute：x 是在这片毛上的左右，y 是从根到梢（都是 0 到 1），z 是哪一种，w 是耳朵（1）加 2 × 穿着哪几类衣服时要藏起来。
// z：0–31 是毛片的随机数，32 胡须，64 闭着的眼睛那条线，96 鼻头，128 嘴（这时 x 是离嘴边多远，y 是在嘴里多高）。

static float3 coatSun() { return normalize(float3(-0.62, 0.8, 0.42)); }

static float furHash(float2 p) { return fract(sin(dot(p, float2(12.9898, 78.233))) * 43758.5453); }

/// 一片毛上画着十四根细毛。x 是这一点露不露出来（0 要镂空），y 是这根毛的深浅。
static float2 furStrand(float2 tip, float seed)
{
    float x = tip.x * 14.0, id = floor(clamp(x, 0.0, 13.99)), f = x - id - 0.5, wide = fwidth(x), fine = 1.0 - smoothstep(0.45, 1.3, wide);
    float a = furHash(float2(id, seed)), b = furHash(float2(seed, id + 9.0)), edge = tip.x * 2.0 - 1.0, bow = edge * edge;
    // 每根从哪里露出来、到哪里为止都不一样，两边的短：看不出一片一片的方块
    float from = 0.30 * b + 0.22 * bow, to = (0.60 + 0.40 * a) * (1.0 - 0.35 * bow), t = clamp((tip.y - from) / (to - from), -1.0, 2.0);
    float across = 0.62 * min(1.0, 0.25 + t * 5.0) * (1.0 - t * t * t) + wide * 0.10;
    return float2(step(abs(f), across) * step(0.0, t) * step(t, 1.0), ((b - 0.5) * 0.9 + (0.10 - f * f) * 0.8) * fine);
}

/// 毛的颜色：根部深一点、更浓一点，梢上亮；颜色还是她涂的。皮肤按靠近毛根的地方算，露出来的不会成一个个斑点。
static float3 furTone(float3 c, float along, float strand, float seed)
{
    float deep = 1.0 - smoothstep(0.1, 0.85, along);
    c *= mix(float3(1.0), mix(float3(0.86, 0.84, 0.87), c, 0.3), deep * 0.5);
    return c * (1.0 + 0.13 * strand + 0.05 * (seed / 31.0 - 0.5)) * mix(0.98, 1.04, along);
}

/// 嘴里：上面被上嘴唇挡着，最深；越往下越透出肉色。舌头是圆的，前面亮。
static float3 furMouth(float3 c, float deep, float high, float3 n, float3 v)
{
    float ink = (1.0 - smoothstep(0.3, 0.55, dot(c, float3(0.299, 0.587, 0.114)))) * smoothstep(0.0, 0.05, deep), red = smoothstep(0.25, 0.42, c.r - max(c.g, c.b)) * smoothstep(0.1, 0.4, deep);
    float3 hollow = mix(float3(0.50, 0.15, 0.17), float3(0.09, 0.03, 0.055), smoothstep(0.08, 0.62, high)) * mix(0.55, 1.0, smoothstep(0.0, 0.35, deep));
    float3 tongue = float3(0.95, 0.45, 0.46) * mix(0.72, 1.08, saturate(dot(n, normalize(v + float3(0.0, 0.7, 0.0))))) * mix(1.05, 0.62, smoothstep(0.25, 0.62, high));
    tongue += float3(0.35) * pow(max(dot(n, normalize(coatSun() + v * 1.6)), 0.0), 40.0);
    return mix(mix(c, hollow, ink), tongue, red);
}

/// 打光以前的颜色。strand 是 furStrand 的 y。
static float3 furSeen(realitykit::surface_parameters params, float3 seen, float4 tip, float strand)
{
    if (tip.z < 31.5) { return furTone(seen, tip.y, strand, tip.z); }
    if (tip.z < 63.5) { return float3(1.0, 0.98, 0.95); }
    if (tip.z < 95.5) { return float3(0.16, 0.12, 0.13); }
    if (tip.z < 127.5) { return seen; }
    return furMouth(seen, tip.x, tip.y, normalize(params.geometry().normal()), normalize(params.geometry().view_direction()));
}

/// 打光以后再加的：毛边透光，朝着太阳的那边更亮更暖，耳朵薄，光能透过来一点；鼻头是湿的，有一小块亮。
/// own 是打光以前的颜色，lit 是打过光的。
static float3 furLit(realitykit::surface_parameters params, float3 lit, float3 own, float4 tip)
{
    float3 n = normalize(params.geometry().normal()), v = normalize(params.geometry().view_direction()), l = coatSun();
    if (tip.z < 31.5) {
        float rim = pow(1.0 - saturate(dot(n, v)), 2.6), sun = saturate(dot(n, l) * 0.6 + 0.45);
        lit += (own * 0.8 + 0.2) * float3(1.0, 0.93, 0.80) * rim * (0.14 + 0.44 * sun) * (0.6 + 0.4 * tip.y);
        return lit + own * float3(0.22, 0.07, 0.04) * tip.w * saturate(dot(-v, l) * 0.5 + 0.5) * (1.0 - 0.6 * sun);
    }
    if (tip.z > 95.5 && tip.z < 127.5) {
        float ink = 1.0 - smoothstep(0.25, 0.55, dot(lit, float3(0.299, 0.587, 0.114)));
        lit += ink * (float3(0.10, 0.11, 0.14) * smoothstep(0.1, 0.9, reflect(-v, n).y) + float3(0.62) * pow(max(dot(n, normalize(l + v * 1.6 + float3(0.0, 0.5, 0.0))), 0.0), 60.0) + float3(0.06, 0.03, 0.03));
    }
    return lit;
}

/// 这一点要不要镂空；要就整个丢掉，后面不用算了。材质的 opacityThreshold 在 0.25 到 0.5 之间（Toon.swift 的 threshold）。
/// 不能只写透明：不透明的材质照样会把这一点画上去，3D 画面就在那里开了个洞，露出垫在下面的夜空蓝（苹果的着色器文档也要自己 discard）。
static bool furGap(realitykit::surface_parameters params, float2 strand)
{
    bool gap = strand.x < 0.5;
    if (gap) { discard_fragment(); }
    params.surface().set_opacity(1.0h);
    return gap;
}

/// 这一点露不露出来、深浅。穿着衣服时，压在底下的毛整片不画；拆开 w，只留是不是耳朵。
static float2 furThread(realitykit::surface_parameters params, thread float4 &tip)
{
    float both = floor(tip.w + 0.5), hide = floor(both * 0.5);
    tip.w = both - hide * 2.0;
    // 身上穿着哪几类，记在镂空的门槛里：0.25 + 几 ÷ 256
    float worn = floor(max(params.material_constants().opacity_threshold() - 0.25, 0.0) * 256.0 + 0.5);
    if (tip.z < 127.5 && (uint(hide) & uint(worn)) != 0u) { return float2(0.0); }
    float2 strand = furStrand(tip.xy, floor(tip.z + 0.5));
    return tip.z < 31.5 ? strand : float2(1.0, 0.0);
}

/// 眼珠：棕色的虹膜、黑瞳孔、映着天的两个亮点。她在眼睛上画过的颜色也要看得见。
/// custom_attribute 的 xy 是在眼珠上哪里（-1 到 1），zw 是眼睛在纸上半宽、半高。own 是纸上这一点的颜色（sRGB）。
static float3 eyeSeen(realitykit::surface_parameters params, float3 own)
{
    float4 ball = params.geometry().custom_attribute();
    float2 b = ball.xy, uv = params.geometry().uv0(), paper = float2(uv.x, 1.0 - uv.y);
    float2 mid = paper - float2(b.x, -b.y) * ball.zw;
    float3 iris = float3(0.30, 0.17, 0.09);
    float d = length(b), a = atan2(b.y, b.x), open = smoothstep(0.47, 0.58, d);
    // open 是 0 在瞳孔里，1 在虹膜上
    float3 c = iris * mix(0.5, 1.7, 1.0 - smoothstep(-0.8, 0.7, b.y)) * (0.9 + 0.1 * sin(a * 34.0) * smoothstep(0.3, 0.7, d));
    c = mix(c, iris * 0.18, smoothstep(0.74, 0.97, d));
    c = mix(float3(0.035, 0.028, 0.035), c, open);
    // 只有眼睛上有、旁边两圈都没有的颜色，才是她特意画在眼睛上的。整张脸的底色、路过的一笔在旁边看得见，眼睛还是眼睛，两只才一样
    float hue = max(own.r, max(own.g, own.b)) - min(own.r, min(own.g, own.b)), same = 0.0, wide = 0.0;
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    for (int i = 0; i < 36; i++) {
        float t = float(i) * 0.3927;
        // 前 32 个是两圈；后 4 个紧挨着这一点，笔迹边上两种颜色混出来的细线不算
        float2 spot = i < 32 ? mid + float2(cos(t), sin(t)) * ball.zw * (i < 16 ? 1.6 : 2.6) : paper + float2(cos(t * 4.0), sin(t * 4.0)) * float2(0.003, 0.004);
        float3 near = float3(params.textures().base_color().sample(s, spot, level(0.0)).rgb);
        float like = 1.0 - step(0.12, distance(own, pow(max(near, 0.0), 1.0 / 2.2)));
        if (i < 32) { same += like; } else { wide += like; }
    }
    c = mix(c, own * mix(0.45, 1.0, open), 0.9 * smoothstep(0.12, 0.3, hue) * (1.0 - step(0.5, same)) * step(2.5, wide));
    // 上半边映着天，下半边透着光，最外面一圈深，下眼睑上有一线水光
    float sky = smoothstep(-0.02, 0.22, b.y - 0.10 + 0.22 * b.x * b.x) * (1.0 - smoothstep(0.72, 1.0, d));
    c = mix(c, float3(0.42, 0.62, 0.90) * (0.45 + 0.55 * b.y), 0.62 * sky);
    c += iris * float3(1.9, 1.5, 1.1) * (1.0 - smoothstep(0.0, 0.42, length((b - float2(-0.05, -0.58)) / float2(1.3, 0.62)))) * 0.8;
    c *= mix(1.0, 0.25, smoothstep(0.84, 0.99, d));
    c += float3(0.85, 0.9, 1.0) * (1.0 - smoothstep(0.0, 0.05, abs(d - 0.90))) * (1.0 - smoothstep(-0.95, -0.55, b.y / max(d, 0.01))) * 0.35;
    c = mix(c, float3(1.0), 1.0 - smoothstep(0.17, 0.23, length((b - float2(0.27, 0.40)) / float2(1.0, 1.15))));
    c = mix(c, float3(1.0), 0.6 * (1.0 - smoothstep(0.05, 0.12, length(b - float2(-0.34, -0.42)))));
    return c;
}

#endif
