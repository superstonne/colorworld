#!/usr/bin/env python3
"""画板线条改细的试验台：和 ios/ColorWorld/Paint/ThinLines.swift 是同一套算法，先在这里调好看了再搬过去。

用法：python ios/tools/thin-lines.py 输出.png forest/rabbit forest/dog …
每个元素一行：左边是原来的线，右边是改细以后的，都涂上颜色，看有没有露白边、眼睛嘴巴在不在。
"""
import json
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage as nd

ROOT = Path(__file__).resolve().parents[1] / "ColorWorld/Resources/worlds"
RATIO, REACH, CAP = 0.55, 24, 25
OLD_INK, INK = (0x1C, 0x1C, 0x1E), (0x33, 0x2E, 0x3D)
COLORS = np.array([[255, 255, 255], [255, 143, 163], [90, 200, 250], [255, 214, 10], [162, 89, 230], [52, 199, 89], [255, 159, 10],
                   [166, 120, 92], [255, 217, 184], [0, 122, 255], [160, 220, 120], [250, 180, 220], [120, 220, 210]], float)


def distances(marks):
    """到最近一个标记的距离，封顶 CAP。先竖着扫，再横着在 REACH 以内取最小。"""
    h, w = marks.shape
    g = np.empty((h, w), np.int32)
    run = np.full(w, 99)
    for y in range(h):
        run = np.where(marks[y], 0, np.minimum(run + 1, 99))
        g[y] = run
    for y in range(h - 2, -1, -1):
        g[y] = np.minimum(g[y], g[y + 1] + 1)
    g2 = g * g
    out = g2.copy()
    for k in range(1, REACH + 1):
        out[:, :-k] = np.minimum(out[:, :-k], g2[:, k:] + k * k)
        out[:, k:] = np.minimum(out[:, k:], g2[:, :-k] + k * k)
    return np.minimum(np.sqrt(out), CAP)


def thin(labels, old):
    """labels 色块编号，old 原来的线有多浓（0–255）；返回改细后的浓度（0–1）和原来的半宽。"""
    h, w = labels.shape
    border = np.zeros((h, w), bool)
    v = labels[:, 1:] != labels[:, :-1]
    border[:, 1:] |= v
    border[:, :-1] |= v
    v = labels[1:] != labels[:-1]
    border[1:] |= v
    border[:-1] |= v
    edge = distances(border)
    line = old > 127
    bins = (edge + 0.5).astype(int).ravel()
    total, dark = np.bincount(bins, minlength=27), np.bincount(bins, line.ravel(), minlength=27)
    half = 0
    while half < REACH - 6 and total[half] and dark[half] * 2 > total[half]:
        half += 1
    if half < 2:
        return old / 255, half
    target = min(half, max(2.4, half * RATIO))
    far = half + 1
    stroke = np.clip(target - edge, 0, 1)
    fine = np.zeros((h, w))
    seen = old > 12
    parts, _ = nd.label(seen, np.ones((3, 3)))
    touching = np.zeros(parts.max() + 1, bool)
    touching[np.unique(parts[seen & (edge < half)])] = True
    touching[0] = False
    attached = touching[parts]
    inner = attached & (edge > far)
    if inner.any():
        depth = distances(~line)
        stroke = np.where(inner, np.clip(depth - (half - target) + 0.5, 0, 1), stroke)
        core = max(2, half * 0.6)
        fine = np.where(inner & (distances(depth > core) > core + 2), old / 255, 0)
        y, x = np.nonzero((edge <= far) & (edge > max(0, target - 1.5)))
        gx = edge[y, np.minimum(x + 2, w - 1)] - edge[y, np.maximum(x - 2, 0)]
        gy = edge[np.minimum(y + 2, h - 1), x] - edge[np.maximum(y - 2, 0), x]
        length = np.hypot(gx, gy)
        go = (half + 3 - edge[y, x]) / np.maximum(length, 1e-6)
        tx = np.clip(np.round(x + gx * go), 0, w - 1).astype(int)
        ty = np.clip(np.round(y + gy * go), 0, h - 1).astype(int)
        ok = (length > 1) & (edge[ty, tx] > far)
        a, b = np.where(ok, stroke[ty, tx], 0), np.where(ok, fine[ty, tx], 0)
        stroke[y, x] = np.maximum(stroke[y, x], a)
        fine[y, x] = b
    r = round(target * 0.6)
    if r >= 2:
        soft = nd.uniform_filter(nd.uniform_filter(stroke, 2 * r + 1, mode="nearest"), 2 * r + 1, mode="nearest")
        stroke = np.clip((soft - 0.5) * r * 1.3 + 0.5, 0, 1)
    own = np.where(~attached & (edge > far), old / 255, 0)
    return np.maximum(np.maximum(stroke, fine), own), half


def painted(labels, inside, alpha, ink):
    fill = COLORS[labels % len(COLORS)].copy()
    fill[~np.isin(labels, inside)] = 255
    return Image.fromarray((fill * (1 - alpha[..., None]) + np.array(ink) * alpha[..., None]).astype(np.uint8))


def main():
    out, names = sys.argv[1], sys.argv[2:]
    sheet = Image.new("RGB", (1600, 600 * len(names)), "white")
    for i, name in enumerate(names):
        world, element = name.split("/")
        folder = ROOT / world / "elements" / element
        labels = np.frombuffer(zlib.decompress((folder / "labels.bin").read_bytes(), -15), "<u2").reshape(1200, 1600)
        old = np.array(Image.open(folder / "lines.png").convert("RGBA"))[..., 3].astype(float)
        inside = json.loads((folder / "sheet.json").read_text())["inside"]
        new, half = thin(labels, old)
        print(name, "原来半宽", half)
        for k, picture in enumerate([painted(labels, inside, old / 255, OLD_INK), painted(labels, inside, new, INK)]):
            sheet.paste(picture.resize((800, 600), Image.LANCZOS), (k * 800, i * 600))
    sheet.save(out)


if __name__ == "__main__":
    main()
