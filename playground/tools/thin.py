#!/usr/bin/env python3
"""把试玩版的线稿改细，和 App 运行时的 ThinLines.swift 同一套算法（借用 ios/tools/thin-lines.py）。

用法：python playground/tools/thin.py playground/public/worlds/forest-v4_1 …
原来的线存成 lines-old.png，可以反复跑。
"""
import importlib.util
import sys
from pathlib import Path

import numpy as np
from PIL import Image

spec = importlib.util.spec_from_file_location("thin_lines", Path(__file__).resolve().parents[2] / "ios/tools/thin-lines.py")
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

for world in sys.argv[1:]:
    for folder in sorted(Path(world, "paint").iterdir()):
        lines, old = folder / "lines.png", folder / "lines-old.png"
        if not lines.exists() or not (folder / "regions.png").exists():
            continue
        if not old.exists():
            old.write_bytes(lines.read_bytes())
        c = np.array(Image.open(folder / "regions.png").convert("RGB")).astype(np.int64)
        labels = np.unique((c[..., 0] << 16 | c[..., 1] << 8 | c[..., 2]).ravel(), return_inverse=True)[1].reshape(c.shape[:2])
        was = np.array(Image.open(old).convert("RGBA")).astype(float)
        alpha, half = tool.thin(labels, was[..., 3])
        out = np.zeros((*alpha.shape, 4), np.uint8)
        # 线换成新的墨色；眼白、舌头这些画在线稿里的颜色照旧
        light = np.clip((was[..., :3].max(-1, keepdims=True) - 30) / 90, 0, 1) * (was[..., 3:] > 12)
        out[..., :3] = np.array(tool.INK) * (1 - light) + was[..., :3] * light
        out[..., 3] = np.round(alpha * 255)
        Image.fromarray(out, "RGBA").save(lines)
        print(folder.name, half)
