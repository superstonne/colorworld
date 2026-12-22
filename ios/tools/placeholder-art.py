#!/usr/bin/env python3
"""占位美术：用代码画一个简笔森林和一只兔子，在正式画风定下来之前跑通整条技术链路。

产物：content/worlds/forest/source/（map.png、actors/rabbit.png、world.src.json）
正式美术来了以后，换掉这三个文件就行，App 和工具都不用改。

用法：python ios/tools/placeholder-art.py && python ios/tools/build-world.py forest
"""
from __future__ import annotations

import json
import math
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "content" / "worlds" / "forest" / "source"
W, H = 3072, 2304
LINE = 9
BLACK, WHITE = 0, 255


def ellipse(d: ImageDraw.ImageDraw, cx, cy, rx, ry, width=LINE):
    d.ellipse((cx - rx, cy - ry, cx + rx, cy + ry), fill=WHITE, outline=BLACK, width=width)


def world() -> list[dict]:
    img = Image.new("L", (W, H), WHITE)
    d = ImageDraw.Draw(img)
    elements: list[dict] = []

    # 地平线：远山起伏，上面是天空，下面是地面
    def horizon_y(x):
        return 820 - 120 * math.sin(x / W * math.pi * 3) * (0.6 + 0.4 * math.sin(x / 400))
    horizon = [(x, horizon_y(x)) for x in range(0, W + 1, 16)]
    d.line(horizon, fill=BLACK, width=LINE, joint="curve")
    # 河：从远山脚下弯弯地流到下边，起点压过地平线，河和草地才分得开
    top = int(min(horizon_y(x) for x in range(1700, 2300))) - 12
    left_bank = [(1950 + 220 * math.sin(t / 300) - t * 0.05, t) for t in range(top, H + 16, 16)]
    right_bank = [(x + 170 + max(0, y - 820) * 0.12, y) for x, y in left_bank]
    d.line(left_bank, fill=BLACK, width=LINE, joint="curve")
    d.line(right_bank, fill=BLACK, width=LINE, joint="curve")
    # 木桥横跨河面
    by = 1500
    bx0 = next(x for x, y in left_bank if y >= by) - 60
    bx1 = next(x for x, y in right_bank if y >= by) + 60
    d.rectangle((bx0, by - 50, bx1, by + 50), fill=WHITE, outline=BLACK, width=LINE)

    # 太阳、云
    ellipse(d, 420, 330, 150, 150)
    clouds = [(1150, 300, 220, 90), (2050, 230, 260, 100), (2700, 420, 190, 80)]
    for cx, cy, rx, ry in clouds:
        ellipse(d, cx, cy, rx, ry)
    # 池塘
    ellipse(d, 650, 1850, 320, 140)
    # 三棵树：先画树干，再盖上树冠
    trees = [(420, 1250, 210), (1250, 1150, 240), (2700, 1250, 230)]
    for tx, ty, r in trees:
        d.rectangle((tx - r * 0.18, ty + r * 0.6, tx + r * 0.18, ty + r * 1.9), fill=WHITE, outline=BLACK, width=LINE)
        ellipse(d, tx, ty, r, r * 0.92)
    # 四朵花：五片花瓣 + 花心
    flowers = [(1000, 1750), (1450, 1950), (2650, 1800), (900, 1480)]
    for fx, fy in flowers:
        d.line([(fx, fy + 40), (fx, fy + 170)], fill=BLACK, width=LINE)
        for k in range(5):
            a = k / 5 * math.pi * 2 - math.pi / 2
            ellipse(d, fx + math.cos(a) * 52, fy + math.sin(a) * 52, 42, 42)
        ellipse(d, fx, fy, 34, 34)

    OUT.mkdir(parents=True, exist_ok=True)
    img.save(OUT / "map.png")

    def add(id_, name, seeds, motion, z, word=None, say=None):
        elements.append({"id": id_, "kind": "scenery", "name": name, "word": word, "say": say,
                         "seeds": [[round(x), round(y)] for x, y in seeds], "motion": motion, "z": z})

    add("sky", "天空", [(900, 120)], "none", 0, say="sky")
    add("sun", "太阳", [(420, 330)], "glow", 2, word="sun")
    for i, (cx, cy, _, _) in enumerate(clouds):
        add(f"cloud{i + 1}", "云朵", [(cx, cy)], "drift", 2, word="cloud")
    add("grass-left", "草地", [(300, 2200)], "none", 1, word="grass")
    add("grass-right", "草地", [(2900, 2200)], "none", 1, word="grass")
    river_seeds = [(next(x for x, y in left_bank if y >= yy) + 60, yy) for yy in (1100, 2100)]
    add("river", "小河", river_seeds, "flow", 1, word="water")
    add("bridge", "木桥", [((bx0 + bx1) / 2, by)], "none", 3, say="bridge")
    add("pond", "池塘", [(650, 1850)], "flow", 2, word="water")
    for i, (tx, ty, r) in enumerate(trees):
        add(f"tree{i + 1}", "大树", [(tx, ty), (tx, ty + r * 1.5)], "sway", 3, word="tree")
    for i, (fx, fy) in enumerate(flowers):
        petals = [(fx + math.cos(k / 5 * math.pi * 2 - math.pi / 2) * 62, fy + math.sin(k / 5 * math.pi * 2 - math.pi / 2) * 62)
                  for k in range(5)]
        add(f"flower{i + 1}", "花", [(fx, fy)] + petals, "sway", 4, word="flower")
    return elements


def rabbit() -> dict:
    """侧面朝右的兔子，1000×750。"""
    w, h = 1000, 750
    img = Image.new("L", (w, h), WHITE)
    d = ImageDraw.Draw(img)
    # 从后往前画：尾巴、后腿、身体、前腿、耳朵、头
    ellipse(d, 250, 440, 55, 55)            # 尾巴
    ellipse(d, 330, 600, 110, 60)           # 后腿
    ellipse(d, 450, 470, 190, 140)          # 身体
    ellipse(d, 560, 620, 45, 40)            # 前脚
    ellipse(d, 600, 170, 42, 130)           # 后面的耳朵
    ellipse(d, 690, 160, 45, 135)           # 前面的耳朵
    ellipse(d, 650, 330, 125, 110)          # 头
    d.ellipse((690, 300, 714, 324), fill=BLACK)  # 眼睛
    d.ellipse((760, 350, 778, 364), fill=BLACK)  # 鼻子
    (OUT / "actors").mkdir(parents=True, exist_ok=True)
    img.save(OUT / "actors" / "rabbit.png")
    return {
        "id": "rabbit", "kind": "actor", "name": "兔子", "word": "rabbit", "image": "actors/rabbit.png",
        "x": 900, "y": 1600, "height": 170, "foot": [440, 650], "behavior": "hop", "z": 0,
        "roam": [250, 1350, 1400, 450],
        "parts": [
            {"id": "body", "seeds": [[450, 470], [330, 620], [560, 625]], "pivot": [450, 560]},
            {"id": "tail", "parent": "body", "seeds": [[230, 440]], "pivot": [285, 450], "role": "tail"},
            {"id": "head", "parent": "body", "seeds": [[640, 340]], "pivot": [590, 400], "role": "head"},
            {"id": "ear-back", "parent": "head", "seeds": [[600, 120]], "pivot": [605, 255], "role": "ear"},
            {"id": "ear-front", "parent": "head", "seeds": [[690, 110]], "pivot": [685, 250], "role": "ear"},
        ],
    }


def main():
    elements = world()
    elements.append(rabbit())
    config = {
        "id": "forest", "version": 1, "name": "生命森林", "en": "Forest of Life", "level": 1,
        "paper": "#f7f1e3", "map": "map.png", "start": {"x": 1300, "y": 1300, "zoom": 0.55}, "door": [2350, 1450],
        "elements": elements,
    }
    (OUT / "world.src.json").write_text(json.dumps(config, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"占位美术已生成：{OUT}")


if __name__ == "__main__":
    main()
