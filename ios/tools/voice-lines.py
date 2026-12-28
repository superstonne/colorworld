#!/usr/bin/env python3
"""App 会说的每一句话，和哪些还没录。只用 Python 自带的库。

用法：python ios/tools/voice-lines.py              每个世界、每个人还差几句
      python ios/tools/voice-lines.py farm --list   列出这个世界没录的句子（给生成语音用，JSON）
      python ios/tools/voice-lines.py --heard 文件夹  录像里说过的英文，清单里没有的列出来，有就算失败

新世界不用手写句子：词、颜色、大小、问法都从内容包来，这里照 App 的说法拼出来。App 里改了说法，这里也要改：
    Voice.describe / describeChinese、Ladder.questions / naming、Quest.prompt、Wish.asking / thanks、DayGift.greeting、DayMemory.line、AppModel 里的固定句子（content/voice.json）
没录的句子 App 会自动用系统朗读，不会不出声。

录音放在 ios/ColorWorld/Resources/voices/<谁>/<编号>.m4a，大家共用的声音放在 voices/shared。编号从「语言|快慢|句子」算出来，和 RecordedSpeech.swift 一样，所以不用对照表。
"""
from __future__ import annotations

import hashlib
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
APP = ROOT / "ios" / "ColorWorld"
VOICES = APP / "Resources" / "voices"
SIZE_ZH = {"big": "大", "small": "小", "long": "长", "short": "短"}
SHAPE_ZH = {"circle": "圆形", "square": "正方形", "triangle": "三角形", "star": "星星", "heart": "爱心"}
OPPOSITE = {"big": "small", "small": "big", "long": "short", "short": "long"}


def number(text: str, language: str, slow: bool = False) -> str:
    """文件名。和 RecordedSpeech.number 一样。"""
    key = f"{language}|{'slow' if slow else 'normal'}|{text}"
    return hashlib.sha256(key.encode()).hexdigest()[:16]


def pieces(text: str) -> list[str]:
    """整句没录时，App 会拆开接着放（RecordedSpeech.pieces）："Look! A blue cat!" 拆成两句，"Red, blue!" 拆成 "Red!" "Blue!"。拆不开的是空的。"""
    parts = re.findall(r"[^.!?]+[.!?]+", text)
    if len(parts) > 1:
        return [p.strip() for p in parts]
    if "," not in text or not text.endswith("!"):
        return []
    return [capital(p.strip()) + "!" for p in text[:-1].split(",")]


UNCOUNTED = {"milk", "corn", "hay", "mud"}      # 和 Voice.uncounted 一样
PLAIN = {"grass", "water", "sand", "snow", "seaweed", "coral", "bunting", "treasure"}      # 和 Voice.plain 一样
ONLY = {"sky", "sun", "moon"}      # 和 Voice.only 一样


PAIRS = {"pants", "shorts", "blocks", "bubbles", "lights", "steps"}      # 和 Count.pairs 一样：一件也当成好几个说


def is_pair(phrase: str) -> bool:
    return phrase.split(" ")[-1] in PAIRS


def named(phrase: str) -> str:
    """说它是什么时用：It's milk，不说 It's some milk。和 Voice.named 一样。"""
    return phrase if phrase.split(" ")[-1] in UNCOUNTED else article(phrase)


def it_is(phrase: str, is_many: bool = False) -> str:
    """和 Voice.itIs 一样。"""
    if is_many:
        return "They're " + plural(phrase)
    return ("They're " if is_pair(phrase) else "It's ") + named(phrase)


def article(phrase: str) -> str:
    if is_pair(phrase):
        return phrase
    if phrase in ONLY:
        return "the " + phrase
    if phrase.split(" ")[-1] in PLAIN:
        return phrase
    if phrase.split(" ")[-1] in UNCOUNTED:
        return "some " + phrase
    return ("an " if phrase[0] in "aeiou" and not phrase.startswith("uni") else "a ") + phrase


def thats(phrase: str) -> str:
    """单个东西：点到时说它是什么。和 Count.thats 一样，一组的见 groups。"""
    return f"Those are {phrase}!" if is_pair(phrase) else f"That's {named(phrase)}!"


def capital(text: str) -> str:
    return text[:1].upper() + text[1:]


def describe(word: str, color: str | None = None, size: str | None = None) -> str:
    parts = [p for p in (size, color, word) if p]
    return capital(word if len(parts) == 1 else article(" ".join(parts))) + "!"


def counting() -> tuple[list[str], dict[str, str]]:
    """数字怎么念、复数不规则的词。从 Count.swift 读，改了那里这里跟着变。"""
    text = (APP / "Language" / "Count.swift").read_text(encoding="utf-8")
    words = re.findall(r'"(\w+)"', re.search(r"static let words = \[(.*?)\]", text).group(1))
    return words, dict(re.findall(r'"(\w+)": "(\w+)"', re.search(r"irregular = \[(.*?)\n    \]", text, re.S).group(1)))


def measures() -> dict[str, str]:
    """中文的量词。从 Count.swift 读。"""
    text = (APP / "Language" / "Count.swift").read_text(encoding="utf-8")
    return dict(re.findall(r'"([\w-]+)": "([^"]+)"', re.search(r"units = \[(.*?)\n    \]", text, re.S).group(1)))


def plural(noun: str) -> str:
    """和 Count.plural 一样。"""
    head, _, last = noun.rpartition(" ")
    known = counting()[1]
    if last in known:
        last = known[last]
    elif last.endswith(("s", "x", "ch", "sh")):
        last += "es"
    elif last.endswith("y") and last[-2:-1] not in tuple("aeiou"):
        last = last[:-1] + "ies"
    else:
        last += "s"
    return f"{head} {last}".strip()


def palette() -> list[tuple[str, str | None]]:
    """所有颜色：（念出来的中文名，英文名）。从 Palette.swift 读，颜色改了这里跟着变。"""
    text = (APP / "Paint" / "Palette.swift").read_text(encoding="utf-8")
    found = re.findall(r'\.init\(name: "([^"]+)", hex: "#\w+"(?:, en: "(\w+)")?\)', text)
    return [(n if n.endswith("色") else n + "色", en or None) for n, en in found]


class Lines:
    """收句子：同一个人的同一句只留一份。first 是先录的，孩子一开始就会听到。"""

    def __init__(self) -> None:
        self.all: dict[tuple, dict] = {}

    def add(self, who: str, text: str, language: str = "en-US", slow: bool = False, first: bool = False) -> None:
        key = (who, language, text, slow)
        old = self.all.setdefault(key, {"who": who, "language": language, "text": text, "slow": slow, "first": first,
                                        "file": f"{number(text, language, slow)}.m4a"})
        old["first"] = old["first"] or first

    def zh(self, who: str, text: str, first: bool = False) -> None:
        self.add(who, text, "zh-CN", first=first)


def shared(out: Lines) -> None:
    """哪个世界都会说的。"""
    fixed = json.loads((ROOT / "content" / "voice.json").read_text(encoding="utf-8"))
    for en, zh in fixed["host"]:
        if en:
            out.add("host", en, first=True)
        if zh:
            out.zh("host", zh, first=True)
    for zh, en in palette():
        out.zh("host", zh, first=en is None)
        if en:
            out.add("host", en, first=True)
    for food in json.loads((APP / "Resources" / "wishes.json").read_text(encoding="utf-8"))["foods"]:
        out.add("host", capital(food["word"]) + "!", first=True)
        out.zh("host", food["zh"], first=True)
        for zh, en in palette():
            if en:
                out.add("host", describe(food["word"], en))

    talk = load_talk()
    for c in talk["commands"]:
        out.add("host", talk["ask"]["en"].replace("{say}", c["say"] + "!"), first=True)
        out.zh("host", talk["ask"]["zh"].replace("{zh}", c["zh"]), first=True)
    # 有理由开口：猜包裹的问话，别的跟着东西走（在下面）
    out.add("pupil-bear", talk["guess"]["en"], first=True)
    out.zh("host", talk["guess"]["told"], first=True)
    for line in talk["bear"].values():
        if "{" not in line["en"]:
            out.add("pupil-bear", line["en"], first=True)
        if "{" not in line["told"]:
            out.zh("host", line["told"], first=True)
    for en in sorted({en for _, en in palette() if en}):
        out.add("pupil-bear", talk["bear"]["hmm"]["en"].replace("{color}", capital(en)), first=True)


    # 每天的惊喜：主播的几句，花的名字，新朋友打招呼（声音文件夹是它的种类，见 Cast.visitor）
    daily = json.loads((APP / "Resources" / "daily.json").read_text(encoding="utf-8"))
    for name, (en, told) in day_lines().items():
        if "{}" not in told:
            out.add("host", en, first=True)
            out.zh("host", told, first=True)
    # 她要打开了，主播说出它是什么（DayGift.answer）
    for shape in [daily["egg"], daily["letter"]] + daily["flowers"] + daily["friends"]:
        out.add("host", describe(article(shape["word"])), first=True)
        out.zh("host", shape["zh"] + "！", first=True)
    for flower in daily["flowers"]:
        out.add("host", describe(flower["word"]), first=True)
        out.zh("host", flower["zh"], first=True)
        for zh, en in painted():
            out.add("host", describe(flower["word"], en))
            out.zh("host", f"{zh}的{flower['zh']}")
    for friend in daily["hatchlings"] + daily["friends"]:
        out.add(friend["id"], f"Hello! {capital(friend['word'])}!", first=True)
        out.add(friend["id"], f"Hello! I'm {article(friend['word'])}!")
        out.zh("host", f"这是{friend['zh']}，它说你好！", first=True)

    # 二选一（TalkDirector 的 choose、chosen），随便画的（Drawn.swift）
    foods = [f["word"] for f in json.loads((APP / "Resources" / "wishes.json").read_text(encoding="utf-8"))["foods"]]
    for a in foods:
        out.add("host", talk["chosen"]["en"].replace("{a}", capital(a)))
        for b in foods:
            if a != b:
                out.add("host", talk["choose"]["en"].replace("{a}", capital(a)).replace("{b}", b))
    out.add("host", "Wow! Look!", first=True)
    out.zh("host", "哇！快看！", first=True)
    # 拆开放时要用的（pieces）："Look! A blue cat!"、"Oh! Red! A red apple!"
    for text in ("Look!", "Oh!", "I remember!", "You taught me!"):
        out.add("host", text)

    kid(out)
    island(out)


def island(out: Lines) -> None:
    """我的小岛（IslandPlay.swift、IslandWish.swift）。先录的：固定的话、不带颜色的、数数的；带颜色的英文也都列着。"""
    file = APP / "Resources" / "island.json"
    if not file.exists():
        return
    content = json.loads(file.read_text(encoding="utf-8"))
    packs = {f.parent.name: json.loads(f.read_text(encoding="utf-8"))["elements"] for f in (APP / "Resources" / "worlds").glob("*/world.json")}
    lines, units, numbers = content["lines"], measures(), counting()[0]
    # 同一个英文名有好几种颜色，挑中文名最短的（IslandWish.paint）
    short: dict[str, str] = {}
    for zh, en in palette():
        if en and (en not in short or len(zh) < len(short[en])):
            short[en] = zh
    wanted = [en for en in short if en != "white"]
    walkers = []
    for key in content["animals"]:
        w, i = key.split("/")
        walkers += [(i, e.get("zh") or e["name"], e["word"]) for e in packs.get(w, []) if e["id"] == i]

    def phrase(word: str, many: bool, color: str | None = None, size: str | None = None) -> str:
        whole = " ".join(x for x in (size, color, word) if x)
        return whole if many else article(whole)

    def say(line: dict, en: str, zh: str, first: bool) -> None:
        text = capital(line["en"].replace("{phrase}", en))
        for i, name, _ in walkers:
            out.add(i, text, first=first)
            out.zh("host", line["told"].replace("{who}", name).replace("{zh}", zh))

    for key in ("hello", "full"):
        out.add("host", lines[key]["en"], first=True)
        out.zh("host", lines[key]["zh"], first=True)
    for _, name, word in walkers:
        out.add("host", describe(article(word)), first=True)
        out.zh("host", name, first=True)
    # (词, 中文, 本来就是复数, 能不能要带颜色的)
    nouns = [(p["word"], p["zh"], p.get("many", False), True) for p in content["pieces"] if p.get("asked")]
    for t in content["things"]:
        names = {e.get("zh") or e["name"] for es in packs.values() for e in es if e.get("word") == t["word"] and e["kind"] == "scenery" and e.get("count", 1) == 1}
        nouns += [(t["word"], zh, False, False) for zh in sorted(names)]
    for word, zh, many, tinted in nouns:
        out.add("host", capital(phrase(word, many)) + "!", first=True)
        out.zh("host", zh, first=True)
        for en, name in short.items():
            out.add("host", capital(phrase(word, many, en)) + "!")
            out.zh("host", f"{name}的{zh}", first=tinted)
        say(lines["count" if many else "ask"], phrase(word, many), zh, True)
        say(lines["thanks"], phrase(word, many), zh, True)
        for en in wanted if tinted else ():
            say(lines["ask"], phrase(word, many, en), f"{short[en]}的{zh}", False)
            say(lines["thanks"], phrase(word, many, en), f"{short[en]}的{zh}", False)
        if many:
            continue
        for n in (1, 2, 3, 4):
            some = "一两三四"[n - 1] + units.get(word, "个") + zh
            if n > 1:
                say(lines["count"], f"{numbers[n - 1]} {plural(word)}", some, True)
                say(lines["thanks"], f"{numbers[n - 1]} {plural(word)}", some, True)
            if n < 4:
                say(lines["more"], f"{numbers[n - 1]} more {word if n == 1 else plural(word)}", some, True)
    house = content["house"]
    for size, big in ((None, ""), ("small", "小"), ("big", "大")):
        for en in (None, *short):
            say(lines["house"], phrase(house["word"], False, en, size), (f"{short[en]}的" if en else "") + big + house["zh"], en is None)


def kid(out: Lines) -> None:
    """孩子操控的小人：它自己说的、照口令做时喊的，和主播念的发型、衣服。"""
    content = json.loads((APP / "Resources" / "kid" / "kid.json").read_text(encoding="utf-8"))
    talk = load_talk()
    for line in content["lines"].values():
        out.add("kid", line["en"], first=True)
        out.zh("host", line["told"], first=True)
    for piece in content["hairs"] + content["outfits"]:
        out.add("host", piece["say"] + "!", first=True)
        out.zh("host", piece["zh"], first=True)
    for c in talk["commands"]:
        if not c.get("for") or "kid" in c["for"]:
            # 按按钮喊一遍，开口说之后喊两遍
            out.add("kid", f"{c['say']}!", first=True)
            out.add("kid", f"{c['say']}! {c['say']}!", first=True)
            out.zh("host", c["zh"], first=True)
    for place in content["worlds"].values():
        for c in place["goals"]:
            out.add("kid", c["say"] + "!", first=True)
            out.add("host", talk["ask"]["en"].replace("{say}", c["say"] + "!"), first=True)
            out.zh("host", talk["ask"]["zh"].replace("{zh}", c["zh"]), first=True)


def day_lines() -> dict[str, tuple[str, str]]:
    """每天的惊喜里的固定句子：（英文，主播说的中文，{} 是小动物的名字）。从 DayGift.swift 读，改了那里这里跟着变。"""
    text = (APP / "Days" / "DayGift.swift").read_text(encoding="utf-8")
    found = re.findall(r'static let (\w+) = Wish\.Line\(en: "([^"]+)".*?retold: "([^"]+)"', text)
    return {name: (en, told) for name, en, told in found}


def painted() -> list[tuple[str, str]]:
    """会拿来形容她画的东西的颜色：教过英文的，白色除外（那是没涂的纸）。"""
    return [(zh, en) for zh, en in palette() if en and en != "white"]


def load_talk() -> dict:
    """「开口说」和「教小熊」的话。"""
    return json.loads((APP / "Resources" / "talk.json").read_text(encoding="utf-8"))


def groups(pack: dict, rungs: set[str], askers: list[str], colors: list[str], out: Lines) -> None:
    """数字和方位（Ladder.questions 的 number、place，Ladder.spotted）。中文补在后面，量词跟着词变，不预先录。"""
    elements = {e["id"]: e for e in pack["elements"]}
    numbers = counting()[0]

    def ask(prompt: str, phrase: str) -> None:
        for who in ["host"] + askers:
            out.add(who, prompt)
        out.add("host", f"Yes! {capital(phrase)}!")
        out.add("host", phrase, slow=True)

    for e in pack["elements"]:
        word = e.get("word")
        if not word:
            continue
        n = e.get("count") or 1
        many = plural(word)
        if e.get("count"):
            phrase = f"{numbers[n - 1]} {word if n == 1 else many}"
            out.add("host", ("Those are " if n > 1 or is_pair(word) else "That's ") + phrase + "!")
            if "number" in rungs:
                out.add("host", capital(phrase) + "!")
            if "number" in rungs and n > 1:
                ask(f"Find {phrase}.", phrase)
        if n > 1:
            for text in [many] + [f"{c} {many}" for c in colors]:
                out.add("host", capital(text) + "!", first=True)
        for how, by in (e.get("where") or {}).items():
            thing = elements[by].get("word") or elements[by].get("say")
            if "place" in rungs:
                out.add("host", f"The {many + ' are' if n > 1 else word + ' is'} {how} the {thing}!")
                ask(f"What is {how} the {thing}?", f"{how} the {thing}")
    # 全是一组一组的词，问名字时用复数（WorldPack.asking）
    for word in sorted({e["word"] for e in pack["elements"] if e.get("word")}):
        same = [e for e in pack["elements"] if word in (e.get("word"), e.get("also"))]
        if all((e.get("count") or 1) > 1 for e in same):
            many = plural(word)
            for p in pack.get("lesson", {}).get("prompts") or ["Find the {}.", "Where is the {}?"]:
                for who in ["host"] + askers:
                    out.add(who, p.replace("is the {}", "are the {}").replace("{}", many))
            out.add("host", f"Yes! The {many}!")
            out.add("host", many, slow=True)


def animals(pack: dict, askers: list[str], out: Lines) -> None:
    """它会不会（CanPlan），涂色时陪聊（PaintChat）。"""
    commands = {c["id"]: c for c in load_talk()["commands"]}
    actors = [e for e in pack["elements"] if e["kind"] == "actor" and e.get("word")]
    for e in actors:
        zh = e.get("zh") or e["name"]
        shown = [c for c in e.get("can") or [] if not commands[c].get("for") or e.get("behavior") in commands[c]["for"]]
        if not shown:
            continue
        out.add("host", "What is it?", first=True)
        out.add("host", f"{it_is(e['word'])}!", first=True)
        out.add("host", "Yes! Look!", first=True)
        out.zh("host", "会！你看！", first=True)
        for c in shown + (e.get("cannot") or []):
            verb = commands[c]["say"].lower()
            for noun, name in (("it", "它"), ("the " + e["word"], zh)):
                out.add("host", f"Can {noun} {verb}?", first=True)
                out.zh("host", f"{name}会{commands[c]['zh']}吗？", first=True)
        for c in shown if e.get("cannot") else []:
            out.add("host", f"No! It can {commands[c]['say'].lower()}!", first=True)
            out.zh("host", f"不会！它会{commands[c]['zh']}！", first=True)
    for c in commands.values():
        yes, no = [e for e in actors if c["id"] in (e.get("can") or [])], [e for e in actors if c["id"] in (e.get("cannot") or [])]
        if yes and no and len(yes) + len(no) == len(actors):
            verb = c["say"].lower()
            for who in ["host"] + askers:
                out.add(who, f"It can {verb}. What is it?")
            out.add("host", f"Yes! It can {verb}!")
            out.add("host", verb, slow=True)
            out.zh("host", f"它会{c['zh']}。它是谁呀？")
    numbers = counting()[0]
    for e in actors:
        for part in e.get("body") or []:
            n = part.get("count") or 1
            if n > 1:
                out.add("host", f"It has {numbers[n - 1]} {plural(part['word'])}.", first=True)
                out.zh("host", f"它有{part['zh']}。", first=True)
            for zh, en in palette():
                if not en or en == "white":
                    continue
                tone = part["zh"].replace(part["name"], f"{zh}的{part['name']}")
                out.zh("host", tone + "！")
                if n > 1:
                    out.add("host", capital(f"{numbers[n - 1]} {en} {plural(part['word'])}!"))
                else:
                    out.add("host", f"It has {article(en + ' ' + part['word'])}.")
                    out.add("host", capital(article(en + " " + part["word"])) + "!")
                    out.zh("host", f"它有{tone}。")
    if any(e.get("body") for e in actors):
        for zh, en in palette():
            if en and en != "white":
                out.add("host", f"Ooh, what colour is it? It's {en}!", first=True)
                out.zh("host", f"是什么颜色呀？是{zh}！")


def shop(world_id: str, pack: dict, out: Lines) -> None:
    """服装店：客人来买、找被风吹跑的、小动物说自己穿着什么（Wear.swift、Ladder.buys、Ladder.seeks）。"""
    elements = {e["id"]: e for e in pack["elements"]}
    guests = (pack.get("shop") or {}).get("guests") or []
    numbers, units = counting()[0], measures()
    tones = [(None, None)] + painted()
    goods = [e for e in pack["elements"] if e.get("wear") and e.get("word")]
    for e in goods:
        word, zh, n = e["word"], e.get("zh") or e["name"], e.get("count") or 1
        for tone, en in tones:
            name = (f"{tone}的" if tone else "") + zh
            many = plural(word) if n > 1 else word
            bare = " ".join(p for p in (en, many) if p)
            thing = f"{numbers[n - 1]} {bare}" if n > 1 else article(bare)
            for who in guests:
                out.add(who, f"{capital(thing)}, please!")
            if guests and n <= 2:      # 三个以上的中文不预先录
                out.zh("host", f"我想要{'两' + units.get(word, '个') if n == 2 else ''}{name}！")
            if guests:
                out.add("host", f"Yes! {capital(thing)}!")
                out.add("host", thing.removeprefix("a "), slow=True)      # Ladder.buys 的 phrase
            for wearer in sorted((APP / "Resources" / "worlds" / world_id / "wear").glob(f"*/{e['id']}.usdz")):
                who = elements.get(wearer.parent.name)
                if who:
                    out.add(who["id"], f"I'm wearing {bare if n > 1 else article(bare)}!")
                    out.zh("host", f"{who.get('zh') or who['name']}穿着{name}！")
                    out.add("host", "What are you wearing?")
                    out.zh("host", "你穿着什么呀？")
                    if e["wear"] == "shoes":
                        out.add(who["id"], "Can I jump?")
                        out.add(who["id"], "Yes, I can!")
                        out.zh("host", f"{who.get('zh') or who['name']}能跳吗？")
                        out.zh("host", f"能，{who.get('zh') or who['name']}会跳！")
    for e in pack["elements"]:
        if not guests or not e.get("word"):
            continue
        many = (e.get("count") or 1) > 1 or is_pair(e["word"])
        if e.get("lost"):
            out.add("host", plural(e["word"]) if many else e["word"], slow=True)
        for spot in e.get("lost") or []:
            near = elements[spot["by"]].get("word") or elements[spot["by"]].get("say")
            for who in guests:
                out.add(who, f"Where {'are' if many else 'is'} my {plural(e['word']) if many else e['word']}?")
            its = "They're" if many else "It's"
            out.add("host", f"Yes! {its} {spot['how']} the {near}!")
            out.zh("host", f"我的{e.get('zh') or e['name']}在哪里？")
    for who in guests:
        out.add(who, "Hello!", first=True)
        out.add(who, "Thank you!", first=True)
        out.zh("host", f"{elements[who].get('zh') or elements[who]['name']}说谢谢你！")


def garden(pack: dict, out: Lines) -> None:
    """菜地：长出来、数一数、小动物来要（Garden.swift 的 Harvest）。"""
    plot = pack.get("garden")
    if not plot:
        return
    foods = {f["word"]: f for f in json.loads((APP / "Resources" / "wishes.json").read_text(encoding="utf-8"))["foods"]}
    numbers, units, most = counting()[0], measures(), len(plot["beds"])
    guests = [e for e in pack["elements"] if e["kind"] == "actor" and e.get("behavior") == "walk"]
    chinese = "一两三四五"
    for n in range(1, most + 1):
        out.add("host", capital(numbers[n - 1]) + "!")
        out.zh("host", ("二" if n == 2 else chinese[n - 1]) + "！")
    out.add("host", "It's eating!")
    out.zh("host", "它在吃呢！")
    for word in plot["crops"]:
        food, many = foods[word], plural(word)
        zh, unit = food["zh"], units.get(word, "个")
        out.add("host", f"They are {many}!")
        out.zh("host", f"是{zh}！")
        out.zh("host", f"{zh}！")
        out.add("host", f"How many {many} are there?")
        out.zh("host", f"有几{unit}{zh}呀？")
        out.add("host", describe(article(word)))
        for n in range(2, most + 1):
            out.add("host", f"There are {numbers[n - 1]} {many}!")
            out.zh("host", f"有{chinese[n - 1]}{unit}{zh}！")
        for tone, en in [(None, None)] + painted():
            bare = " ".join(p for p in (en, word) if p)
            out.add("host", thats(bare))
            for n in (1, 2, 3):
                for who in guests:
                    out.add(who["id"], f"{capital(numbers[n - 1])} {plural(bare) if n > 1 else bare}, please!")
        for who in guests:
            if food.get("taste"):
                out.add(who["id"], food["taste"]["en"])
                out.zh("host", f"{who.get('zh') or who['name']}说：{food['taste']['zh']}")


def spring(pack: dict, out: Lines) -> None:
    """颜色喷泉（Spring.swift 的 Colors）。"""
    if not pack.get("spring"):
        return
    out.add("host", "What colour is it?")
    out.zh("host", "它是什么颜色呀？")
    out.add("host", "It's white!")
    out.zh("host", "是白色的！")
    out.add("host", "Wow! It's a rainbow!")
    out.zh("host", "哇！是彩虹！")
    walkers = [e for e in pack["elements"] if e["kind"] == "actor" and e.get("behavior") == "walk"]
    for zh, en in palette():
        if en:
            out.add("host", f"It's {en}!")
            out.zh("host", f"是{zh}！")
            for who in walkers:
                out.add(who["id"], f"{capital(en)}, please!")
    for e in pack["elements"]:
        word = e.get("word") or e.get("say")
        if word and not e.get("backdrop"):
            many = (e.get("count") or 1) > 1
            word = plural(word) if many else word
            out.add("host", f"What colour {'are' if many or is_pair(word) else 'is'} the {word}?")
            out.zh("host", f"{e.get('zh') or e['name']}是什么颜色呀？")


def mirror(pack: dict, out: Lines) -> None:
    """照镜子（Mirror.swift 的 Looks）。"""
    if not pack.get("mirror"):
        return
    numbers, units = counting()[0], ["一", "两", "三", "四", "五", "六", "七", "八", "九", "十"]
    out.add("host", "It's a mirror!")
    out.zh("host", "这是镜子！")
    for e in pack["elements"]:
        parts = [p for p in e.get("body") or [] if p.get("spots")]
        if len(parts) < 2 or e["kind"] != "actor":
            continue
        out.add("host", f"Look! {it_is(e.get('word') or e.get('say'))}!")
        out.zh("host", f"看！是{e.get('zh') or e['name']}！")
        out.add(e["id"], "Bye-bye!")
        for p in parts:
            n, word = p.get("count") or 1, p["word"]
            if n > 1:
                unit = p["zh"].replace(p["name"], "")[1:] or "个"
                out.add("host", f"How many {plural(word)} does it have?")
                out.zh("host", f"它有几{unit}{p['name']}呀？")
                for k in range(n):
                    out.add("host", capital(numbers[k]) + "!")
                    out.zh("host", units[k] + "！")
            else:
                out.add("host", f"Where's its {word}?")
                out.zh("host", f"它的{p['name']}在哪里呀？")
            for tone, en in [(None, None)] + ([(z, c) for z, c in palette() if c and c != "white"] if p["regions"] else []):
                bare = " ".join(x for x in (en, plural(word) if n > 1 else word) if x)
                out.add("host", f"It has {numbers[n - 1] + ' ' + bare if n > 1 else article(bare)}!")
                out.zh("host", f"它有{p['zh'].replace(p['name'], (tone + '的' if tone else '') + p['name'])}！")


def parade(pack: dict, out: Lines) -> None:
    """彩虹大游行（Parade.swift 的 Balloons）。"""
    if not pack.get("parade"):
        return
    numbers = counting()[0]
    units = ["一", "两", "三"]
    for en, zh in (("Let's go!", "出发啦！"), ("Bye-bye, balloons!", "气球再见！"), ("Three balloons!", "三个气球！")):
        out.add("host", en)
        out.zh("host", zh)
    walkers = [e for e in pack["elements"] if e["kind"] == "actor" and e.get("behavior") == "walk"]
    for who in walkers:
        out.add(who["id"], "Thank you!")
    for zh, en in palette():
        if not en or en == "white":
            continue
        out.add("host", f"That's {article(en + ' balloon')}!")
        out.zh("host", f"这是{zh}的气球！")
        for n in (1, 2, 3):
            for who in walkers:
                out.add(who["id"], f"{capital(numbers[n - 1])} {en} balloon{'s' if n > 1 else ''}, please!")
                out.zh("host", f"{who.get('zh') or who['name']}想要{units[n - 1]}个{zh}的气球！")
    for n in range(3):
        out.add("host", capital(numbers[n]) + "!")


DOING = {"swim": ("swimming", "游泳"), "sleep": ("sleeping", "睡觉"), "eat": ("eating", "吃东西"), "jump": ("jumping", "跳"),
         "run": ("running", "跑"), "walk": ("walking", "走路"), "fly": ("flying", "飞")}


def doing(pack: dict, out: Lines) -> None:
    """它在做什么（Doing.swift 的 Playtime）。"""
    if not pack.get("doing"):
        return
    out.add("host", "What is it doing?")
    out.zh("host", "它在做什么呀？")
    for spot in pack["doing"]["spots"]:
        ing, zh = DOING[spot["act"]]
        out.add("host", capital(ing) + "!")      # 最后一起说的 "Swimming, sleeping, jumping!" 拆开放
        for en, told in ((f"It's {ing}!", f"它在{zh}！"), (f"It's {ing}. What is it?", f"它在{zh}，它是谁呀？")):
            out.add("host", en)
            out.zh("host", told)
    for e in pack["elements"]:
        if e["kind"] == "actor" and e.get("word"):
            out.add("host", f"{it_is(e['word'])}!")
            out.zh("host", f"是{e.get('zh') or e['name']}！")


def tent(pack: dict, out: Lines) -> None:
    """帐篷里是谁（Tent.swift 的 Guess）。"""
    if not pack.get("tent"):
        return
    out.add("host", "What is it?")
    out.zh("host", "它是谁呀？")
    for n in range(3):
        out.add("host", capital(counting()[0][n]) + "!")
    for zh, en in palette():
        if en and en != "white":
            out.add("host", f"It's {en}!")
            out.zh("host", f"是{zh}！")
    for e in pack["elements"]:
        if e["kind"] != "actor" or not e.get("word"):
            continue
        name = e.get("zh") or e["name"]
        for en, zh in ((f"{it_is(e['word'])}!", f"是{name}！"), (thats(e["word"]), f"这是{name}。")):
            out.add("host", en)
            out.zh("host", zh)
        for part in e.get("body") or []:
            n = part.get("count", 1)
            if part["word"] == "head":
                continue
            out.add("host", f"It has {counting()[0][n - 1] + ' ' + plural(part['word']) if n > 1 else article(part['word'])}!")
            out.zh("host", f"它有{part['zh']}！")


def patrol(pack: dict, out: Lines) -> None:
    """潜水艇巡游（Patrol.swift 的 Lookout）。动作是 talk.json 里 shown 的那几个。"""
    if not pack.get("patrol"):
        return
    out.add("host", "What is it doing?")
    out.zh("host", "它在做什么呀？")
    for e in pack["elements"]:
        if e["kind"] == "actor" and e.get("word"):
            name = e.get("zh") or e["name"]
            for en, zh in ((f"Where is the {e['word']}?", f"{name}在哪里呀？"), (f"Here is the {e['word']}!", f"{name}在这里！"), (f"{it_is(e['word'])}!", f"是{name}！")):
                out.add("host", en)
                out.zh("host", zh)
    talk = json.loads((ROOT / "ios/ColorWorld/Resources/talk.json").read_text(encoding="utf-8"))
    for c in talk["commands"]:
        if c.get("shown") and c.get("doing"):
            zh = c.get("doingZh") or c["zh"]
            for en, told in ((f"It's {c['doing']}!", f"它在{zh}！"), (f"It's {c['doing']}. What is it?", f"它在{zh}，它是谁呀？")):
                out.add("host", en)
                out.zh("host", told)


def feast(pack: dict, out: Lines) -> None:
    """水果宴（Feast.swift 的 Tasting）。"""
    if not pack.get("feast"):
        return
    foods = {f["word"]: f["zh"] for f in json.loads((ROOT / "ios/ColorWorld/Resources/wishes.json").read_text(encoding="utf-8"))["foods"]}
    named = {e["id"]: e.get("zh") or e["name"] for e in pack["elements"]}
    lines = [("What is it?", "这是什么呀？")]
    for f in pack["feast"]["fruits"]:
        zh, many = named[f["by"]] if "by" in f else foods[f["word"]], plural(f["word"])
        lines += [(f"They are {many}!" if f.get("isMany") else f"{it_is(f['word'])}!", f"是{zh}！"), (f"They are {many}! Yummy!", f"好多{zh}！真好吃！")]
    for en, zh in lines:
        out.add("host", en)
        out.zh("host", zh)
    for e in pack["elements"]:
        if e["kind"] == "actor" and e.get("behavior") == "walk":
            out.add(e["id"], "Yummy! Thank you!")
            out.add(e["id"], "I'm happy!")
            out.zh("host", f"{named[e['id']]}说：我很开心。")
    out.zh("host", "真好吃！谢谢你！")


def tale(pack: dict, out: Lines) -> None:
    """要她帮忙的小故事（Tale.swift 的 Telling）。"""
    one = pack.get("tale")
    if not one:
        return
    named = {e["id"]: e for e in pack["elements"]}
    name = lambda e: e.get("zh") or e["name"]
    who = named[one["who"]]
    # 点到别的，它说自己是谁、是什么（TalePlay.passed）
    for e in named.values():
        word = e.get("word") or e.get("say")
        if not word:
            continue
        if e["kind"] == "actor":
            out.add(e["id"], f"I'm {article(word)}!")
            out.zh("host", f"{name(e)}说：我是{name(e)}！")
        size = e.get("size") if e.get("size") in ("big", "small") and not e.get("also") else None
        out.add("host", f"{it_is(f'{size} {word}' if size else word, (e.get('count') or 1) > 1)}.")
        out.zh("host", f"是{ {'big': '大', 'small': '小'}.get(size, '')}{e.get('zh') or e['name']}。")
    if "skills" in one:
        skills(pack, out)
    for more in one.get("more") or []:
        plot(more, named, out)
    if "plot" in one:
        plot(one, named, out)
        return
    out.add(one["who"], "I'm sad!")
    out.zh("host", f"{name(who)}说：我有点难过。")
    if "seek" in one:
        seek = one["seek"]
        out.add(one["who"], f"Where is my {seek['call']}?")
        out.zh("host", f"{name(who)}问：我的{seek['zh']}在哪里呀？")
        out.add(one["who"], f"{capital(seek['call'])}! I'm happy!")
        out.zh("host", f"{name(who)}说：{seek['zh']}！我好开心！")
        out.add(seek["goal"], "I'm here!")
        out.zh("host", f"{name(named[seek['goal']])}说：我在这里！")
    else:
        likes = one["cheer"]["likes"]
        zh = {f["word"]: f["zh"] for f in json.loads((ROOT / "ios/ColorWorld/Resources/wishes.json").read_text(encoding="utf-8"))["foods"]}[likes]
        out.add(one["who"], f"I like {plural(likes)}!")
        out.zh("host", f"{name(who)}说：我喜欢{zh}！")
        for en, told in ((f"Where is the {who['word']}?", f"{name(who)}在哪里呀？"), (f"Here is the {who['word']}!", f"{name(who)}在这里！")):
            out.add("host", en)
            out.zh("host", told)


def skills(pack: dict, out: Lines) -> None:
    """本领大集合（SkillShow.swift）。"""
    out.add("host", "What can you do?", first=True)
    out.zh("host", "你们会做什么呀？")
    out.add("host", "Great!", first=True)
    out.zh("host", "真棒！")
    for c in load_talk()["commands"]:
        say, zh = c["say"].lower(), c["zh"]
        fits = lambda e: "for" not in c or (e.get("behavior") or "walk") in c["for"]
        able = [e for e in pack["elements"] if c["id"] in (e.get("can") or []) and fits(e)]
        if not able:
            continue
        out.add("host", f"Who can {say}?", first=True)
        out.zh("host", f"谁会{zh}？")
        for e in able:
            out.add(e["id"], f"I can {say}!", first=True)
            out.zh("host", f"{e.get('zh') or e['name']}说：我会{zh}！")
        for e in pack["elements"]:
            if c["id"] in (e.get("cannot") or []):
                out.add(e["id"], f"I can't {say}!", first=True)
                out.zh("host", f"{e.get('zh') or e['name']}说：我不会{zh}！")


def plot(one: dict, named: dict, out: Lines) -> None:
    """有几幕的小故事（Plot.swift）。{color} 是她涂的颜色，每种颜色都录一句。"""
    name = lambda e: e.get("zh") or e["name"]
    out.add(one["who"], "Hello!", first=True)
    out.zh("host", f"{name(named[one['who']])}说：你好！")
    before = []
    for shot in one["plot"]["shots"]:
        speakers = before if shot.get("who") == "tapped" else [shot.get("who")]
        before = shot.get("tap") or before
        if "en" not in shot:
            continue
        has = "{color}" in shot["en"]
        for zh, en in [(None, None)] + (painted() if has else []):
            line = shot["en"].replace("{color}", en) if en else shot["en"].replace("{color} ", "")
            told = shot["zh"].replace("{color}", f"{zh}的" if zh else "")
            for who in speakers:
                out.add(who or "host", line, first=not en)
                out.zh("host", f"{name(named[who])}说：{told}" if who else told)


FAMILY = {"mother", "father"}      # 和 Movie.family 一样
ACTS = {"jump", "fly", "swim", "run", "dance", "spin"}      # 和 Movie.Act 一样


def movie(pack: dict, out: Lines) -> None:
    """星空电影（Movie.swift）。她挑的画哪个世界的都有，英文全列；中文只列不带颜色的，别的用系统的声音念。"""
    one = pack.get("movie")
    if not one:
        return
    who = one["who"]
    for en, zh in (("What do you have?", "你有什么呀？"), ("What is it?", "这是什么呀？"), ("Let's go!", "出发啦！"), ("Bye-bye!", "再见！"), ("Thank you!", "谢谢你！")):
        out.add(who, en)
        out.zh("host", zh)
    for en, zh in (("Yes, it is!", "是的！"), ("No, it isn't!", "不是！")):
        out.add("host", en)
        out.zh("host", zh)
    for act in ACTS:
        out.add(who, f"It can {act}!")
    for file in sorted((APP / "Resources" / "worlds").glob("*/world.json")):
        for e in json.loads(file.read_text(encoding="utf-8"))["elements"]:
            word, zh = e.get("word"), e.get("zh") or e["name"]
            # 哪些画能上台，和 MoviePlay.star 一样
            if (not word or e.get("backdrop") or e.get("isSpread") or (e.get("count") or 1) > 1 or is_pair(word) or word in FAMILY
                    or e.get("place", "land") not in ("land", "aloft")):
                continue
            for text in (f"{it_is(word)}!", f"Is it {named(word)}?", f"Where is the {word}?", f"It's on the {word}!", f"It's under the {word}!"):
                out.add(who, text)
            for text in (f"是{zh}！", f"是{zh}吗？", f"{zh}在哪里呀？"):
                out.zh("host", text)
            has = "It's wearing" if e.get("wear") else "It has"
            for en in [None] + [en for _, en in painted()]:
                thing = f"{en} {word}" if en else word
                out.add("host", capital(article(thing)) + "!")      # 接在 "Look!" 后面
                out.add(who, f"{has} {article(thing)}!")
            acts = ACTS & set(e.get("can") or []) or {"jump" if e["kind"] == "actor" else "fly"}
            for act in sorted(acts):
                out.add(who, f"{capital(act)}, {word}, {act}!")


def toys(pack: dict, out: Lines) -> None:
    """玩具房（Toys.swift 的 Playroom）。"""
    one = pack.get("toys")
    if not one:
        return
    named = {e["id"]: e for e in pack["elements"]}
    name = lambda i: named[i].get("zh") or named[i]["name"]
    word = lambda i: named[i].get("word") or named[i]["say"]
    who = [e["id"] for e in pack["elements"] if e["kind"] == "actor" and e.get("behavior") == "walk"]
    units, numbers = measures(), counting()[0]
    tells = [("What do you have?", "你有什么呀？"), ("Let's play!", "一起玩吧！"), ("How are you?", "你今天怎么样呀？")]
    for i in one["things"]:
        tells += [(f"You have {article(word(i))}! Wow!", f"你有{name(i)}！哇！"), (f"Who has the {word(i)}?", f"{name(i)}在谁那里呀？"), (f"{it_is(word(i))}!", f"是{name(i)}！")]
        for a in who:
            out.add(a, f"I have {article(word(i))}!")
            out.zh("host", f"{name(a)}说：我有{name(i)}！")
    for i in (one.get("cup") or {}).get("things", []):
        unit = units.get(word(i), "个")
        tells += [(f"How many {plural(word(i))} are there?", f"一共有几{unit}{name(i)}呀？"), (f"{it_is(word(i))}!", f"是{name(i)}！")]
        for n in (2, 3, 4, 5):
            some = "一两三四五"[n - 1] + unit + name(i)
            for a in who:
                out.add(a, f"{capital(numbers[n - 1])} {plural(word(i))}, please!")
                out.add(a, f"I have {numbers[n - 1]} {plural(word(i))}!")
                out.zh("host", f"{name(a)}想要{some}！")
                out.zh("host", f"{name(a)}说：我有{some}！")
    if one.get("gift"):
        out.add(one["gift"]["who"], "I don't have a toy.")
        out.zh("host", f"{name(one['gift']['who'])}说：我没有玩具。")
    for en, zh in tells:
        out.add("host", en)
        out.zh("host", zh)


def coming(pack: dict, out: Lines) -> None:
    """等小动物走过来时说的（Aisle.swift 的 Coming）。每个玩法都会用到。"""
    out.add("host", "Let's see!", first=True)
    out.zh("host", "我们来看看！", first=True)
    for e in pack["elements"]:
        if e["kind"] == "actor":
            out.add(e["id"], "I'm coming!", first=True)
            out.zh("host", f"{e.get('zh') or e['name']}说：我来啦！", first=True)
            # 聊天时没听清（Buddy.swift 的 again）
            out.zh(e["id"], "没听清，再说一次！")


def tidy(pack: dict, out: Lines) -> None:
    """一起收拾（Tidy.swift 的 Classroom）。"""
    one = pack.get("tidy")
    if not one:
        return
    named = {e["id"]: e for e in pack["elements"]}
    name = lambda i: named[i].get("zh") or named[i]["name"]
    word = lambda i: named[i].get("word") or named[i]["say"]
    side = {"in": "里面", "on": "上面", "under": "下面"}
    asks = [("Oh no! What a mess!", "哎呀！好乱呀！"), ("Thank you!", "谢谢你！")]
    asks += [(f"Where is the {word(i)}?", f"{name(i)}在哪里呀？") for i in one["things"]]
    asks += [(f"Put it {h['how']} the {word(h['by'])}, please!", f"请把它放到{name(h['by'])}{side[h['how']]}！") for h in one["homes"]]
    tells = [("All done! Hooray!", "收拾好啦！太棒啦！")]
    tells += [(f"It's {s['how']} the {word(s['by'])}!", f"在{name(s['by'])}{side[s['how']]}！") for s in one["spots"]]
    tells += [(f"{it_is(word(i))}!", f"是{name(i)}！") for i in [*one["things"], *{s["by"]: 0 for s in one["spots"]}]]
    for en, zh in asks + tells:
        out.add("host", en)
        out.zh("host", zh)
    if one.get("teacher"):
        for en, _ in asks:
            out.add(one["teacher"], en)


FEELS = {"happy": ("很开心", "开心。"), "sad": ("有点难过", "难过。"), "fine": ("挺好的", "挺好的。")}


def welcome(pack: dict, out: Lines) -> None:
    """迎接客人（Welcome.swift 的 Greeting）。"""
    if not pack.get("welcome"):
        return
    for who in ("host", *([pack["welcome"]["host"]] if pack["welcome"].get("host") else [])):
        out.add(who, "How are you?")
    for en, zh in (("Here you are!", "给你！"), ("Let's dance!", "一起跳舞吧！"), ("You're happy! Yay!", "你很开心！太好啦！"),
                   ("You're fine! Great!", "你挺好的！真棒！"), ("You're sad? Oh! A big hug!", "你有点难过呀？抱一抱！")):
        out.add("host", en)
        out.zh("host", zh)
    out.zh("host", "你今天怎么样呀？")
    for feel, (_, zh) in FEELS.items():
        out.add("host", f"{capital(feel)}!")
        out.zh("host", zh)
    for e in pack["elements"]:
        if e["kind"] != "actor" or e.get("behavior") != "walk" or not e.get("word"):
            continue
        name = e.get("zh") or e["name"]
        out.add(e["id"], f"Hello! I'm {article(e['word'])}!")
        out.zh("host", f"{name}说：你好！")
        out.add(e["id"], "Thank you! I'm happy!")
        out.zh("host", f"{name}说：谢谢你！我开心啦！")
        for feel, (zh, _) in FEELS.items():
            out.add(e["id"], f"I'm {feel}!")
            out.zh("host", f"{name}说：我{zh}。")


def tapping(pack: dict, rungs: set[str], colors: list[str], out: Lines) -> None:
    """接力请她涂的（Relay.onInvite）；答题、玩的时候点到别的，说它是什么（Ladder.tapped、Playroom.isA、Lookout.other）。"""
    led = {pack.get("first")} | set((pack.get("leads") or {}).values()) | set(pack.get("heroes") or [])
    for e in pack["elements"]:
        spoken, zh, many = e.get("word") or e.get("say"), e.get("zh") or e["name"], (e.get("count") or 1) > 1
        if not spoken:
            continue
        if e.get("place") not in ("sky", "aloft", "far") or e["id"] in led:
            out.add("host", f"Let's color the {plural(spoken) if many else spoken}!", first=e["id"] in led)
            out.zh("host", f"给{zh}涂颜色", first=e["id"] in led)
        out.add("host", f"{it_is(spoken)}!")
        if not e.get("word") or many:
            continue
        if e.get("size") and not e.get("also"):
            out.add("host", thats(f"{e['size']} {e['word']}"))
        if "color" in rungs or pack.get("shop"):
            for c in colors:
                if c != "white":
                    out.add("host", thats(f"{c} {e['word']}"))


def world(world_id: str, out: Lines) -> None:
    pack = json.loads((APP / "Resources" / "worlds" / world_id / "world.json").read_text(encoding="utf-8"))
    colors = sorted({en for _, en in palette() if en})
    prompts = pack.get("lesson", {}).get("prompts") or ["Find the {}.", "Where is the {}?"]
    rungs = set(pack.get("lesson", {}).get("rungs") or ["word"])

    def ask(phrase: str, chinese: str | None, first: bool = False) -> None:
        for p in prompts:
            for who in ["host"] + askers:
                out.add(who, (p.replace("is the {}", "are the {}") if is_pair(phrase) else p).replace("{}", phrase), first=first and who == "host")
        out.add("host", f"Yes! The {phrase}!", first=first)
        out.add("host", phrase, slow=True, first=first)
        if chinese:
            out.zh("host", chinese)

    out.add("host", pack["en"] + "!", first=True)
    out.add("host", f"A new world! {pack['en']}!", first=True)
    out.zh("host", pack["name"], first=True)
    out.zh("host", f"新的世界，{pack['name']}！", first=True)

    sizes: dict[str, set] = {}
    nouns: dict[str, str] = {}
    askers: list[str] = []
    for e in pack["elements"]:
        spoken, zh = e.get("word") or e.get("say"), e.get("zh") or e["name"]
        if not spoken:
            continue
        out.add("host", describe(spoken), first=True)
        out.zh("host", zh, first=True)
        out.add("host", thats(spoken), first=True)
        for c in colors:
            out.add("host", describe(spoken, c), first=True)
        if e.get("size") and not e.get("also"):
            sizes.setdefault(spoken, set()).add(e["size"])
            out.add("host", describe(spoken, size=e["size"]))
            out.zh("host", SIZE_ZH[e["size"]] + zh)
            for c in colors:
                out.add("host", describe(spoken, c, e["size"]))
        if e["kind"] == "actor":
            # 找一找由有空的小动物开口问
            askers.append(e["id"])
        if e.get("word"):
            nouns.setdefault(e["word"], zh)
    for noun, zh in nouns.items():
        # 全是一组一组的，问的是复数，见 groups
        if all((e.get("count") or 1) > 1 for e in pack["elements"] if noun in (e.get("word"), e.get("also"))):
            out.zh("host", zh)
            continue
        ask(noun, zh, first=True)
        if "size" in rungs:
            for s in sorted(sizes.get(noun, ())):
                if OPPOSITE[s] in sizes[noun]:
                    ask(f"{s} {noun}", SIZE_ZH[s] + zh)
                    out.add("host", thats(f"{s} {noun}"))
        if "color" in rungs and sum((e.get("word") == noun or e.get("also") == noun) for e in pack["elements"]) > 1:
            for c in colors:
                if c != "white":
                    ask(f"{c} {noun}", None)
                out.add("host", thats(f"{c} {noun}"))
    groups(pack, rungs, askers, colors, out)
    tapping(pack, rungs, colors, out)
    animals(pack, askers, out)
    shop(world_id, pack, out)
    garden(pack, out)
    spring(pack, out)
    mirror(pack, out)
    parade(pack, out)
    doing(pack, out)
    tent(pack, out)
    welcome(pack, out)
    patrol(pack, out)
    feast(pack, out)
    tale(pack, out)
    tidy(pack, out)
    toys(pack, out)
    movie(pack, out)
    coming(pack, out)
    gems = pack.get("gems") or []
    tint = {en: zh for zh, en in palette()[:14] if en}
    for g in gems:
        shape = SHAPE_ZH[g["shape"]]
        for rung, phrase, zh in (("shape", g["shape"], shape), ("pair", f"{g['color']} {g['shape']}", f"{tint[g['color']]}的{shape}"),
                                 ("trio", f"{g['size']} {g['color']} {g['shape']}", f"{SIZE_ZH[g['size']]}的{tint[g['color']]}{shape}")):
            if rung in rungs:
                ask(phrase, zh)
                out.add("host", f"That's {article(phrase)}!")

    # 小熊拿来的包裹，打开是她画过的东西
    for e in pack["elements"]:
        if e.get("word") and not e.get("backdrop") and (e.get("count") or 1) == 1:
            zh = e.get("zh") or e["name"]
            out.add("pupil-bear", load_talk()["guessed"]["en"].replace("{a}", capital(e["word"])))
            out.zh("host", load_talk()["guessed"]["told"].replace("{az}", zh))
    # 小熊问的、孩子教会它的；动物照口令做时跟着喊
    talk = load_talk()
    bear = talk["bear"]
    goals = json.loads((APP / "Resources" / "friend.json").read_text(encoding="utf-8"))["goals"].get(world_id, [])
    for e in pack["elements"]:
        if not e.get("word") or (e.get("count") or 1) > 1 or e.get("place") in ("sky", "aloft", "far"):
            continue
        for c in colors:
            phrase = article(f"{c} {e['word']}")
            out.add("pupil-bear", bear["ask"]["en"].replace("{phrase}", named(f"{c} {e['word']}")))
            # 树、房子这些的后两句拆开放（pieces）
            for key in ("oh", "remember") if e["kind"] == "actor" else ():
                out.add("pupil-bear", bear[key]["en"].replace("{color}", capital(c)).replace("{phrase}", capital(phrase)))
        if e["kind"] != "actor":
            continue
        # 请她对它说的整句（TalkPlan.line）："Jump, rabbit!"、"Jump, big bird!"
        for c in talk["commands"] + goals:
            if not c.get("for") or (e.get("behavior") or "walk") in c["for"]:
                whole = [e["word"]] + ([f"{e['size']} {e['word']}"] if e.get("size") and not e.get("also") else [])
                for line in [c["say"] + "!"] + [f"{c['say']}, {noun}!" for noun in whole]:
                    out.add("host", talk["ask"]["en"].replace("{say}", line))
                if c in goals:
                    out.add(e["id"], c["say"] + "!")
                    out.zh("host", talk["ask"]["zh"].replace("{zh}", c["zh"]))
        # 叫它的名字，它跑过来
        out.add("host", talk["call"]["en"].replace("{word}", e["word"]).replace("{say}", capital(e["word"]) + "!"))
        out.add(e["id"], talk["here"]["en"], first=True)
        out.zh("host", talk["here"]["told"].replace("{zh}", e.get("zh") or e["name"]))
        for c in talk["commands"]:
            if not c.get("for") or e.get("behavior") in c["for"]:
                out.add(e["id"], f"{c['say']}! {c['say']}!")
                if c.get("doing"):
                    # 点到它时一边做一边说（Command.telling）
                    out.add(e["id"], f"{c['say']}!")
                    out.add(e["id"], f"I'm {c['doing']}!")
                    out.zh("host", f"{e.get('zh') or e['name']}在{c.get('doingZh') or c['zh']}！")
                if c.get("shown") and "act" in rungs:
                    out.add("host", f"Who is {c['doing']}?")
                    out.add("host", c["doing"], slow=True)
                    out.zh("host", f"谁在{c.get('doingZh') or c['zh']}？")
                    out.add("host", f"Yes! The {e['word']} is {c['doing']}!")

    # 每天的惊喜：困了、收到信、记得她做过的事（DayGift、DayMemory）
    foods = json.loads((APP / "Resources" / "wishes.json").read_text(encoding="utf-8"))["foods"]
    for e in pack["elements"]:
        if e["kind"] != "actor":
            continue
        name = e.get("zh") or e["name"]
        for en, told in day_lines().values():
            if "{}" in told:
                out.add(e["id"], en, first=True)
                out.zh("host", told.replace("{}", name), first=True)
        wisher = e.get("behavior") in ("walk", "hop")
        for zh, en in painted():
            out.add(e["id"], f"You painted me {en}!")
            out.add(e["id"], capital(en) + "!")
        if wisher:
            out.add(e["id"], "You gave me a surprise!")
            out.add(e["id"], "A surprise!")
            for f in foods:
                for en in [None] + [en for _, en in painted()]:
                    thing = article(f"{en} {f['word']}" if en else f["word"])
                    out.add(e["id"], f"You gave me {thing}!")
                    out.add(e["id"], capital(thing) + "!")
        for time in ("昨天", "上次"):
            for zh, _ in painted():
                out.zh("host", f"{name}记得你{time}把它涂成了{zh}！")
            if wisher:
                out.zh("host", f"{name}记得你{time}给它画了一个惊喜！")
                for f in foods:
                    for tone in [""] + [zh + "的" for zh, _ in painted()]:
                        out.zh("host", f"{name}记得你{time}给它画了{tone}{f['zh']}！")

    # 喂食：它自己说想吃什么、把什么给谁（Ladder.gives）
    if "give" in rungs:
        for e in pack["elements"]:
            if e["kind"] != "actor" or not e.get("word"):
                continue
            name = e.get("zh") or e["name"]
            out.add("host", f"the {e['word']}", slow=True)
            out.add(e["id"], "Yummy! Thank you!")
            for f in foods:
                thing = article(f["word"])
                out.add(e["id"], f"I want {thing}, please!")
                out.add(e["id"], f"{capital(thing)} for me! Yummy!")
                out.zh("host", f"{name}吃到了{f['zh']}！")
                out.add("host", f"Give the {e['word']} {thing}.")
                out.zh("host", f"把{f['zh']}给{name}。")
                out.add("host", f"Yes! {capital(thing)} for the {e['word']}!")
                out.add("host", f"{thing} for the {e['word']}", slow=True)
                out.add("host", f"Yes! {capital(thing)}!")
                out.add("host", f["word"], slow=True)
                out.zh("host", f"我想吃{f['zh']}！")

    # 记得她在别的世界里画过、这里没有的（DayMemory.faraway）
    for other in sorted((APP / "Resources" / "worlds").glob("*/world.json")):
        far = {e["word"]: e.get("zh") or e["name"] for e in json.loads(other.read_text(encoding="utf-8"))["elements"] if e.get("word") and (e.get("count") or 1) == 1 and e["word"] not in nouns}
        for word, zh in far.items():
            for e in pack["elements"]:
                if e["kind"] == "actor":
                    out.add(e["id"], describe(article(word)))
                    out.add(e["id"], f"I like your {word}!")
                    out.zh("host", f"{e.get('zh') or e['name']}喜欢你画的{zh}！")

    # 会来许愿的小动物：走得到地上东西跟前的
    wishes = json.loads((APP / "Resources" / "wishes.json").read_text(encoding="utf-8"))
    for e in pack["elements"]:
        if e["kind"] != "actor" or e.get("behavior") not in ("walk", "hop"):
            continue
        # 中文由主播转述，见 Voice.hostSpeaksChinese、Wish.Line.retold
        name = e.get("zh") or e["name"]
        told = ["想要一个惊喜，画什么都行！", "好喜欢！它说谢谢你！", "说真好吃！谢谢你！"]
        told += [f"想吃{f['zh']}！" for f in wishes["foods"]] + [f"想变成{tint[c]}！" for c in wishes["colors"]]
        for text in told:
            out.zh("host", name + text, first=True)
        for text in ("Surprise me!", "I love it! Thank you!", "Yummy! Thank you!"):
            out.add(e["id"], text, first=True)
        for food in wishes["foods"]:
            out.add(e["id"], f"I want {article(food['word'])}!", first=True)
            out.add(e["id"], capital(food["word"]) + "!", first=True)
        for c in wishes["colors"]:
            out.add(e["id"], f"Paint me {c}, please!", first=True)
            out.add(e["id"], capital(c) + "!", first=True)


def voice_names(world_id: str) -> dict[str, str]:
    """谁用哪个声音文件夹：cast.json 里 voice.name，没写就用元素 id。"""
    f = ROOT / "content" / "worlds" / world_id / "cast.json"
    roles = json.loads(f.read_text(encoding="utf-8")).get("roles", {}) if f.exists() else {}
    return {k: (v.get("voice") or {}).get("name") or k for k, v in roles.items()}


def everything() -> set[tuple[str, str, bool]]:
    """清单里的每一句：（语言，句子，慢不慢）。"""
    out = Lines()
    shared(out)
    for p in sorted((APP / "Resources" / "worlds").glob("*/world.json")):
        world(p.parent.name, out)
    return {(x["language"], x["text"], x["slow"]) for x in out.all.values()}


def covers(listed: set[tuple[str, str, bool]], text: str, slow: bool = False) -> bool:
    """这句英文录得到吗：整句在清单里，或者拆开以后每一段都在。"""
    if ("en-US", text, slow) in listed:
        return True
    parts = [] if slow else pieces(text)
    return bool(parts) and all(("en-US", p, False) in listed or bool(pieces(p)) and covers(listed, p) for p in parts)


def unlisted(logs: list[str]) -> list[str]:
    """录像时说过、清单里没有的英文。logs 是 DemoLog 存的 *-log.json，或者放着它们的文件夹。"""
    listed, said = everything(), set()
    for one in map(Path, logs):
        for file in sorted(one.rglob("*-log.json")) if one.is_dir() else [one]:
            # 升级测试先跑的是旧版 App，那时的说法不算
            if one.is_dir() and "upgrade" in file.relative_to(one).parts:
                continue
            said |= {e["text"] for e in json.loads(file.read_text(encoding="utf-8")) if e.get("kind") == "say"}
    if not said:
        sys.exit("这些文件里一句话也没有，没法检查")
    return sorted(t for t in said if not re.search(r"[\u4e00-\u9fff]", t) and not covers(listed, t) and not covers(listed, t, slow=True))


def main() -> None:
    sys.stdout.reconfigure(encoding="utf-8")
    if "--heard" in sys.argv:
        lost = unlisted([a for a in sys.argv[1:] if not a.startswith("--")])
        for text in lost:
            print("清单里没有：" + text)
        sys.exit(1 if lost else 0)
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    ids = args or sorted(p.parent.name for p in (APP / "Resources" / "worlds").glob("*/world.json"))
    missing = []
    for w in ["(共用)"] * (not args) + ids:
        out = Lines()
        shared(out) if w == "(共用)" else world(w, out)
        names = {} if w == "(共用)" else voice_names(w)
        for line in out.all.values():
            line["voice"] = names.get(line["who"], line["who"])
            line["done"] = any((VOICES / v / line["file"]).exists() for v in (line["voice"], "shared"))
        missing += [x for x in out.all.values() if not x["done"]]
        if "--list" in sys.argv:
            continue
        print(f"{w}：共 {len(out.all)} 句，还差 {sum(not x['done'] for x in out.all.values())} 句")
        for who in sorted({x["who"] for x in out.all.values()}, key=lambda x: (x != "host", x)):
            mine = [x for x in out.all.values() if x["who"] == who]
            first = [x for x in mine if x["first"]]
            print(f"  {who:10} 英文 {sum(x['language'] == 'en-US' for x in mine):4}  中文 {sum(x['language'] == 'zh-CN' for x in mine):4}"
                  f"  先录的 {len(first):4}（差 {sum(not x['done'] for x in first)}）")
    if "--list" in sys.argv:
        print(json.dumps(missing, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
