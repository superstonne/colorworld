#!/usr/bin/env python3
"""给一个新世界开头：生成内容文件的模板，再告诉你还缺什么。整个流程见 docs/NEW-WORLD.md。

用法：python ios/tools/new-world.py farm --name 欢乐农场 --en "Happy Farm"
      python ios/tools/new-world.py farm --name 欢乐农场 --en "Happy Farm" --level 3   不写 level 就排在最后
"""
from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

# 能直接看懂怎么填的几行，换成真的东西就行；天空一定要留着
TEMPLATE = """{{
 "id": {id},
 "name": {name},
 "en": {en},
 "level": {level},
 "borrow": ["forest"],
 "lesson": {{"rungs": ["word", "act", "give"], "prompts": ["Find the {{}}.", "Where is the {{}}?"], "door": {{"opens": "heroesAwake", "asks": "heroNames", "questions": 10}}}},
 "moveRate": {{}},
 "heroes": [],
 "leads": {{}},
 "elements": {{
  "sky": {{"name": "天空", "say": "sky"}},
  "grass1": {{"name": "草地", "word": "grass", "zh": "草"}}
 }}
}}
"""

# 说话人：每个会动的角色一行，照着换掉；格式见 docs/NEW-WORLD.md
CAST = """{
 "roles": {}
}
"""


def next_level(root: Path) -> int:
    levels = [json.loads(f.read_text(encoding="utf-8")).get("level", 0) for f in (root / "content" / "worlds").glob("*/world.src.json")]
    return max(levels, default=0) + 1


def create(root: Path, world_id: str, name: str, en: str, level: int | None = None) -> Path:
    if not re.fullmatch(r"[a-z][a-z0-9_]*", world_id):
        raise ValueError("世界的 id 只能用小写英文、数字和下划线")
    file = root / "content" / "worlds" / world_id / "world.src.json"
    if file.exists():
        raise ValueError(f"已经有 {world_id} 了：{file}")
    text = TEMPLATE.format(level=level or next_level(root), **{k: json.dumps(v, ensure_ascii=False) for k, v in (("id", world_id), ("name", name), ("en", en))})
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text, encoding="utf-8")
    (file.parent / "cast.json").write_text(CAST, encoding="utf-8")
    return file


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):      # Windows 的命令行默认不是 UTF-8
        stream.reconfigure(encoding="utf-8")
    parser = argparse.ArgumentParser(description="给一个新世界开头")
    parser.add_argument("id")
    parser.add_argument("--name", required=True, help="中文名")
    parser.add_argument("--en", required=True, help="英文名")
    parser.add_argument("--level", type=int, help="第几个世界，不写就排在最后")
    args = parser.parse_args()
    try:
        made = create(ROOT, args.id, args.name, args.en, args.level)
    except ValueError as error:
        print("出错：", error)
        sys.exit(1)
    print(f"写好了 {made.relative_to(ROOT)}，接下来要补：", flush=True)
    subprocess.run([sys.executable, str(Path(__file__).with_name("check-world.py")), args.id])
