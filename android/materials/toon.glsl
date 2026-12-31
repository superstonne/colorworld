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

    /// 打光，同 ToonShared.h 的 toonShade。
    float3 toonLight(float3 seen, float3 at, float3 n, float3 v) {
        float2 light = stored(at + n * 0.14);
        float lit = smoothstep(0.08, 0.92, light.x), high = n.y * 0.5 + 0.5;
        float sun = smoothstep(-0.15, 0.75, dot(n, normalize(float3(-0.62, 0.8, 0.42)))) * lit;
        float3 shade = mix(mix(float3(0.74, 0.70, 0.78), float3(0.83, 0.835, 0.92), high), float3(1.045, 1.02, 0.98), sun);
        shade += 0.12 * high * pow(1.0 - clamp(dot(n, v), 0.0, 1.0), 3.0);
        return seen * shade * mix(float3(0.62, 0.56, 0.68), float3(1.0), smoothstep(0.05, 0.72, light.y));
    }
