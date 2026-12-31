"""把 android/materials/*.mat 编成 Filament 认的材质，放进 App 的资源里。
用法：python3 mats.py <matc>。LUSH_MATH 那一行换成 iPad 的 LushMath.h（Metal 和 GLSL 都认得的写法，只去掉 static）。"""
import pathlib
import re
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
shared = (root / "ios/ColorWorld/World/LushMath.h").read_text(encoding="utf-8")
shared = re.sub(r"//[^\n]*", "", re.sub(r"^#.*$", "", shared, flags=re.M)).replace("static ", "").replace("atan2(", "atan(")
shared = re.sub(r"\n\s*\n+", "\n", shared)
out = root / "android/app/src/main/assets/materials"
out.mkdir(parents=True, exist_ok=True)
for one in sorted((root / "android/materials").glob("*.mat")):
    text = one.read_text(encoding="utf-8").replace("TOON\n", (root / "android/materials/toon.glsl").read_text(encoding="utf-8"))
    text = re.sub(r"//[^\n]*", "", text).replace("LUSH_MATH", shared)
    with tempfile.TemporaryDirectory() as folder:
        made = pathlib.Path(folder) / one.name
        made.write_text(text, encoding="utf-8")
        to = out / (one.stem + ".filamat")
        subprocess.run([sys.argv[1], "-p", "mobile", "-a", "opengl", "-a", "vulkan", "-o", str(to), str(made)], check=True)
        print(one.name, to.stat().st_size)
