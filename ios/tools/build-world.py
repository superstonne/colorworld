#!/usr/bin/env python3
"""把一个世界的 Blender 交付物做成 App 能读的 3D 内容包。格式约定见 docs/ASSET-CONTRACT.md。

输入
    content/worlds/<id>/world.src.json         名字、英语词、走路动作倍速（App 和美术之间不归 Blender 管的部分）
    content/worlds/<id>/blender/manifest.json  元素、位置、动作帧段、镜头、门
    content/worlds/<id>/blender/export/        scene.usdz、actors/*.usdz、paint/<元素>/(lines.png, regions.png, camera.json)

输出 ios/ColorWorld/Resources/worlds/<id>/
    world.json、scene.usdz、actors/*.usdz
    elements/<元素>/labels.bin   色块编号 1600×1200 UInt16，raw deflate（iOS NSData .zlib 能解）
    elements/<元素>/lines.png    线稿
    elements/<元素>/sheet.json   哪些块属于元素
    elements/<元素>/base.png     没涂时的样子（80×60），只有天空这种 blank 是 model 的才有

用法：python ios/tools/build-world.py forest
      python ios/tools/build-world.py forest --words            只更新名字、词和类型，不用 Blender 交付物
      python ios/tools/build-world.py forest --cast             只更新说话人（cast.json：脸、嘴、声音）
      python ios/tools/build-world.py seaside --wear            只更新小动物穿的衣服（content/worlds/<id>/wear/，见 docs/WEAR.md）
      python ios/tools/build-world.py forest --mouths           给已经打好的包补上会张嘴的下巴（cast.json 里写了 jaw 的，见 mouths.py）
      python ios/tools/build-world.py forest --export export_v2   用第 2 版交付物（manifest.json 在 export_v2 里面）
      python ios/tools/build-world.py forest --bases    只从已有的 scene.usdz 重新取 base.png，不用 Blender 交付物
      python ios/tools/build-world.py forest --fine 文件夹   放进精致的模型（和原来的并排，家长能换回）
"""
from __future__ import annotations

import importlib.util
import io
import json
import re
import shutil
import sys
import zipfile
import zlib
from pathlib import Path

import numpy as np
from PIL import Image

# 精致的模型能换哪些文件（还有 actors/ 里的）；涂色纸不能换
FINE_FILES = {"scene.usdz", "lush.json", "lush.bin", "lush-form.bin", "lush-demo.json"}

ROOT = Path(__file__).resolve().parents[2]
W, H = 1600, 1200
MIN_REGION = 80
EXTRA_WORDS = ("zh", "size", "also", "count", "where", "can", "cannot", "body", "wear", "lost")  # world.src.json 里不一定写的词，见 docs/CONTENT.md
TRAITS = ("place", "backdrop", "tone", "isSpread", "earnsColors", "visitSound")  # 从 content/types.json 来，world.src.json 里写了的优先


class BuildError(Exception):
    pass


_spec = importlib.util.spec_from_file_location("thin_lines", Path(__file__).with_name("thin-lines.py"))
thin_lines = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(thin_lines)
_mouths = importlib.util.spec_from_file_location("mouths", Path(__file__).with_name("mouths.py"))
mouths = importlib.util.module_from_spec(_mouths)
_mouths.loader.exec_module(mouths)


def type_of(eid: str, info: dict, types: dict) -> str | None:
    """这样东西是哪一类：写了 type 就用它；没写就看 id（tree2 是 tree，tree_big 也是 tree）。认不出是 None。"""
    if "type" in info:
        return info["type"] if info["type"] in types else None
    base = re.sub(r"\d+$", "", eid)
    return next((name for name in (base, base.split("_")[0]) if name in types), None)


def describe(item: dict, info: dict, types: dict) -> None:
    """把 world.src.json 里的名字、词和类型带来的特点写进一个元素。--words 时也走这里，所以先清掉旧的。"""
    item.update(name=info["name"], word=info.get("word"), say=info.get("say"))
    for key in EXTRA_WORDS:
        item.pop(key, None)
        if key in info:
            item[key] = info[key]
    traits = {}
    if item["kind"] == "scenery":
        kind = type_of(item["id"], info, types)
        if kind is None:
            raise BuildError(f"{item['id']}: 不知道是哪一类，在 world.src.json 给它写 type（类型见 content/types.json，普通东西写 thing）")
        traits = types[kind]
    for key in TRAITS:
        item.pop(key, None)
        if key in info or key in traits:
            item[key] = info.get(key, traits.get(key))


def load_types() -> dict:
    return json.loads((ROOT / "content" / "types.json").read_text(encoding="utf-8"))["types"]


def sheet(element: str, src: Path, dst: Path, bands: list[str] | None = None) -> int:
    """regions.png（每块一种纯色，外面纯黑）→ labels.bin + sheet.json；lines.png 原样复制。返回色块数。
    bands 是彩虹色带在 regions.png 里的颜色（从外到内），写进 sheet.json 的 bands（色块编号）。"""
    regions = np.array(Image.open(src / "regions.png").convert("RGB"), dtype=np.uint8)
    if regions.shape[:2] != (H, W):
        raise BuildError(f"{element}: regions.png 不是 {W}×{H}")
    lines = Image.open(src / "lines.png")
    if lines.size != (W, H):
        raise BuildError(f"{element}: lines.png 不是 {W}×{H}")
    key = (regions[..., 0].astype(np.uint32) << 16) | (regions[..., 1].astype(np.uint32) << 8) | regions[..., 2]
    colors, inverse, counts = np.unique(key, return_inverse=True, return_counts=True)
    inverse = inverse.reshape(H, W)
    labels = np.zeros((H, W), dtype=np.uint16)
    inside = []
    next_id = 0
    outside_id = None
    for i, (color, count) in enumerate(zip(colors, counts)):
        next_id += 1
        labels[inverse == i] = next_id
        if color == 0:
            outside_id = next_id
            continue
        if count < MIN_REGION:
            raise BuildError(f"{element}: 有一块只有 {count} 像素，孩子点不中")
        inside.append(next_id)
    if not inside:
        raise BuildError(f"{element}: 没有可涂的块")
    if outside_id is None:
        raise BuildError(f"{element}: regions.png 里没有纯黑的「元素外面」")
    dst.mkdir(parents=True, exist_ok=True)
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)
    (dst / "labels.bin").write_bytes(packer.compress(labels.astype("<u2").tobytes()) + packer.flush())
    lines.save(dst / "lines.png", optimize=True)
    info = {"inside": inside}
    if bands:
        by_color = {int(c): i + 1 for i, c in enumerate(colors)}
        info["bands"] = [by_color[int(h.lstrip("#"), 16)] for h in bands]
    (dst / "sheet.json").write_text(json.dumps(info), encoding="utf-8")
    thin_lines.finish(dst)  # 粗线改细
    return len(inside)


def bases(world_id: str) -> None:
    """没涂时保留模型自带样子的元素（天空）：把模型的贴图缩成小图，App 把孩子的颜色柔和地染在上面。"""
    out = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    world = json.loads((out / "world.json").read_text(encoding="utf-8"))
    with zipfile.ZipFile(out / world["scene"]) as scene:
        for e in world["elements"]:
            if e.get("blank") != "model":
                continue
            name = f"textures/paint_{e['id']}.png"
            if name not in scene.namelist():
                raise BuildError(f"{e['id']}: scene.usdz 里没有 {name}")
            image = Image.open(io.BytesIO(scene.read(name))).convert("RGB")
            image.resize((80, 60), Image.BOX).save(out / e["sheet"] / "base.png", optimize=True)
            print(f"  {e['id']:10s} base.png")


def build(world_id: str, export_name: str = "export") -> Path:
    base = ROOT / "content" / "worlds" / world_id
    blender = base / "blender"
    export = blender / export_name
    out = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    src = json.loads((base / "world.src.json").read_text(encoding="utf-8"))
    # 第 2 版起 manifest.json 放在导出目录里；第 1 版在 blender/ 下
    manifest_file = export / "manifest.json" if (export / "manifest.json").exists() else blender / "manifest.json"
    manifest = json.loads(manifest_file.read_text(encoding="utf-8"))

    if out.exists():
        # 精致的模型是另外放进来的，重新打包时留着
        for old in out.iterdir():
            if old.name != "fine":
                shutil.rmtree(old) if old.is_dir() else old.unlink()
    (out / "actors").mkdir(parents=True)
    shutil.copy2(export / "scene.usdz", out / "scene.usdz")
    # 自己没有的模型向 world.src.json 的 borrow 里写的世界借，按先后找
    lenders = [ROOT / "content" / "worlds" / other / "blender" / "export" for other in src.get("borrow", [])]
    # 守护者之门：几个世界共用一个模型
    for door in (folder / "props" / "door.usdz" for folder in [export, *lenders]):
        if door.exists():
            shutil.copy2(door, out / "door.usdz")
            break

    if (base / "light.png").exists():  # 提前算好的光，由 playground/tools/bake-light.mjs 生成
        shutil.copy2(base / "light.png", out / "light.png")
    for name in ("lush.json", "lush.bin", "lush-form.bin", "lush-clouds.jpg", "lush-ground.png", "lush-demo.json"):  # 实景，由 playground/tools/bake-lush.mjs 生成
        if (base / name).exists():
            shutil.copy2(base / name, out / name)

    stories(world_id)
    cast(world_id)

    elements = []
    missing_words = []
    skipped = []
    types = load_types()
    for e in manifest["elements"]:
        eid = e["id"]
        info = src["elements"].get(eid)
        if info is None:
            missing_words.append(eid)
            info = {"name": eid}
        paint = export / "paint" / eid
        if e["kind"] == "actor":
            # 别的世界借来的角色（例如彩虹王国里的兔子、大小鸟）：模型和涂色纸都从那里拿
            stem = Path(e["file"]).stem
            model = next((folder / e["file"] for folder in lenders if (folder / e["file"]).exists()), None)
            if not (export / e["file"]).exists() and model:
                (export / "actors").mkdir(exist_ok=True)
                shutil.copy2(model, export / e["file"])
            borrowed = next((folder / "paint" / stem for folder in lenders if (folder / "paint" / stem).exists()), None)
            if not paint.exists() and borrowed:
                paint = borrowed
            if not (export / e["file"]).exists() or not paint.exists():
                skipped.append(eid)
                continue
        bands = [b["region"] for b in e.get("bands", [])] or None
        count = sheet(eid, paint, out / "elements" / eid, bands)
        cam = json.loads((paint / "camera.json").read_text(encoding="utf-8"))
        item = {"id": eid, "kind": e["kind"], "name": info["name"], "word": info.get("word"), "say": info.get("say"),
                "sheet": f"elements/{eid}"}
        if e["kind"] == "actor":
            # 角色的涂色相机是相对角色原点的；App 进画板前要飞到世界里的位置，这里加上角色站的位置
            home = e["home"]
            cam = dict(cam, position=[a + b for a, b in zip(cam["position"], home)],
                       lookAt=[a + b for a, b in zip(cam["lookAt"], home)])
            shutil.copy2(export / e["file"], out / e["file"])
            item.update(file=e["file"], home=home, roam=e["roam"], behavior=e["behavior"], anims=e["anims"],
                        moveRate=src.get("moveRate", {}).get(eid, 1.0), scale=e.get("scale", 1.0))
            for key in ("heading", "speed", "spots"):
                if key in e:
                    item[key] = e[key]
        else:
            item.update(entity=e["entity"], motion=e.get("motion", "none"))
        describe(item, info, types)
        item["paintCamera"] = cam
        for key in ("blank", "backdrop"):
            if key in e:
                item[key] = e[key]
        elements.append(item)
        print(f"  {eid:10s} {e['kind']:8s} {count:3d} 块  {info.get('word') or info.get('say') or ''}")

    world = {"id": manifest["id"], "version": manifest["version"], "name": src["name"], "en": src["en"],
             "level": src["level"], "heroes": src["heroes"],
             "first": src.get("first"), "leads": src.get("leads", {}), "scene": "scene.usdz", "camera": manifest["camera"], "door": manifest.get("door"),
             "elements": elements, "gems": manifest.get("gems", [])}
    headline(world, src)
    if "nav" in manifest:  # 能走的地图
        world["nav"] = manifest["nav"]
    (out / "world.json").write_text(json.dumps(world, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    add_mouths(world_id)
    bases(world_id)
    wear(world_id)
    size = sum(p.stat().st_size for p in out.rglob("*") if p.is_file()) / 1e6
    print(f"完成：{len(elements)} 个元素，内容包 {size:.1f} MB → {out}")
    if skipped:
        print("注意：这些角色的模型或涂色纸还没交付，这次先不打包：", ", ".join(skipped))
    if missing_words:
        print("注意：这些元素在 world.src.json 里没有名字和词：", ", ".join(missing_words))
    return out


def headline(world: dict, src: dict) -> None:
    """名牌上的图标、教哪几级和怎么开门，没写就用 App 里默认的；服装店、菜地，没写就没有。"""
    for key in ("symbol", "lesson", "shop", "garden", "spring", "mirror", "parade", "doing", "tent", "welcome", "patrol", "feast", "tale", "tidy", "toys", "movie", "draft"):
        world.pop(key, None)
        if key in src:
            world[key] = src[key]


def stories(world_id: str) -> None:
    """小故事：谁来演、站在哪。没有这个文件的世界就没有小故事。"""
    source = ROOT / "content" / "worlds" / world_id / "stories.json"
    if source.exists():
        shutil.copy2(source, ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id / "stories.json")
        print(f"  {world_id} 的小故事")


def wear(world_id: str) -> None:
    """小动物穿的衣服（docs/WEAR.md）：wear/<动物>/<衣服>.usdz 照原样放进包里。来源里没有的，包里也去掉。"""
    source = ROOT / "content" / "worlds" / world_id / "wear"
    target = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id / "wear"
    if target.exists():
        shutil.rmtree(target)
    models = sorted(source.glob("*/*.usdz"))
    for file in models:
        to = target / file.relative_to(source)
        to.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(file, to)
    if models:
        print(f"  {world_id} 的衣服 {len(models)} 件")


def cast(world_id: str) -> None:
    """说话人：每个角色的脸、嘴在画的哪里，什么声音。没写的也能说话，头像用整张画。"""
    source = ROOT / "content" / "worlds" / world_id / "cast.json"
    if source.exists():
        shutil.copy2(source, ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id / "cast.json")
        print(f"  {world_id} 的说话人")


def add_mouths(world_id: str) -> None:
    """cast.json 里写了 jaw 的角色：模型补上下巴，world.json 里记下说话、嚼东西两段动作。已经补过的模型不再动。"""
    source = ROOT / "content" / "worlds" / world_id / "cast.json"
    if not source.exists():
        return
    roles = json.loads(source.read_text(encoding="utf-8"))["roles"]
    out = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    file = out / "world.json"
    world = json.loads(file.read_text(encoding="utf-8"))
    speakers = [item for item in world["elements"] if item["kind"] == "actor" and roles.get(item["id"], {}).get("jaw")]
    # 精致的那一份也要有下巴，两段动作的帧数和原来的一样
    fines = [item for item in speakers if (out / "fine" / item["file"]).exists()]
    if importlib.util.find_spec("pxr"):
        for item in fines:
            mouths.add(out / "fine" / item["file"], item, roles[item["id"]]["mouth"])
        for item in speakers:
            item["anims"].update(mouths.add(out / item["file"], item, roles[item["id"]]["mouth"]))
    elif speakers:
        import jaws

        if fines:
            jaws.add([(out / "fine" / i["file"], i, roles[i["id"]]["mouth"]) for i in fines])
        for item, added in zip(speakers, jaws.add([(out / i["file"], i, roles[i["id"]]["mouth"]) for i in speakers])):
            item["anims"].update(added)
    file.write_text(json.dumps(world, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")


def add_fine(world_id: str, source: Path) -> None:
    """精致的模型：scene.usdz、actors/、lush.json、lush.bin、lush-form.bin 放进内容包的 fine 文件夹，和原来的并排放。
    涂色纸不在里面：两种模型用同一套，孩子的画才不会错位。做法见 docs/FINE-MODELS.md。"""
    out = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    for file in sorted(p for p in source.rglob("*") if p.is_file()):
        name = file.relative_to(source).as_posix()
        if name not in FINE_FILES and not (name.startswith("actors/") and (out / name).exists()):
            raise BuildError(f"精致的模型里多了一个文件：{name}")
        (out / "fine" / name).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(file, out / "fine" / name)
    add_mouths(world_id)
    print(f"完成：{world_id} 的精致模型")


def refresh_words(world_id: str) -> None:
    """只把 world.src.json 里的名字、词和类型写进已有的 world.json，模型和涂色纸不动。"""
    src = json.loads((ROOT / "content" / "worlds" / world_id / "world.src.json").read_text(encoding="utf-8"))
    file = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id / "world.json"
    world = json.loads(file.read_text(encoding="utf-8"))
    headline(world, src)
    types = load_types()
    for item in world["elements"]:
        describe(item, src["elements"].get(item["id"], {"name": item["id"]}), types)
    file.write_text(json.dumps(world, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"完成：{world_id} 的名字和词")


if __name__ == "__main__":
    args = sys.argv[1:]
    if "--words" in args:
        args.remove("--words")
        try:
            refresh_words(args[0] if args else "forest")
        except BuildError as error:
            print("出错：", error)
            sys.exit(1)
        sys.exit()
    if "--stories" in args:
        args.remove("--stories")
        stories(args[0] if args else "forest")
        sys.exit()
    if "--wear" in args:
        args.remove("--wear")
        wear(args[0] if args else "forest")
        sys.exit()
    if "--cast" in args:
        args.remove("--cast")
        cast(args[0] if args else "forest")
        sys.exit()
    if "--mouths" in args:
        args.remove("--mouths")
        try:
            add_mouths(args[0] if args else "forest")
        except mouths.MouthError as error:
            print("出错：", error)
            sys.exit(1)
        sys.exit()
    if "--bases" in args:
        args.remove("--bases")
        bases(args[0] if args else "forest")
        sys.exit()
    if "--fine" in args:
        i = args.index("--fine")
        folder = Path(args[i + 1])
        del args[i:i + 2]
        add_fine(args[0] if args else "forest", folder)
        sys.exit()
    export_name = "export"
    if "--export" in args:
        i = args.index("--export")
        export_name = args[i + 1]
        del args[i:i + 2]
    try:
        build(args[0] if args else "forest", export_name)
    except (BuildError, mouths.MouthError) as error:
        print("出错：", error)
        sys.exit(1)
