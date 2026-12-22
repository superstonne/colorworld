#!/usr/bin/env python3
"""把 Resources/raster 里的白底黑线 PNG 预计算成 labels.bin + lines.png。

以后加画纸：放入 PNG，在 raster-pages.json 加一条，再运行本脚本。不用改 Swift。
用法：python3 ios/tools/trace-raster.py
"""
from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import distance_transform_edt, label

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "XiaoHuaJia" / "Resources" / "raster-pages.json"
RASTER = ROOT / "XiaoHuaJia" / "Resources" / "raster"
WIDTH, HEIGHT = 1600, 1200
WALL_LEVEL = 96
MIN_REGION = 80
FOUR = np.array([[0, 1, 0], [1, 1, 1], [0, 1, 0]], dtype=np.uint8)


def load_gray(path: Path) -> np.ndarray:
    image = Image.open(path).convert("L")
    if image.size != (WIDTH, HEIGHT):
        canvas = Image.new("L", (WIDTH, HEIGHT), 255)
        image.thumbnail((WIDTH - 60, HEIGHT - 60), Image.Resampling.LANCZOS)
        canvas.paste(image, ((WIDTH - image.size[0]) // 2, (HEIGHT - image.size[1]) // 2))
        image = canvas
    return np.array(image, dtype=np.uint8)


def darkness_from_gray(gray: np.ndarray) -> np.ndarray:
    # 干净的白底黑线图：黑线 darkness=255，白底=0。和 TracedArt 的墙阈值一致。
    return np.where(gray < 128, 255, 0).astype(np.uint8)


def label_regions(wall: np.ndarray) -> tuple[np.ndarray, int]:
    blocked = wall.copy()
    blocked[:, 1:] |= wall[:, :-1]
    blocked[:, :-1] |= wall[:, 1:]
    blocked[1:, :] |= wall[:-1, :]
    blocked[:-1, :] |= wall[1:, :]

    raw, count = label(~blocked, structure=FOUR)
    keep = np.zeros(count + 1, dtype=bool)
    next_id = 0
    remap = np.zeros(count + 1, dtype=np.uint16)
    for i in range(1, count + 1):
        if int((raw == i).sum()) < MIN_REGION:
            continue
        next_id += 1
        keep[i] = True
        remap[i] = next_id
    if next_id == 0:
        raise RuntimeError("没有可填色的区域")
    labels = remap[raw]

    missing = labels == 0
    if missing.any():
        _, (iy, ix) = distance_transform_edt(missing, return_indices=True)
        labels = labels[iy, ix]
    return labels.astype(np.uint16), next_id


def line_image(darkness: np.ndarray) -> Image.Image:
    alpha = darkness.astype(np.uint32)
    dark = (0x1C * alpha) // 255
    blue = (0x1E * alpha) // 255
    rgba = np.dstack([dark, dark, blue, alpha]).astype(np.uint8)
    return Image.fromarray(rgba, mode="RGBA")


def compress_lzfse_many(pairs: list[tuple[Path, Path]]) -> None:
    """一次启动 Swift，把所有 labels.raw 压成 labels.bin。"""
    lines = ["import Foundation"]
    for raw_path, dest in pairs:
        lines.append(f'''
do {{
  let raw = try Data(contentsOf: URL(fileURLWithPath: "{raw_path}"))
  let packed = try (raw as NSData).compressed(using: .lzfse) as Data
  try packed.write(to: URL(fileURLWithPath: "{dest}"))
}}
''')
    subprocess.check_call(["swift", "-e", "\n".join(lines)])
    for raw_path, _ in pairs:
        raw_path.unlink()


def trace_one(png: Path, folder: Path) -> int:
    gray = load_gray(png)
    darkness = darkness_from_gray(gray)
    wall = darkness >= WALL_LEVEL
    share = float(wall.mean())
    if share <= 0.002 or share >= 0.55:
        raise RuntimeError(f"{png.name} 线条比例异常：{share:.3f}")
    labels, count = label_regions(wall)
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "labels.raw").write_bytes(labels.astype("<u2").tobytes())
    line_image(darkness).save(folder / "lines.png")
    corners = [int(labels[0, 0]), int(labels[0, -1]), int(labels[-1, 0]), int(labels[-1, -1])]
    if len(set(corners)) != 1 or corners[0] == 0:
        raise RuntimeError(f"{png.name} 背景漏线：corners={corners}")
    return count


def main() -> int:
    catalog = json.loads(CATALOG.read_text())
    pending: list[tuple[Path, Path]] = []
    for item in catalog:
        png = RASTER / item["image"]
        folder = RASTER / item["id"]
        regions = trace_one(png, folder)
        item["regions"] = regions
        pending.append((folder / "labels.raw", folder / "labels.bin"))
        print(f"{item['id']}: {regions} 块  {png.name}", flush=True)
    compress_lzfse_many(pending)
    CATALOG.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
