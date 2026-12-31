"""把一个世界的 usdz 转成安卓用的 glb，放进 android/app/src/main/assets/models/<世界>/。

用法：python android/tools/pack.py [世界…]，不写就全转一遍，不到一分钟。转出来的不进仓库，云端打包时现转。
要装 Blender（环境变量 BLENDER 可以指定位置）。转换本身用网页版那份 playground/tools/convert.py。
"""
import json
import os
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BLENDER = os.environ.get("BLENDER", "C:/Program Files/Blender Foundation/Blender 5.2/blender.exe")


def white_png():
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    rows = (b"\0" + b"\xff" * 12) * 4
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 4, 4, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")


def tidy(path):
    """描边是翻过来的外壳，只画一面才对；涂色的材质先贴一张白纸，App 里再换成她的画。"""
    raw = path.read_bytes()
    size = struct.unpack("<I", raw[12:16])[0]
    doc = json.loads(raw[20:20 + size])
    data = bytearray(raw[28 + size:])
    data += b"\0" * (-len(data) % 4)
    view = len(doc.setdefault("bufferViews", []))
    png = white_png()
    doc["bufferViews"].append({"buffer": 0, "byteOffset": len(data), "byteLength": len(png)})
    data += png + b"\0" * (-len(png) % 4)
    doc.setdefault("images", []).append({"bufferView": view, "mimeType": "image/png"})
    doc.setdefault("textures", []).append({"source": len(doc["images"]) - 1})
    white = len(doc["textures"]) - 1
    for m in doc["materials"]:
        m.pop("doubleSided", None)
        look = m.setdefault("pbrMetallicRoughness", {})
        look["metallicFactor"], look["roughnessFactor"] = 0, 1
        if m["name"].startswith("paint_") and "baseColorTexture" not in look:
            look["baseColorTexture"] = {"index": white}
            look.pop("baseColorFactor", None)
    doc["buffers"][0]["byteLength"] = len(data)
    text = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode()
    text += b" " * (-len(text) % 4)
    path.write_bytes(struct.pack("<III", 0x46546C67, 2, 28 + len(text) + len(data)) + struct.pack("<II", len(text), 0x4E4F534A) + text
                     + struct.pack("<II", len(data), 0x004E4942) + bytes(data))


def is_sound(path):
    """Blender 读骨架时偶尔会把一根骨头读坏（城堡独角兽的下巴飞出去几千公里），再转一次就好。
    好的骨头绑定时只有转动和移动：行列式是 1，也不会离得很远。"""
    raw = path.read_bytes()
    size = struct.unpack("<I", raw[12:16])[0]
    doc, data = json.loads(raw[20:20 + size]), raw[28 + size:]
    for skin in doc.get("skins", []):
        at = doc["accessors"][skin["inverseBindMatrices"]]
        start = doc["bufferViews"][at["bufferView"]].get("byteOffset", 0) + at.get("byteOffset", 0)
        for k in range(at["count"]):
            a, b, c, _, d, e, f, _, g, h, i, _, *move = struct.unpack_from("<16f", data, start + k * 64)
            size = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g)
            if abs(size - 1) > 0.01 or max(map(abs, move)) > 100:
                return False
    return True


def main(name):
    world = ROOT / "ios/ColorWorld/Resources/worlds" / name
    pack = json.loads((world / "world.json").read_text(encoding="utf-8"))
    out = ROOT / "android/app/src/main/assets/models" / name
    out.mkdir(parents=True, exist_ok=True)
    keep = ["paint_" + e["id"] for e in pack["elements"] if e.get("blank") == "model"]
    jobs = [{"in": (world / pack["scene"]).as_posix(), "out": (out / "scene.glb").as_posix(), "keep": keep}]
    for e in pack["elements"]:
        if e["kind"] == "actor":
            jobs.append({"in": (world / e["file"]).as_posix(), "out": (out / (e["id"] + ".glb")).as_posix(), "keep": []})
    todo = jobs
    for _ in range(6):
        with tempfile.TemporaryDirectory() as box:
            note = Path(box) / "jobs.json"
            note.write_text(json.dumps({"jobs": todo}), encoding="utf-8")
            subprocess.run([BLENDER, "-b", "--python-exit-code", "1", "--python", str(ROOT / "playground/tools/convert.py"), "--", str(note)],
                           check=True, stdout=subprocess.DEVNULL)
        todo = [job for job in todo if not is_sound(Path(job["out"]))]
        if not todo:
            break
        print("骨头读坏了，重转：", [Path(job["out"]).name for job in todo])
    else:
        sys.exit("转了六次还是坏的")
    for job in jobs:
        tidy(Path(job["out"]))
        print(Path(job["out"]).name, Path(job["out"]).stat().st_size // 1024, "KB")


for one in sys.argv[1:] or sorted(p.parent.name for p in (ROOT / "ios/ColorWorld/Resources/worlds").glob("*/world.json")):
    main(one)
