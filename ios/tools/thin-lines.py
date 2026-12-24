#!/usr/bin/env python3
"""把线稿改成细线：交付的线约 28 像素宽，孩子涂的时候嫌粗。打包时算好放进内容包，iPad 上直接用。

- 先把色块交界磨圆（交界上有小疙瘩，线跟着就是锯齿），色块编号不变，以前的画还对得上。
- 轮廓按「离色块交界多远」重画，里里外外一样粗，颜色怎么填都不露白边。
- 眼睛、嘴、胡子是单独的线，原样保留；眼白、高光、舌头的颜色也保留。

用法：python ios/tools/thin-lines.py                       把两个世界里还没改过的都改好
      python ios/tools/thin-lines.py --sheet 输出.png forest/rabbit …   只画对比图，不改文件
build-world.py 打包时会自动调用 finish()。
"""
import json
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage as nd

REPO = Path(__file__).resolve().parents[2]
ROOT = REPO / "ios/ColorWorld/Resources/worlds"
INK = (0x33, 0x2E, 0x3D)
RATIO, LEAST = 0.36, 2.4      # 留原来几成宽，半宽最少几像素
ROUND = 5.0                   # 交界磨得多圆（像素）
COLORS = np.array([[255, 255, 255], [255, 143, 163], [90, 200, 250], [255, 214, 10], [162, 89, 230], [52, 199, 89], [255, 159, 10],
                   [166, 120, 92], [255, 217, 184], [0, 122, 255], [160, 220, 120], [250, 180, 220], [120, 220, 210]], float)


def smoothed(labels):
    """每块各自模糊一下，每个像素归给最浓的那块。小块少磨一点，不会被旁边吃掉。"""
    best, out = np.full(labels.shape, -1.0, np.float32), labels.copy()
    ids, count = np.unique(labels, return_counts=True)
    for k, n in zip(ids, count):
        sigma = min(ROUND, np.sqrt(n) / 14)
        soft = nd.gaussian_filter((labels == k).astype(np.float32), sigma) if sigma > 0.6 else (labels == k).astype(np.float32) * 2
        take = soft > best
        best[take], out[take] = soft[take], k
    # 磨完掉出来的碎片还给原来的主人
    for k in ids:
        parts, m = nd.label(out == k)
        old, m0 = nd.label(labels == k)
        if m > m0:
            size = nd.sum(out == k, parts, range(1, m + 1))
            for i in np.argsort(size)[: m - m0]:
                out[parts == i + 1] = labels[parts == i + 1]
    assert set(np.unique(out)) == set(ids), "磨丢了一块"
    return out


def thin(labels, art):
    """labels 色块编号，art 原来的线（RGBA）；返回改细后的 RGBA 和原来的半宽。"""
    old = art[..., 3].astype(np.float32)
    border = np.zeros(labels.shape, bool)
    v = labels[:, 1:] != labels[:, :-1]
    border[:, 1:] |= v
    border[:, :-1] |= v
    v = labels[1:] != labels[:-1]
    border[1:] |= v
    border[:-1] |= v
    if not border.any():
        return art, 0
    edge = nd.distance_transform_edt(~border)
    bins = np.minimum(edge + 0.5, 40).astype(int).ravel()
    total, dark = np.bincount(bins, minlength=41), np.bincount(bins, (old > 127).ravel(), minlength=41)
    half = 0
    while half < 24 and total[half] and dark[half] * 2 > total[half]:
        half += 1
    if half < 2:
        return art, half
    target = min(half, max(LEAST, half * RATIO))
    stroke = np.clip(target - edge + 0.5, 0, 1)

    # 和轮廓连在一起的线里，伸进色块里面的那些（例如两条腿中间）：削细，再接回轮廓
    seen = old > 12
    parts, _ = nd.label(seen, np.ones((3, 3)))
    touching = np.zeros(parts.max() + 1, bool)
    touching[np.unique(parts[seen & (edge < half * 0.6)])] = True
    touching[0] = False
    attached = touching[parts]
    inside = attached & (edge > half + 2)
    if inside.any():
        depth = nd.distance_transform_edt(old > 127)
        own = np.minimum(nd.maximum_filter(depth, 2 * half + 1), half)      # 这条线自己的半宽，本来就细的不再削
        want = np.minimum(own, np.maximum(LEAST, own * RATIO))
        spine = np.clip(depth - (own - want) + 0.5, 0, 1) * (edge > target)
        near = nd.binary_dilation(inside, iterations=int(half + 4))
        stroke = np.maximum(stroke, np.where(near & attached, spine * (nd.distance_transform_edt(~inside) < half + 3), 0))

    soft = nd.gaussian_filter(stroke, 1.6)
    stroke = np.clip((soft - 0.5) * 2.2 + 0.5, 0, 1)
    alone = np.where(~attached, old / 255, 0)
    alpha = np.maximum(stroke, alone)

    # 原稿里的眼白、高光、舌头照旧，其余都是墨色
    light = np.clip((art[..., :3].max(-1).astype(float) - 40) / 80, 0, 1) * seen
    out = np.zeros_like(art)
    out[..., :3] = np.round(np.array(INK) * (1 - light[..., None]) + art[..., :3] * light[..., None])
    out[..., 3] = np.round(alpha * 255)
    return out, half


def load(folder):
    labels = np.frombuffer(zlib.decompress((folder / "labels.bin").read_bytes(), -15), "<u2").reshape(1200, 1600)
    return labels, np.array(Image.open(folder / "lines.png").convert("RGBA"))


def finish(folder):
    """把一个元素的文件夹改好。改过的在 sheet.json 里记着，不会改第二次。"""
    info = json.loads((folder / "sheet.json").read_text(encoding="utf-8"))
    if info.get("thin"):
        return False
    labels, art = load(folder)
    labels = smoothed(labels)
    new, half = thin(labels, art)
    pack = zlib.compressobj(9, zlib.DEFLATED, -15)
    (folder / "labels.bin").write_bytes(pack.compress(labels.astype("<u2").tobytes()) + pack.flush())
    Image.fromarray(new, "RGBA").save(folder / "lines.png", optimize=True)
    info["thin"] = True
    (folder / "sheet.json").write_text(json.dumps(info, ensure_ascii=False) + "\n", encoding="utf-8")
    return True


def painted(labels, inside, art, shown=None):
    fill = COLORS[labels % len(COLORS)].copy()
    fill[~np.isin(labels, inside if shown is None else shown)] = 255
    a = art[..., 3:].astype(float) / 255
    return Image.fromarray((fill * (1 - a) + art[..., :3] * a).astype(np.uint8))


def sheet(out, names):
    page = Image.new("RGB", (2400, 600 * len(names)), "white")
    for i, name in enumerate(names):
        world, element = name.split("/")
        folder = ROOT / world / "elements" / element
        inside = json.loads((folder / "sheet.json").read_text(encoding="utf-8"))["inside"]
        labels, art = load(folder)
        flat = smoothed(labels)
        new, half = thin(flat, art)
        print(name, "原来半宽", half)
        for k, picture in enumerate([painted(labels, inside, art), painted(flat, inside, new), painted(flat, inside, new, [])]):
            page.paste(picture.resize((800, 600), Image.LANCZOS), (k * 800, i * 600))
    page.save(out)


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["--sheet"]:
        sheet(args[1], args[2:])
    else:
        done = [f.parent for f in sorted(ROOT.glob("*/elements/*/sheet.json")) if finish(f.parent)]
        print(f"改好 {len(done)} 张")
