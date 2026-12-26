#!/usr/bin/env python3
"""没装 pxr 时补下巴：嘴在这边量好，改模型那一步借 Blender 自带的 Python（它有 pxr，没有 PIL 和 scipy）。

build-world.py 发现没有 pxr 会自动走这里，不用单独运行。
"""
from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import tempfile
import types
import zipfile
from pathlib import Path

BLENDER = Path(os.environ.get("BLENDER_PYTHON", "C:/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe"))


def add(jobs: list[tuple[Path, dict, list[float]]]) -> list[dict]:
    """jobs 是 (模型, world.json 里的那一项, cast.json 里的 mouth)，返回每只新动作的帧段。"""
    import mouths
    from PIL import Image

    todo = []
    for model, element, mouth in jobs:
        with zipfile.ZipFile(model) as z:
            name = next(n for n in z.namelist() if n.endswith(f"paint_{element['id']}.png"))
            found = mouths.measure(Image.open(io.BytesIO(z.read(name))), mouth)
        todo.append({"model": str(model.resolve()), "element": element, "found": [float(v) for v in found]})
    if not BLENDER.exists():
        raise SystemExit("补下巴要 pxr：装 usd-core，或者用环境变量 BLENDER_PYTHON 指到 Blender 自带的 python")
    # USD 在 Windows 上要到那边退出才放开文件，临时目录由这边来删
    with tempfile.TemporaryDirectory() as folder:
        run = subprocess.run([str(BLENDER), str(Path(__file__).resolve())], input=json.dumps(todo).encode(), capture_output=True,
                             env={**os.environ, "TEMP": folder, "TMP": folder, "PYTHONIOENCODING": "utf-8", "PYTHONDONTWRITEBYTECODE": "1"})
    text = run.stdout.decode("utf-8", "replace")
    if run.returncode:
        raise SystemExit("补下巴没成：\n" + text + run.stderr.decode("utf-8", "replace"))
    *said, last = text.strip().splitlines()
    print("\n".join(said))
    return json.loads(last)


def inside_blender() -> None:
    fake = types.ModuleType("PIL")
    fake.Image = types.SimpleNamespace(Image=object, open=lambda path: None)
    sys.modules["PIL"] = fake
    import functools
    import tempfile as temp

    import mouths

    temp.TemporaryDirectory = functools.partial(temp.TemporaryDirectory, ignore_cleanup_errors=True)
    out = []
    for job in json.loads(sys.stdin.buffer.read().decode("utf-8")):
        mouths.measure = lambda picture, mouth, found=tuple(job["found"]): found
        out.append(mouths.add(Path(job["model"]), job["element"], []))
    print(json.dumps(out))


if __name__ == "__main__":
    inside_blender()
