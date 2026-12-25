#include "ToonShared.h"
#include "LushMath.h"

// 森林新画面：把 LushMath.h 的算法接到 RealityKit 上。由 Lush.swift 安上去，关掉「新画面」时这个文件一行都不会跑。
//
// 每个材质的几个空位这样用（和 Lush.swift 的 dress、LushAir 对应）：
//   roughness：scale 活过来几成；贴图是云图（颜色已乘厚度，a 是厚度）
//   metallic：scale 颜色深浅变化有多明显；贴图是地面图（红：水面离岸多远，绿：看得到几成天，蓝：晒到几成太阳，a：地面多高），天空上换成她涂了哪里（颜色已乘涂了几成，a 是几成）
//   specular：scale 不用；贴图是每帧的消息（小动物、眼睛、时间）
//   clearcoat：scale 1 是完整的画法，0 是省着画（慢的机器）

/// 每帧的消息：一行 19 个点。0~15 是 8 只小动物，每只两个点（位置和宽，再加多高、是不是在水里）；16 是眼睛（w 是 1 就不换成 P3）；17 是时间（整数、小数、过了几个 1024 秒）和新画面打开了几成；18 是她涂的天空的平均颜色和涂了几成。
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

/// 新画面里每一样东西最后都走这里，没涂的奶白也是（seen 是 sRGB）。
/// 新画面刚打开的一两秒里从旧画面的亮度慢慢换成准的，不会一下子变亮。
static void lushOutput(realitykit::surface_parameters params, float3 seen)
{
    seen = toonHour(params.textures().emissive_color(), clamp(seen, 0.0, 1.0), params.geometry().world_position(), toonOwn(params));
    toonOutput(params, seen);
    float4 told = newsAt(params.textures().specular(), 16), time = newsAt(params.textures().specular(), 17);
    float3 before = lushWide(lushLinear(clamp(seen, 0.0, 1.0))) * 1.49;
    params.surface().set_emissive_color(half3(mix(before, lushSend(seen, told.w), time.w)));
}

static bool onStage(float3 at) { return at.y < -100.0; } // 画板的小预览，见 toonLight

/// 平铺在地上的（草地、小路、水）：石头和荷叶边的柔影从地面图里查，比立体的格子细；小动物的影子也落在上面。
static float3 groundLight(realitykit::surface_parameters params, float3 seen, float glint, float alive, float4 ground)
{
    float3 at = params.geometry().world_position(), n = normalize(params.geometry().normal());
    float2 light = stored(params.textures().emissive_color(), at + n * 0.14);
    float on = lushOnGround(ground, at.y, n.y) * alive, dim = 0.0;
    if (on > 0.0 && params.material_constants().clearcoat_scale() > 0.5) {
        texture2d<half> news = params.textures().specular();
        for (uint i = 0; i < 8; i++) { dim = max(dim, lushPush(at, newsAt(news, i * 2), newsAt(news, i * 2 + 1).x).w); }
    }
    return toonShade(params, seen * mix(1.0, lushBank(ground.x, n.y), alive), glint, mix(toonLit(light), ground.z * (1.0 - dim * 0.85), on), mix(toonHollow(light), lushHollow(ground.y), on));
}

/// 立体的东西：格子有 12 厘米，只查一点时细木头上会有一块块深斑。往外、往四周多查几点取平均。
static float3 thingLight(realitykit::surface_parameters params, float3 seen, float alive)
{
    if (params.material_constants().clearcoat_scale() < 0.5) { return toonLight(params, seen, 0.0); }
    float3 at = params.geometry().world_position(), n = normalize(params.geometry().normal());
    float3 side = normalize(cross(n, abs(n.y) < 0.9 ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0))), up = cross(side, n);
    texture2d<half> volume = params.textures().emissive_color();
    float2 one = stored(volume, at + n * 0.14), far = (stored(volume, at + n * 0.2 + side * 0.1) + stored(volume, at + n * 0.2 - side * 0.1)
        + stored(volume, at + n * 0.2 + up * 0.1) + stored(volume, at + n * 0.2 - up * 0.1)) * 0.25;
    float2 light = mix(one, far, 0.8 * alive);
    return toonShade(params, seen, 0.0, toonLit(light), toonHollow(light));
}

// ---- 原来的模型 ----

/// 涂好的东西有了手感，颜色深深浅浅。没涂的（活过来 0 成）和 toonSurface 一模一样。
[[visible]]
void lushSurface(realitykit::surface_parameters params)
{
    float3 seen = toonPaper(params), at = params.geometry().world_position();
    if (onStage(at)) { toonOutput(params, toonLight(params, seen, 0.0)); return; }
    float alive = params.material_constants().roughness_scale();
    seen = lushOwn(seen);
    if (alive > 0.0) { seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, params.material_constants().clearcoat_scale()); }
    lushOutput(params, thingLight(params, seen, alive));
}

/// 草地、沙地、小路。
[[visible]]
void lushGroundSurface(realitykit::surface_parameters params)
{
    float3 seen = toonPaper(params), at = params.geometry().world_position();
    if (onStage(at)) { toonOutput(params, toonLight(params, seen, 0.0)); return; }
    float alive = params.material_constants().roughness_scale();
    seen = lushOwn(seen);
    if (alive > 0.0) { seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, params.material_constants().clearcoat_scale()); }
    lushOutput(params, groundLight(params, seen, 0.0, alive, groundIn(params.textures().metallic(), at)));
}

/// 河和池塘：波纹、映着天、岸边白沫。
[[visible]]
void lushWaterSurface(realitykit::surface_parameters params)
{
    float3 seen = toonPaper(params), at = params.geometry().world_position();
    if (onStage(at)) { toonOutput(params, toonLight(params, seen, 0.0)); return; }
    float alive = params.material_constants().roughness_scale();
    if (alive > 0.0) {
        float rich = params.material_constants().clearcoat_scale(), clock = clockIn(params.textures().specular());
        float3 paint = lushGrain(lushOwn(seen), at, params.material_constants().metallic_scale() * alive, rich);
        float3 v = normalize(params.geometry().view_direction()), n = lushRipple(at.xz, clock), r = reflect(-v, n);
        float3 sky = rich > 0.5 ? lushHeaven(r, cloudIn(params.textures().roughness(), r, clock)) : lushBlue(r);
        float4 ground = groundIn(params.textures().metallic(), at);
        float deep = saturate(ground.x * 2.0 - 1.0);
        float4 water = lushWater(paint, at, n, v, sky, deep, clock);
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
    float3 at = params.geometry().world_position(), seen = toonLight(params, toonPaper(params), 0.0);
    if (onStage(at)) { toonOutput(params, seen); return; }
    float life = params.material_constants().roughness_scale();
    seen = lushOwn(seen);
    if (life > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = params.geometry().uv0();
        float4 ink = float4(params.textures().metallic().sample(s, float2(uv.x, 1.0 - uv.y), level(0.0)));
        float4 her = float4(ink.rgb / max(ink.a, 0.004), ink.a);   // 她的颜色是按 sRGB 存的，不用换；天空不打光，不然背光那边发暗发紫
        float3 d = normalize(at);
        texture2d<half> news = params.textures().specular();
        seen = lushSky(seen, d, cloudIn(params.textures().roughness(), d, clockIn(news)), her, newsAt(news, 18), life);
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
        float3 back = mix(lushBlue(d), mine.rgb, mine.a) * (1.0 - high.a) + lushWarm(high.rgb, mine.rgb, mine.a);
        float3 cloud = lushSea(at, normalize(params.geometry().normal()), v, back, clock, distance(eye, at));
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
    float3 back = mix(lushBlue(-v), mine.rgb, mine.a);
    // 朝上几成存在 uv0.x 里
    float4 cloud = lushMist(at, normalize(params.geometry().normal()), v, back, clockIn(news), distance(newsAt(news, 16).xyz, at), params.geometry().uv0().x);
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
// 材质的 custom_parameter：x 活过来几成，y 完整画法还是省着画，z 草叶加宽几倍。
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

static float3 paintAt(realitykit::geometry_parameters params, float mip)
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    return lushOwn(pow(max(float3(params.textures().base_color().sample(s, params.geometry().uv0(), level(mip)).rgb), 0.0), 1.0 / 2.2));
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
    float2 shape = params.geometry().uv1();
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    texture2d<half> news = params.textures().specular();
    float seed = data.x, blade = floor(data.y * 4.0 + 0.5), rich = custom.y;
    float3 wind = lushWind(root, clockIn(news), rich), push = float3(0.0);
    float shade = 0.0;
    if (rich > 0.5) {
        for (uint i = 0; i < 8; i++) {
            float4 one = lushPush(root, newsAt(news, i * 2), newsAt(news, i * 2 + 1).x);
            push += one.xyz;
            shade = max(shade, one.w);
        }
    }
    float3 at = lushBlade(root, data.z * 0.3, seed, blade, shape, lushGrassUp(root, seed, custom.x) * staying(custom.w, data.w), wind, push, custom.z * lushBladeWidth(root, newsAt(news, 16).xyz));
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
    float2 shape = params.geometry().uv1();
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    float seed = data.x, clock = clockIn(params.textures().specular());
    float3 at = lushLeaf(root, n, data.z * 0.3, seed, shape, smoothstep(0.0, 0.3, custom.x * 1.3 - seed) * staying(custom.w, data.w), lushWind(root, clock, custom.y), clock);
    float2 light = lightAt(params, root + n * 0.14);
    params.geometry().set_color(plantColor(params, lushLeafColor(paintAt(params, 1.0), n, seed, shape.y, light.x, light.y)));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushPlantSurface(realitykit::surface_parameters params)
{
    toonOutput(params, float3(0.0));
    params.surface().set_emissive_color(half3(params.geometry().color().rgb) * 2.0h);
}
