#include "ToonShared.h"
#include "LushMath.h"

// 森林新画面：把 LushMath.h 的算法接到 RealityKit 上。由 Lush.swift 安上去，关掉「新画面」时这个文件一行都不会跑。
//
// 每个材质的几个空位这样用（和 Lush.swift 的 dress、LushAir 对应）：
//   roughness：scale 活过来几成；贴图是云图（颜色已乘厚度，a 是厚度）
//   metallic：scale 颜色深浅变化有多明显；贴图是水面离岸多远，天空上换成她涂了哪里（颜色已乘涂了几成，a 是几成）
//   specular：scale 不用；贴图是每帧的消息（小动物、眼睛、时间）
//   clearcoat：scale 1 是完整的画法，0 是省着画（慢的机器）

/// 每帧的消息：一行 19 个点。0~15 是 8 只小动物，每只两个点（位置和宽，再加多高）；16 是眼睛；17 是时间（整数、小数、过了几个 1024 秒）；18 是她涂的天空的平均颜色和涂了几成。
static float4 newsAt(texture2d<half> news, uint i) { return float4(news.read(uint2(i, 0))); }
static float clockIn(texture2d<half> news) { float4 t = newsAt(news, 17); return t.z * 1024.0 + t.x + t.y; }

static float4 cloudIn(texture2d<half> clouds, float3 d, float clock)
{
    constexpr sampler s(filter::linear, s_address::repeat, t_address::clamp_to_edge);
    return float4(clouds.sample(s, lushCloudSpot(d, clock), level(0.0)));
}

/// 新画面的颜色要准；life 是 0 时和 toonOutput 一样，没涂的地方不变。
static void lushOutput(realitykit::surface_parameters params, float3 seen, float life) { toonOutput(params, mix(seen, lushTrue(seen), life)); }

static bool onStage(float3 at) { return at.y < -100.0; } // 画板的小预览，见 toonLight

// ---- 原来的模型 ----

/// 涂好的东西有了手感，颜色深深浅浅。没涂的（活过来 0 成）和 toonSurface 一模一样。
[[visible]]
void lushSurface(realitykit::surface_parameters params)
{
    float3 seen = toonPaper(params), at = params.geometry().world_position();
    float alive = onStage(at) ? 0.0 : params.material_constants().roughness_scale();
    if (alive > 0.0) { seen = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, params.material_constants().clearcoat_scale()); }
    lushOutput(params, toonLight(params, seen, 0.0), alive);
}

/// 河和池塘：波纹、映着天、岸边白沫。
[[visible]]
void lushWaterSurface(realitykit::surface_parameters params)
{
    float3 seen = toonPaper(params), at = params.geometry().world_position();
    float alive = onStage(at) ? 0.0 : params.material_constants().roughness_scale(), glint = 0.0;
    if (alive > 0.0) {
        float rich = params.material_constants().clearcoat_scale(), clock = clockIn(params.textures().specular());
        float3 paint = lushGrain(seen, at, params.material_constants().metallic_scale() * alive, rich);
        float3 v = normalize(params.geometry().view_direction()), n = lushRipple(at.xz, clock), r = reflect(-v, n);
        float3 sky = rich > 0.5 ? lushHeaven(r, cloudIn(params.textures().roughness(), r, clock)) : lushBlue(r);
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float deep = saturate(float(params.textures().metallic().sample(s, at.xz / 15.0 + 0.5, level(0.0)).r) * 2.0 - 1.0);
        float4 water = lushWater(paint, at, n, v, sky, deep, clock);
        seen = mix(paint, water.rgb, alive);
        glint = water.w * alive;
    }
    lushOutput(params, toonLight(params, seen, glint), alive);
}

/// 天空：直接画在原来的天空球上，跟着涂好的多少慢慢亮起来。
[[visible]]
void lushSkySurface(realitykit::surface_parameters params)
{
    float3 at = params.geometry().world_position(), seen = toonLight(params, toonPaper(params), 0.0);
    float life = onStage(at) ? 0.0 : params.material_constants().roughness_scale();
    if (life > 0.0) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        float2 uv = params.geometry().uv0();
        float4 ink = float4(params.textures().metallic().sample(s, float2(uv.x, 1.0 - uv.y), level(0.0)));
        float4 her = float4(toonLight(params, ink.rgb / max(ink.a, 0.004), 0.0), ink.a);
        float3 d = normalize(at);
        texture2d<half> news = params.textures().specular();
        seen = lushSky(seen, d, cloudIn(params.textures().roughness(), d, clockIn(news)), her, newsAt(news, 18), life);
    }
    lushOutput(params, seen, life);
}

/// 岛底下的云海鼓成蓬松的云。
[[visible]]
void lushSeaGeometry(realitykit::geometry_parameters params)
{
    float3 normal = params.geometry().normal();
    float size = length(normal), life = params.material_constants().roughness_scale();
    if (size < 1e-4 || life <= 0.0) { return; }
    params.geometry().set_model_position_offset(normal / size * lushPuff(params.geometry().world_position()) * life);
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
        seen = mix(seen, lushWarm(cloud, mine.rgb, mine.a), life);
    }
    lushOutput(params, seen, life);
}

// ---- 草、花、叶 ----
// 每个点的数据（LushMesh.swift）：position 是根在哪；uv0 是根在孩子那张纸上的位置（已经是从上往下数）；
// uv1 是在这片草叶、花瓣、叶子上的哪里；color 是随机数、第几片（÷ 4）、多大（÷ 0.3 米）。
// 材质的 custom_parameter：x 活过来几成，y 完整画法还是省着画，z 草叶加宽几倍。
// 颜色在顶点里算好，片元只管填色，草再多也不怕。

static float3 paintAt(realitykit::geometry_parameters params, float mip)
{
    constexpr sampler s(filter::linear, mip_filter::linear, address::clamp_to_edge);
    return pow(max(float3(params.textures().base_color().sample(s, params.geometry().uv0(), level(mip)).rgb), 0.0), 1.0 / 2.2);
}

/// 晒到几成太阳、看得到几成天。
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
    float3 at = lushBlade(root, data.z * 0.3, seed, blade, shape, lushGrassUp(root, seed, custom.x), wind, push, custom.z);
    float2 light = lightAt(params, root + float3(0.0, 0.14, 0.0));
    float3 color = lushBladeColor(paintAt(params, 2.0), root, lushBladeShade(seed, blade), shape.y, light.x * (1.0 - shade * 0.85), light.y, wind.y);
    params.geometry().set_color(float4(color, 1.0));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushBloomGeometry(realitykit::geometry_parameters params)
{
    float3 root = params.geometry().model_position();
    float2 shape = params.geometry().uv1();
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    texture2d<half> news = params.textures().specular();
    float seed = data.x, part = floor(data.y * 4.0 + 0.5), up = smoothstep(0.0, 0.3, custom.x * 1.3 - seed), shade = 0.0;
    float3 eye = newsAt(news, 16).xyz;
    // 不挡小动物的脸：快慢机器都要
    for (uint i = 0; i < 8; i++) {
        float4 foot = newsAt(news, i * 2);
        up *= lushMakeWay(root, foot, eye);
        shade = max(shade, lushPush(root, foot, newsAt(news, i * 2 + 1).x).w);
    }
    float3 at = lushBloom(root, data.z * 0.3, seed, part, shape, up, lushWind(root, clockIn(news), custom.y));
    float2 light = lightAt(params, root + float3(0.0, 0.2, 0.0));
    params.geometry().set_color(float4(lushBloomColor(paintAt(params, 1.0), part, shape, light.x * (1.0 - shade * 0.85)), 1.0));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushLeafGeometry(realitykit::geometry_parameters params)
{
    float3 root = params.geometry().model_position(), n = normalize(params.geometry().normal());
    float2 shape = params.geometry().uv1();
    float4 data = params.geometry().color(), custom = params.uniforms().custom_parameter();
    float seed = data.x, clock = clockIn(params.textures().specular());
    float3 at = lushLeaf(root, n, data.z * 0.3, seed, shape, smoothstep(0.0, 0.3, custom.x * 1.3 - seed), lushWind(root, clock, custom.y), clock);
    float2 light = lightAt(params, root + n * 0.14);
    params.geometry().set_color(float4(lushLeafColor(paintAt(params, 1.0), n, seed, shape.y, light.x, light.y), 1.0));
    params.geometry().set_model_position_offset(at - root);
}

[[visible]]
void lushPlantSurface(realitykit::surface_parameters params)
{
    lushOutput(params, float3(params.geometry().color().rgb), 1.0);
}
