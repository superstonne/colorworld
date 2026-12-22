#!/usr/bin/env python3
"""把一个世界的美术源文件做成 App 能读的内容包。

源文件：content/worlds/<id>/source/
    world.src.json   世界配置：每个元素用「种子点」指出它包含哪些色块（见 docs/CONTENT.md）
    map.png          整张世界线稿（白底黑线），环境元素都从这里切
    actors/*.png     每个角色一张线稿

产物：ios/ColorWorld/Resources/worlds/<id>/
    world.json       App 读的配置
    map/tile_*.png   世界线稿分块（透明底黑线）
    map/hit.bin      点击查找表：每 4×4 像素一格，值是元素序号 + 1
    sheets/<元素>/   每个元素一张涂色纸：labels.bin（色块编号，raw deflate）+ lines.png

用法：python ios/tools/build-world.py forest
"""
from __future__ import annotations

import json
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import binary_dilation, distance_transform_edt, label

ROOT = Path(__file__).resolve().parents[2]
SHEET_W, SHEET_H = 1600, 1200  # 涂色纸位图，纸面是它的一半 800×600
PAPER_W, PAPER_H = 800, 600
TILE = 1024
HIT_SCALE = 4
WALL = 128
MIN_REGION = 80
FOUR = np.array([[0, 1, 0], [1, 1, 1], [0, 1, 0]], dtype=bool)


class BuildError(Exception):
    pass


# ---------------------------------------------------------------- 线稿处理

def gray_of(path: Path) -> np.ndarray:
    image = Image.open(path)
    if image.mode in ("RGBA", "LA"):
        white = Image.new("RGBA", image.size, (255, 255, 255, 255))
        image = Image.alpha_composite(white, image.convert("RGBA"))
    return np.array(image.convert("L"), dtype=np.uint8)


def label_regions(gray: np.ndarray) -> tuple[np.ndarray, int]:
    """封闭区域编号，从 1 开始；线条下面的像素归到最近的一块。和 App 里 TracedArt 的做法一致。"""
    wall = gray < WALL
    blocked = binary_dilation(wall, structure=FOUR)
    raw, count = label(~blocked, structure=FOUR)
    sizes = np.bincount(raw.ravel(), minlength=count + 1)
    remap = np.zeros(count + 1, dtype=np.uint16)
    next_id = 0
    for i in range(1, count + 1):
        if sizes[i] >= MIN_REGION:
            next_id += 1
            remap[i] = next_id
    if next_id == 0:
        raise BuildError("没有可填色的区域")
    labels = remap[raw]
    missing = labels == 0
    if missing.any():
        _, (iy, ix) = distance_transform_edt(missing, return_indices=True)
        labels = labels[iy, ix]
    return labels.astype(np.uint16), next_id


def line_rgba(gray: np.ndarray) -> Image.Image:
    """透明底的 #1c1c1e 线条，边缘按灰度保留抗锯齿。"""
    alpha = np.clip((200.0 - gray.astype(np.float32)) / 120.0, 0, 1)
    alpha = (alpha * 255).astype(np.uint8)
    h, w = gray.shape
    rgba = np.zeros((h, w, 4), dtype=np.uint8)
    rgba[..., 0] = 0x1C
    rgba[..., 1] = 0x1C
    rgba[..., 2] = 0x1E
    rgba[..., 3] = alpha
    return Image.fromarray(rgba, mode="RGBA")


def write_sheet(gray: np.ndarray, folder: Path, belongs: np.ndarray | None = None) -> tuple[np.ndarray, set[int]]:
    """gray 必须是 1600×1200。写 labels.bin + lines.png + sheet.json，返回色块编号和属于元素的块。
    belongs 是元素范围的蒙版（纸上的位图坐标）；给了它，就只有大半落在里面的块算元素的，
    例如天空里嵌着的太阳不算天空。没给就按「不碰纸边」算。"""
    assert gray.shape == (SHEET_H, SHEET_W), gray.shape
    labels, count = label_regions(gray)
    corners = {int(labels[0, 0]), int(labels[0, -1]), int(labels[-1, 0]), int(labels[-1, -1])}
    if len(corners) != 1:
        raise BuildError(f"{folder.name}: 元素外面的空白没连成一片，线条可能碰到纸边")
    folder.mkdir(parents=True, exist_ok=True)
    packer = zlib.compressobj(9, zlib.DEFLATED, -15)  # raw deflate，iOS 的 NSData .zlib 能直接解
    data = packer.compress(labels.astype("<u2").tobytes()) + packer.flush()
    (folder / "labels.bin").write_bytes(data)
    line_rgba(gray).save(folder / "lines.png", optimize=True)
    inside = set(range(1, count + 1)) - outside_of(labels)
    if belongs is not None:
        total = np.bincount(labels.ravel(), minlength=count + 1)
        hit = np.bincount(labels[belongs].ravel(), minlength=count + 1)
        inside = {r for r in inside if hit[r] * 2 > total[r]}
    (folder / "sheet.json").write_text(json.dumps({"inside": sorted(inside)}), encoding="utf-8")
    return labels, inside


def outside_of(labels: np.ndarray) -> set[int]:
    border = np.concatenate([labels[0], labels[-1], labels[:, 0], labels[:, -1]])
    return set(int(v) for v in np.unique(border))


def fit_43(box: tuple[int, int, int, int], margin: float) -> tuple[float, float, float, float]:
    """把 (x0, y0, x1, y1) 扩成留边的 4:3 矩形 (x, y, w, h)。"""
    x0, y0, x1, y1 = box
    w, h = x1 - x0, y1 - y0
    w, h = w * (1 + margin * 2) + 8, h * (1 + margin * 2) + 8
    if w / h > 4 / 3:
        h = w * 3 / 4
    else:
        w = h * 4 / 3
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    return cx - w / 2, cy - h / 2, w, h


def crop_to_sheet(gray: np.ndarray, rect: tuple[float, float, float, float]) -> np.ndarray:
    """从 gray 里按 rect 取一块（超出部分补白），缩放成 1600×1200。"""
    x, y, w, h = rect
    image = Image.fromarray(gray)
    piece = image.transform((SHEET_W, SHEET_H), Image.Transform.EXTENT, (x, y, x + w, y + h),
                            resample=Image.Resampling.BILINEAR, fillcolor=255)
    return np.array(piece, dtype=np.uint8)


# ---------------------------------------------------------------- 世界

def build(world_id: str) -> Path:
    src = ROOT / "content" / "worlds" / world_id / "source"
    out = ROOT / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    config = json.loads((src / "world.src.json").read_text(encoding="utf-8"))

    gray = gray_of(src / config["map"])
    H, W = gray.shape
    if W % HIT_SCALE or H % HIT_SCALE:
        raise BuildError(f"世界线稿 {W}×{H} 的宽高要能被 {HIT_SCALE} 整除")
    # 沿世界边缘画一圈线，贴边的天空、地面才是封闭的块
    gray = gray.copy()
    gray[:4, :] = 0
    gray[-4:, :] = 0
    gray[:, :4] = 0
    gray[:, -4:] = 0
    labels, count = label_regions(gray)
    print(f"世界线稿 {W}×{H}，{count} 个色块")

    if out.exists():
        import shutil
        shutil.rmtree(out)
    (out / "map").mkdir(parents=True)

    # 世界线稿分块
    lines = line_rgba(gray)
    tiles = []
    for ty in range(0, H, TILE):
        for tx in range(0, W, TILE):
            w, h = min(TILE, W - tx), min(TILE, H - ty)
            name = f"map/tile_{tx // TILE}_{ty // TILE}.png"
            lines.crop((tx, ty, tx + w, ty + h)).save(out / name, optimize=True)
            tiles.append({"file": name, "x": tx, "y": ty, "w": w, "h": h})

    owner = np.zeros(count + 1, dtype=np.int32)  # 色块 → 元素序号 + 1
    elements = []
    for index, e in enumerate(config["elements"]):
        base = {k: e[k] for k in ("id", "kind", "name") if k in e}
        base["word"] = e.get("word")
        base["say"] = e.get("say")
        base["z"] = e.get("z", 0)
        base["sheet"] = f"sheets/{e['id']}"
        if e["kind"] == "scenery":
            regions = set()
            for sx, sy in e["seeds"]:
                r = int(labels[int(sy), int(sx)])
                if r == 0 or gray[int(sy), int(sx)] < WALL:
                    raise BuildError(f"{e['id']}: 种子点 ({sx}, {sy}) 落在线上")
                regions.add(r)
            for r in regions:
                if owner[r] and owner[r] != index + 1:
                    other = config["elements"][owner[r] - 1]["id"]
                    raise BuildError(f"{e['id']} 和 {other} 用了同一个色块（种子点重了）")
                owner[r] = index + 1
            mask = np.isin(labels, list(regions))
            ys, xs = np.nonzero(mask)
            rect = fit_43((int(xs.min()), int(ys.min()), int(xs.max()) + 1, int(ys.max()) + 1), 0.04)
            # 只留这个元素：元素范围外扩一圈线宽，其余变白
            keep = binary_dilation(mask, iterations=8)
            only = np.where(keep, gray, 255).astype(np.uint8)
            sheet_gray = crop_to_sheet(only, rect)
            belongs = crop_to_sheet(np.where(mask, 0, 255).astype(np.uint8), rect) < 128
            sheet_labels, inside = write_sheet(sheet_gray, out / base["sheet"], belongs)
            if not inside:
                raise BuildError(f"{e['id']}: 切出来的纸上没有可涂的块")
            base.update(rect=[round(v, 2) for v in rect], motion=e.get("motion", "none"))
            print(f"  环境 {e['id']}: 世界里 {len(regions)} 块 → 纸上 {len(inside)} 块")
        else:
            image_gray = gray_of(src / e["image"])
            ih, iw = image_gray.shape
            # 角色图等比放进 4:3 的纸，四周留 6%
            rect = fit_43((0, 0, iw, ih), 0.06)
            sheet_gray = crop_to_sheet(image_gray, rect)
            sheet_labels, inside = write_sheet(sheet_gray, out / base["sheet"])
            k = PAPER_W / rect[2]

            def paper(p):
                return [round((p[0] - rect[0]) * k, 2), round((p[1] - rect[1]) * k, 2)]

            used: dict[int, str] = {}
            parts = []
            for part in e["parts"]:
                regions = []
                for p in part["seeds"]:
                    px, py = paper(p)
                    r = int(sheet_labels[min(SHEET_H - 1, int(py * 2)), min(SHEET_W - 1, int(px * 2))])
                    if r not in inside:
                        raise BuildError(f"{e['id']}.{part['id']}: 种子点 {p} 不在角色里面")
                    if r in used and used[r] != part["id"]:
                        raise BuildError(f"{e['id']}: {part['id']} 和 {used[r]} 用了同一个色块")
                    used[r] = part["id"]
                    regions.append(r)
                parts.append({"id": part["id"], "parent": part.get("parent"), "regions": sorted(set(regions)),
                              "pivot": paper(part["pivot"]), "role": part.get("role", "none")})
            ys, xs = np.nonzero(np.isin(sheet_labels, list(inside)))
            frame_h = (ys.max() - ys.min() + 1) / 2  # 纸面单位
            scale = e["height"] / frame_h
            leftover = inside - set(used)
            base.update(x=e["x"], y=e["y"], scale=round(scale, 4), foot=paper(e["foot"]), parts=parts,
                        behavior=e.get("behavior", "walk"), roam=e["roam"])
            print(f"  角色 {e['id']}: {len(parts)} 个部件，{len(inside)} 块"
                  + (f"，{len(leftover)} 块没指定部件（并给根部件）" if leftover else ""))
        elements.append(base)

    # 点击查找表：每格取中心像素属于哪个环境元素
    centers = labels[HIT_SCALE // 2::HIT_SCALE, HIT_SCALE // 2::HIT_SCALE]
    hit = owner[centers].astype(np.uint8)
    (out / "map" / "hit.bin").write_bytes(hit.tobytes())

    world = {
        "id": config["id"], "version": config["version"], "name": config["name"], "en": config["en"],
        "level": config["level"], "size": [W, H], "paper": config.get("paper", "#f7f1e3"),
        "map": {"tiles": tiles, "hit": "map/hit.bin", "hitScale": HIT_SCALE},
        "start": config["start"], "elements": elements, "door": config.get("door"),
    }
    (out / "world.json").write_text(json.dumps(world, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    unassigned = [r for r in range(1, count + 1) if not owner[r]]
    print(f"完成：{len(elements)} 个元素；世界里还有 {len(unassigned)} 块不属于任何元素（不能涂）")
    return out


if __name__ == "__main__":
    try:
        build(sys.argv[1] if len(sys.argv) > 1 else "forest")
    except BuildError as error:
        print("出错：", error)
        sys.exit(1)
