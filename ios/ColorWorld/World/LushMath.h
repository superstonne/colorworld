// 实景的算法：风、草、小花、树叶、水、天空。只有纯计算，不碰贴图和 RealityKit。
// 只用 Metal 和 GLSL 都认得的写法（playground/tools/lush-preview.mjs 会把这个文件原样放进浏览器里画一遍，和样张对照）：
// 不写引用参数、不写 f 后缀、整数和小数不混算。数字和样张 lush.js、air.js 一致。颜色都是 sRGB 数值。
#ifndef LUSH_MATH
#define LUSH_MATH

// ---- 颜色 ----
// 新画面里的颜色都是 sRGB。RealityKit 里用的是更宽的 Display P3：贴图进来时它已经换算过，我们写的数字没有，要自己换。
// 数字都是拿模拟器拍的色卡（-demo lush-chart）量出来的，误差大约 1 级（一共 255 级）。
static float3 lushLinear(float3 c) { return mix(c / 12.92, pow((max(c, 0.0) + 0.055) / 1.055, float3(2.4)), step(float3(0.04045), c)); }
static float3 lushCoded(float3 c) { return mix(c * 12.92, 1.055 * pow(max(c, float3(0.0001)), float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), c)); }
static float3 lushWide(float3 c)
{
    return float3(dot(c, float3(0.82246, 0.17754, 0.0)), dot(c, float3(0.03319, 0.96681, 0.0)), dot(c, float3(0.01708, 0.07240, 0.91052)));
}

/// 从贴图读出来的颜色（P3，按 2.2 次方存）换回 sRGB，才是孩子选的那个颜色。
static float3 lushOwn(float3 c)
{
    float3 y = pow(max(c, 0.0), float3(2.2));
    return lushCoded(clamp(float3(dot(y, float3(1.22494, -0.22494, 0.0)), dot(y, float3(-0.04206, 1.04206, 0.0)), dot(y, float3(-0.01964, -0.07864, 1.09827))), 0.0, 1.0));
}

/// 要在屏幕上看到 c，该交给系统多亮（线性）：系统的曝光会把亮的压暗、暗的也压一点，先反着调一遍。
/// raw 平常是 0；1 是不换成 P3（启动参数 -lushRaw YES），在真机上对比用。
static float3 lushSend(float3 c, float raw)
{
    float3 y = lushLinear(clamp(c, 0.0, 1.0));
    y = mix(lushWide(y), y, raw);
    return y * (1.2298 + y * (0.1525 + y * (-0.2634 + y * 0.8369)) + 0.0172 / (y + 0.0069));
}

/// 半透明的东西：样张按 sRGB 混，系统按线性混，差很多。返回该给多少，盖在 back 上看起来才像样张里的 a。
static float lushVeil(float3 c, float3 back, float a, float raw)
{
    float3 from = lushSend(back, raw), whole = lushSend(c, raw) - from, part = lushSend(mix(back, c, a), raw) - from;
    float all = whole.x + whole.y;
    return abs(all) < 0.03 ? a : clamp((part.x + part.y) / all, 0.0, 1.0);
}

// ---- 噪声 ----
static float lushHash(float3 p)
{
    float3 q = fract(p * 0.3183099 + 0.1) * 17.0;
    return fract(q.x * q.y * q.z * (q.x + q.y + q.z));
}

static float lushNoise(float3 x)
{
    float3 i = floor(x), f = fract(x);
    f = f * f * (3.0 - 2.0 * f);
    float a = mix(lushHash(i), lushHash(i + float3(1.0, 0.0, 0.0)), f.x);
    float b = mix(lushHash(i + float3(0.0, 1.0, 0.0)), lushHash(i + float3(1.0, 1.0, 0.0)), f.x);
    float c = mix(lushHash(i + float3(0.0, 0.0, 1.0)), lushHash(i + float3(1.0, 0.0, 1.0)), f.x);
    float d = mix(lushHash(i + float3(0.0, 1.0, 1.0)), lushHash(i + float3(1.0, 1.0, 1.0)), f.x);
    return mix(mix(a, b, f.y), mix(c, d, f.y), f.z);
}

static float lushFbm(float3 p)
{
    return lushNoise(p) * 0.55 + lushNoise(p * 2.1 + 7.0) * 0.3 + lushNoise(p * 4.3 + 3.0) * 0.15;
}

// ---- 风：一阵阵的。xz 往哪边倒多少，y 是这阵风有多大。rich 是 0 时只有一条正弦，给慢的机器；降档时从 1 慢慢到 0 ----
static float3 lushWind(float3 p, float clock, float rich)
{
    float s = 0.5 + 0.5 * sin(clock * 1.2 + p.x * 0.9 + p.z * 0.6);
    float3 plain = float3(0.25 + s * 0.8, s, 0.1 + s * 0.3);
    if (rich <= 0.0) { return plain; }
    float gust = smoothstep(0.25, 0.85, lushNoise(float3(p.x * 0.55 - clock * 0.9, p.z * 0.55 - clock * 0.35, clock * 0.12)));
    float flutter = sin(clock * 3.1 + p.x * 4.0 + p.z * 3.0) * 0.25 + sin(clock * 5.3 + p.z * 9.0) * 0.1;
    return mix(plain, float3(0.25 + gust * 0.9 + flutter, gust, 0.1 + gust * 0.35 + flutter * 0.5), rich);
}

// ---- 小动物 ----
/// 一只小动物（xyz 在哪，w 多宽）对一根草：xy 往哪边让，z 压低几成，w 影子有多深。tall 是它多高。
static float4 lushPush(float3 root, float4 foot, float tall)
{
    float2 away = root.xz - foot.xz;
    float d = length(away), lift = foot.y - root.y;
    float push = (1.0 - smoothstep(foot.w * 0.6, foot.w * 1.5, d)) * step(abs(lift), 0.3);
    // 影子：从它脚下顺着阳光往后拖。太阳在 (-0.62, 0.8, 0.42) 那边，每高 1 米，影子往 (0.775, -0.525) 挪 1 米
    float2 along = float2(0.775, -0.525);
    float from = max(lift, 0.0), k = clamp(dot(away, along) / dot(along, along), from, from + tall);
    float shade = (1.0 - smoothstep(foot.w * 0.6, foot.w * 1.25, length(away - along * k))) * (1.0 - smoothstep(1.5, 4.0, lift)) * step(-0.3, lift);
    return float4(away / max(d, 0.02) * push * 1.6, push, shade);
}

/// 花还剩几成高：小动物站的地方，和它前面靠镜头的一小块，花收下去，不挡脸。
static float lushMakeWay(float3 root, float4 foot, float3 eye)
{
    float2 to = normalize(eye.xz - foot.xz + float2(0.0001, 0.0)), away = root.xz - foot.xz;
    float ahead = clamp(dot(away, to), 0.0, 0.35);
    float clear = smoothstep(foot.w * 0.9, foot.w * 1.6, length(away - to * ahead));
    return mix(1.0, clear, step(abs(foot.y - root.y), 0.3));
}

// ---- 地面上算好的光：石头、房子、荷叶边上的柔影 ----
/// 地面图（ground：y 看得到几成天，z 晒到几成太阳，w 地面多高）管不管得到这一点：要正好在地面上、朝上。
static float lushOnGround(float4 ground, float y, float up)
{
    return (1.0 - smoothstep(0.05, 0.12, abs(ground.w * 6.0 - 3.0 - y))) * smoothstep(0.7, 0.9, up);
}

/// 缝隙里的暗：看得到几成天，就乘上什么颜色。偏暖，像黏土互相映的光。
static float3 lushHollow(float open)
{
    return mix(float3(1.0), mix(float3(0.60, 0.46, 0.43), float3(1.0), pow(min(open / 0.86, 1.0), 1.15)), 0.7);
}

/// 水里的小动物身边一圈圈断开的细水波，返回这里有多深的线。foot 同上。
static float lushRing(float3 at, float4 foot, float clock)
{
    float2 away = at.xz - foot.xz;
    float d = length(away), turn = atan2(away.y, away.x + 0.0001), line = 0.0;
    for (int i = 0; i < 2; i++) {
        float k = float(i), r = foot.w * (0.86 + k * 0.28 + 0.03 * sin(clock * 1.3 - k * 1.7));
        float broken = smoothstep(0.0, 0.35, sin(turn * 2.0 + 0.6 + k * 0.9) + 0.15);
        line = max(line, (1.0 - smoothstep(0.002, 0.007, abs(d - r))) * broken * (1.0 - k * 0.25));
    }
    return line * step(abs(foot.y - at.y), 0.3);
}

/// 水边那一道竖着的岸壁：太阳照得到，可是贴着水、窝在草底下，要暗一些。shore 见地面图的红，up 是朝上几成。
static float lushBank(float shore, float up) { return mix(1.0, 0.74, smoothstep(0.15, 0.35, shore) * (1.0 - smoothstep(0.3, 0.7, up))); }

// ---- 草 ----
/// 长出来几成：从岛中间往外长。
static float lushGrassUp(float3 root, float seed, float alive)
{
    return smoothstep(0.0, 0.35, alive * 1.35 - length(root.xz) / 7.5 * 0.7 - seed * 0.3);
}

/// 离镜头近的草叶窄一点，才显得细；远的不能再窄，会闪。
static float lushBladeWidth(float3 root, float3 eye) { return mix(0.85, 1.0, smoothstep(5.0, 11.0, distance(root, eye))); }

static float lushBladeShade(float seed, float blade) { return fract(seed * 91.7 + blade * 0.377); }

/// 一片草叶上的一个点。shape：x 往两边多少，y 多高（0 到 1）；blade 是一丛里的第几片（0 到 4）；push 是小动物们加起来的；hang 是岛边的草往外垂的方向，别处是 0。
static float3 lushBlade(float3 root, float tall, float seed, float blade, float2 shape, float up, float3 wind, float3 push, float thick, float2 hang)
{
    float k = lushBladeShade(seed, blade), turn = (seed * 7.0 + blade * 1.9) * 2.4, h = shape.y;
    float2 side = float2(cos(turn), sin(turn)), lean = float2(-side.y, side.x) * (0.25 + 0.5 * k);
    float3 p = root + float3(side.x, 0.0, side.y) * 0.035 * (blade - 2.0) * 0.6 + float3(lean.x, 0.0, lean.y) * 0.02 + float3(hang.x, 0.0, hang.y) * 0.012;
    float2 bend = lean * 0.7 + wind.xz * 0.6 + push.xy + hang * 1.3;
    float high = tall * (0.65 + 0.6 * k) * up * (1.0 - min(push.z, 1.0) * 0.45);
    float2 xz = side * shape.x * (0.0075 + 0.004 * k) * thick * up * (1.0 - h * 0.5) + bend * high * h * h;
    return p + float3(xz.x, high * h * (1.0 - 0.22 * min(dot(bend, bend), 1.6) * h) - 0.004, xz.y);
}

/// 草的颜色：孩子涂的颜色，根深尖亮，一片深一片浅。lit 晒到几成太阳，open 看得到几成天。
static float3 lushBladeColor(float3 paint, float3 root, float k, float h, float lit, float open, float gust)
{
    float3 c = paint * (1.0 + (k - 0.5) * float3(0.26, 0.12, -0.16));
    c *= mix(float3(0.84, 0.93, 0.98), float3(1.04, 1.0, 0.94), smoothstep(0.3, 0.7, lushNoise(float3(root.x * 0.9, root.z * 0.9, 4.0))));
    c *= mix(0.62, 1.08, h) * mix(0.72, 1.0, mix(open, 1.0, h * 0.5));
    c *= mix(float3(0.56, 0.66, 0.80), float3(1.07, 1.02, 0.92), lit);
    return c + paint * float3(0.16, 0.14, 0.05) * gust * h * lit; // 风压过去，一道亮的跟着走
}

// ---- 小花 ----
/// shape：花瓣上的位置；part：0 花瓣，1 花心，2 茎（茎的 shape.y 是从根到花头）。
static float3 lushBloom(float3 root, float tall, float seed, float part, float2 shape, float up, float3 wind)
{
    float size = (0.028 + 0.026 * fract(seed * 17.3)) * up, a = seed * 40.0;
    float3 head = root + float3(wind.x * 0.05, tall * up, wind.z * 0.05);
    if (part > 1.5) { return mix(root + float3(shape.x * 0.03 * up, 0.0, 0.0), head, shape.y); }
    float3 n = normalize(float3(sin(a) * 0.45, 1.0, cos(a) * 0.3 + 0.55));
    float3 r = normalize(cross(n, float3(0.0, 0.0, 1.0))), f = cross(r, n);
    float2 q = float2(cos(a) * shape.x - sin(a) * shape.y, sin(a) * shape.x + cos(a) * shape.y);
    float edge = length(shape);
    return head + (r * q.x + f * q.y) * size + n * (part * 0.006 + edge * edge * 0.25 * size);
}

static float3 lushBloomColor(float3 paint, float part, float2 shape, float lit)
{
    float dark = step(dot(paint, float3(0.333)), 0.3); // 取到墨线上了：用奶白的花瓣
    float3 c = mix(paint, float3(1.0, 0.95, 0.85), dark) * mix(0.82, 1.06, length(shape));
    if (part > 0.5) { c = float3(1.0, 0.86, 0.36); }
    if (part > 1.5) { c = float3(0.45, 0.62, 0.30); }
    return c * mix(float3(0.76, 0.78, 0.92), float3(1.06, 1.03, 0.98), lit);
}

// ---- 树叶 ----
/// 叶子往哪边搭：斜着往下，一片压一片，像瓦。turn 不小于 0 的是香蕉叶：从树中间往外长，turn 是绕着 n 转了多少（0 到 1，bake-lush.mjs 算好的）。
static float3 lushLeafAlong(float3 n, float seed, float turn)
{
    float a = seed * 60.0;
    float3 r = normalize(cross(n, float3(0.13, 1.0, 0.07))), f = cross(r, n);
    if (turn >= 0.0) {
        float3 away = r * cos(turn * 6.28318) + f * sin(turn * 6.28318);
        return normalize(away + r * (fract(seed * 23.0) - 0.5) * 0.7 + n * 0.12);
    }
    float down = f.y + 0.001 < 0.0 ? -1.0 : 1.0;
    return normalize(r * sin(a) * 0.9 - f * (0.55 + 0.45 * cos(a * 1.7)) * down + n * (0.45 + 0.35 * fract(seed * 31.0)));
}

/// 一片叶子上的一个点。shape：x 往两边，y 从叶柄（0）到叶尖（1）。
static float3 lushLeaf(float3 root, float3 n, float size, float seed, float2 shape, float up, float3 wind, float clock, float turn)
{
    float3 along = lushLeafAlong(n, seed, turn), across = normalize(cross(along, n)), lift = normalize(cross(across, along));
    float s = size * up, curl = abs(shape.x) > 0.01 ? 0.1 : 0.0;
    float2 slim = turn >= 0.0 ? float2(0.7, 1.7) : float2(1.0, 1.0);
    float3 p = root + n * 0.01 + (across * shape.x * slim.x + along * shape.y * slim.y + lift * curl) * s;
    return p + (float3(wind.x, 0.0, wind.z) * 0.12 + lift * sin(clock * 6.0 + seed * 50.0) * 0.12 * wind.y) * shape.y * s;
}

static float3 lushLeafColor(float3 paint, float3 n, float seed, float h, float lit, float open, float turn)
{
    float3 along = lushLeafAlong(n, seed, turn), across = normalize(cross(along, n)), lift = normalize(cross(across, along));
    float3 face = normalize(n + along * 0.35 + lift * 0.25 * (fract(seed * 13.0) - 0.5));
    float k = fract(seed * 7.7), sun = smoothstep(-0.2, 0.8, dot(face, normalize(float3(-0.62, 0.8, 0.42)))) * lit;
    float3 c = paint * (1.0 + (k - 0.5) * float3(0.30, 0.16, -0.18)) * mix(0.80, 1.08, h);
    c *= mix(mix(float3(0.62, 0.62, 0.78), float3(0.78, 0.82, 0.95), face.y * 0.5 + 0.5), float3(1.22, 1.10, 0.84), sun);
    return c * mix(0.72, 1.0, open);
}

// ---- 涂好的东西表面深深浅浅，像厚涂的颜料 ----
static float3 lushGrain(float3 c, float3 at, float amount, float rich)
{
    float fine = lushNoise(at * 26.0) - 0.5;
    float broad = 0.0;
    if (rich < 1.0) { broad = (lushNoise(at * 3.4) - 0.5) * 0.8 * (1.0 - rich); }
    if (rich > 0.0) { broad = broad + (lushFbm(at * float3(3.2, 4.5, 3.2)) - 0.5) * rich; }
    return c * (1.0 + (broad * 0.42 + fine * 0.1) * amount);
}

// ---- 木纹、石纹、叶脉、泥土、山 ----
/// 只调深浅，不换颜色。q 和 kind 是 bake-lush.mjs 给每个点算好的（见 lush-form.mjs 的 skin），up 是朝上几成，amount 是显出来几成。
static float3 lushSkin(float3 c, float3 q, float kind, float up, float amount)
{
    float k = 0.0;
    if (kind > 0.5 && kind < 1.5) {            // 木头：q.x 顺着木头长的方向
        float3 bend = float3(lushNoise(q * float3(2.0, 3.0, 3.0)) * 0.05);
        float a = lushNoise(float3(q.x * 2.2, (q.yz + bend.yz) * 24.0)), b = lushNoise(float3(q.x * 5.0 + 9.0, (q.yz + bend.yz) * 60.0));
        k = (a - 0.5) * 0.34 + (b - 0.5) * 0.2 - smoothstep(0.66, 0.8, a) * 0.2;
    } else if (kind > 1.5 && kind < 2.5) {     // 石头
        k = (lushFbm(q * 7.0) - 0.5) * 0.7 + (lushNoise(q * 70.0) - 0.5) * 0.18 + (smoothstep(0.45, 0.6, lushNoise(q * float3(5.0, 16.0, 5.0) + 3.0)) - 0.5) * 0.14 + smoothstep(0.3, 1.0, up) * 0.06;
    } else if (kind > 2.5 && kind < 3.5) {     // 叶片：q.x 从根到尖 0~1，q.y 从一边到另一边 -1~1，q.z 多长（米）
        float side = abs(q.y), rib = 1.0 - smoothstep(0.03, 0.12, side);
        float vein = smoothstep(0.55, 1.0, sin((q.x * q.z * 26.0 - side * 1.1) * 6.283) * 0.5 + 0.5);
        k = mix(-0.26, 0.14, smoothstep(0.0, 0.85, q.x)) + rib * 0.16 - vein * 0.09 * (1.0 - rib) - smoothstep(0.7, 1.0, side) * 0.06;
    } else if (kind > 3.5 && kind < 4.5) {     // 泥土：一层一层，夹着小石子
        float bend = lushFbm(q * 0.9) * 0.7, layer = lushNoise(float3(q.x * 0.5, (q.y + bend) * 7.0, q.z * 0.5)), pebble = lushNoise(q * float3(7.0, 9.0, 7.0));
        k = (layer - 0.5) * 0.42 + (lushNoise(q * 30.0) - 0.5) * 0.12 + smoothstep(0.74, 0.82, pebble) * 0.22;
    } else if (kind > 4.5 && kind < 5.5) {     // 山
        float ridge = abs(lushFbm(float3(q.x * 1.5, q.y * 0.45, q.z * 1.5)) - 0.5) * 2.0;
        k = (ridge - 0.25) * 0.5 + (lushFbm(q * 3.5) - 0.5) * 0.22;
    }
    return c * (1.0 + k * amount * float3(1.0, 0.96, 0.86));
}

// ---- 天空 ----
/// 内容包自己的天色写在云图最上面几行：从左到右是正下方到正上方（lushTintSpot），最右边一格是云海乘的颜色（lushSeaSpot）。
/// 全黑就是没写，照平常的蓝天白云画。这几行在天顶一度以内，平时看不到。
static float2 lushTintSpot(float3 d) { return float2(0.02 + (asin(clamp(d.y, -1.0, 1.0)) / 3.14159 + 0.5) * 0.9, 0.0008); }
static float2 lushSeaSpot() { return float2(0.98, 0.0008); }
static float lushTinted(float3 own) { return smoothstep(0.03, 0.08, max(own.r, max(own.g, own.b))); }
/// 云海乘的颜色，没写就是 1。
static float3 lushSeaTone(float3 own) { return mix(float3(1.0), max(own, float3(0.05)), lushTinted(own)); }

/// own 是内容包自己的天色。
static float3 lushBlue(float3 d, float3 own)
{
    float3 low = mix(float3(0.86, 0.94, 0.99), float3(0.52, 0.79, 0.98), smoothstep(-0.95, -0.12, d.y));
    return mix(mix(low, float3(0.17, 0.50, 0.90), smoothstep(-0.12, 0.6, d.y)), own, lushTinted(own));
}

/// 往 d 这个方向看，云图上是哪一点。云慢慢飘。
static float2 lushCloudSpot(float3 d, float clock)
{
    return float2(atan2(d.x, -d.z) / 6.28318 + 0.5 + clock * 0.0006, clamp(0.5 - asin(clamp(d.y, -1.0, 1.0)) / 3.14159, 0.008, 0.998));
}

/// 蓝天盖上云。cloud 是云图的颜色（已经乘过厚度）和厚度。
static float3 lushHeaven(float3 d, float4 cloud, float3 own) { return lushBlue(d, own) * (1.0 - cloud.a) + cloud.rgb; }

/// 云跟着她涂的天空偏一点那个色：越灰的地方（云影）越跟着，白的地方还是白的。mine 是她涂的平均颜色，own 是涂了几成天空。
static float3 lushWarm(float3 c, float3 mine, float own)
{
    float top = max(c.r, max(c.g, c.b)), low = min(c.r, min(c.g, c.b));
    float shade = clamp((top - low) / max(top, 0.001) * 4.0, 0.0, 1.0);
    return mix(c, mix(float3(1.0), mine / max(max(mine.r, max(mine.g, mine.b)), 0.001), 0.3) * top, own * shade);
}

/// 天空：old 是原来的样子。her 是她涂的颜色，a 是这里涂了几成：涂过的地方是她的颜色，没涂的还是蓝天；云在她画的地方薄一些，每一笔都看得见。
static float3 lushSky(float3 old, float3 d, float4 cloud, float4 her, float4 mine, float life, float3 own)
{
    float3 back = mix(lushBlue(d, own), her.rgb, her.a);
    float thin = 1.0 - her.a * 0.3;
    return mix(old, back * (1.0 - cloud.a * thin) + lushWarm(cloud.rgb, mine.rgb, mine.a) * thin, life);
}

// ---- 水 ----
static float lushWave(float2 q, float t)
{
    return lushNoise(float3(q.x * 3.0 + t, q.y * 3.0 + t * 0.6, t * 0.5)) + 0.5 * lushNoise(float3(q.x * 7.0 - t * 0.8, q.y * 7.0 - t, t));
}

/// 水面的朝向。
static float3 lushRipple(float2 p, float clock)
{
    float t = clock * 0.45, e = 0.06, a = lushWave(p, t), b = lushWave(p + float2(e, 0.0), t), c = lushWave(p + float2(0.0, e), t);
    return normalize(float3((a - b) * 1.1, 1.0, (a - c) * 1.1));
}

/// 是不是往下流的水：up 是水面朝上几成（网格自己的朝向，不带波纹）。
static float lushFall(float up) { return 1.0 - smoothstep(0.35, 0.7, abs(up)); }

/// 水的颜色，w 是闪光。n 水面朝向，v 朝着眼睛，sky 是水里映着的天，deep 离岸多远（0 岸边，1 中间），fall 是不是往下流的那一段（见 lushFall）。
static float4 lushWater(float3 paint, float3 at, float3 n, float3 v, float3 sky, float deep, float clock, float fall)
{
    float3 seen = reflect(-v, n);
    float skin = 0.12 + 0.88 * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
    float3 c = paint * 0.9 + 0.375 * pow(lushNoise(float3(at.x * 5.0 + n.x * 4.0, at.z * 5.0 + n.z * 4.0, clock * 0.5)), 3.0);
    c = mix(c * 1.12 + float3(0.05, 0.10, 0.07), c * float3(0.90, 0.95, 1.0), smoothstep(0.1, 0.9, deep)); // 岸边浅，中间深
    c = mix(c, sky, skin * 0.42);
    float glint = pow(max(dot(seen, normalize(float3(-0.62, 0.8, 0.42))), 0.0), 90.0) + smoothstep(0.84, 0.92, lushNoise(float3(at.x * 11.0, at.z * 11.0, clock * 1.3))) * 0.3;
    // 岸边一圈白沫，一涨一退
    float lap = deep + (lushNoise(float3(at.x * 7.0, at.z * 7.0, clock * 0.35)) - 0.5) * 0.34 + sin(clock * 0.9 + at.x * 1.5 + at.z) * 0.03;
    float foam = (1.0 - smoothstep(0.08, 0.17, lap)) * 0.8 + (1.0 - smoothstep(0.0, 0.03, abs(lap - 0.30))) * 0.4;
    if (fall > 0.0) { // 瀑布：一条条往下跑的白水
        float3 q = float3(at.x * 10.0, at.y * 1.3 + clock * 2.4, at.z * 10.0);
        float line = lushNoise(q) * 0.6 + lushNoise(q * float3(2.6, 2.0, 2.6) + 5.0) * 0.4;
        c = mix(c, mix(c * 0.88, float3(0.97, 0.99, 1.0), smoothstep(0.42, 0.72, line) * 0.85), fall);
    }
    return float4(mix(c, float3(0.97, 0.99, 1.0), min(foam, 1.0) * (1.0 - fall)), glint * 0.9);
}

// ---- 孩子涂的云：从硬硬的黏土变成软软的云 ----
/// 硬的那朵往里收了几成（0 是原样，1 是收成一点）。软的从一开始就慢慢显出来，过了一半硬的才往里缩，缩完时软的已经盖满：哪一刻都不会突然少一块。
/// 云海也一样。变回去时反过来走。
static float lushSink(float alive) { return smoothstep(0.5, 0.97, alive); }

static float lushSoftPuff(float3 at) { return 0.05 + (lushFbm(at * 2.6) - 0.4) * 0.42; }

/// 软云的颜色和有多厚。paint 是她涂的颜色。
static float4 lushSoft(float3 paint, float3 at, float3 n, float3 v, float clock)
{
    float3 q = at * 2.4 + float3(clock * 0.05, 0.0, 0.0);
    float3 bump = float3(lushFbm(q * 1.7), lushFbm(q * 1.7 + 9.0), lushFbm(q * 1.7 + 21.0)) - 0.5;
    float body = clamp(dot(n, v), 0.0, 1.0), a = smoothstep(0.10, 0.62, body + (lushFbm(q * 1.6) - 0.5) * 0.7);
    float sun = smoothstep(-0.35, 0.75, dot(normalize(n + bump * 1.3), normalize(float3(-0.62, 0.8, 0.42))));
    return float4(paint * mix(float3(0.74, 0.82, 0.95), float3(1.0, 0.99, 0.97), sun), a);
}

// ---- 岛底下的云海：从一个个圆球变成蓬松的云 ----
static float lushPuff(float3 at) { return (lushFbm(at * 0.9) - 0.4) * 1.1; }

/// 鼓起来以后朝哪（n 是原来的朝向，长度 1）：明暗和边上的化开才跟得上新的形状。
static float3 lushPuffFacing(float3 at, float3 n)
{
    float e = 0.12, h = lushPuff(at);
    float3 slope = float3(lushPuff(at + float3(e, 0.0, 0.0)) - h, lushPuff(at + float3(0.0, e, 0.0)) - h, lushPuff(at + float3(0.0, 0.0, e)) - h) / e;
    return normalize(n - (slope - n * dot(slope, n)) * 0.55);
}

/// 半透明的云，w 是多厚，和样张一样化开；back 是后面蓝天的颜色，dome 是没鼓起来时朝上几成。最高几档用，慢的机器用下面不透明的 lushSea。
static float4 lushMist(float3 at, float3 n, float3 v, float3 back, float clock, float far, float dome)
{
    float3 q = at * 0.9 + float3(clock * 0.05, 0.0, 0.0);
    float3 bump = float3(lushFbm(q * 1.7), lushFbm(q * 1.7 + 9.0), lushFbm(q * 1.7 + 21.0)) - 0.5;
    // 比样张多一步：到轮廓那里一定化完。每团云其实是没有底的半球，底下的开口也要化开，不然是一条直边
    float body = clamp(dot(n, v), 0.0, 1.0), ragged = lushFbm(q * 1.5) - 0.5;
    float a = smoothstep(0.12, 0.75, body + ragged * 0.7) * smoothstep(0.10, 0.45, body + ragged * 0.25) * smoothstep(-0.16, 0.34, dome + ragged * 0.5);
    float3 c = mix(float3(0.70, 0.79, 0.93), float3(1.0, 0.985, 0.965), smoothstep(-0.35, 0.75, dot(normalize(n + bump * 1.5), normalize(float3(-0.62, 0.8, 0.42))) - 0.75 * (1.0 - smoothstep(-0.1, 0.75, dome + ragged * 0.4)))); // 每团云的下半截偏蓝，一团压一团才分得开
    return float4(mix(c, back, smoothstep(14.0, 40.0, far) * 0.55), a);
}

/// 从 at 顺着视线再往后，落在天空球（半径 60 米）的哪个方向。v 朝着眼睛。
static float3 lushBehind(float3 at, float3 v)
{
    float b = dot(at, v);
    return normalize(at - v * (b + sqrt(max(b * b - dot(at, at) + 3600.0, 0.0))));
}

/// 边上化进后面的天（back）里；越往下看，后面多半还是云，就化成淡淡的白。不用半透明，只画一层，省显卡也不会前后画错。
static float3 lushSea(float3 at, float3 n, float3 v, float3 back, float clock, float far)
{
    float3 q = at * 0.9 + float3(clock * 0.05, 0.0, 0.0);
    float3 bump = float3(lushFbm(q * 1.7), lushFbm(q * 1.7 + 9.0), lushFbm(q * 1.7 + 21.0)) - 0.5;
    float body = clamp(dot(n, v), 0.0, 1.0), a = smoothstep(0.28, 0.95, body + (lushFbm(q * 1.5) - 0.5) * 0.8 * smoothstep(0.15, 0.5, body)); // 网格粗，边上一圈看得出折角，所以从里面一点就开始化
    float3 c = mix(float3(0.78, 0.85, 0.955), float3(1.0, 0.985, 0.965), smoothstep(-0.6, 0.7, dot(normalize(n + bump * 2.4), normalize(float3(-0.62, 0.8, 0.42)))));
    float3 rim = mix(back, float3(0.93, 0.95, 0.985), smoothstep(0.1, 0.45, v.y) * 0.7);
    return mix(rim, mix(c, back, smoothstep(14.0, 40.0, far) * 0.4), a);
}

#endif
