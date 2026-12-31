"""把 android/materials/*.mat 编成 Filament 认的材质，放进 App 的资源里。
用法：python3 mats.py <matc>。LUSH_MATH、HOUR_MATH 那一行换成 iPad 的 LushMath.h、HourMath.h（Metal 和 GLSL 都认得的写法，只去掉 static）。"""
import pathlib
import re
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]


def plain(name):
    text = (root / "ios/ColorWorld/World" / name).read_text(encoding="utf-8")
    text = re.sub(r"//[^\n]*", "", re.sub(r"^#.*$", "", text, flags=re.M)).replace("static ", "").replace("atan2(", "atan(")
    return re.sub(r"\n\s*\n+", "\n", text)


shared, hour = plain("LushMath.h"), plain("HourMath.h")


def coat():
    """毛、皮、眼珠的颜色：从 iPad 的 CoatShared.h 里把算式抽出来，跟引擎要东西的几处换成这边的写法。"""
    text = (root / "ios/ColorWorld/World/CoatShared.h").read_text(encoding="utf-8")
    text = re.sub(r"//[^\n]*", "", text)
    out = "float3 coatNormal;\nfloat3 coatView;\n"
    for name in ("float3 coatSun(", "float furHash(", "float2 furStrand(", "float3 furTone(", "float3 furMouth(", "float3 furSeen(", "float3 furLit(", "float3 eyeSeen("):
        start = text.index("static " + name)
        end = min(k for k in (text.find("}\n\n", start), text.find("}\nstatic", start), len(text)) if k > 0)
        out += text[start:end] + "}\n"
    for old, new in (
        ("static ", ""), ("realitykit::surface_parameters params, float3 own)", "float4 ball, float2 paper, float3 own)"),
        ("realitykit::surface_parameters params, ", ""),
        ("params.geometry().normal()", "coatNormal"), ("params.geometry().view_direction()", "coatView"),
        ("float4 ball = params.geometry().custom_attribute();", ""),
        ("float2 b = ball.xy, uv = params.geometry().uv0(), paper = float2(uv.x, 1.0 - uv.y);", "float2 b = ball.xy;"),
        ("constexpr sampler s(filter::linear, address::clamp_to_edge);", ""),
        ("params.textures().base_color().sample(s, spot, level(0.0)).rgb", "textureLod(materialParams_paper, spot, 0.0).rgb"),
        ("0.0), 1.0 / 2.2)", "0.0), float3(1.0 / 2.2))"), ("atan2(", "atan("), ("saturate(", "coatClamp("),
    ):
        out = out.replace(old, new)
    assert "params." not in out, out[out.index("params.") - 80:][:200]
    return "float coatClamp(float x) { return clamp(x, 0.0, 1.0); }\n" + out


out = root / "android/app/src/main/assets/materials"
out.mkdir(parents=True, exist_ok=True)
for one in sorted((root / "android/materials").glob("*.mat")):
    text = one.read_text(encoding="utf-8").replace("TOON\n", (root / "android/materials/toon.glsl").read_text(encoding="utf-8"))
    text = re.sub(r"//[^\n]*", "", text).replace("LUSH_MATH", shared).replace("HOUR_MATH", hour).replace("COAT_MATH", coat())
    with tempfile.TemporaryDirectory() as folder:
        made = pathlib.Path(folder) / one.name
        made.write_text(text, encoding="utf-8")
        to = out / (one.stem + ".filamat")
        subprocess.run([sys.argv[1], "-p", "mobile", "-a", "opengl", "-a", "vulkan", "-o", str(to), str(made)], check=True)
        print(one.name, to.stat().st_size)
