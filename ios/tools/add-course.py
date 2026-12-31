"""把私人的配置放进安装包：每个世界从第几单元练起；聊天的中转地址（可以不给）。

    python ios/tools/add-course.py ColorWorld-unsigned.ipa 对照表.json 装这个.ipa --relay relay.local.json

给别人家的包：对照表写成 - ，不放我们家的课程，原来包里带着的课程和配对码也去掉；地址文件里不许写 code，配对码让对方家长自己填。

    python ios/tools/add-course.py ColorWorld-unsigned.ipa - 给别人家.ipa --relay relay.local.json

家长页填了学到第几单元，才知道该开哪些世界。给了中转地址，家长页配对时只填配对码。

对照表是私人资料，只留在本机，不进仓库。里面要有 worlds：{"世界的中文名": [从第几单元, 到第几单元]}。
relay.local.json 写的是：{"address": "https://中转的域名"}，不带路径，也不进仓库。
可以多写一项 "code"：刚要来的一次性配对码，家长打开开关就自动配上，不用输字。它会过期，每次装包前现填；不要了就删掉这一项。
要在签名以前做；Sideloadly 会重新签名。原来的安装包不动。
"""
from __future__ import annotations

import argparse
import json
import re
import zipfile
from pathlib import Path
from urllib.parse import urlsplit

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


def relay(book: dict) -> dict[str, str]:
    """中转地址。App 只认 https，路径会被去掉，所以写错了在这里就要说。"""
    address = book.get("address")
    parts = urlsplit(address.strip()) if isinstance(address, str) else None
    if not parts or parts.scheme != "https" or not parts.hostname or parts.username or parts.path.strip("/") or parts.query or parts.fragment:
        raise ValueError('中转地址要写成 {"address": "https://域名"}，后面不带路径')
    made = {"address": f"https://{parts.netloc}"}
    if "code" in book:
        code = re.sub(r"[\s-]", "", str(book["code"])).upper()
        if not re.fullmatch(r"[A-Z0-9]{8}", code):
            raise ValueError("配对码要正好 8 位，只有字母和数字")
        made["code"] = code
    return made


def names(root: Path = ROOT) -> dict[str, str]:
    packs = [json.loads(f.read_text(encoding="utf-8")) for f in (root / "ios/ColorWorld/Resources/worlds").glob("*/world.json")]
    return {p["id"]: p["name"] for p in sorted(packs, key=lambda p: p["level"]) if not p.get("draft")}


PRIVATE = ("course.json", "relay.json")


def add(ipa: Path, files: dict[str, dict], out: Path) -> None:
    """files：放进 App 里的文件名 → 内容。原来包里的课程和配对都不留。"""
    if ipa.resolve() == out.resolve():
        raise ValueError("新安装包要换个名字，原来的不动")
    with zipfile.ZipFile(ipa) as old:
        apps = {n.split("/")[1] for n in old.namelist() if n.startswith("Payload/") and n.split("/")[1].endswith(".app")}
        if len(apps) != 1:
            raise ValueError("安装包里要正好有一个 App")
        app = apps.pop()
        spots = {f"Payload/{app}/{name}": content for name, content in files.items()}
        with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as new:
            for item in old.infolist():
                if item.filename not in spots and item.filename not in {f"Payload/{app}/{name}" for name in PRIVATE}:
                    new.writestr(item, old.read(item))
            for spot, content in spots.items():
                info = zipfile.ZipInfo(spot)
                info.external_attr = 0o100644 << 16
                new.writestr(info, json.dumps(content))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for name in ("ipa", "book", "out"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--relay", type=Path)
    args = parser.parse_args()
    try:
        is_guest = str(args.book) == "-"
        files = {} if is_guest else {"course.json": starts(json.loads(args.book.read_text(encoding="utf-8")), names())}
        if args.relay:
            files["relay.json"] = relay(json.loads(args.relay.read_text(encoding="utf-8")))
            if is_guest and "code" in files["relay.json"]:
                raise ValueError("给别人家的包里不能带配对码，先把地址文件里的 code 删掉")
        add(args.ipa, files, args.out)
    except (ValueError, KeyError, OSError) as problem:
        raise SystemExit(f"没做成：{problem}")
    print(f"放好了 {'、'.join(files)}：{args.out}")
