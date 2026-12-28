#!/usr/bin/env python3
"""覆盖安装前后的存档比一比：画、活过来的、打开的世界、学过的词，一样都不能少。

  python3 same-save.py 装之前的Documents 装之后的Documents
  python3 same-save.py --break Documents        弄坏一点：一个词、一张画的 art.json、progress.json 里的一项
  python3 same-save.py --broken 弄坏之前 打开之后   只许少弄坏的那几样，别的一样都不能少

少了、变了就列出来，退出码 1。新版多写的东西不算错。
"""
import json
import sys
from pathlib import Path

# 她画的，一个字都不能变；look 和 updated 是重新合成贴图时会改的，不比
KEPT = ("fills", "log", "hasBrush", "isAwake", "mainColor")


def load(path):
    """读不出来当成空的，里面的东西就都算没了。"""
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return {}


def same_picture(a, b):
    if a.read_bytes() == b.read_bytes():
        return True
    try:
        from PIL import Image, ImageChops
    except ImportError:
        return False
    one, two = Image.open(a).convert("RGBA"), Image.open(b).convert("RGBA")
    return one.size == two.size and all(low == high == 0 for low, high in ImageChops.difference(one, two).getextrema())


def damage(docs):
    """弄坏三处，返回弄坏了哪个词、哪张画。"""
    path = docs / "progress.json"
    progress = load(path)
    progress["attempts"] = "?"
    path.write_text(json.dumps(progress), encoding="utf-8")
    path = docs / "language.json"
    words = load(path)
    word = sorted(words)[0]
    words[word] = 5
    path.write_text(json.dumps(words), encoding="utf-8")
    # App 只在打开那个世界时才修，upgrade-test.sh 弄坏以后打开的是彩虹王国
    arts = sorted(p for p in (docs / "worlds").glob("*/*/art.json") if not p.parts[-3].startswith("_"))
    art = ([p for p in arts if p.parts[-3] == "rainbow"] or arts)[-1]
    art.write_text(art.read_text(encoding="utf-8")[:20], encoding="utf-8")
    return word, art.parent.relative_to(docs).as_posix()


def compare_broken(old, new):
    """old 是弄坏之前的。坏的那张画：颜色可以没，线和活着的样子要在。"""
    word, picture = json.loads((old / "broken.json").read_text(encoding="utf-8"))
    wrong, count = compare(old, new)
    fine = (f"词 {word} 的记录少了",) + tuple(f"{picture}：{key} 变了" for key in ("fills", "log", "mainColor", "painted"))
    return [line for line in wrong if line not in fine], count


def compare(old, new):
    """返回（问题列表，看过几张画）。"""
    wrong, count = [], 0
    for art in sorted((old / "worlds").rglob("art.json")):
        name, here = art.parent.relative_to(old).as_posix(), new / art.parent.relative_to(old)
        count += 1
        if not (here / "art.json").exists():
            wrong.append(f"{name}：画没了")
            continue
        before, after = load(art), load(here / "art.json")
        wrong += [f"{name}：{key} 变了" for key in KEPT if before.get(key) != after.get(key)]
        if set(before.get("painted", [])) != set(after.get("painted", [])):
            wrong.append(f"{name}：painted 变了")
        if (art.parent / "brush.png").exists() and not ((here / "brush.png").exists() and same_picture(art.parent / "brush.png", here / "brush.png")):
            wrong.append(f"{name}：笔迹变了")
        if (art.parent / "texture.png").exists() and not (here / "texture.png").exists():
            wrong.append(f"{name}：贴图没了")
    # 许过的愿、收到的惊喜、小人打扮好的样子：文件一个都不能少
    for path in sorted((old / "worlds").rglob("*")):
        here = new / path.relative_to(old)
        if path.is_file() and not path.name.startswith(".") and path.name not in ("art.json", "brush.png", "texture.png") and not here.exists():
            wrong.append(f"{path.relative_to(old).as_posix()} 没了")
        elif path.name == "look.json" and load(path) != load(here):
            wrong.append(f"{path.relative_to(old).as_posix()} 变了")
        elif path.name == "island.json":
            before, after = load(path), load(here)
            wrong += [f"小岛：{key} 变了" for key in before if before[key] != after.get(key)]
    if (old / "progress.json").exists():
        before, after = load(old / "progress.json"), load(new / "progress.json") if (new / "progress.json").exists() else {}
        for key in ("unlocked", "guarded"):
            wrong += [f"世界 {world} 的 {key} 没了" for world in before.get(key, []) if world not in after.get(key, [])]
    if (old / "language.json").exists():
        before, after = load(old / "language.json"), load(new / "language.json") if (new / "language.json").exists() else {}
        for word, record in before.items():
            now = after.get(word) if isinstance(after.get(word), dict) else {}
            if now.get("heard", -1) < record.get("heard", 0) or len(now.get("trials", [])) < len(record.get("trials", [])):
                wrong.append(f"词 {word} 的记录少了")
    return wrong, count


if __name__ == "__main__":
    if sys.argv[1] == "--break":
        print(json.dumps(damage(Path(sys.argv[2])), ensure_ascii=False))
        sys.exit()
    broken = sys.argv[1] == "--broken"
    old, new = map(Path, sys.argv[-2:])
    wrong, count = (compare_broken if broken else compare)(old, new)
    if not count:
        wrong.append("旧存档里一张画也没有，这次没试成")
    print(f"看了 {count} 张画")
    print("\n".join("✗ " + line for line in wrong) if wrong else "只少了弄坏的那几样，别的都在" if broken else "画、世界、学过的词都在")
    sys.exit(1 if wrong else 0)
