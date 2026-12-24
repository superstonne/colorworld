#!/usr/bin/env python3
"""画 App 图标：一座漂浮的小岛，左半边还是黑白线稿，右半边已经有了颜色，一支发光的画笔正扫过交界。
造型只有大块的圆，缩到 60 像素也认得出；全部用程序画，要改颜色、位置直接改下面的数。

用法：python ios/tools/make-icon.py            写进 Assets.xcassets
      python ios/tools/make-icon.py 预览.png   另存一张 1024 + 180 + 120 + 60 的对照图
"""
import math
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy import ndimage as nd

OUT = Path(__file__).resolve().parents[1] / "ColorWorld/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
N = 1024
S = 2                       # 画两倍大再缩小，边才光滑
M = N * S
INK = np.array([64, 54, 92.0])
LIGHT = np.array([-0.45, -0.75, 0.62]) / np.linalg.norm([-0.45, -0.75, 0.62])
Y, X = np.mgrid[0:M, 0:M].astype(np.float32) / S


def rgb(h):
    return np.array([int(h[i:i + 2], 16) for i in (1, 3, 5)], float)


def smooth(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def circle(cx, cy, rx, ry=None):
    return np.hypot((X - cx) / rx, (Y - cy) / (ry or rx)) <= 1


def polygon(points, round_by=0):
    im = Image.new("L", (M, M))
    ImageDraw.Draw(im).polygon([(x * S, y * S) for x, y in points], fill=255)
    m = np.array(im) > 127
    if round_by:            # 圆角：模糊后取一半
        m = nd.gaussian_filter(m.astype(np.float32), round_by * S) > 0.5
    return m


def cover(mask):
    return nd.gaussian_filter(mask.astype(np.float32), 0.8)


class Picture:
    """同时画两份：彩色的黏土样子，和白底墨线。"""

    def __init__(self):
        self.color = np.zeros((M, M, 3), np.float32)
        self.line = np.zeros((M, M, 3), np.float32)
        self.alpha = np.zeros((M, M), np.float32)

    def add(self, mask, color, puff, stroke=14, shadow=0.0, body_of=None):
        """puff：鼓起来的边有多宽（像素），越大越圆。body_of：按哪个更长的形状算鼓（笔杆这种两头不收圆的）。"""
        ys, xs = np.nonzero(mask)
        pad = 40 * S
        box = (slice(max(0, ys.min() - pad), ys.max() + pad), slice(max(0, xs.min() - pad), xs.max() + pad))
        m = mask[box]
        d = nd.distance_transform_edt(m) / S
        t = np.clip((d if body_of is None else nd.distance_transform_edt(body_of[box]) / S) / puff, 0, 1)
        z = nd.gaussian_filter(np.sqrt(np.clip(1 - (1 - t) ** 2, 0, 1)) * puff, 3.0 * S)
        gy, gx = np.gradient(z * S)
        n = np.stack([-gx, -gy, np.ones_like(gx)], -1)
        n /= np.linalg.norm(n, axis=-1, keepdims=True)
        lit = np.clip(n @ LIGHT, 0, 1)
        gloss = np.clip(n @ np.array([-0.36, -0.55, 0.75]), 0, 1) ** 26
        base = rgb(color)
        dark = base * np.array([0.60, 0.66, 0.74])
        shade = smooth((lit + 0.10) / 0.80)[..., None]
        body = dark * (1 - shade) + np.minimum(base * 1.08 + 10, 255) * shade
        body = body + (255 - body) * 0.42 * gloss[..., None]
        k = cover(m)
        if shadow:          # 压在下面东西上的软影子
            s = nd.shift(nd.gaussian_filter(m.astype(np.float32), 13 * S), (12 * S, 0), order=0) * shadow * self.alpha[box]
            self.color[box] *= 1 - s[..., None] * np.array([0.75, 0.8, 0.5])
            self.line[box] *= 1 - s[..., None] * 0.22
        self.color[box] = self.color[box] * (1 - k[..., None]) + body * k[..., None]
        paper = np.array([255, 255, 255]) - np.array([42, 42, 26]) * (1 - shade)
        w = np.clip((stroke - d) * S * 0.7 + 0.5, 0, 1)[..., None]
        ink = paper * (1 - w) + INK * w
        self.line[box] = self.line[box] * (1 - k[..., None]) + ink * k[..., None]
        self.alpha[box] = np.maximum(self.alpha[box], k)


def island():
    p = Picture()
    # 岛底的泥土
    p.add(polygon([(130, 650), (894, 650), (842, 760), (722, 806), (640, 884), (540, 958), (470, 950), (392, 880), (300, 812), (180, 760)], 22), "#c48a5e", 80)
    # 草地：一块扁圆，下沿垂下来几团
    grass = circle(512, 648, 432, 104)
    for cx, cy, r in [(160, 676, 62), (268, 716, 66), (388, 742, 68), (512, 752, 70), (636, 742, 68), (756, 716, 66), (864, 676, 62)]:
        grass |= circle(cx, cy, r)
    p.add(grass, "#a4e557", 74, shadow=0.4)
    # 树干
    p.add(polygon([(424, 420), (600, 420), (596, 560), (672, 690), (512, 712), (352, 690), (428, 560)], 16), "#c98a55", 60, shadow=0.35)
    # 树冠：从后往前
    for cx, cy, r, c in [(512, 196, 150, "#5fd25a"), (322, 236, 140, "#5fd25a"), (702, 236, 140, "#5fd25a"),
                         (236, 378, 150, "#55c955"), (788, 378, 150, "#55c955"),
                         (404, 430, 142, "#74db5c"), (620, 430, 142, "#74db5c"), (512, 320, 160, "#86e562")]:
        p.add(circle(cx, cy, r), c, r * 0.95, shadow=0.22)
    # 果子和小花，左右各一份：左边等着涂，右边涂好了
    for cx, cy in [(240, 372), (784, 372), (352, 214), (672, 214)]:
        p.add(circle(cx, cy, 50), "#ff5468", 48, shadow=0.35)
    for cx, cy in [(212, 652), (812, 652)]:
        for k in range(5):
            a = k / 5 * 2 * math.pi - math.pi / 2
            p.add(circle(cx + 40 * math.cos(a), cy + 38 * math.sin(a), 33), "#ff86bd", 31, stroke=11)
        p.add(circle(cx, cy, 25), "#ffd23f", 24, stroke=10)
    return p


def brush(img, tip, angle, length):
    """胖画笔：笔尖在 tip，笔杆朝 angle（弧度，屏幕坐标）伸出去。"""
    ux, uy = math.cos(angle), math.sin(angle)

    def at(along, side):
        return tip[0] + ux * along - uy * side, tip[1] + uy * along + ux * side

    def strip(widths):
        return [at(a, w) for a, w in widths] + [at(a, -w) for a, w in reversed(widths)]

    hair = [(0, 0)]
    for i in range(1, 41):
        t = i / 40
        hair.append((230 * t, 86 * math.sin(math.pi * (0.62 * t ** 0.8)) ** 0.85))
    p = Picture()
    p.add(polygon(strip([(300, 54), (length, 46)]), 6), "#7b5cf0", 50, body_of=polygon(strip([(120, 58), (length + 300, 42)])))
    p.add(polygon(strip(hair), 5), "#ff9f2e", 84, body_of=polygon(strip(hair + [(500, 86)]), 5))
    p.add(polygon(strip([(215, 82), (318, 70)]), 7), "#ffd866", 74, shadow=0.3, body_of=polygon(strip([(20, 96), (520, 54)])))
    # 白边，和背景分开
    rim = cover(nd.distance_transform_edt(p.alpha < 0.5) <= 13 * S)[..., None]
    dim = nd.shift(nd.gaussian_filter(p.alpha, 16 * S), (16 * S, 4 * S), order=0)[..., None] * 0.42
    img = img * (1 - dim) + np.array([44, 28, 110]) * dim
    img = img * (1 - rim) + 255 * rim
    a = p.alpha[..., None]
    return img * (1 - a) + p.color * a


def star(cx, cy, r):
    """四角星光。"""
    dx, dy = np.abs(X - cx) / r, np.abs(Y - cy) / r
    core = np.clip(1 - (np.sqrt(dx) + np.sqrt(dy)), 0, 1)
    return smooth(core * 5) + 0.45 * np.exp(-((dx ** 2 + dy ** 2) * 9))


def make():
    t = Y / N
    stops = [(0, "#2f2f9e"), (0.45, "#6b5be0"), (0.8, "#b48cf2"), (1, "#f3b2dc")]
    img = np.stack([np.interp(t, [s[0] for s in stops], [rgb(s[1])[c] for s in stops]) for c in range(3)], -1)
    halo = np.exp(-(((X - 512) / 430) ** 2 + ((Y - 470) / 430) ** 2))[..., None] * 0.5
    img = img * (1 - halo) + np.array([255, 236, 190]) * halo

    p = island()
    glow = nd.gaussian_filter(p.alpha, 30 * S)[..., None] * 0.75
    img = img * (1 - glow) + np.array([255, 245, 212]) * glow
    # 交界：一条带点弧度的竖线
    side = X - (512 + (470 - Y) * 0.06 + 30 * np.sin((Y - 60) / 900 * 2 * math.pi))
    mix = smooth(side / 6 + 0.5)[..., None]
    both = p.line * (1 - mix) + p.color * mix
    a = p.alpha[..., None]
    img = img * (1 - a) + both * a
    beam = np.exp(-(side / 11) ** 2) * nd.gaussian_filter(p.alpha, 5 * S)
    haze = np.exp(-(side / 34) ** 2) * nd.gaussian_filter(p.alpha, 16 * S)
    img = img + (np.array([255, 214, 92]) - img) * (haze * 0.45)[..., None]
    img = img + (np.array([255, 253, 232]) - img) * (beam * 0.97)[..., None]

    img = brush(img, (520, 640), math.radians(44), 760)
    spark = np.zeros((M, M), np.float32)
    for cx, cy, r in [(514, 634, 130), (116, 140, 66), (908, 128, 84), (110, 868, 48)]:
        spark = np.maximum(spark, star(cx, cy, r))
    spark = np.clip(spark, 0, 1)[..., None]
    img = img * (1 - spark) + np.array([255, 252, 226]) * spark
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8), "RGB").resize((N, N), Image.LANCZOS)


def main():
    icon = make()
    OUT.parent.mkdir(parents=True, exist_ok=True)
    icon.save(OUT, optimize=True)
    if len(sys.argv) > 1:
        sheet = Image.new("RGB", (1024 + 240, 1024), (235, 235, 240))
        sheet.paste(icon, (0, 0))
        for size, y in ((180, 40), (120, 260), (60, 420)):
            mask = Image.new("L", (size * 4, size * 4), 0)
            ImageDraw.Draw(mask).rounded_rectangle([0, 0, size * 4 - 1, size * 4 - 1], radius=size * 0.9, fill=255)
            sheet.paste(icon.resize((size, size), Image.LANCZOS), (1054, y), mask.resize((size, size), Image.LANCZOS))
        sheet.save(sys.argv[1])


if __name__ == "__main__":
    main()
