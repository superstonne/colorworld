"""把“每个世界从第几单元练起”放进安装包，家长页填了学到第几单元，才知道该开哪些世界。

    python ios/tools/add-course.py ColorWorld-unsigned.ipa 对照表.json 装这个.ipa

对照表是私人资料，只留在本机，不进仓库。里面要有 worlds：{"世界的中文名": [从第几单元, 到第几单元]}。
要在签名以前做；Sideloadly 会重新签名。原来的安装包不动。
"""
from __future__ import annotations

import argparse
import json
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def starts(book: dict, names: dict[str, str]) -> dict[str, int]:
    """中文名换成世界 id。names 是 id → 中文名；少一个、多一个、先后反了都不行。"""
    worlds = book.get("worlds", {})
    missing, extra = set(names.values()) - set(worlds), set(worlds) - set(names.values())
    if missing or extra:
        raise ValueError(f"对照表和世界对不上：缺 {sorted(missing)}，多 {sorted(extra)}")
    made = {world: worlds[name][0] for world, name in names.items()}
    if any(type(x) is not int for x in made.values()) or list(made.values()) != sorted(made.values()):
        raise ValueError("对照表里的单元要是整数，并且跟着世界的先后越来越大")
    return made


def names(root: Path = ROOT) -> dict[str, str]:
    packs = [json.loads(f.read_text(encoding="utf-8")) for f in (root / "ios/ColorWorld/Resources/worlds").glob("*/world.json")]
    return {p["id"]: p["name"] for p in sorted(packs, key=lambda p: p["level"]) if not p.get("draft")}


def add(ipa: Path, made: dict[str, int], out: Path) -> None:
    if ipa.resolve() == out.resolve():
        raise ValueError("新安装包要换个名字，原来的不动")
    with zipfile.ZipFile(ipa) as old:
        apps = {n.split("/")[1] for n in old.namelist() if n.startswith("Payload/") and n.split("/")[1].endswith(".app")}
        if len(apps) != 1:
            raise ValueError("安装包里要正好有一个 App")
        spot = f"Payload/{apps.pop()}/course.json"
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as new:
            for item in old.infolist():
                if item.filename != spot:
                    new.writestr(item, old.read(item))
            info = zipfile.ZipInfo(spot)
            info.external_attr = 0o100644 << 16
            new.writestr(info, json.dumps(made))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("ipa", "book", "out"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    try:
        add(args.ipa, starts(json.loads(args.book.read_text(encoding="utf-8")), names()), args.out)
    except (ValueError, KeyError, OSError) as problem:
        raise SystemExit(f"没做成：{problem}")
    print(f"放好了：{args.out}")
