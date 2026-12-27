#!/usr/bin/env python3
"""把首页（我的宇宙）的图放大到 iPad 2 倍屏要的大小，构图和颜色不变，只补清楚。

    python tools/sharp-ui.py <realesrgan-ncnn-vulkan 所在的文件夹> <背景原图 universe-bg.png>

用 Real-ESRGAN（realesrgan-x4plus）放大 4 倍再缩到要的大小：
  universe-bg.jpg       2400 宽，铺满 11 寸 iPad（2360×1640）不用再放大
  island-<名字>-big.png 1024 宽，只给正中间那座岛和飞过去的加载画面用；周围的小岛还用原来 400 宽的，够清楚了
"""
import subprocess
import sys
import tempfile
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

UI = Path(__file__).resolve().parent.parent / "ColorWorld/Resources/ui"
PAD, BIG, WIDE = 8, 1024, 2400


def split(path):
    """颜色和透明分开放大。原图是从白底上抠下来的，边上一两个像素掺了白，放大后是一圈白边：用往里一点的颜色盖掉。"""
    a = np.array(Image.open(path).convert("RGBA"))
    solid = ndimage.binary_erosion(a[..., 3] >= 250, iterations=2)
    far, near = ndimage.distance_transform_edt(~solid, return_indices=True)
    # 小星星、旗子这些细的东西里面没有实心，留着自己的颜色
    own = ndimage.distance_transform_edt(a[..., 3] < 24, return_distances=False, return_indices=True)
    rgb = np.where((far <= 4.5)[..., None], a[..., :3][near[0], near[1]], a[..., :3][own[0], own[1]])
    rgb = np.pad(rgb, ((PAD, PAD), (PAD, PAD), (0, 0)), mode="edge")
    return Image.fromarray(rgb), Image.fromarray(np.pad(a[..., 3], PAD)).convert("RGB")


def main(tool, sky):
    islands = [p for p in sorted(UI.glob("island-*.png")) if not p.stem.endswith("-big")]
    with tempfile.TemporaryDirectory() as folder:
        src, out = Path(folder, "in"), Path(folder, "out")
        src.mkdir()
        out.mkdir()
        Image.open(sky).convert("RGB").save(src / "bg.png")
        for p in islands:
            rgb, alpha = split(p)
            rgb.save(src / f"{p.stem}.png")
            alpha.save(src / f"{p.stem}_a.png")
        subprocess.run([str(next(Path(tool).glob("realesrgan-ncnn-vulkan*"))), "-i", str(src), "-o", str(out), "-n", "realesrgan-x4plus",
                        "-s", "4", "-t", "200", "-m", str(Path(tool, "models"))], check=True, stderr=subprocess.DEVNULL)
        bg = Image.open(out / "bg.png").convert("RGB")
        bg.resize((WIDE, round(bg.height * WIDE / bg.width)), Image.LANCZOS).save(UI / "universe-bg.jpg", quality=90, subsampling=0)
        for p in islands:
            im = Image.open(out / f"{p.stem}.png").convert("RGB")
            im.putalpha(Image.open(out / f"{p.stem}_a.png").convert("L"))
            im = im.crop((PAD * 4, PAD * 4, im.width - PAD * 4, im.height - PAD * 4))
            # 乘上透明再缩，边上不会发白发黑
            im = im.convert("RGBa").resize((BIG, round(im.height * BIG / im.width)), Image.LANCZOS).convert("RGBA")
            im.save(UI / f"{p.stem}-big.png", optimize=True)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(*sys.argv[1:])
