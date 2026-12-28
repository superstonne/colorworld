#!/usr/bin/env python3
"""检查世界的内容齐不齐、对不对，缺什么直接说。只用 Python 自带的库，云端编译前也会跑。

用法：python ios/tools/check-world.py            查所有已经打包的世界；还在做的只列出缺什么，不算错
      python ios/tools/check-world.py farm       只查这一个，缺一样都算错

分三步查：
    内容文件  content/worlds/<id>/world.src.json、stories.json、cast.json
    内容包    ios/ColorWorld/Resources/worlds/<id>/（build-world.py 打包出来的）
    App 里    宇宙地图 universe.json 有没有这座岛、几个世界的先后顺序

「错」要改好才能编译；「提醒」不影响运行，自己看要不要改。
"""
from __future__ import annotations

import array
import importlib.util
import io
import json
import re
import struct
import sys
import zipfile
import zlib
from collections import Counter
from functools import lru_cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
W, H = 1600, 1200
MIN_REGION = 80
# 下面几样 App 代码认得的说法。加新的要先改代码，再加到这里。
SIZES = {"big": "small", "small": "big", "long": "short", "short": "long"}         # Ladder.opposites
SHAPES = {"circle", "square", "triangle", "star", "heart"}                          # Ladder.shapeNames
COLORS = {"red", "orange", "yellow", "green", "blue", "purple", "pink", "brown", "black", "white"}  # PaintColor.en
MOTIONS = {"flow", "sway", "bloom", "drift", "glow", "twinkle", "spin", "whirl", "none"}             # World3D.update
BEHAVIORS = {"walk", "hop", "fly", "swim", "float", "dive"}                                 # Actor
PLACES = {"sky", "aloft", "far", "ground", "water", "land"}                         # WorldPack.Element.Place
RUNGS = ("word", "act", "size", "color", "give", "shape", "pair", "trio", "number", "place")   # Ladder.Rung
SLOTS = ("top", "bottom", "whole", "head", "socks", "shoes")                         # Wear.Slot
GEM_RUNGS = {"shape", "pair", "trio"}
WHERE = ("in", "on", "under")                                                       # Count.places
OPENS, ASKS = {"heroesAwake", "mastered"}, {"heroNames", "gems"}                    # DoorRule
STORIES = {"bridge", "water", "nap", "hello"}                                       # StoryPlan.Kind
MOVES = ("idle", "move", "happy")
MORE_MOVES = ("sleep", "idle2", "idle3")


class Report:
    def __init__(self) -> None:
        self.errors: list[str] = []
        self.notes: list[str] = []

    def bad(self, text: str) -> None:
        self.errors.append(text)

    def note(self, text: str) -> None:
        self.notes.append(text)


def read_json(file: Path, r: Report, name: str) -> dict | None:
    """读一个 JSON；读不出来说清楚第几行。"""
    if not file.exists():
        r.bad(f"缺少 {name}")
        return None
    try:
        data = json.loads(file.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError) as error:
        r.bad(f"{name} 写坏了：{error}")
        return None
    if not isinstance(data, dict):
        r.bad(f"{name} 最外面要是一对花括号")
        return None
    return data


def type_of(eid: str, info: dict, types: dict) -> str | None:
    """和 build-world.py 的 type_of 一样（那边要装 numpy，云端没有），test_check_world.py 会核对。"""
    if "type" in info:
        return info["type"] if info["type"] in types else None
    base = re.sub(r"\d+$", "", eid)
    return next((name for name in (base, base.split("_")[0]) if name in types), None)


# MARK: 内容文件

def check_source(root: Path, world_id: str, r: Report) -> dict | None:
    folder = root / "content" / "worlds" / world_id
    src = read_json(folder / "world.src.json", r, f"content/worlds/{world_id}/world.src.json")
    if src is None:
        return None
    if src.get("id") != world_id:
        r.bad(f"world.src.json 的 id 是 {src.get('id')!r}，要和文件夹名 {world_id!r} 一样")
    for key, what in (("name", "中文名"), ("en", "英文名")):
        if not isinstance(src.get(key), str) or not src[key].strip():
            r.bad(f"world.src.json 缺少 {key}（{what}）")
    if type(src.get("level")) is not int or src["level"] < 1:
        r.bad("world.src.json 缺少 level（第几个世界，从 1 起的整数）")
    elements = src.get("elements")
    if not isinstance(elements, dict) or not elements:
        r.bad("world.src.json 的 elements 是空的：至少要写上能涂的东西和它们的词")
        src["elements"] = {}
        return src
    for eid, info in list(elements.items()):
        if not isinstance(info, dict):
            r.bad(f"{eid}：要写成 {{\"name\": …, \"word\": …}}")
            elements[eid] = {}
            continue
        check_words(eid, info, r)
    words = {i.get("word") for i in elements.values()} - {None}
    if not words:
        r.bad("没有一样东西写了 word：没有词可学，门永远不会开")
    for eid, info in elements.items():
        if info.get("also") and info["also"] not in {i.get(k) for i in elements.values() for k in ("word", "say", "also")} - {None}:
            r.bad(f"{eid}：also 写的 {info['also']!r} 不是词")
    check_sizes(elements, r)
    check_animals(elements, r)
    check_groups(elements, r)
    check_shop(src, elements, r)
    check_garden(src, root, r)
    check_spring(src, elements, r)
    check_mirror(src, elements, r)
    check_parade(src, r)
    check_doing(src, elements, r)
    check_tent(src, elements, r)
    check_welcome(src, elements, r)
    check_patrol(src, elements, r)
    check_feast(src, elements, r)
    check_tale(src, elements, r)
    check_tidy(src, elements, r)
    check_toys(src, elements, r)
    check_movie(src, elements, r)
    check_heroes(src, elements, r)
    check_lesson(src, elements, r)
    for other in src.get("borrow", []):
        if not (root / "content" / "worlds" / other).is_dir():
            r.bad(f"borrow 里的 {other!r} 没有这个世界")
    return src


def check_words(eid: str, info: dict, r: Report) -> None:
    if not re.fullmatch(r"[a-z][a-z0-9_]*", eid):
        r.bad(f"{eid}：id 只能用小写英文、数字和下划线，要和 Blender 里的 el_{eid} 对上")
    if not info.get("name"):
        r.bad(f"{eid}：缺少 name（中文名）")
    if not info.get("word") and not info.get("say"):
        r.bad(f"{eid}：没有英文。要考的写 word，只念不考的写 say")
    if info.get("word") and info.get("say"):
        r.note(f"{eid}：word 和 say 都写了，只会用 word")
    for key in ("word", "say", "also"):
        text = info.get(key)
        if text is not None and not re.fullmatch(r"[a-z]+([ -][a-z]+)*", str(text)):
            r.bad(f"{eid}：{key} 写的 {text!r} 要是小写英文，不带冠词和标点")
        elif text and text.split()[0] in ("a", "an", "the"):
            r.bad(f"{eid}：{key} 写的 {text!r} 不要带冠词，App 自己会加")
    if "size" in info and info["size"] not in SIZES:
        r.bad(f"{eid}：size 写的 {info['size']!r} 不认识，只能是 {'、'.join(SIZES)}")


def check_animals(elements: dict, r: Report) -> None:
    """会什么、不会什么（can、cannot）和身体的部位（body）。见 CanPlan.swift、PaintChat.swift。"""
    known = {c["id"] for c in voice_lines.load_talk()["commands"] if c.get("for") != ["kid"]}
    for eid, info in elements.items():
        can, cannot = info.get("can", []), info.get("cannot", [])
        for key, list_ in (("can", can), ("cannot", cannot)):
            for one in list_ if isinstance(list_, list) else [list_]:
                if one not in known:
                    r.bad(f"{eid}：{key} 里的 {one!r} 不是 talk.json 里的口令")
        if isinstance(can, list) and isinstance(cannot, list) and set(map(str, can)) & set(map(str, cannot)):
            r.bad(f"{eid}：同一个动作不能又写 can 又写 cannot")
        if ("can" in info or "cannot" in info) and not info.get("word"):
            r.bad(f"{eid}：写了 can、cannot，要有 word")
        if cannot and not can:
            r.bad(f"{eid}：写了 cannot 也要写 can，说完「不会」要说它会什么")
        seen: set[int] = set()
        for part in info.get("body", []):
            if not isinstance(part, dict) or not all(part.get(k) for k in ("word", "name", "zh")) or not (part.get("regions") or part.get("spots")) or not isinstance(part.get("regions"), list):
                r.bad(f"{eid}：body 里每一样都要有 word、name、zh、regions；regions 是空的就要写 spots")
                continue
            spots = part.get("spots")
            if spots is not None and (len(spots) != part.get("count", 1) or not all(numbers(s, 3) and 0 < s[0] < 800 and 0 < s[1] < 600 and s[2] >= 15 for s in spots)):
                r.bad(f"{eid}：body 里 {part['word']} 的 spots 要和 count 一样多，每个写 [x, y, 半径]，在 800 × 600 的纸上，半径至少 15")
            if part["name"] not in part["zh"]:
                r.bad(f"{eid}：body 里 {part['word']} 的 zh 要包含 {part['name']!r}，App 在它前面加颜色")
            if type(part.get("count", 1)) is not int or not 1 <= part.get("count", 1) <= 10:
                r.bad(f"{eid}：body 里 {part['word']} 的 count 要是 1 到 10 的整数")
            if seen & set(part["regions"]):
                r.bad(f"{eid}：body 里同一块写在了两个部位里")
            seen |= set(part["regions"])


def check_sizes(elements: dict, r: Report) -> None:
    """只有大的、没有小的，这个大小就永远不会拿来问。"""
    groups: dict[str, set[str]] = {}
    for info in elements.values():
        if info.get("size") in SIZES:
            for noun in {info.get("word"), info.get("also")} - {None}:
                groups.setdefault(noun, set()).add(info["size"])
    for eid, info in elements.items():
        size = info.get("size")
        nouns = {info.get("word"), info.get("also")} - {None}
        if size in SIZES and not any(SIZES[size] in groups.get(n, set()) for n in nouns):
            r.bad(f"{eid}：写了 {size}，可是没有同一种东西是 {SIZES[size]} 的，这个大小问不出来")


_spec = importlib.util.spec_from_file_location("voice_lines", Path(__file__).with_name("voice-lines.py"))
voice_lines = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(voice_lines)


def counted(elements: dict) -> dict[str, set[int]]:
    """能拿来问数目的词：同一个词至少有两组，数目不同。"""
    groups: dict[str, set[int]] = {}
    for info in elements.values():
        if info.get("word") and type(info.get("count")) is int:
            groups.setdefault(info["word"], set()).add(info["count"])
    return {noun: counts for noun, counts in groups.items() if len(counts) > 1}


def placed(elements: dict) -> dict[str, set[str]]:
    """能拿来问方位的东西：同一件东西至少有两种方位。两棵树都叫 tree，按词合在一起，和 WorldPack.placedThings 一样。"""
    around: dict[str, set[str]] = {}
    for info in elements.values():
        if isinstance(info.get("where"), dict):
            for how, by in info["where"].items():
                thing = elements.get(by, {}) if isinstance(by, str) else {}
                around.setdefault(thing.get("word") or thing.get("say") or str(by), set()).add(how)
    return {by: ways for by, ways in around.items() if len(ways) > 1}


def check_groups(elements: dict, r: Report) -> None:
    """一组几个（count）、放在哪（where）。"""
    for eid, info in elements.items():
        if "count" in info:
            if type(info["count"]) is not int or not 1 <= info["count"] <= 10:
                r.bad(f"{eid}：count 写的 {info['count']!r} 要是 1 到 10 的整数")
            elif not info.get("word"):
                r.bad(f"{eid}：写了 count，要有 word")
            if info.get("size") or info.get("also"):
                r.bad(f"{eid}：count 不能和 size、also 一起写，一次只问一样")
        if "where" in info:
            spot = info["where"]
            if not isinstance(spot, dict) or len(spot) != 1 or next(iter(spot)) not in WHERE:
                r.bad(f'{eid}：where 要写成 {{"under": "table"}}，左边只能是 {"、".join(WHERE)}')
                continue
            by = next(iter(spot.values()))
            if by == eid or not isinstance(by, str) or by not in elements:
                r.bad(f"{eid}：where 里的 {by!r} 不是别的东西的 id")
            elif not elements[by].get("word") and not elements[by].get("say"):
                r.bad(f"{eid}：where 里的 {by} 没有英文，念不出来")
            if not info.get("word"):
                r.bad(f"{eid}：写了 where，要有 word")
    nouns = sorted({i["word"] for i in elements.values() if i.get("word") and type(i.get("count")) is int})
    if nouns:
        units = voice_lines.measures()
        r.note("数字会这样念，不对就改 Count.swift：" + "、".join(f"{n} → {voice_lines.plural(n)}（{units.get(n, '个')}）" for n in nouns))


def check_shop(src: dict, elements: dict, r: Report) -> None:
    """能穿的（wear）、会被风吹跑的（lost）和服装店（shop）。见 Wear.swift、docs/WEAR.md。"""
    for eid, info in elements.items():
        if "wear" in info and info["wear"] not in SLOTS:
            r.bad(f"{eid}：wear 写的 {info['wear']!r} 不认识，只能是 {'、'.join(SLOTS)}")
        if ("wear" in info or "lost" in info) and not info.get("word"):
            r.bad(f"{eid}：写了 wear、lost，要有 word")
        if "lost" not in info:
            continue
        for spot in info["lost"] if isinstance(info["lost"], list) else [info["lost"]]:
            if not isinstance(spot, dict) or spot.get("how") not in WHERE or not numbers(spot.get("at"), 3):
                r.bad(f'{eid}：lost 要写成 [{{"how": "under", "by": "umbrella", "at": [x, y, z]}}]，how 只能是 {"、".join(WHERE)}')
            elif spot.get("by") == eid or spot.get("by") not in elements:
                r.bad(f"{eid}：lost 里的 {spot.get('by')!r} 不是别的东西的 id")
            elif not elements[spot["by"]].get("word") and not elements[spot["by"]].get("say"):
                r.bad(f"{eid}：lost 里的 {spot['by']} 没有英文，念不出来")
    goods = {i["word"] for i in elements.values() if i.get("wear") and i.get("word")}
    shop = src.get("shop")
    if shop is None:
        if goods:
            r.note("有能穿的东西，没写 shop：客人不会来买，试穿时在原地换")
        return
    if not isinstance(shop, dict) or not numbers(shop.get("counter"), 2) or not numbers(shop.get("fit"), 2):
        r.bad('shop 要写成 {"counter": [x, z], "fit": [x, z], "guests": [...]}')
        return
    if not isinstance(shop.get("guests"), list) or not shop["guests"]:
        r.bad("shop 里没有 guests：谁来买")
    for one in shop.get("guests") or []:
        if one not in elements:
            r.bad(f"shop 的 guests 里没有 {one!r} 这个元素")
    if len(goods) < 2:
        r.bad("有 shop，能穿的（wear）至少要两种不同的词，不然不用听就知道买哪件")
    if not {"act", "give"} & set((src.get("lesson") or {}).get("rungs") or []):
        r.bad("有 shop，lesson 的 rungs 里要有 act 或 give，不然轮不到店里的题")


def check_garden(src: dict, root: Path, r: Report) -> None:
    """菜地（garden）：她画一个，长出一排。见 Garden.swift、docs/GARDEN.md。"""
    garden = src.get("garden")
    if garden is None:
        return
    if not isinstance(garden, dict):
        r.bad("garden 要写成 {...}，见 docs/GARDEN.md")
        return
    beds, plot = garden.get("beds"), garden.get("plot")
    if not isinstance(beds, list) or not 2 <= len(beds) <= 5 or not all(numbers(b, 2) for b in beds):
        r.bad("garden 的 beds 要写 2 到 5 个 [x, z]")
        beds = []
    if not numbers(plot, 4) or plot[0] >= plot[2] or plot[1] >= plot[3]:
        r.bad("garden 的 plot 要写 [左, 后, 右, 前]")
    elif not all(plot[0] < x < plot[2] and plot[1] < z < plot[3] for x, z in beds):
        r.bad("garden 的 beds 有的不在 plot 里，草会从菜中间长出来")
    for key in ("basket", "guest"):
        if not numbers(garden.get(key), 2):
            r.bad(f"garden 缺少 {key}：[x, z]")
    try:
        foods = {f["word"] for f in json.loads((root / "ios" / "ColorWorld" / "Resources" / "wishes.json").read_text(encoding="utf-8"))["foods"]}
    except (OSError, ValueError, KeyError):
        foods = None
    crops = garden.get("crops")
    if not isinstance(crops, list) or len(crops) < 2:
        r.bad("garden 的 crops 至少要两样")
    elif foods is not None:
        for one in crops:
            if one not in foods:
                r.bad(f"garden 的 crops 里没有 {one!r} 这样吃的，先加进 wishes.json")
    for key in ("sprout", "crate"):
        prop = garden.get(key)
        if not isinstance(prop, dict) or not prop.get("parts") or len(prop["parts"]) != len(prop.get("colors") or []):
            r.bad(f"garden 的 {key} 每块要有一个颜色：parts、colors 一样多")


def check_spring(src: dict, elements: dict, r: Report) -> None:
    """颜色喷泉（spring）：点它，她涂过什么颜色就喷什么颜色。见 Spring.swift。"""
    spring = src.get("spring")
    if spring is None:
        return
    if not isinstance(spring, dict) or not numbers(spring.get("top"), 3) or not numbers(spring.get("guest"), 2) \
            or not all(isinstance(spring.get(k), (int, float)) for k in ("pool", "low")):
        r.bad('spring 要写成 {"by": 元素 id, "top": [x, y, z], "pool": 半径, "low": 水面高, "guest": [x, z]}')
        return
    if spring.get("by") not in elements:
        r.bad(f"spring 的 by 写的 {spring.get('by')!r} 没有这个元素")
    if spring["pool"] <= 0.1 or spring["low"] >= spring["top"][1]:
        r.bad("spring 的 pool 要大于 0.1，low 要比 top 低")


def check_mirror(src: dict, elements: dict, r: Report) -> None:
    """照镜子（mirror）：小动物来照，点哪里说哪里。见 Mirror.swift。"""
    mirror = src.get("mirror")
    if mirror is None:
        return
    prop = mirror.get("prop") if isinstance(mirror, dict) else None
    if not isinstance(prop, dict) or not numbers(mirror.get("at"), 2) or not numbers(mirror.get("guest"), 2) or not isinstance(mirror.get("size"), (int, float)):
        r.bad('mirror 要写成 {"at": [x, z], "guest": [x, z], "size": 高, "prop": {"parts": […], "colors": […]}}')
        return
    if not prop.get("parts") or len(prop["parts"]) != len(prop.get("colors") or []):
        r.bad("mirror 的 prop：parts 和 colors 要一样多")
    if not any(sum(1 for p in e.get("body") or [] if p.get("spots")) > 1 for e in elements.values()):
        r.bad("写了 mirror，至少要有一只小动物的 body 写了 spots")


def check_parade(src: dict, r: Report) -> None:
    """彩虹大游行（parade）：小动物来要气球，拿到了走一圈。见 Parade.swift。"""
    parade = src.get("parade")
    if parade is None:
        return
    prop, way = (parade.get(k) if isinstance(parade, dict) else None for k in ("prop", "way"))
    if not isinstance(prop, dict) or not numbers(parade.get("at"), 2) or not numbers(parade.get("guest"), 2) or not isinstance(parade.get("size"), (int, float)):
        r.bad('parade 要写成 {"at": [x, z], "guest": [x, z], "size": 高, "prop": {…}, "way": [[x, z], …]}')
        return
    if not prop.get("parts") or len(prop["parts"]) != len(prop.get("colors") or []):
        r.bad("parade 的 prop：parts 和 colors 要一样多")
    if not isinstance(way, list) or len(way) < 2 or not all(numbers(s, 2) for s in way):
        r.bad("parade 的 way 至少两处，每处 [x, z]")


ACTS = ("swim", "sleep", "eat", "jump", "run", "walk", "fly")


def check_doing(src: dict, elements: dict, r: Report) -> None:
    """它在做什么（doing）：点一处，小动物过去做一件事。见 Doing.swift。"""
    doing = src.get("doing")
    if doing is None:
        return
    spots = doing.get("spots") if isinstance(doing, dict) else None
    if not isinstance(spots, list) or len(spots) < 2 or not all(isinstance(s, dict) for s in spots):
        r.bad('doing 要写成 {"spots": [{"by": 元素 id, "act": 动作, "from": [x, z]}, …]}，至少两处')
        return
    for key in ("by", "act"):
        for one, n in Counter(s.get(key) for s in spots).items():
            if n > 1:
                r.bad(f"doing 的 {key} {one!r} 写了 {n} 次，听一句动作就会有两个答案")
    for s in spots:
        by, act, way = s.get("by"), s.get("act"), s.get("way")
        if by not in elements or elements[by].get("kind") == "actor" or "behavior" in elements[by]:
            r.bad(f"doing 的 by 写的 {by!r} 要是不会动的元素")
        if act not in ACTS:
            r.bad(f"doing 的 {by}：act 只能是 {'、'.join(ACTS)}")
        if not numbers(s.get("from"), 2) or ("at" in s and not numbers(s["at"], 3)):
            r.bad(f"doing 的 {by}：from 写 [x, z]，at 写 [x, y, z]")
        if act == "swim" and not (numbers(s.get("at"), 3) and numbers(s.get("loop"), 2)):
            r.bad(f"doing 的 {by}：游泳要写 at 和 loop")
        if act == "eat" and "at" not in s:
            r.bad(f"doing 的 {by}：吃东西要写 at")
        if act in ("run", "walk") and not (isinstance(way, list) and len(way) >= 2 and all(numbers(p, 2) for p in way)):
            r.bad(f"doing 的 {by}：跑和走要写 way，至少两处 [x, z]")


def check_tent(src: dict, elements: dict, r: Report) -> None:
    """帐篷里是谁（tent）：几只钻进去，露出一点点，猜是谁。见 Tent.swift。"""
    tent = src.get("tent")
    if tent is None:
        return
    line = tent.get("line") if isinstance(tent, dict) else None
    if not isinstance(line, list) or len(line) < 2 or not all(numbers(p, 2) for p in line) \
            or not numbers(tent.get("door"), 3) or not numbers(tent.get("size"), 2) or not numbers(tent.get("front"), 2):
        r.bad('tent 要写成 {"by": 元素 id, "door": [x, y, z], "size": [宽, 高], "front": [x, z], "line": [[x, z], [x, z]]}')
        return
    if tent.get("by") not in elements:
        r.bad(f"tent 的 by 写的 {tent.get('by')!r} 没有这个元素")


def check_movie(src: dict, elements: dict, r: Report) -> None:
    """我的星空电影（movie）。见 Movie.swift。"""
    movie = src.get("movie")
    if movie is None:
        return
    if not isinstance(movie, dict) or not numbers(movie.get("at"), 3) or not movie.get("seats") or not all(numbers(s, 2) for s in movie["seats"]):
        r.bad('movie 要写成 {"by": 元素 id, "forget": 元素 id, "who": 元素 id, "at": [x, y, z], "seats": [[x, z], …]}')
        return
    for key in ("by", "forget", "who"):
        if movie.get(key) not in elements:
            r.bad(f"movie 的 {key} 写的 {movie.get(key)!r} 没有这个元素")


def check_toys(src: dict, elements: dict, r: Report) -> None:
    """玩具房的几样玩法（toys）。见 Toys.swift。"""
    toys = src.get("toys")
    if toys is None:
        return
    if not isinstance(toys, dict) or not isinstance(toys.get("things"), list) or len(toys["things"]) < 2:
        r.bad("toys 的 things 至少写两样玩具")
        return
    show, cup, gift, puzzle = (toys.get(k) or {} for k in ("show", "cup", "gift", "puzzle"))
    for eid in [*toys["things"], *cup.get("things", []), *(one.get("by") for one in (show, cup, gift, puzzle) if one), *([gift.get("who")] if gift else [])]:
        if eid not in elements:
            r.bad(f"toys 里写的 {eid!r} 没有这个元素")
    for eid in [*toys["things"], *cup.get("things", [])]:
        if eid in elements and not elements[eid].get("word"):
            r.bad(f"toys 里的 {eid} 要有 word")
    spots = [*show.get("spots", []), *gift.get("friends", [])] + [one.get(k) for one, k in ((show, "mine"), (cup, "asker"), (gift, "at"), (puzzle, "at")) if one]
    if not all(numbers(s, 2) for s in spots) or cup and not numbers(cup.get("at"), 3):
        r.bad("toys 里站的地方写 [x, z]，cup 的 at 写 [x, y, z]")


def check_tidy(src: dict, elements: dict, r: Report) -> None:
    """一起收拾（tidy）：东西飞到哪、收到哪。见 Tidy.swift。"""
    tidy = src.get("tidy")
    if tidy is None:
        return
    keys = ("things", "spots", "homes")
    if not isinstance(tidy, dict) or not all(isinstance(tidy.get(k), list) and tidy[k] for k in keys):
        r.bad('tidy 要写成 {"by": 元素 id, "things": [元素 id], "spots": [{"how", "by", "at"}], "homes": [{"how", "by", "at": [三处]}]}')
        return
    for eid in [tidy.get("by"), *tidy["things"], *(s.get("by") for s in tidy["spots"] + tidy["homes"])] + ([tidy["teacher"]] if "teacher" in tidy else []):
        if eid not in elements:
            r.bad(f"tidy 里写的 {eid!r} 没有这个元素")
        elif not elements[eid].get("word") and not elements[eid].get("say"):
            r.bad(f"tidy 里的 {eid} 没有英文，念不出来")
    if len({(s.get("how"), s.get("by")) for s in tidy["spots"]}) < 4 or not all(s.get("how") in WHERE and numbers(s.get("at"), 3) for s in tidy["spots"]):
        r.bad(f"tidy 的 spots 至少 4 处，说法不重复，how 只能是 {'、'.join(WHERE)}，at 写 [x, y, z]")
    if not all(h.get("how") in WHERE and isinstance(h.get("at"), list) and len(h["at"]) >= 3 and all(numbers(p, 3) for p in h["at"]) for h in tidy["homes"]):
        r.bad("tidy 的 homes 每处至少写 3 个 [x, y, z]")


def check_tale(src: dict, elements: dict, r: Report) -> None:
    """要她帮忙的小故事（tale）：找妈妈、躲起来难过。见 Tale.swift。"""
    tale = src.get("tale")
    if tale is None:
        return
    seek, cheer, plot = (tale.get("seek"), tale.get("cheer"), tale.get("plot")) if isinstance(tale, dict) else (None, None, None)
    if sum(one is not None for one in (seek, cheer, plot)) != 1:
        r.bad('tale 要写成 {"by": 元素 id, "who": 谁难过}，再写 seek、cheer、plot 里的一个')
        return
    for eid in [tale.get("by"), tale.get("who")] + ([seek.get("goal")] if seek else []):
        if eid not in elements:
            r.bad(f"tale 里写的 {eid!r} 没有这个元素")
    skills = tale.get("skills")
    if skills is not None:
        if not isinstance(skills, dict) or skills.get("by") not in elements:
            r.bad('tale 的 skills 要写成 {"by": 元素 id}')
        if sum(1 for e in elements.values() if e.get("can")) < 3:
            r.bad("tale 的 skills：至少三只动物要写 can")
    if plot:
        check_plot(tale["who"], plot, elements, r)
    for one in tale.get("more") or []:
        if (elements.get(one.get("by")) or {}).get("kind", "scenery") != "scenery" or one.get("by") not in elements or not isinstance(one.get("plot"), dict):
            r.bad('tale 的 more 每个要写 {"by": 不会动的元素, "who": 谁, "plot": …}')
            continue
        check_plot(one.get("who"), one["plot"], elements, r)
    doors = [tale.get("by"), (skills or {}).get("by") if isinstance(skills, dict) else None, *(one.get("by") for one in tale.get("more") or [])]
    doors = [d for d in doors if d]
    if len(set(doors)) < len(doors):
        r.bad("tale 里几个故事、skills 的 by 不能一样")
    if seek and not (seek.get("call") and seek.get("zh")):
        r.bad("tale 的 seek 要写 call 和 zh，管它叫什么")
    if cheer:
        friends = cheer.get("friends")
        if not numbers(cheer.get("hide"), 2) or not numbers(cheer.get("front"), 2) or not isinstance(friends, list) or not friends or not all(numbers(p, 2) for p in friends):
            r.bad("tale 的 cheer：hide、front 写 [x, z]，friends 至少一处 [x, z]")
        if cheer.get("likes") not in [f.get("word") for f in (src.get("feast") or {}).get("fruits", []) if "by" not in f]:
            r.bad(f"tale 的 likes 写的 {cheer.get('likes')!r} 要在 feast 的 fruits 里，不能靠元素")


def check_plot(who: str, plot: dict, elements: dict, r: Report) -> None:
    """有几幕的小故事（tale 的 plot）。见 Plot.swift。"""
    cast, shots = plot.get("cast"), plot.get("shots")
    if not isinstance(cast, dict) or not isinstance(shots, list) or not shots or not isinstance(plot.get("needs"), list) or not all(isinstance(s, dict) for s in shots):
        r.bad('plot 要写成 {"cast": {谁: [x, z]}, "needs": [少了不开始的], "shots": [一幕一幕]}')
        return
    if who not in cast:
        r.bad(f"plot 的 cast 里没有 {who!r}")
    for eid, spot in cast.items():
        if (elements.get(eid) or {}).get("kind", "actor") != "actor" or eid not in elements:
            r.bad(f"plot 的 cast 写的 {eid!r} 要是会动的")
        if spot != [] and not numbers(spot, 2):
            r.bad(f"plot 的 cast：{eid} 站哪要写 [x, z]，在自己家里的写 []")
    for eid in plot["needs"]:
        if eid not in elements:
            r.bad(f"plot 的 needs 写的 {eid!r} 没有这个元素")
    foods = {f["word"]: f for f in json.loads((ROOT / "ios/ColorWorld/Resources/wishes.json").read_text(encoding="utf-8"))["foods"]}
    isOut = False
    for k, shot in enumerate(shots, 1):
        name = f"plot 第 {k} 幕"
        if len([key for key in ("en", "zh", "key") if shot.get(key)]) not in (0, 3):
            r.bad(f"{name}：en、zh、key 要一起写")
        thing = shot.get("thing") or {}
        for eid in [shot.get("who"), thing.get("on"), *(shot.get("act") or {}), *(shot.get("go") or {}), *(shot.get("with") or [])]:
            if eid is not None and eid != "tapped" and eid not in cast:
                r.bad(f"{name}：{eid!r} 不在 cast 里")
        for act in (shot.get("act") or {}).values():
            if act not in ("hop", "whirl", "dance", "gloom", "eat", "sleep"):
                r.bad(f"{name}：不会做 {act!r}")
        for eid in [*(shot.get("tap") or []), *(shot.get("sees") or []), thing.get("of"), thing.get("from")]:
            if eid is not None and eid != "thing" and eid not in elements:
                r.bad(f"{name}：{eid!r} 没有这个元素")
        food = thing.get("food")
        if food is not None and (food not in foods or len(thing.get("colors") or []) != len(foods[food]["parts"])):
            r.bad(f"{name}：{food!r} 要在 wishes.json 里，colors 和它的块数一样多")
        if thing and not thing.get("gone") and numbers(thing.get("at"), 3) == (thing.get("on") is not None):
            r.bad(f"{name}：thing 要写 at [x, 高, z] 或者 on")
        isOut = not thing.get("gone") and (isOut or bool(thing.get("of") or food)) if thing else isOut
        if (thing and not thing.get("gone") or "thing" in (shot.get("tap") or [])) and not isOut:
            r.bad(f"{name}：台上还没有东西")


def check_feast(src: dict, elements: dict, r: Report) -> None:
    """水果宴（feast）：盘子、座位、有哪些水果。见 Feast.swift。"""
    feast = src.get("feast")
    if feast is None:
        return
    keys = ("seats", "plates", "fruits")
    if not isinstance(feast, dict) or not all(isinstance(feast.get(k), list) and feast[k] for k in keys) or not all(numbers(s, 2) for s in feast["seats"]):
        r.bad('feast 要写成 {"by": 元素 id, "seats": [[x, z], …], "plates": [元素 id], "fruits": [{"word": 词}]}')
        return
    for eid in [feast.get("by"), *feast["plates"], *(f["by"] for f in feast["fruits"] if "by" in f)]:
        if eid not in elements:
            r.bad(f"feast 里写的 {eid!r} 没有这个元素")
    foods = {f["word"]: f for f in json.loads((ROOT / "ios/ColorWorld/Resources/wishes.json").read_text(encoding="utf-8"))["foods"]}
    plain = [f for f in feast["fruits"] if "by" not in f]
    if len(plain) < 3:
        r.bad("feast 的 fruits 里不靠元素的至少 3 样，一样都没涂时也要够她挑")
    for f in plain:
        if f.get("word") not in foods:
            r.bad(f"feast 的 {f.get('word')!r} 不在 wishes.json 里")
        elif len(f.get("colors") or []) != len(foods[f["word"]]["parts"]):
            r.bad(f"feast 的 {f['word']}：colors 要和 wishes.json 里的块数一样多")


def check_patrol(src: dict, elements: dict, r: Report) -> None:
    """潜水艇巡游（patrol）：开到哪几处停下照灯。见 Patrol.swift。"""
    patrol = src.get("patrol")
    if patrol is None:
        return
    stops = patrol.get("stops") if isinstance(patrol, dict) else None
    if not isinstance(stops, list) or not all(numbers(s, 3) for s in stops):
        r.bad('patrol 要写成 {"by": 元素 id, "stops": [[x, y, z], …]}')
        return
    if patrol.get("by") not in elements:
        r.bad(f"patrol 的 by 写的 {patrol.get('by')!r} 没有这个元素")


def check_welcome(src: dict, elements: dict, r: Report) -> None:
    """迎接客人（welcome）：敲门、问好、说心情，难过的送样东西。见 Welcome.swift。"""
    welcome = src.get("welcome")
    if welcome is None:
        return
    party = welcome.get("party") if isinstance(welcome, dict) else None
    if not isinstance(party, list) or len(party) < 3 or not all(numbers(p, 2) for p in party) \
            or not numbers(welcome.get("at"), 2) or not numbers(welcome.get("greeter"), 2) or not isinstance(welcome.get("gifts"), list):
        r.bad('welcome 要写成 {"by": 元素 id, "host": 谁迎客, "at": [x, z], "greeter": [x, z], "party": [三处 [x, z]], "gifts": [{"by": 元素 id}]}')
        return
    for eid in [welcome.get("by"), *(g.get("by") for g in welcome["gifts"])] + ([welcome["host"]] if "host" in welcome else []):
        if eid not in elements:
            r.bad(f"welcome 里写的 {eid!r} 没有这个元素")
    for gift in welcome["gifts"]:
        prop = gift.get("prop")
        if prop is not None and (not prop.get("parts") or len(prop["parts"]) != len(prop.get("colors") or [])):
            r.bad(f"welcome 的 {gift.get('by')}：prop 的 parts 和 colors 要一样多")


def check_heroes(src: dict, elements: dict, r: Report) -> None:
    heroes = src.get("heroes")
    if not isinstance(heroes, list) or not heroes:
        r.bad("缺少 heroes（主角，按推荐涂色的先后排）")
        heroes = []
    elif len(heroes) < 3:
        r.bad(f"heroes 只有 {len(heroes)} 个，至少要 3 个")
    elif len(heroes) < 4:
        r.note("heroes 不到 4 个：全部涂好以后小动物才会开始许愿")
    for eid, count in Counter(heroes).items():
        if count > 1:
            r.bad(f"heroes 里 {eid} 写了 {count} 次")
    links = [("heroes", h) for h in heroes]
    links += [("first", src["first"])] if src.get("first") else []
    links += [("leads", x) for pair in src.get("leads", {}).items() for x in pair]
    links += [("moveRate", x) for x in src.get("moveRate", {})]
    for where, eid in links:
        if eid not in elements:
            r.bad(f"{where} 里的 {eid} 不在 elements 里")


def check_lesson(src: dict, elements: dict, r: Report) -> None:
    """教哪几级、怎么问、门怎么开。宝石在模型那边，要打包以后才核对得了。"""
    lesson = src.get("lesson")
    if not isinstance(lesson, dict):
        r.bad("缺少 lesson：教哪几级（rungs）、怎么问（prompts）、门怎么开（door）")
        return
    rungs = lesson.get("rungs") or []
    if "word" not in rungs:
        r.bad("lesson 的 rungs 至少要有 word：先认得名字，才能往上加")
    for one in rungs:
        if one not in RUNGS:
            r.bad(f"lesson 的 rungs 里 {one!r} 不认识，现在会的是 {'、'.join(RUNGS)}")
    sized = any(i.get("size") for i in elements.values())
    if "size" in rungs and not sized:
        r.bad("lesson 要教 size，可是没有一样东西写了 size")
    if "size" not in rungs and sized:
        r.note("有东西写了 size，lesson 的 rungs 里没有 size，不会拿来问")
    for need, by in (("size", "color"), ("size", "shape"), ("shape", "pair"), ("pair", "trio")):
        if by in rungs and need not in rungs and (need != "size" or sized):     # 没有大小可学就不用等它
            r.bad(f"lesson 教 {by} 之前要先教 {need}")
    for rung, ready, how in (("number", counted(elements), "同一个 word 至少两组，count 不同"), ("place", placed(elements), "同一件东西至少两种方位，写在 where 里")):
        if rung in rungs and not ready:
            r.bad(f"lesson 要教 {rung}，可是没有能问的：{how}")
        if rung not in rungs and ready:
            r.note(f"有东西能拿来问 {rung}，lesson 的 rungs 里没有，不会问")
    prompts = lesson.get("prompts")
    if not prompts or any(not isinstance(p, str) or p.count("{}") != 1 for p in prompts):
        r.bad('lesson 的 prompts 每句都要有一个 {}，例如 "Find the {}."')
    elif any(re.search(r"(?<!the )\{\}|\w's the \{\}", p) for p in prompts):
        same = {i["word"]: [j for j in elements.values() if i["word"] in (j.get("word"), j.get("also"))] for i in elements.values() if i.get("word")}
        if any(all(type(j.get("count")) is int and j["count"] > 1 for j in group) for group in same.values()):
            r.bad('有的词全是一组一组的，问法要写成 "… the {}"，也不要用 Where\'s，不然变成复数就不通了')
    door = lesson.get("door") or {}
    if door.get("opens") not in OPENS or door.get("asks") not in ASKS or type(door.get("questions")) is not int or door["questions"] < 1:
        r.bad(f"lesson 的 door 要写 opens（{'、'.join(sorted(OPENS))}）、asks（{'、'.join(sorted(ASKS))}）、questions（最多几题）")
    if door.get("asks") == "gems" and "trio" not in rungs:
        r.bad("门要考宝石（大小、颜色、形状一起听），rungs 里要有 trio，不然孩子没练过就考")
    if door.get("asks") == "heroNames" and elements and src.get("heroes") and not any((elements.get(h) or {}).get("word") for h in src["heroes"]):
        r.bad("门要考主角的名字，可是主角都没有 word")


def check_stories(plan: dict, actors: set[str] | None, elements: set[str], r: Report) -> None:
    """actors 是 None 时还没有模型，只核对名字。"""
    def who(where: str, ids) -> None:
        for one in ids:
            if one not in elements:
                r.bad(f"小故事 {where}：没有 {one}")
            elif actors is not None and one not in actors:
                r.bad(f"小故事 {where}：{one} 不是会动的角色")

    needs = {"bridge": ("spark", "rail", "cast", "gate", "way", "deck", "look", "jumper", "leap", "parks"),
             "water": ("spark", "spots", "diver", "duck", "jumper", "leaps"), "nap": ("spark", "spots", "guest", "crown"), "hello": ("cast",)}
    for kind, part in plan.items():
        if kind not in STORIES:
            r.bad(f"小故事 {kind}：App 还不会演，现在会的是 {'、'.join(sorted(STORIES))}")
            continue
        missing = [key for key in needs[kind] if key not in part]
        if missing:
            r.bad(f"小故事 {kind}：缺少 {'、'.join(missing)}（缺一样，整个文件都不会用）")
            continue
        for spark in part.get("spark", []):
            if spark not in elements:
                r.bad(f"小故事 {kind}：spark 里的 {spark} 没有这个元素")
        who(kind, part.get("cast", []))
        who(kind, part.get("spots", {}))
        who(kind, [part[k] for k in ("jumper", "diver", "guest") if k in part])
        if kind == "bridge":
            if part["rail"] not in elements:
                r.bad(f"小故事 bridge：rail 写的 {part['rail']} 没有这个元素")
            if len(part["gate"]) < len(part["cast"]):
                r.bad(f"小故事 bridge：{len(part['cast'])} 只动物，gate 只有 {len(part['gate'])} 个排队的地方")
            for one in part["cast"]:
                if not part["parks"].get(one):
                    r.bad(f"小故事 bridge：parks 里没写 {one} 下桥后站哪")
        if kind == "water":
            for one in part["spots"]:
                if len(part["leaps"].get(one, [])) != 2:
                    r.bad(f"小故事 water：leaps 里 {one} 要写两处（从哪跳到哪）")
        if kind == "nap":
            for one in part["spots"]:
                if one not in part["crown"]:
                    r.note(f"小故事 nap：crown 里没写 {one} 的头顶，它最高时 {part['guest']} 不会飞来")


def check_cast(plan: dict, actors: set[str], r: Report) -> None:
    """说话人（App 里是 Cast）：每个会动的角色都能开口，要写脸和嘴在它那张画的哪里、什么声音。"""
    roles = plan.get("roles")
    if not isinstance(roles, dict):
        r.bad('cast.json 要有 roles：{"cat": {"face": …, "mouth": …, "voice": …}}')
        return
    for eid in sorted(actors - set(roles)):
        r.bad(f"说话人 {eid}：cast.json 里没有它，开口时头像不知道脸在哪、嘴不会动")
    for eid in sorted(set(roles) - actors):
        r.bad(f"说话人 {eid}：没有这个会动的角色")
    seen: dict[str, str] = {}
    for eid, one in roles.items():
        if not isinstance(one, dict):
            r.bad(f"说话人 {eid}：要写成 {{\"face\": …, \"mouth\": …, \"voice\": …}}")
            continue
        face, mouth, voice = one.get("face"), one.get("mouth"), one.get("voice")
        if not numbers(face, 3) or not all(0 < x <= 1 for x in face):
            r.bad(f"说话人 {eid}：face 要是 [中心 x, 中心 y, 边长]，都在 0 到 1 之间")
        if not (numbers(mouth, 4) or numbers(mouth, 5)) or not all(0 < x < 1 for x in mouth):
            r.bad(f"说话人 {eid}：mouth 要是 [中心 x, 中心 y, 宽, 高]，都在 0 到 1 之间")
        elif numbers(face, 3) and (abs(mouth[0] - face[0]) * W > face[2] * H / 2 or abs(mouth[1] - face[1]) > face[2] / 2):
            r.bad(f"说话人 {eid}：嘴在脸的外面，头像里看不到")
        if one.get("jaw", False) not in (True, False):
            r.bad(f"说话人 {eid}：jaw 只写 true（站着说话、吃东西时嘴会张合）或者不写")
        if voice is None:
            r.note(f"说话人 {eid}：没写 voice，声音从名字算出来")
        elif not isinstance(voice, dict) or not all(numbers([voice.get(k)], 1) for k in ("pitch", "rate")) or not (0.5 <= voice["pitch"] <= 2 and 0 <= voice["rate"] <= 1):
            r.bad(f"说话人 {eid}：voice 要有 pitch（0.5 到 2）和 rate（0 到 1）")
        else:
            key = json.dumps(voice, sort_keys=True)
            if key in seen:
                r.bad(f"说话人 {eid}：声音和 {seen[key]} 一模一样，听不出是谁")
            seen[key] = eid


# MARK: 内容包

def png_size(file: Path) -> tuple[int, int] | None:
    head = file.read_bytes()[:24]
    return struct.unpack(">II", head[16:24]) if head[:8] == b"\x89PNG\r\n\x1a\n" and len(head) == 24 else None


def lz4(data: bytes, size: int) -> bytes:
    """解开一段 LZ4，usdc 里的名字表是这样压的。"""
    out = bytearray()
    i = 0

    def more(n: int) -> int:
        nonlocal i
        if n == 15:
            while True:
                n += data[i]
                i += 1
                if data[i - 1] != 255:
                    break
        return n

    while i < len(data):
        token = data[i]
        i += 1
        n = more(token >> 4)
        out += data[i:i + n]
        i += n
        if i >= len(data):
            break
        back = data[i] | data[i + 1] << 8
        i += 2
        n = more(token & 15) + 4
        if back == 0 or back > len(out):
            raise ValueError("LZ4 数据不对")
        for _ in range(n):
            out.append(out[-back])
    if len(out) != size:
        raise ValueError("LZ4 长度不对")
    return bytes(out)


def usd_names(file: Path) -> set[str]:
    """usdz 里出现过的所有名字：实体、材质、动画……。读不懂就抛 ValueError。"""
    return names_in(file.read_bytes())


@lru_cache(maxsize=64)
def names_in(usdz: bytes) -> set[str]:
    try:
        with zipfile.ZipFile(io.BytesIO(usdz)) as z:
            inner = next((n for n in z.namelist() if n.endswith((".usdc", ".usda", ".usd"))), None)
            if inner is None:
                raise ValueError("里面没有模型")
            data = z.read(inner)
        if data[:8] != b"PXR-USDC":
            return set(re.findall(r'"([^"\n]+)"', data.decode("utf-8")))
        toc = struct.unpack_from("<q", data, 16)[0]
        for k in range(struct.unpack_from("<Q", data, toc)[0]):
            name, start, _ = struct.unpack_from("<16sqq", data, toc + 8 + k * 32)
            if name.rstrip(b"\0") != b"TOKENS":
                continue
            _, size, packed = struct.unpack_from("<QQQ", data, start)
            body = data[start + 24:start + 24 + packed]
            if body[0] == 0:
                raw = lz4(body[1:], size)
            else:
                # 很大的表分成几段压，每段最多这么长
                raw, at, chunk = b"", 1, 0x7E000000
                for _ in range(body[0]):
                    n = struct.unpack_from("<i", body, at)[0]
                    raw += lz4(body[at + 4:at + 4 + n], min(chunk, size - len(raw)))
                    at += 4 + n
            return {t.decode("utf-8", "replace") for t in raw.split(b"\0")}
        raise ValueError("里面没有名字表")
    except (zipfile.BadZipFile, struct.error, IndexError, UnicodeDecodeError) as error:
        raise ValueError(f"文件坏了（{error}）") from error


def numbers(value, count: int) -> bool:
    return isinstance(value, list) and len(value) == count and all(isinstance(x, (int, float)) and not isinstance(x, bool) for x in value)


@lru_cache(maxsize=512)
def region_sizes(packed: bytes) -> tuple[int, Counter]:
    """labels.bin 有几格、每一块多少像素。几个世界借同一个角色时，同一张纸只数一次。"""
    labels = array.array("H")
    labels.frombytes(zlib.decompress(packed, -15))
    if sys.byteorder == "big":
        labels.byteswap()
    return len(labels), Counter(labels)


def check_sheet(folder: Path, e: dict, r: Report) -> None:
    """一张涂色纸：线稿、色块、哪些块能涂。"""
    eid, sheet = e["id"], folder / e.get("sheet", f"elements/{e['id']}")
    missing = [n for n in ("labels.bin", "lines.png", "sheet.json") if not (sheet / n).exists()]
    if missing:
        r.bad(f"{eid}：涂色纸缺少 {'、'.join(missing)}")
        return
    if png_size(sheet / "lines.png") != (W, H):
        r.bad(f"{eid}：lines.png 要是 {W}×{H} 的 PNG")
    try:
        cells, counts = region_sizes((sheet / "labels.bin").read_bytes())
        info = json.loads((sheet / "sheet.json").read_text(encoding="utf-8"))
        inside = info["inside"]
    except (zlib.error, ValueError, KeyError) as error:
        r.bad(f"{eid}：涂色纸读不出来（{error}）")
        return
    if cells != W * H:
        r.bad(f"{eid}：labels.bin 要是 {W}×{H} 格")
        return
    if not inside:
        r.bad(f"{eid}：没有可涂的块")
    for region in inside:
        if counts[region] < MIN_REGION:
            r.bad(f"{eid}：第 {region} 块只有 {counts[region]} 像素，孩子点不中（至少 {MIN_REGION}）")
    if e.get("earnsColors") and len(info.get("bands", [])) != 7:
        r.note(f"{eid}：写了 earnsColors，sheet.json 里最好有 7 条 bands，现在 {len(info.get('bands', []))} 条")
    for region in sorted({n for part in e.get("body") or [] for n in part.get("regions") or []} - set(inside)):
        r.bad(f"{eid}：body 里的第 {region} 块不在涂色纸上")
    if e.get("blank") == "model" and not (sheet / "base.png").exists():
        r.bad(f"{eid}：没涂时用模型自己的样子，要有 base.png（运行 build-world.py {folder.name} --bases）")


def check_pack(root: Path, world_id: str, src: dict | None, types: dict, r: Report) -> dict | None:
    folder = root / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    world = read_json(folder / "world.json", r, "内容包的 world.json")
    if world is None:
        return None
    if world.get("id") != world_id:
        r.bad(f"world.json 的 id 是 {world.get('id')!r}，要和文件夹名一样")
    for key in ("version", "name", "en", "level", "scene", "camera", "elements"):
        if key not in world:
            r.bad(f"world.json 缺少 {key}")
    camera = world.get("camera", {})
    if not numbers(camera.get("target"), 3) or not all(isinstance(camera.get(k), (int, float)) for k in ("distance", "pitch", "yaw")):
        r.bad("world.json 的 camera 要有 target（三个数）、distance、pitch、yaw")
    elements = [e for e in world.get("elements", []) if isinstance(e, dict) and "id" in e]
    for eid, count in Counter(e["id"] for e in elements).items():
        if count > 1:
            r.bad(f"{eid}：id 重复了 {count} 次")

    names: set[str] | None = None
    scene = folder / world.get("scene", "scene.usdz")
    if not scene.exists():
        r.bad(f"缺少 {scene.name}（整座岛的模型）")
    else:
        try:
            names = usd_names(scene)
        except ValueError as error:
            r.bad(f"{scene.name} 读不出来：{error}")
    for e in elements:
        check_element(folder, e, names, r)
    skies = [e["id"] for e in elements if e.get("place") == "sky"]
    if len(skies) != 1:
        r.bad(f"要正好有一个天空（type 是 sky），现在有 {len(skies)} 个：点空白处涂天空要用它")
    earning = [e["id"] for e in elements if e.get("earnsColors")]
    if len(earning) > 1:
        r.bad(f"earnsColors 只能写在一样东西上，现在有 {'、'.join(earning)}")
    check_gems(world, names, r)
    check_nav(world, elements, r)

    if not numbers(world.get("door"), 3):
        r.bad("缺少 door（守护者之门站在哪，三个数）：没有它门不会出现，也就去不了下一个世界")
    for name, why in (("door.usdz", "会用一个简单的发光拱门代替"), ("light.png", "没有提前算好的光影，运行 playground/tools/bake-light.mjs")):
        if not (folder / name).exists():
            r.note(f"没有 {name}：{why}")
    check_lush(folder, {e["id"] for e in elements}, r)
    check_fine(folder, elements, r)
    check_fur(folder, elements, r)
    stories = folder / "stories.json"
    if stories.exists():
        plan = read_json(stories, r, "内容包的 stories.json")
        if plan is not None:
            check_stories(plan, {e["id"] for e in elements if e.get("kind") == "actor"}, {e["id"] for e in elements}, r)
    else:
        r.note("没有 stories.json：这个世界不会演小故事")
    plan = read_json(folder / "cast.json", r, "内容包的 cast.json（说话人）")
    if plan is not None:
        check_cast(plan, {e["id"] for e in elements if e.get("kind") == "actor"}, r)
        for e in elements:
            role = (plan.get("roles") or {}).get(e.get("id")) if isinstance(plan.get("roles"), dict) else None
            if isinstance(role, dict) and role.get("jaw") is True and "talk" not in (e.get("anims") or {}):
                r.bad(f"说话人 {e['id']}：写了 jaw，模型还没补上下巴，运行 build-world.py <id> --mouths")
    if src is not None:
        check_fresh(root, world_id, src, world, elements, types, r)
    return world


def check_element(folder: Path, e: dict, names: set[str] | None, r: Report) -> None:
    eid = e["id"]
    look = e.get("paintCamera", {})
    if not all(numbers(look.get(k), 3) for k in ("position", "lookAt", "up")) or not isinstance(look.get("orthoHeight"), (int, float)):
        r.bad(f"{eid}：paintCamera 不全")
    if e.get("place", "land") not in PLACES:
        r.bad(f"{eid}：place 写的 {e['place']!r} 不认识")
    if "tone" in e and not (numbers(e["tone"], 3) and all(0 <= x <= 1 for x in e["tone"])):
        r.bad(f"{eid}：tone 要是三个 0 到 1 的数")
    check_sheet(folder, e, r)
    if e.get("kind") == "scenery":
        entity = e.get("entity")
        if not entity:
            r.bad(f"{eid}：缺少 entity（岛的模型里叫什么）")
        elif names is not None and entity not in names:
            r.bad(f"{eid}：scene.usdz 里没有 {entity}")
        if e.get("motion", "none") not in MOTIONS:
            r.bad(f"{eid}：motion 写的 {e['motion']!r} 不认识，它会一动不动")
    elif e.get("kind") == "actor":
        if not numbers(e.get("home"), 3):
            r.bad(f"{eid}：缺少 home（站在哪，三个数）")
        if e.get("behavior") not in BEHAVIORS:
            r.bad(f"{eid}：behavior 写的 {e.get('behavior')!r} 不认识，只能是 {'、'.join(sorted(BEHAVIORS))}")
        anims = e.get("anims") or {}
        for move in MOVES:
            span = anims.get(move)
            if not numbers(span, 2) or span[0] >= span[1]:
                r.bad(f"{eid}：动作 {move} 没有帧段")
        lost = [m for m in MORE_MOVES if m not in anims]
        if lost:
            r.note(f"{eid}：没有动作 {'、'.join(lost)}，平时会呆一些")
        for more in ("talk", "chew"):
            span = anims.get(more)
            if span is not None and (not numbers(span, 2) or span[0] >= span[1]):
                r.bad(f"{eid}：动作 {more} 没有帧段")
        if not e.get("file") or not (folder / e["file"]).exists():
            r.bad(f"{eid}：缺少模型 {e.get('file') or 'actors/' + eid + '.usdz'}")
        else:
            try:
                inside = usd_names(folder / e["file"])
                if "talk" in anims and not any(n.endswith("/jaw") for n in inside):
                    r.bad(f"{eid}：有说话的动作，模型里却没有下巴，运行 build-world.py <id> --mouths")
            except ValueError as error:
                r.bad(f"{eid}：{e['file']} 读不出来：{error}")
    else:
        r.bad(f"{eid}：kind 只能是 actor 或 scenery")


def check_gems(world: dict, names: set[str] | None, r: Report) -> None:
    gems = world.get("gems", [])
    lesson = world.get("lesson") or {}
    wants = GEM_RUNGS & set(lesson.get("rungs", []))
    if not gems:
        if wants or (lesson.get("door") or {}).get("asks") == "gems":
            r.bad("lesson 要用魔法宝石，可是没有 gems")
        return
    if not wants:
        r.note("有魔法宝石，lesson 里没有 shape、pair、trio，宝石不会拿来问")
    seen = Counter((g.get("size"), g.get("color"), g.get("shape")) for g in gems)
    for (size, color, shape), count in seen.items():
        if count > 1:
            r.bad(f"有 {count} 颗宝石都是 {size} {color} {shape}，问的时候分不清")
    for g in gems:
        name = g.get("entity", "?")
        for key, known in (("size", SIZES), ("color", COLORS), ("shape", SHAPES)):
            if g.get(key) not in known:
                r.bad(f"宝石 {name}：{key} 写的 {g.get(key)!r} 不认识，只能是 {'、'.join(sorted(known))}")
        if not numbers(g.get("show"), 3):
            r.bad(f"宝石 {name}：缺少 show（出题时摆在哪）")
        if names is not None and name not in names:
            r.bad(f"宝石 {name}：scene.usdz 里没有它")


def check_nav(world: dict, elements: list[dict], r: Report) -> None:
    """能走的地图：和 App 里 NavGrid 的写法一样，每格一个 0–9 的数，乘 unit 是离障碍多远。"""
    nav = world.get("nav")
    if nav is None:
        r.note("没有 nav（能走的地图）：动物只在自己家附近的圆圈里活动")
        return
    grids = [nav.get("land"), nav.get("water")]
    if not numbers(nav.get("origin"), 2) or not all(isinstance(nav.get(k), (int, float)) and nav[k] > 0 for k in ("cell", "unit")) \
            or not all(isinstance(g, list) and g and len({len(row) for row in g}) == 1 and all(re.fullmatch(r"[0-9]+", row) for row in g) for g in grids):
        r.bad("nav 的格式不对：要有 origin、cell、unit，land 和 water 每行一样长、只有数字")
        return
    for e in elements:
        if e.get("kind") != "actor" or e.get("behavior") not in ("walk", "swim", "float") or not numbers(e.get("home"), 3):
            continue
        grid = grids[0 if e["behavior"] == "walk" else 1]
        col = int((e["home"][0] - nav["origin"][0]) // nav["cell"])
        row = int((e["home"][2] - nav["origin"][1]) // nav["cell"])
        if not (0 <= row < len(grid) and 0 <= col < len(grid[0])) or grid[row][col] == "0":
            r.bad(f"{e['id']}：家不在能{'走' if e['behavior'] == 'walk' else '游'}的地方，它会卡住")
    for key in ("counter", "fit"):
        spot = (world.get("shop") or {}).get(key)
        if not numbers(spot, 2):
            continue
        col, row = (int((spot[k] - nav["origin"][k]) // nav["cell"]) for k in (0, 1))
        if not (0 <= row < len(grids[0]) and 0 <= col < len(grids[0][0])) or int(grids[0][row][col]) * nav["unit"] < 0.25:
            r.bad(f"shop 的 {key} {spot} 离障碍不到 0.25 米，小动物站不过去")
    garden = world.get("garden") if isinstance(world.get("garden"), dict) else {}
    beds = garden.get("beds") if isinstance(garden.get("beds"), list) else []
    for key, look in [(key, world[key].get(spot)) for key, spot in (("spring", "guest"), ("mirror", "guest"), ("mirror", "at"), ("parade", "guest"), ("parade", "at")) if isinstance(world.get(key), dict)] \
            + [("parade", spot) for spot in ((world.get("parade") or {}).get("way") or [] if isinstance(world.get("parade"), dict) else [])]:
        if not numbers(look, 2):
            continue
        col, row = (int((look[k] - nav["origin"][k]) // nav["cell"]) for k in (0, 1))
        if not (0 <= row < len(grids[0]) and 0 <= col < len(grids[0][0])) or int(grids[0][row][col]) * nav["unit"] < 0.25:
            r.bad(f"{key} 的 {look} 离障碍不到 0.25 米，小动物站不过去")
    doing = world.get("doing") if isinstance(world.get("doing"), dict) else {}
    tent = world.get("tent") if isinstance(world.get("tent"), dict) else {}
    big = [("doing 的 " + str(one.get("by")), [one.get("from")] + (one.get("way") or [])) for one in doing.get("spots") or []]
    welcome = world.get("welcome") if isinstance(world.get("welcome"), dict) else {}
    feast = world.get("feast") if isinstance(world.get("feast"), dict) else {}
    cheer = (world.get("tale") or {}).get("cheer") or {}
    big += [("tale", [cheer.get("hide"), cheer.get("front")] + (cheer.get("friends") or []) if cheer else [])]
    plots = [one for one in ((world.get("tale") or {}).get("plot"), *(m.get("plot") for m in (world.get("tale") or {}).get("more") or [])) if one]
    walks = {e["id"] for e in elements if e.get("behavior") == "walk"}
    big += [("tale 的 " + eid, [spot]) for plot in plots for eid, spot in [*(plot.get("cast") or {}).items(), *(p for s in plot.get("shots") or [] for p in (s.get("go") or {}).items())] if eid in walks]
    big += [("feast", feast.get("seats") or [])]
    big += [("welcome", [welcome.get("at"), welcome.get("greeter")] + (welcome.get("party") or []))]
    big += [("tent", [tent.get("front")] + (tent.get("line") or []))]
    for name, looks in big:
        # 最大的动物也要站得下，差一点它就一直走不到
        for look in looks:
            if not numbers(look, 2):
                continue
            col, row = (int((look[k] - nav["origin"][k]) // nav["cell"]) for k in (0, 1))
            if not (0 <= row < len(grids[0]) and 0 <= col < len(grids[0][0])) or int(grids[0][row][col]) * nav["unit"] < 0.35:
                r.bad(f"{name} {look} 离障碍不到 0.35 米，大的动物走不到")
    for name, spot, room in [("guest", garden.get("guest"), 0.25), ("basket", garden.get("basket"), 0.1)] + [("beds", b, 0.1) for b in beds]:
        if not numbers(spot, 2):
            continue
        col, row = (int((spot[k] - nav["origin"][k]) // nav["cell"]) for k in (0, 1))
        if not (0 <= row < len(grids[0]) and 0 <= col < len(grids[0][0])) or int(grids[0][row][col]) * nav["unit"] < room:
            r.bad(f"garden 的 {name} {spot} 和别的东西挤在一起，换个空一点的地方")


def check_lush(folder: Path, ids: set[str], r: Report) -> None:
    if not (folder / "lush.json").exists():
        r.bad("没有 lush.json：每个世界都要有实景（会长的草、花、水波），写好 lush.src.json 后运行 playground/tools/bake-lush.mjs")
        return
    plan = read_json(folder / "lush.json", r, "lush.json")
    for name in ("lush.bin", "lush-form.bin", "lush-clouds.jpg", "lush-ground.png"):
        if not (folder / name).exists():
            r.bad(f"有 lush.json 却没有 {name}，新画面会打不开")
    if plan is None:
        return
    used = {p[k] for p in plan.get("patches", []) for k in ("paper", "follow") if p.get(k)} | set(plan.get("water", [])) | ({plan["sky"]} if plan.get("sky") else set())
    for one in sorted(used - ids):
        r.bad(f"lush.json 里的 {one} 没有这个元素，模型改了以后要重跑 bake-lush.mjs")
    bin_file = folder / "lush.bin"
    if bin_file.exists() and bin_file.stat().st_size != plan.get("shorePixels", 0) ** 2 + plan.get("records", 0) * 16:
        r.bad("lush.bin 和 lush.json 对不上，重跑 bake-lush.mjs")
    form = folder / "lush-form.bin"
    if form.exists():
        ends = [s["first"] + s["count"] * 20 for s in plan.get("skins", {}).values()]
        ends += [n["first"] + n["points"] * 24 + (n["corners"] + n["inkCorners"]) * 4 for n in plan.get("nets", {}).values()]
        if form.stat().st_size != max(ends, default=0):
            r.bad("lush-form.bin 和 lush.json 对不上，重跑 bake-lush.mjs")


def check_fine(folder: Path, elements: list[dict], r: Report) -> None:
    """精致的模型（fine 文件夹）：元素的名字、骨头和原来的一样，不带自己的涂色纸，草木的文件是成套的。"""
    fine = folder / "fine"
    if not fine.exists():
        return
    allowed = {"scene.usdz", "lush.json", "lush.bin", "lush-form.bin", "lush-demo.json"} | {e["file"] for e in elements if e.get("file")}
    for file in sorted(p for p in fine.rglob("*") if p.is_file()):
        name = file.relative_to(fine).as_posix()
        if name not in allowed:
            r.bad(f"fine/{name} 不该在这里，涂色纸只能有一套")
        elif name.endswith(".usdz"):
            try:
                if not (folder / name).exists(): continue      # 原来的缺了，前面已经报过
                lost = {n for n in names_in((folder / name).read_bytes()) if n.startswith(("el_", "paint_"))} - names_in(file.read_bytes())
            except ValueError as error:
                r.bad(f"fine/{name} 读不懂：{error}")
                continue
            if lost:
                r.bad(f"fine/{name} 里少了 {'、'.join(sorted(lost)[:6])}")
    if (fine / "scene.usdz").exists():      # 纹路按点的位置对，场景换了就要一起换
        for name in ("lush.json", "lush.bin", "lush-form.bin"):
            if (folder / name).exists() and not (fine / name).exists():
                r.bad(f"fine/ 里有 scene.usdz 却没有 {name}")
    plan = read_json(fine / "lush.json", r, "fine/lush.json") if (fine / "lush.json").exists() else None
    if plan is not None:
        ends = [s["first"] + s["count"] * 20 for s in plan.get("skins", {}).values()]
        ends += [n["first"] + n["points"] * 24 + (n["corners"] + n["inkCorners"]) * 4 for n in plan.get("nets", {}).values()]
        for name, size in (("lush.bin", plan.get("shorePixels", 0) ** 2 + plan.get("records", 0) * 16), ("lush-form.bin", max(ends, default=0))):
            if (fine / name).exists() and (fine / name).stat().st_size != size:
                r.bad(f"fine/{name} 和 fine/lush.json 对不上，重跑 bake-lush.mjs")


def check_fur(folder: Path, elements: list[dict], r: Report) -> None:
    """长毛的动物（fur 文件夹）：只有会动的能有，模型和身上印的线要成对，里面要有毛和眼珠。"""
    fur = folder / "fur"
    if not fur.exists():
        return
    files = {e["file"]: e["id"] for e in elements if e.get("kind") == "actor" and e.get("file")}
    found = {p.relative_to(fur).as_posix(): p for p in fur.rglob("*") if p.is_file()}
    for name, path in sorted(found.items()):
        if name.endswith(".png"):
            if not any(f"{i}.png" == name and f in found for f, i in files.items()):
                r.bad(f"fur/{name} 没有对应的模型")
        elif name not in files:
            r.bad(f"fur/{name} 不该在这里，它不是会动的元素")
        else:
            if f"{files[name]}.png" not in found:
                r.bad(f"fur/{name} 缺少 {files[name]}.png，重跑 python ios/tools/fur.py")
            try:
                lost = {"fur", "eye"} - names_in(path.read_bytes())
            except ValueError as error:
                r.bad(f"fur/{name} 读不懂：{error}")
                continue
            if lost:
                r.bad(f"fur/{name} 里没有{'、'.join(sorted(lost))}，重跑 python ios/tools/fur.py")


def check_fresh(root: Path, world_id: str, src: dict, world: dict, elements: list[dict], types: dict, r: Report) -> None:
    """内容文件改了，内容包要跟着更新。"""
    words = f"运行 python ios/tools/build-world.py {world_id} --words"
    moving = {e["id"] for e in elements if e.get("kind") == "actor"}
    old = []
    for e in elements:
        info = src["elements"].get(e["id"])
        if info is None:
            r.bad(f"{e['id']}：模型里有，world.src.json 里没有它的名字和词")
            continue
        traits = {}
        if e.get("kind") == "scenery":
            kind = type_of(e["id"], info, types)
            if kind is None:
                r.bad(f"{e['id']}：不知道是哪一类，给它写 type（类型见 content/types.json，普通东西写 thing）")
                continue
            traits = types[kind]
        if e.get("kind") == "actor" and ("count" in info or "where" in info):
            r.bad(f"{e['id']}：会动的不能写 count、where，它会走开")
        if e.get("kind") == "actor" and ("wear" in info or "lost" in info):
            r.bad(f"{e['id']}：会动的不能写 wear、lost")
        if isinstance(info.get("lost"), list) and moving & {str(s.get("by")) for s in info["lost"] if isinstance(s, dict)}:
            r.bad(f"{e['id']}：lost 旁边的东西会动，它会走开")
        if isinstance(info.get("where"), dict) and moving & {str(by) for by in info["where"].values()}:
            r.bad(f"{e['id']}：where 右边的东西会动，它会走开")
        want = {k: info.get(k, traits.get(k)) for k in ("name", "word", "say", "zh", "size", "also", "count", "where", "can", "cannot", "body", "wear", "lost", "place", "tone", "isSpread", "earnsColors", "visitSound")}
        if any(e.get(k) != v for k, v in want.items()):
            old.append(e["id"])
    if old:
        r.bad(f"内容包里的名字、词或类型是旧的（{'、'.join(old[:6])}{'……' if len(old) > 6 else ''}）：{words}")
    for key in ("symbol", "lesson", "shop", "garden", "spring", "mirror", "parade", "doing", "tent", "welcome", "patrol", "feast", "tale", "tidy", "toys", "movie", "draft"):
        if world.get(key) != src.get(key):
            r.bad(f"内容包里的 {key} 是旧的：{words}")
    for key in ("name", "en", "level", "heroes", "first", "leads"):
        if world.get(key) != src.get(key, {} if key == "leads" else None):
            r.bad(f"内容包里的 {key} 和 world.src.json 不一样，要重新打包")
    lost = sorted(set(src["elements"]) - {e["id"] for e in elements})
    if lost:
        r.bad(f"world.src.json 里写了、模型里没有：{'、'.join(lost)}")
    home = root / "content" / "worlds" / world_id
    pack = root / "ios" / "ColorWorld" / "Resources" / "worlds" / world_id
    for name in ("stories.json", "cast.json", "light.png", "lush.json", "lush.bin", "lush-form.bin", "lush-clouds.jpg", "lush-ground.png"):
        a, b = home / name, pack / name
        if a.exists() and (not b.exists() or a.read_bytes().replace(b"\r\n", b"\n") != b.read_bytes().replace(b"\r\n", b"\n")):
            r.bad(f"内容包里的 {name} 是旧的" + (f"：运行 python ios/tools/build-world.py {world_id} --{name[:-5]}" if name in ("stories.json", "cast.json") else "，要重新打包"))


# MARK: App 里

def check_app(root: Path, worlds: dict[str, dict], r: Report) -> dict[int, dict]:
    """宇宙地图和几个世界的先后。返回第几座岛 → 岛。"""
    resources = root / "ios" / "ColorWorld" / "Resources"
    plan = read_json(resources / "universe.json", r, "universe.json")
    planets = {}
    for p in (plan or {}).get("planets", []):
        level = p.get("level")
        if type(level) is not int or not p.get("name") or not p.get("art"):
            r.bad(f"universe.json 里有一座岛没写全 level、art、name：{p}")
            continue
        if level in planets:
            r.bad(f"universe.json 里有两座岛都是第 {level} 座")
        planets[level] = p
        if not numbers(p.get("at"), 2) or not all(0 < x < 1 for x in p["at"]):
            r.bad(f"universe.json 第 {level} 座岛的 at 要是两个 0 到 1 之间的数")
        if not any((resources / "ui" / f"{p['art']}.{kind}").exists() for kind in ("png", "jpg")):
            r.bad(f"宇宙地图第 {level} 座岛缺少图片 Resources/ui/{p['art']}.png")
    if plan is not None and plan.get("planets") and plan["planets"][0].get("level") != 1:
        r.bad("universe.json 里第一座要是 level 1：它摆在正中间")
    levels: dict[int, list[str]] = {}
    for world_id, world in worlds.items():
        if world.get("draft"):      # 还没定好排在第几个，孩子那边没有它
            continue
        levels.setdefault(world.get("level"), []).append(world_id)
    for level, ids in levels.items():
        if len(ids) > 1:
            r.bad(f"{'、'.join(ids)} 都是第 {level} 个世界，只会有一个进得去")
        if planets and level not in planets:
            r.bad(f"{ids[0]} 是第 {level} 个世界，universe.json 里没有这座岛，孩子进不去")
    numbered = sorted(x for x in levels if type(x) is int)
    for k, level in enumerate(numbered, 1):
        if k != level:
            r.bad(f"世界的先后断了：没有第 {k} 个，后面的 {levels[level][0]} 永远打不开")
            break
    return planets


def check(root: Path, only: str | None = None) -> tuple[int, str]:
    """返回错了几处，和要打印的话。"""
    made, wip = root / "ios" / "ColorWorld" / "Resources" / "worlds", root / "content" / "worlds"
    packed = {p.name for p in made.iterdir() if p.is_dir()} if made.is_dir() else set()
    planned = {p.name for p in wip.iterdir() if p.is_dir()} if wip.is_dir() else set()
    lines: list[str] = []
    total = 0

    def show(title: str, r: Report) -> None:
        nonlocal total
        total += len(r.errors)
        lines.append(f"{title}：{'没有错' if not r.errors else f'{len(r.errors)} 处错'}")
        lines.extend(f"  错    {x}" for x in r.errors)
        lines.extend(f"  提醒  {x}" for x in r.notes)

    r = Report()
    table = read_json(root / "content" / "types.json", r, "content/types.json")
    types = (table or {}).get("types", {})
    worlds: dict[str, dict] = {}
    for world_id in [only] if only else sorted(packed | planned):
        if only is None and world_id not in packed:
            one = Report()
            check_source(root, world_id, one)
            lines.append(f"{world_id}：还没打包，App 里先没有它" + (f"；内容文件还有 {len(one.errors)} 处要补" if one.errors else "；内容文件齐了，等模型"))
            lines.extend(f"  待补  {x}" for x in one.errors)
            continue
        one = Report()
        src = check_source(root, world_id, one)
        story_file = wip / world_id / "stories.json"
        if src is not None and world_id not in packed and story_file.exists():
            plan = read_json(story_file, one, "stories.json")
            if plan is not None:
                check_stories(plan, None, set(src["elements"]), one)
        if world_id in packed:
            check_pack(root, world_id, src, types, one)
        else:
            one.bad(f"还没有内容包：把 Blender 交付物放进 content/worlds/{world_id}/blender/，再运行 python ios/tools/build-world.py {world_id}")
        show(world_id, one)
    for world_id in packed:
        file = made / world_id / "world.json"
        try:
            worlds[world_id] = json.loads(file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            pass
    if only and only not in worlds:
        src = read_json(wip / only / "world.src.json", Report(), "")
        if src:
            worlds[only] = src
    check_app(root, worlds, r)
    show("App", r)
    lines.append("可以编译" if total == 0 else f"一共 {total} 处错，改好再编译")
    return total, "\n".join(lines)


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):      # Windows 的命令行默认不是 UTF-8
        stream.reconfigure(encoding="utf-8")
    count, text = check(ROOT, sys.argv[1] if len(sys.argv) > 1 else None)
    print(text)
    sys.exit(1 if count else 0)
