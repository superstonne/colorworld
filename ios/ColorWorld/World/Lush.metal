#include "CoatShared.h"
#include "LushMath.h"

// 实景：把 LushMath.h 的算法接到 RealityKit 上。由 Lush.swift 安上去，关掉「新画面」时这个文件一行都不会跑。
//
// 每个材质的几个空位这样用（和 Lush.swift 的 dress、LushAir 对应）：
//   roughness：scale 活过来几成；贴图是云图（颜色已乘厚度，a 是厚度）
//   metallic：scale 颜色深浅变化有多明显；贴图是地面图（红：水面离岸多远，绿：看得到几成天，蓝：晒到几成太阳，a：地面多高），天空上换成她涂了哪里（颜色已乘涂了几成，a 是几成）
//   specular：scale 是换画的记号（平常是 0，见 ToonShared.h 的 toonMelt）；贴图是每帧的消息（小动物、眼睛、时间）
//   clearcoat：scale 1 是完整的画法，0 是省着画（慢的机器），降档时从 1 慢慢到 0；贴图是换掉的那张旧画，换完就拿走

/// 每帧的消息：一行 20 个点。0~15 是 8 只小动物，每只两个点（位置和宽，再加多高、是不是在水里）；16 是眼睛（w 是 1 就不换成 P3）；17 是时间（整数、小数、过了几个 1024 秒）和新画面打开了几成；18 是她涂的天空的平均颜色和涂了几成；19 是颜色正从纸上哪里晕开、走到第几步。
static float4 newsAt(texture2d<half> news, uint i) { return float4(news.read(uint2(i, 0))); }
static float clockIn(texture2d<half> news) { float4 t = newsAt(news, 17); return t.z * 1024.0 + t.x + t.y; }

static float4 groundIn(texture2d<half> ground, float3 at)
{
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    return float4(ground.sample(s, at.xz / 15.0 + 0.5, level(0.0)));
}

static float4 cloudIn(texture2d<half> clouds, float3 d, float clock)
{
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    return float4(clouds.sample(s, lushCloudSpot(d, clock), level(0.0)));
}

/// 内容包自己的天色、云海的颜色，见 LushMath.h 的 lushTintSpot。
static float3 tintIn(texture2d<half> clouds, float2 spot)
{
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    return float3(clouds.sample(s, spot, level(0.0)).rgb);
}

/// 新画面里每一样东西最后都走这里，没涂的奶白也是（seen 是 sRGB）。
/// 新画面刚打开的一两秒里从旧画面的亮度慢慢换成准的，不会一下子变亮。
static void lushOutput(realitykit::surface_parameters params, float3 seen)
{
    float3 at = params.geometry().world_position();
    // 画板的小预览永远是白天
    if (at.y > -100.0) { seen = toonHour(params.textures().emissive_color(), clamp(seen, 0.0, 1.0), at, toonOwn(params)); }
    toonOutput(params, seen);
    float4 told = newsAt(params.textures().specular(), 16), time = newsAt(params.textures().specular(), 17);
    float3 before = lushWide(lushLinear(clamp(seen, 0.0, 1.0))) * 1.49;
    params.surface().set_emissive_color(half3(mix(before, lushSend(seen, told.w), time.w)));
}

/// 孩子的画。刚换过一张时，从旧的慢慢变成新的，不一下子跳过去。
static float3 lushPaper(realitykit::surface_parameters params)
{
    return toonPaper(params, toonMelt(params, newsAt(params.textures().specular(), 19).xyz));
}

/// 画板的小预览：颜色和世界里一样准，那里没有影子，也没有纹路。
static void lushStage(realitykit::surface_parameters params) { lushOutput(params, toonLight(params, lushOwn(lushPaper(params)), 0.0)); }

static float richIn(realitykit::surface_parameters params) { return params.material_constants().clearcoat_scale(); }

static bool onStage(float3 at) { return at.y < -100.0; } // 画板的小预览，见 toonLight

/// 平铺在地上的（草地、小路、水）：石头和荷叶边的柔影从地面图里查，比立体的格子细；小动物的影子也落在上面。
static float3 groundLight(realitykit::surface_parameters params, float3 seen, float glint, float alive, float4 ground)
{
    float3 at = params.geometry().world_position(), n = normalize(params.geometry().normal());
    float2 light = stored(params.textures().emissive_color(), at + n * 0.14);
    float on = lushOnGround(ground, at.y, n.y) * alive, dim = 0.0;
    float rich = richIn(params);
    if (on > 0.0 && rich > 0.0) {
        texture2d<half> news = params.textures().specular();
        for (uint i = 0; i < 8; i++) { dim = max(dim, lushPush(at, newsAt(news, i * 2), newsAt(news, i * 2 + 1).x).w); }
        dim *= rich;
    }
    return toonShade(params, seen * mix(1.0, lushBank(ground.x, n.y), alive), glint, mix(toonLit(light), ground.z * (1.0 - dim * 0.85), on), mix(toonHollow(light), lushHollow(ground.y), on));
}

/// 立体的东西：格子有 12 厘米，只查一点时细木头上会有一块块深斑。往外、往四周多查几点取平均。
static float3 thingLight(realitykit::surface_parameters params, float3 seen, float alive)
{
    float rich = richIn(params);
    if (rich <= 0.0) { return toonLight(params, seen, 0.0); }
    float3 at = params.geometry().world_position(), n = normalize(params.geometry().normal());
    float3 side = normalize(cross(n, abs(n.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0))), up = cross(side, n);
    texture2d<half> volume = params.textures().emissive_color();
    float2 one = stored(volume, at + n * 0.14), far = (stored(volume, at + n * 0.2 + side * 0.1) + stored(volume, at + n * 0.2 - side * 0.1)
        + stored(volume, at + n * 0.2 + up * 0.1) + stored(volume, at + n * 0.2 - up * 0.1)) * 0.25;
    float2 light = mix(one, far, 0.8 * alive * rich);
    return toonShade(params, seen, 0.0, toonLit(light), toonHollow(light));
}

// ---- 原来的模型 ----

/// 涂好的东西有了手感，颜色深深浅浅。没涂的（活过来 0 成）和 toonSurface 一模一样。
[[visible]]
void lushSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float alive = params.material_constants().roughness_scale();
    float3 seen = lushOwn(lushPaper(params));
    if (alive > 0.0) { seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, richIn(params)); }
    lushOutput(params, thingLight(params, seen, alive));
}

/// 动物的毛和底下的皮肤。毛自己就有深浅，不再加纹路；毛很多，光只查一点。
static void lushCoat(realitykit::surface_parameters params, float4 tip, float strand)
{
    float3 own = furSeen(params, lushOwn(lushPaper(params)), tip, strand);
    lushOutput(params, furLit(params, toonLight(params, own, 0.0), own, tip));
}

[[visible]]
void lushFurSurface(realitykit::surface_parameters params)
{
    float4 tip = params.geometry().custom_attribute();
    float2 strand = furThread(params, tip);
    if (furGap(params, strand)) { return; }
    lushCoat(params, tip, strand.y);
}

[[visible]]
void lushPeltSurface(realitykit::surface_parameters params) { lushCoat(params, params.geometry().custom_attribute(), -0.1); }

/// 动物的眼珠。
[[visible]]
void lushEyeSurface(realitykit::surface_parameters params)
{
    half3 own = toonMelt(params, newsAt(params.textures().specular(), 19).xyz);
    lushOutput(params, eyeSeen(params, pow(max(float3(own), 0.0), 1.0 / 2.2)));
}

/// 草地、沙地、小路。
[[visible]]
void lushGroundSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float alive = params.material_constants().roughness_scale();
    float3 seen = lushOwn(lushPaper(params));
    if (alive > 0.0) { seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, richIn(params)); }
    lushOutput(params, groundLight(params, seen, 0.0, alive, groundIn(params.textures().metallic(), at)));
}

// 带纹路的：模型换成 LushForm.swift 重新拼的网格，每个点多带纹路坐标（uv1 是前两个数；color 是种类 ÷ 15、第三个数的高位和低位）。
// 在顶点里拆开，经过 custom_attribute 交给片元：xyz 是坐标，w 是种类。种类见 playground/tools/lush-form.mjs 的 KIND。

static float4 skinIn(realitykit::geometry_parameters params)
{
    float2 uv = params.geometry().uv1();
    float4 more = float4(params.geometry().color()) * 255.0;
    return float4(uv, (floor(more.y + 0.5) * 256.0 + floor(more.z + 0.5)) / 65535.0 * 64.0 - 32.0, floor(more.x / 17.0 + 0.5));
}

/// 会收成一点的东西（硬云、云海）往里收了几成；q 是收到哪一点（模型自己的坐标）。
static float3 sinking(realitykit::geometry_parameters params, float4 skin, float k)
{
    return skin.w > 6.5 ? (skin.xyz - params.geometry().model_position()) * k : float3(0.0);
}

[[visible]]
void lushSkinGeometry(realitykit::geometry_parameters params)
{
    float4 skin = skinIn(params);
    params.geometry().set_custom_attribute(skin);
    params.geometry().set_model_position_offset(sinking(params, skin, lushSink(params.material_constants().roughness_scale() * params.material_constants().clearcoat_scale())));
}

/// 上面这种模型的描边：和 inkGeometry 一样按距离收细，再跟着硬云一起往里缩。roughness、clearcoat 和画面那份一样。
[[visible]]
void lushSkinInkGeometry(realitykit::geometry_parameters params)
{
    float3 thin = inkShrink(params);
    float4 skin = skinIn(params);
    float k = lushSink(params.material_constants().roughness_scale() * params.material_constants().clearcoat_scale());
    params.geometry().set_model_position_offset(mix(thin, skin.xyz - params.geometry().model_position(), skin.w > 6.5 ? k : 0.0));
}

static float3 lushTextured(realitykit::surface_parameters params, float3 at, float alive)
{
    float3 seen = lushOwn(lushPaper(params));
    float rich = richIn(params);
    if (alive <= 0.0) { return seen; }
    seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, rich);
    if (rich <= 0.0) { return seen; }
    float4 skin = params.geometry().custom_attribute();
    return lushSkin(seen, skin.xyz, floor(skin.w + 0.5), normalize(params.geometry().normal()).y, alive * rich);
}

/// 桥、栅栏、石头、叶子、山，还有日月星。
[[visible]]
void lushSkinSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float alive = params.material_constants().roughness_scale(), kind = params.geometry().custom_attribute().w;
    float3 seen = lushTextured(params, at, alive);
    // 日月星（6）到处都亮：提前算好的光一格 12 厘米，照在光滑的球面上是一道道横纹
    bool isOpen = kind > 5.5 && kind < 6.5;
    lushOutput(params, isOpen ? toonShade(params, seen, 0.0, 1.0, float3(1.0)) : thingLight(params, seen, alive));
}

/// 沙地和岛的侧面。
[[visible]]
void lushSoilSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float alive = params.material_constants().roughness_scale();
    lushOutput(params, groundLight(params, lushTextured(params, at, alive), 0.0, alive, groundIn(params.textures().metallic(), at)));
}

/// 孩子涂的云活过来以后：盖在硬云外面的一朵软云，慢慢显出来。点已经是世界坐标（见 bake-lush.mjs 的 soft_）。
[[visible]]
void lushSoftGeometry(realitykit::geometry_parameters params)
{
    float3 normal = params.geometry().normal();
    float size = length(normal);
    if (size < 1e-4) { return; }
    float3 at = params.geometry().model_position();
    params.geometry().set_custom_attribute(float4(at, 0.0));      // 云飘走时，花纹跟着它走
    params.geometry().set_model_position_offset(normal / size * lushSoftPuff(at));
}

[[visible]]
void lushSoftSurface(realitykit::surface_parameters params)
{
    texture2d<half> news = params.textures().specular();
    float3 v = normalize(params.geometry().view_direction()), paint = lushOwn(lushPaper(params));
    float4 cloud = lushSoft(paint, params.geometry().custom_attribute().xyz, normalize(params.geometry().normal()), v, clockIn(news));
    float alive = params.material_constants().roughness_scale() * richIn(params);
    lushOutput(params, cloud.rgb);
    // 和 lushMistSurface 一样，盖多厚按夜里的颜色算
    float3 at = params.geometry().world_position();
    texture2d<half> volume = params.textures().emissive_color();
    params.surface().set_opacity(half(lushVeil(toonHour(volume, clamp(cloud.rgb, 0.0, 1.0), at, 0.0), toonHour(volume, clamp(lushBlue(-v, tintIn(params.textures().roughness(), lushTintSpot(-v))), 0.0, 1.0), at, 0.0), cloud.a * alive, newsAt(news, 16).w)));
}

/// 河和池塘：波纹、映着天、岸边白沫。
[[visible]]
void lushWaterSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float alive = params.material_constants().roughness_scale();
    float3 seen = lushPaper(params);
    if (alive > 0.0) {
        float rich = richIn(params), clock = clockIn(params.textures().specular());
        float3 paint = lushGrain(lushOwn(seen), at, params.material_constants().metallic_scale() * alive, rich);
        float3 v = normalize(params.geometry().view_direction()), n = lushRipple(at.xz, clock), r = reflect(-v, n);
        float3 own = tintIn(params.textures().roughness(), lushTintSpot(r));
        float3 sky = rich > 0.0 ? mix(lushBlue(r, own), lushHeaven(r, cloudIn(params.textures().roughness(), r, clock), own), rich) : lushBlue(r, own);
        float4 ground = groundIn(params.textures().metallic(), at);
        float deep = saturate(ground.x * 2.0 - 1.0);
        float4 water = lushWater(paint, at, n, v, sky, deep, clock, lushFall(normalize(params.geometry().normal()).y) * alive);
        // 小动物身边的水波圈
        texture2d<half> news = params.textures().specular();
        float line = 0.0;
        for (uint i = 0; i < 8; i++) {
            float swims = newsAt(news, i * 2 + 1).y;
            if (swims > 0.5) { line = max(line, lushRing(at, newsAt(news, i * 2), clock)); }
        }
        seen = groundLight(params, mix(paint, water.rgb, alive) * (1.0 - line * 0.5 * alive), water.w * alive, alive, ground);
        lushOutput(params, seen);
        return;
    }
    lushOutput(params, toonLight(params, lushOwn(seen), 0.0));
}

/// 天空：直接画在原来的天空球上，跟着涂好的多少慢慢亮起来。
[[visible]]
void lushSkySurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position();
    if (onStage(at)) { lushStage(params); return; }
    float3 seen = toonLight(params, lushPaper(params), 0.0);
    float life = params.material_constants().roughness_scale();
    seen = lushOwn(seen);
    if (life > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = params.geometry().uv0();
        float4 ink = float4(params.textures().metallic().sample(s, float2(uv.x, 1.0 - uv.y), level(0.0)));
        float4 her = float4(ink.rgb / max(ink.a, 0.004), ink.a);   // 她的颜色是按 sRGB 存的，不用换；天空不打光，不然背光那边发暗发紫
        float3 d = normalize(at);
        texture2d<half> news = params.textures().specular();
        seen = lushSky(seen, d, cloudIn(params.textures().roughness(), d, clockIn(news)), her, newsAt(news, 18), life, tintIn(params.textures().roughness(), lushTintSpot(d)));
    }
    lushOutput(params, seen);
}

/// 岛底下的云海鼓成蓬松的云。
[[visible]]
void lushSeaGeometry(realitykit::geometry_parameters params)
{
    float3 normal = params.geometry().normal();
    float size = length(normal), life = params.material_constants().roughness_scale();
    if (size < 1e-4 || life <= 0.0) { return; }
    float3 at = params.geometry().world_position(), n = normal / size;
    params.geometry().set_model_position_offset(n * lushPuff(at) * life);
}

/// 同上，点里带着收到哪（bake-lush.mjs 的 sinks）：半透明的云显出来的后半段，一团团往里缩没；specular 是缩了几成。
[[visible]]
void lushSeaSinkGeometry(realitykit::geometry_parameters params)
{
    float3 normal = params.geometry().normal();
    float size = length(normal);
    float3 puff = size < 1e-4 ? float3(0.0) : normal / size * lushPuff(params.geometry().world_position()) * params.material_constants().roughness_scale();
    params.geometry().set_model_position_offset(mix(puff, skinIn(params).xyz - params.geometry().model_position(), params.material_constants().specular_scale()));
}

/// 半透明的那份：Lush.swift 的 smooth 已经把它的点转成世界坐标，所以朝向可以直接和世界里的位置一起算。
/// 原来那份（lushSeaGeometry）不行：scene.usdz 里的点是 Z 朝上的，靠外层节点才转正。
[[visible]]
void lushMistGeometry(realitykit::geometry_parameters params)
{
    float3 normal = params.geometry().normal();
    float size = length(normal);
    if (size < 1e-4) { return; }
    float3 at = params.geometry().world_position(), n = normal / size;
    params.geometry().set_model_position_offset(n * lushPuff(at));
    params.geometry().set_normal(lushPuffFacing(at, n));
}

[[visible]]
void lushSeaSurface(realitykit::surface_parameters params)
{
    float3 seen = toonLight(params, toonPaper(params), 0.0);
    float life = params.material_constants().roughness_scale();
    if (life > 0.0) {
        float3 eye = newsAt(params.textures().specular(), 16).xyz, at = params.geometry().world_position();
        float3 v = normalize(params.geometry().view_direction()), d = lushBehind(at, v);
        float clock = clockIn(params.textures().specular());
        float4 mine = newsAt(params.textures().specular(), 18), high = cloudIn(params.textures().roughness(), d, clock);
        float3 back = mix(lushBlue(d, tintIn(params.textures().roughness(), lushTintSpot(d))), mine.rgb, mine.a) * (1.0 - high.a) + lushWarm(high.rgb, mine.rgb, mine.a);
        float3 tone = lushSeaTone(tintIn(params.textures().roughness(), lushSeaSpot()));
        float3 cloud = tone * lushSea(at, normalize(params.geometry().normal()), v, back / tone, clock, distance(eye, at));
        lushOutput(params, mix(lushOwn(seen), lushWarm(cloud, mine.rgb, mine.a), life));
        return;
    }
    lushOutput(params, lushOwn(seen));
}

/// 同一片云海，半透明的画法：边上真的化开。最高几档用。
[[visible]]
void lushMistSurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position(), v = normalize(params.geometry().view_direction());
    float life = params.material_constants().roughness_scale();
    texture2d<half> news = params.textures().specular();
    float4 mine = newsAt(news, 18);
    float3 back = mix(lushBlue(-v, tintIn(params.textures().roughness(), lushTintSpot(-v))), mine.rgb, mine.a), tone = lushSeaTone(tintIn(params.textures().roughness(), lushSeaSpot()));
    // 朝上几成存在 uv0.x 里
    float4 cloud = lushMist(at, normalize(params.geometry().normal()), v, back / tone, clockIn(news), distance(newsAt(news, 16).xyz, at), params.geometry().uv0().x);
    cloud.rgb *= tone;
    cloud.rgb = lushWarm(cloud.rgb, mine.rgb, mine.a);
    lushOutput(params, cloud.rgb);
    // 盖多厚按夜里的颜色算，边上才化得一样干净
    texture2d<half> volume = params.textures().emissive_color();
    params.surface().set_opacity(half(lushVeil(toonHour(volume, clamp(cloud.rgb, 0.0, 1.0), at, 0.0), toonHour(volume, clamp(back, 0.0, 1.0), at, 0.0), cloud.a * life, newsAt(news, 16).w)));
}

// ---- 色卡（DemoLush.swift 的 lush-chart），量画面上的颜色准不准 ----
/// custom_parameter：xyz 是要显示的颜色（sRGB），w 是怎么交出去：0 新画面的办法（roughness 是 1 就不换成 P3），1 旧画面的办法（数字直接当 P3），2 按标准换成线性、一点不补，3 是半透明的白盖在蓝天色上（x 是几成）。
[[visible]]
void lushChartSurface(realitykit::surface_parameters params)
{
    float4 c = params.uniforms().custom_parameter();
    if (c.w > 2.5) {
        toonOutput(params, float3(1.0));
        params.surface().set_emissive_color(half3(lushSend(float3(1.0), 0.0)));
        params.surface().set_opacity(half(lushVeil(float3(1.0), float3(0.52, 0.79, 0.98), c.x, 0.0)));
        return;
    }
    if (c.w < 0.5) {
        toonOutput(params, c.rgb);
        params.surface().set_emissive_color(half3(lushSend(c.rgb, params.material_constants().roughness_scale())));
        return;
    }
    if (c.w < 1.5) { toonOutput(params, c.rgb); return; }
    params.surface().set_base_color(half3(0.0));
    params.surface().set_emissive_color(half3(select(pow((c.rgb + 0.055) / 1.055, float3(2.4)), c.rgb / 12.92, c.rgb <= 0.04045)));
}

// ---- 草、花、叶 ----
// 每个点的数据（LushMesh.swift）：position 是根在哪；uv0 是根在孩子那张纸上的位置（已经是从上往下数）；
// uv1 是在这片草叶、花瓣、叶子上的哪里；color 是随机数、第几片（÷ 4）、多大（÷ 0.3 米）。
// 材质的 custom_parameter：x 活过来几成，y 完整画法几成（降档时慢慢到 0），z 草叶加宽几倍。
// uv1 的 x 平常在 -1 到 1 之间；大于 5 的多带了一个数：10 × (几 + 1)。草带 0 是长在岛边往外垂的，香蕉叶带 1~255 是朝哪边长。
// 颜色在顶点里算好，片元只管填色，草再多也不怕。

/// 花草叶的颜色在顶点里就调准，片元一步都不用算。先除以 2 存着，最亮的也不会超过 1。
static float4 plantColor(realitykit::geometry_parameters params, float3 seen)
{
    texture2d<half> news = params.textures().specular();
    seen = toonHour(params.textures().emissive_color(), clamp(seen, 0.0, 1.0), float3(0.0), 0.0);
    float3 before = lushWide(lushLinear(seen)) * 1.49;
    return float4(mix(before, lushSend(seen, newsAt(news, 16).w), newsAt(news, 17).w) * 0.5, 1.0);
}

/// 降档时先缩短、再不画。keep 是还留前几成（custom_parameter 的 w，全留是 1.15），rank 是它排在第几成（0 到 1）。
static float staying(float keep, float rank) { return smoothstep(0.0, 1.0, saturate((keep - rank) / 0.15)); }

/// 刚换过画时，从旧的颜色慢慢变成新的，和 lushPaper 一样。
static float3 paintAt(realitykit::geometry_parameters params, float mip)
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    half3 now = params.textures().base_color().sample(s, params.geometry().uv0(), level(mip)).rgb;
    float told = params.material_constants().specular_scale();
    if (told > 0.0) {
        half3 old = params.textures().clearcoat().sample(s, params.geometry().uv0(), level(mip)).rgb;
        now = toonMelt(now, old, told, params.geometry().uv0(), newsAt(params.textures().specular(), 19).xyz);
    }
    return lushOwn(pow(max(float3(now), 0.0), 1.0 / 2.2));
}

/// uv1 的 x 拆成两个：x 是形状，y 是多带的那个数（没有就是 -1）。
static float2 extraIn(float x)
{
    if (x < 5.0) { return float2(x, -1.0); }
    float k = floor((x - 5.0) / 10.0);
    return float2(x - 10.0 * (k + 1.0), k);
}

/// 树叶晒到几成太阳、看得到几成天。
static float2 lightAt(realitykit::geometry_parameters params, float3 at)
{
    float2 light = stored(params.textures().emissive_color(), at);
    return float2(smoothstep(0.08, 0.92, light.x), min(light.y / 0.72, 1.0));
}

[[visible]]
void lushGrassGeometry(realitykit::geometry_parameters params)
{
    float3 root = params.geometry().model_position();
    float2 extra = extraIn(params.geometry().uv1().x), shape = float2(extra.x, params.geometry().uv1().y);
    float2 hang = extra.y < -0.5 ? float2(0.0) : params.geometry().normal().xz;
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    texture2d<half> news = params.textures().specular();
    float seed = data.x, blade = floor(data.y * 4.0 + 0.5), rich = custom.y;
    float3 wind = lushWind(root, clockIn(news), rich), push = float3(0.0);
    float shade = 0.0;
    if (rich > 0.0) {
        for (uint i = 0; i < 8; i++) {
            float4 one = lushPush(root, newsAt(news, i * 2), newsAt(news, i * 2 + 1).x) * rich;
            push += one.xyz;
            shade = max(shade, one.w);
        }
    }
    float3 at = lushBlade(root, data.z * 0.3, seed, blade, shape, lushGrassUp(root, seed, custom.x) * staying(custom.w, data.w), wind, push, custom.z * lushBladeWidth(root, newsAt(news, 16).xyz), hang);
    float4 ground = groundIn(params.textures().metallic(), root);
    float3 color = lushBladeColor(paintAt(params, 2.0), root, lushBladeShade(seed, blade), shape.y, ground.z * (1.0 - shade * 0.85), min(ground.y / 0.86, 1.0), wind.y);
    params.geometry().set_color(plantColor(params, color));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushBloomGeometry(realitykit::geometry_parameters params)
{
    float3 root = params.geometry().model_position();
    float2 shape = params.geometry().uv1();
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    texture2d<half> news = params.textures().specular();
    float seed = data.x, part = floor(data.y * 4.0 + 0.5), up = smoothstep(0.0, 0.3, custom.x * 1.3 - seed) * staying(custom.w, data.w), shade = 0.0;
    float3 eye = newsAt(news, 16).xyz;
    // 不挡小动物的脸：快慢机器都要
    for (uint i = 0; i < 8; i++) {
        float4 foot = newsAt(news, i * 2);
        up *= lushMakeWay(root, foot, eye);
        shade = max(shade, lushPush(root, foot, newsAt(news, i * 2 + 1).x).w);
    }
    float3 at = lushBloom(root, data.z * 0.3, seed, part, shape, up, lushWind(root, clockIn(news), custom.y));
    params.geometry().set_color(plantColor(params, lushBloomColor(paintAt(params, 1.0), part, shape, groundIn(params.textures().metallic(), root).z * (1.0 - shade * 0.85))));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushLeafGeometry(realitykit::geometry_parameters params)
{
    float3 root = params.geometry().model_position(), n = normalize(params.geometry().normal());
    float2 extra = extraIn(params.geometry().uv1().x), shape = float2(extra.x, params.geometry().uv1().y);
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    float turn = extra.y < 0.5 ? -1.0 : (extra.y - 1.0) / 254.0;
    float seed = data.x, clock = clockIn(params.textures().specular());
    float3 at = lushLeaf(root, n, data.z * 0.3, seed, shape, smoothstep(0.0, 0.3, custom.x * 1.3 - seed) * staying(custom.w, data.w), lushWind(root, clock, custom.y), clock, turn);
    float2 light = lightAt(params, root + n * 0.14);
    params.geometry().set_color(plantColor(params, lushLeafColor(paintAt(params, 1.0), n, seed, shape.y, light.x, light.y, turn)));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushPlantSurface(realitykit::surface_parameters params)
{
    toonOutput(params, float3(0.0));
    params.surface().set_emissive_color(half3(params.geometry().color().rgb) * 2.0h);
}
