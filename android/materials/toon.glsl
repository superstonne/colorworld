    precision highp float;
LUSH_MATH

    /// 提前算好的光，和 ToonShared.h 的 stored 是同一段：x 晒不晒得到太阳，y 看得到多少天。
    float2 stored(float3 p) {
        float3 res = float3(120.0, 56.0, 120.0);
        float2 tiles = float2(8.0, 7.0);
        float3 q = (p - float3(-7.5, -1.0, -7.5)) / float3(15.0, 7.0, 15.0) * res;
        if (any(lessThan(q, float3(0.0))) || any(greaterThan(q, res))) { return float2(1.0); }
        float2 cell = clamp(q.xz, float2(0.5), res.xz - 0.5);
        float y = clamp(q.y - 0.5, 0.0, res.y - 1.0), low = floor(y), high = min(low + 1.0, res.y - 1.0);
        float2 a = textureLod(materialParams_light, (float2(mod(low, tiles.x), floor(low / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
        float2 b = textureLod(materialParams_light, (float2(mod(high, tiles.x), floor(high / tiles.x)) * res.xz + cell) / (tiles * res.xz), 0.0).rg;
        return mix(a, b, y - low);
    }
