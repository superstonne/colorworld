"""检查工具自己的测试：把彩虹王国复制成第三个世界，一样一样弄坏，看报不报得出来。
运行：python -m unittest discover -s ios/tools -p "test_*.py"
"""
from __future__ import annotations

import importlib.util
import json
import re
import shutil
import tempfile
import unittest
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
REPO = TOOLS.parents[1]


def tool(name: str):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), TOOLS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


checker, maker = tool("check-world"), tool("new-world")
try:
    mouths = tool("mouths")
except ImportError:      # 机器上没装 numpy、Pillow：只跳过嘴型那几条，别的照查
    mouths = None


@unittest.skipIf(mouths is None, "没有 numpy")
class Mouths(unittest.TestCase):
    """下巴的动作：头尾接得上，不超出张到最大和抿住。"""

    def test_talking_starts_and_ends_at_rest(self) -> None:
        curve = mouths.talk_curve(69)
        self.assertEqual((len(curve), curve[0], curve[-1]), (69, 0, 0))
        self.assertGreater(max(curve), 0.95)
        self.assertLess(min(curve), -0.4)
        self.assertTrue(all(-1 <= v <= 1 for v in curve))

    def test_a_bite_opens_wide_then_grinds_both_ways(self) -> None:
        bites = mouths.chew_curve()
        self.assertEqual(bites[0], (1, 0))
        self.assertLess(min(up for up, _ in bites), -0.9)
        self.assertGreater(max(side for _, side in bites), 0.9)
        self.assertLess(min(side for _, side in bites), -0.9)

    def test_laughing_and_dozing(self) -> None:
        self.assertEqual((mouths.laugh(0), mouths.laugh(0.5), mouths.laugh(1)), (0, 1, 0))
        self.assertTrue(all(-1 <= mouths.doze(x / 10) <= -0.5 for x in range(11)))


class NewWorld(unittest.TestCase):
    def setUp(self) -> None:
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        # 只拿头两个世界，第三个在下面造；以后真的世界再多也不影响
        for name in ("forest", "rainbow"):
            shutil.copytree(REPO / "content" / "worlds" / name, self.root / "content" / "worlds" / name, ignore=shutil.ignore_patterns("blender"))
            shutil.copytree(REPO / "ios" / "ColorWorld" / "Resources" / "worlds" / name, self.root / "ios" / "ColorWorld" / "Resources" / "worlds" / name)
        shutil.copy2(REPO / "content" / "types.json", self.root / "content" / "types.json")
        shutil.copytree(REPO / "ios" / "ColorWorld" / "Resources" / "ui", self.root / "ios" / "ColorWorld" / "Resources" / "ui")
        shutil.copy2(REPO / "ios" / "ColorWorld" / "Resources" / "universe.json", self.root / "ios" / "ColorWorld" / "Resources" / "universe.json")
        # 真的先后以后还会换，这里固定成第 1、第 2
        for level, name in enumerate(("forest", "rainbow"), 1):
            for file in (self.root / "content" / "worlds" / name / "world.src.json", self.root / "ios" / "ColorWorld" / "Resources" / "worlds" / name / "world.json"):
                self.edit(file, lambda d, level=level: d.update(level=level))
        self.home = self.root / "content" / "worlds" / "third"
        self.pack = self.root / "ios" / "ColorWorld" / "Resources" / "worlds" / "third"
        shutil.copytree(self.root / "content" / "worlds" / "rainbow", self.home)
        shutil.copytree(self.pack.with_name("rainbow"), self.pack)
        for file in (self.home / "world.src.json", self.pack / "world.json"):
            self.edit(file, lambda d: d.update(id="third", level=3))

    def edit(self, file: Path, change) -> None:
        data = json.loads(file.read_text(encoding="utf-8"))
        change(data)
        file.write_text(json.dumps(data, ensure_ascii=False), encoding="utf-8")

    def world(self, change) -> None: self.edit(self.pack / "world.json", change)
    def source(self, change) -> None: self.edit(self.home / "world.src.json", change)

    def element(self, eid: str, **values) -> None:
        self.world(lambda d: next(e for e in d["elements"] if e["id"] == eid).update(values))

    def finds(self, *wanted: str, only: str | None = "third") -> None:
        count, text = checker.check(self.root, only)
        self.assertGreater(count, 0, "弄坏了却没查出来")
        errors = "\n".join(x for x in text.splitlines() if x.startswith("  错"))
        for one in wanted:
            self.assertIn(one, errors)

    def test_a_promised_mouth_must_be_in_the_model(self) -> None:
        def change(d):
            unicorn, bird = (next(e for e in d["elements"] if e["id"] == i) for i in ("unicorn", "bird_big"))
            del unicorn["anims"]["talk"]
            bird["anims"]["talk"] = [338, 406]
        self.world(change)
        self.finds("说话人 unicorn：写了 jaw", "bird_big：有说话的动作")

    def test_third_world_needs_no_code(self):
        count, text = checker.check(self.root)
        self.assertEqual(count, 0, text)

    def test_missing_files(self):
        (self.pack / "actors" / "unicorn.usdz").unlink()
        (self.pack / "elements" / "gate" / "labels.bin").unlink()
        (self.pack / "elements" / "sky" / "base.png").unlink()
        (self.pack / "elements" / "sun" / "lines.png").write_bytes(b"x")
        self.finds("unicorn：缺少模型 actors/unicorn.usdz", "gate：涂色纸缺少 labels.bin", "sky：没涂时用模型自己的样子", "sun：lines.png 要是")

    def test_missing_scene(self):
        (self.pack / "scene.usdz").write_bytes(b"not a model")
        self.finds("scene.usdz 读不出来")

    def test_model_does_not_match(self):
        self.element("gate", entity="el_nothing")
        self.element("unicorn", home=[50, 0, 50], anims={"idle": [1, 69]})
        self.world(lambda d: d["gems"][0].update(entity="gem_lost", color="gold"))
        self.finds("gate：scene.usdz 里没有 el_nothing", "unicorn：家不在能走的地方", "unicorn：动作 move 没有帧段",
                   "宝石 gem_lost：scene.usdz 里没有它", "宝石 gem_lost：color 写的 'gold' 不认识")

    def test_broken_sheet(self):
        self.edit(self.pack / "elements" / "gate" / "sheet.json", lambda d: d.update(inside=[999]))
        self.finds("gate：第 999 块只有 0 像素")

    def test_words(self):
        def change(d):
            d["elements"]["unicorn"].update(word="A Unicorn!")
            d["elements"]["rabbit"].pop("word")
            d["elements"]["bird_small"].pop("size")
            d["elements"]["sun"].pop("name")
            d["heroes"].append("dragon")
        self.source(change)
        self.finds("unicorn：word 写的 'A Unicorn!'", "rabbit：没有英文", "bird_big：写了 big", "sun：缺少 name", "heroes 里的 dragon 不在 elements 里")

    def test_animals(self):
        def change(d):
            d["elements"]["unicorn"].update(can=["run", "sing"], cannot=["run"])
            d["elements"]["bird_big"].update(cannot=["swim"], body=[{"word": "wing", "name": "翅膀", "zh": "两只", "count": 2, "regions": [99]}])
        self.source(change)
        self.element("bird_big", body=[{"word": "wing", "name": "翅膀", "zh": "两只", "count": 2, "regions": [99]}])
        self.finds("unicorn：can 里的 'sing'", "又写 can 又写 cannot", "bird_big：写了 cannot 也要写 can", "zh 要包含 '翅膀'", "bird_big：body 里的第 99 块不在涂色纸上")

    def test_lesson(self):
        def change(d):
            d["lesson"].update(rungs=["word", "size", "trio", "verb"], prompts=["Find it."], door={"opens": "always", "asks": "gems", "questions": 10})
        self.source(change)
        self.finds("'verb' 不认识", "教 trio 之前要先教 pair", "每句都要有一个 {}", "door 要写 opens", "内容包里的 lesson 是旧的")

    def test_numbers_and_places(self):
        def good(d):
            d["elements"]["garden1"].update(count=3, where={"on": "gate"})
            d["elements"]["garden2"].update(count=2, where={"under": "gate"})
            d["lesson"]["rungs"] += ["number", "place"]
        self.source(good)
        self.world(lambda d: d.update(lesson=json.loads((self.home / "world.src.json").read_text(encoding="utf-8"))["lesson"]))
        self.element("garden1", count=3, where={"on": "gate"})
        self.element("garden2", count=2, where={"under": "gate"})
        count, text = checker.check(self.root, "third")
        self.assertEqual(count, 0, text)

        def bad(d):
            d["elements"]["garden1"].update(count=12, where={"beside": "gate"})
            d["elements"]["garden2"].update(where={"on": "nothing"})
            d["elements"]["unicorn"].update(count=2)
        self.source(bad)
        self.finds("garden1：count 写的 12", "garden1：where 要写成", "garden2：where 里的 'nothing'", "unicorn：会动的不能写",
                   "要教 place，可是没有能问的")

    def test_shop(self):
        shop = {"counter": [0, 2], "fit": [0.5, 2], "guests": ["unicorn"]}
        self.source(lambda d: d.update(shop=shop))
        self.finds("内容包里的 shop 是旧的", "能穿的（wear）至少要两种")

        def bad(d):
            d["shop"] = {"counter": [90, 90], "fit": [0, 2], "guests": ["nobody"]}
            d["elements"]["garden1"].update(wear="nose", lost=[{"how": "under", "by": "nothing", "at": [0, 0, 0]}])
            d["elements"]["garden2"].update(lost={"how": "beside"})
            d["elements"]["unicorn"].update(wear="head")
        self.source(bad)
        self.world(lambda d: d.update(shop={"counter": [90, 90], "fit": [0, 2], "guests": ["nobody"]}))
        self.finds("garden1：wear 写的 'nose'", "garden1：lost 里的 'nothing'", "garden2：lost 要写成", "unicorn：会动的不能写 wear", "'nobody'", "shop 的 counter")

    def test_garden(self):
        prop = {"parts": ["E 800 600 300 300"], "colors": ["#7ccb5a"]}
        garden = {"beds": [[90, 90], [0, 2]], "plot": [-1, 1, 1, 3], "basket": [0, 2], "guest": [90, 90], "crops": ["carrot"], "sprout": prop, "crate": dict(prop, colors=[])}
        self.source(lambda d: d.update(garden=garden))
        self.finds("内容包里的 garden 是旧的", "有的不在 plot 里", "crops 至少要两样", "garden 的 crate 每块")
        self.world(lambda d: d.update(garden=garden))
        self.finds("garden 的 guest", "garden 的 beds [90, 90]")

    def test_spring(self):
        self.source(lambda d: d.update(spring={"by": "nothing", "top": [0, 1, 0], "pool": 0.05, "low": 2, "guest": [90, 90]}))
        self.finds("内容包里的 spring 是旧的", "'nothing' 没有这个元素", "pool 要大于 0.1")
        self.world(lambda d: d.update(spring={"guest": [90, 90]}))
        self.finds("spring 的 [90, 90]")

    def test_mirror(self):
        def edit(d):
            d["mirror"] = {"at": [0, 0], "guest": [90, 90], "size": 1, "prop": {"parts": ["M0 0Z"], "colors": []}}
            d["elements"]["rabbit"]["body"] = [{"word": "nose", "name": "鼻子", "zh": "一个鼻子", "regions": [], "spots": [[900, 1, 20]]}, {"word": "eye", "name": "眼睛", "zh": "一只眼睛", "regions": []}]
        self.source(edit)
        self.finds("内容包里的 mirror 是旧的", "parts 和 colors 要一样多", "nose 的 spots", "regions 是空的就要写 spots")
        self.world(lambda d: d.update(mirror={"guest": [90, 90]}))
        self.finds("mirror 的 [90, 90]")

    def test_parade(self):
        self.source(lambda d: d.update(parade={"at": [0, 0], "guest": [0, 0], "size": 1, "prop": {"parts": [], "colors": []}, "way": [[0, 0]]}))
        self.finds("内容包里的 parade 是旧的", "parade 的 prop", "way 至少两处")
        self.world(lambda d: d.update(parade={"way": [[90, 90], [0, 0]]}))
        self.finds("parade 的 [90, 90]")

    def test_doing(self):
        self.source(lambda d: d.update(doing={"spots": [{"by": "nothing", "act": "swim", "from": [0, 0]}, {"by": "tree1", "act": "swim", "from": [0]}, {"by": "tree2", "act": "run", "from": [0, 0]}]}))
        self.finds("内容包里的 doing 是旧的", "'swim' 写了 2 次", "'nothing' 要是不会动的", "游泳要写 at 和 loop", "from 写 [x, z]", "跑和走要写 way")
        self.world(lambda d: d.update(doing={"spots": [{"by": "tree1", "from": [90, 90]}]}))
        self.finds("tree1 [90, 90]")

    def test_tent(self):
        self.source(lambda d: d.update(tent={"by": "tree1", "door": [0, 0, 0], "size": [1, 1], "front": [0, 1], "line": [[0, 0]]}))
        self.finds("内容包里的 tent 是旧的", "tent 要写成")
        self.world(lambda d: d.update(tent={"front": [90, 90], "line": []}))
        self.finds("tent [90, 90]")

    def test_welcome(self):
        self.source(lambda d: d.update(welcome={"by": "nothing", "at": [0, 0], "greeter": [0, 0], "party": [[0, 0]] * 3, "gifts": [{"by": "tree1", "prop": {"parts": ["M0 0Z"], "colors": []}}]}))
        self.finds("内容包里的 welcome 是旧的", "'nothing' 没有这个元素", "parts 和 colors 要一样多")
        self.world(lambda d: d.update(welcome={"at": [90, 90]}))
        self.finds("welcome [90, 90]")

    def test_patrol(self):
        self.source(lambda d: d.update(patrol={"by": "nothing", "stops": [[0, 1, 2]]}))
        self.finds("内容包里的 patrol 是旧的", "'nothing' 没有这个元素")

    def test_feast(self):
        self.source(lambda d: d.update(feast={"by": "nothing", "seats": [[0, 0]], "plates": ["tree1"], "fruits": [{"word": "apple", "colors": ["#ffffff"]}, {"word": "stone"}]}))
        self.finds("内容包里的 feast 是旧的", "'nothing' 没有这个元素", "至少 3 样", "'stone' 不在 wishes.json 里", "块数一样多")

    def test_plot(self):
        self.source(lambda d: d.update(tale={"by": "tree1", "who": "rabbit", "plot": {"cast": {"tree1": [0]}, "needs": ["nobody"], "shots": [
            {"en": "Hi!", "who": "rabbit", "act": {"tree1": "fly"}, "tap": ["thing"]}, {"thing": {"food": "stone", "at": [0, 0]}}]}}))
        self.finds("内容包里的 tale 是旧的", "cast 里没有 'rabbit'", "'tree1' 要是会动的", "[x, z]", "'nobody' 没有这个元素",
                   "en、zh、key 要一起写", "不会做 'fly'", "台上还没有东西", "'stone' 要在 wishes.json", "at [x, 高, z] 或者 on")

    def test_tale(self):
        self.source(lambda d: d.update(tale={"by": "nothing", "who": "tree1", "cheer": {"hide": [0, 0], "front": [0, 0], "friends": [], "likes": "stone"}}))
        self.finds("内容包里的 tale 是旧的", "'nothing' 没有这个元素", "friends 至少一处", "'stone' 要在 feast")

    def test_tidy(self):
        self.source(lambda d: d.update(tidy={"by": "nothing", "things": ["tree1"], "spots": [{"how": "near", "by": "tree1", "at": [0, 0, 0]}], "homes": [{"how": "in", "by": "tree1", "at": []}]}))
        self.finds("内容包里的 tidy 是旧的", "'nothing' 没有这个元素", "spots 至少 4 处", "homes 每处至少写 3 个")

    def test_toys(self):
        self.source(lambda d: d.update(toys={"things": ["tree1", "nothing"], "show": {"by": "tree1", "spots": [[0]], "mine": [0, 0]}}))
        self.finds("内容包里的 toys 是旧的", "'nothing' 没有这个元素", "站的地方写 [x, z]")

    def test_movie(self):
        self.source(lambda d: d.update(movie={"by": "nothing", "forget": "tree1", "who": "rabbit", "at": [0, 0, 0], "seats": [[0, 0]]}))
        self.finds("内容包里的 movie 是旧的", "'nothing' 没有这个元素")

    def test_lesson_needs_gems(self):
        self.world(lambda d: d.update(gems=[]))
        self.finds("lesson 要用魔法宝石，可是没有 gems")

    def test_pack_is_older_than_the_words(self):
        self.source(lambda d: d["elements"]["unicorn"].update(word="horse"))
        self.finds("内容包里的名字、词或类型是旧的（unicorn）")

    def test_unknown_type(self):
        """以前 starfish 会被当成天上的星星；现在认不出就要写明。"""
        self.assertIsNone(checker.type_of("starship", {}, self.types()))
        self.assertEqual(checker.type_of("starfish1", {}, self.types()), "starfish")
        self.assertEqual(checker.type_of("starfish", {"type": "thing"}, self.types()), "thing")
        self.source(lambda d: d["elements"]["gate"].update(type="gatee"))
        self.finds("gate：不知道是哪一类")

    def test_two_skies_or_none(self):
        self.world(lambda d: next(e for e in d["elements"] if e["id"] == "sky").pop("place"))
        self.finds("要正好有一个天空")

    def test_stories(self):
        (self.home / "stories.json").write_text(json.dumps({"hello": {"cast": ["unicorn", "gate", "dragon"]}, "dance": {}, "water": {}}), encoding="utf-8")
        shutil.copy2(self.home / "stories.json", self.pack / "stories.json")
        self.finds("小故事 hello：gate 不是会动的角色", "小故事 hello：没有 dragon", "小故事 dance：App 还不会演", "小故事 water：缺少 spark")

    def test_cast(self):
        def change(d):
            d["roles"].pop("unicorn")
            d["roles"]["dragon"] = d["roles"]["rabbit"]
            d["roles"]["rabbit"] = {"face": [0.5, 0.4], "mouth": [0.5, 0.5, 0.1, 0.1], "voice": {"pitch": 9, "rate": 0.4}}
            d["roles"]["bird_big"]["mouth"] = [0.9, 0.9, 0.1, 0.1]
            d["roles"]["bird_small"]["voice"] = d["roles"]["bird_big"]["voice"]
        self.edit(self.pack / "cast.json", change)
        self.finds("说话人 unicorn：cast.json 里没有它", "说话人 dragon：没有这个会动的角色", "说话人 rabbit：face 要是", "说话人 rabbit：voice 要有",
                   "说话人 bird_big：嘴在脸的外面", "说话人 bird_small：声音和 bird_big 一模一样", "内容包里的 cast.json 是旧的：运行 python ios/tools/build-world.py third --cast")
        (self.pack / "cast.json").unlink()
        self.finds("缺少 内容包的 cast.json")

    def test_order_and_universe(self):
        for level, wanted in ((2, "都是第 2 个世界"), (5, "没有第 3 个"), (99, "universe.json 里没有这座岛")):
            for file in (self.home / "world.src.json", self.pack / "world.json"):
                self.edit(file, lambda d: d.update(level=level))
            self.finds(wanted)
        (self.root / "ios" / "ColorWorld" / "Resources" / "ui" / "island-farm.png").unlink()
        self.finds("座岛缺少图片 Resources/ui/island-farm.png")

    def test_broken_json_says_where(self):
        (self.home / "world.src.json").write_text('{"id": "third",\n "name": }', encoding="utf-8")
        self.finds("world.src.json 写坏了", "line 2")

    def test_template(self):
        maker.create(self.root, "farm", "欢乐农场", "Happy Farm")
        src = json.loads((self.root / "content" / "worlds" / "farm" / "world.src.json").read_text(encoding="utf-8"))
        self.assertEqual((src["id"], src["name"], src["level"]), ("farm", "欢乐农场", 4))
        self.assertRaises(ValueError, maker.create, self.root, "farm", "x", "x")
        self.assertRaises(ValueError, maker.create, self.root, "Big Farm", "x", "x")
        self.finds("还没有内容包", "缺少 heroes", only="farm")
        count, text = checker.check(self.root)
        self.assertEqual(count, 0, "还在做的世界不拦着别的世界编译")
        self.assertIn("farm：还没打包", text)

    def types(self) -> dict:
        return json.loads((self.root / "content" / "types.json").read_text(encoding="utf-8"))["types"]


class SameRules(unittest.TestCase):
    """两边各写了一份的，不能走样。"""

    def test_type_rule_matches_the_builder(self):
        def body(name: str) -> str:
            text = (TOOLS / name).read_text(encoding="utf-8")
            code = re.search(r"def type_of\(.*?\n\n\n", text, re.S).group()
            return re.sub(r'""".*?"""', "", code, flags=re.S)
        self.assertEqual(body("check-world.py"), body("build-world.py"))

    def test_known_words_match_the_app(self):
        def app(path: str) -> str: return (REPO / "ios" / "ColorWorld" / path).read_text(encoding="utf-8")
        ladder = app("Language/Ladder.swift")
        def table(name: str) -> dict[str, str]:
            return dict(re.findall(r'"(\w+)": "([^"]+)"', re.search(rf"static let {name} = \[(.*?)\]", ladder).group(1)))
        self.assertEqual(checker.SIZES, table("opposites"))
        self.assertEqual(set(checker.SIZES), set(table("sizeNames")))
        self.assertEqual(checker.SHAPES, set(table("shapeNames")))
        self.assertEqual(checker.COLORS, set(re.findall(r'en: "(\w+)"', app("Paint/Palette.swift"))))
        rungs = re.search(r"enum Rung: .*?var title", ladder, re.S).group()
        self.assertEqual(list(checker.RUNGS), re.findall(r"^        case (\w+)$", rungs, re.M))
        self.assertEqual(checker.WHERE, tuple(re.findall(r'"(\w+)"', re.search(r"static let places = \[(.*?)\]", app("Language/Count.swift")).group(1))))
        quest = app("Language/Quest.swift")
        for known, name in ((checker.OPENS, "Opens"), (checker.ASKS, "Asks")):
            self.assertEqual(known, set(re.findall(r"case (\w+)", re.search(rf"enum {name}: .*?\n    }}", quest, re.S).group())))
        places = re.search(r"enum Place: String, Decodable \{ case (.*?) \}", app("World/WorldPack.swift")).group(1)
        self.assertEqual(checker.PLACES, set(places.split(", ")))
        kinds = re.search(r"enum Kind: String, CaseIterable \{ case (.*?) \}", app("World/StoryPlan.swift")).group(1)
        self.assertEqual(checker.STORIES, set(kinds.split(", ")))
        moves = re.search(r"switch motion \{(.*?)default:", app("World/World3D.swift"), re.S).group(1)
        self.assertEqual(checker.MOTIONS, set(re.findall(r'"(\w+)"', " ".join(re.findall(r'case (".*"):', moves)))) | {"none"})


if __name__ == "__main__":
    unittest.main()
