"""voice-lines.py 的测试。运行：python -m unittest discover -s ios/tools -p "test_*.py" """
import importlib.util
import re
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("voice_lines", Path(__file__).with_name("voice-lines.py"))
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


class VoiceLines(unittest.TestCase):
    def test_number(self):
        # RecordedSpeechTests.swift 里是同样两个数
        self.assertEqual(tool.number("Find the rabbit.", "en-US"), "8de3249b1f78963e")
        self.assertEqual(tool.number("rabbit", "en-US", slow=True), "8db77b2a32cd5cfd")

    def test_says_it_like_the_app(self):
        self.assertEqual(tool.describe("rabbit"), "Rabbit!")
        self.assertEqual(tool.describe("rabbit", "pink"), "A pink rabbit!")
        self.assertEqual(tool.describe("bird", "orange", "big"), "A big orange bird!")
        self.assertEqual(tool.article("apple"), "an apple")
        self.assertEqual(tool.article("unicorn"), "a unicorn")
        self.assertEqual(tool.article("blue milk"), "some blue milk")
        self.assertEqual(tool.thats("grass"), "That's grass!")
        self.assertEqual(tool.article("sky"), "the sky")

    def test_palette_is_read_from_the_app(self):
        colors = tool.palette()
        self.assertEqual(len(colors), 42)
        self.assertIn(("粉色", "pink"), colors)
        self.assertIn(("肤色", None), colors)

    def test_world_lines(self):
        out = tool.Lines()
        tool.world("forest", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("host", "Where is the cat?"), ("host", "Yes! The cat!"), ("host", "That's an apple!"), ("rabbit", "I want an orange!"),
                     ("host", "兔子想吃苹果！"), ("host", "小猫想变成蓝色！")]:
            self.assertIn(want, texts)
        self.assertNotIn(("fish", "Surprise me!"), texts)

    def test_animal_lines(self):
        out = tool.Lines()
        tool.world("forest", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("host", "It's a bird!"), ("host", "Can it fly?"), ("host", "Can the fish fly?"), ("host", "No! It can swim!"), ("host", "Can the dog walk?"),
                     ("host", "It can fly. What is it?"), ("cat", "It can fly. What is it?"), ("host", "It has two ears."), ("host", "Two blue ears!"),
                     ("host", "两只蓝色的耳朵！"), ("host", "It has two feet."), ("host", "An orange tail!"), ("host", "Ooh, what colour is it? It's blue!"),
                     ("host", "Let's color the rabbit!")]:
            self.assertIn(want, texts)
        for never in ("Can the fish jump?", "It can swim. What is it?", "It has one tail."):
            self.assertNotIn(("host", never), texts)

    def test_shop_lines(self):
        out = tool.Lines()
        tool.world("seaside", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("mother", "A red hat, please!"), ("doctor", "Two blue shoes, please!"), ("host", "Yes! Two blue shoes!"), ("host", "我想要两只蓝色的鞋子！"),
                     ("host", "我想要红色的帽子！"), ("father", "Where is my hat?"), ("teacher", "Where are my shoes?"), ("host", "Yes! They're under the umbrella!"),
                     ("host", "Yes! It's under the tree!"), ("mother", "Thank you!")]:
            self.assertIn(want, texts)

    def test_garden_lines(self):
        out = tool.Lines()
        tool.world("farm", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("host", "They are potatoes!"), ("host", "How many carrots are there?"), ("host", "有几根胡萝卜呀？"), ("host", "Three!"), ("host", "二！"),
                     ("host", "There are five mangoes!"), ("host", "有两个洋葱！"), ("pig", "Two orange carrots, please!"), ("cow", "One lemon, please!"),
                     ("host", "That's an orange carrot!"), ("horse", "Ooh, sour!")]:
            self.assertIn(want, texts)
        self.assertNotIn(("duck", "One lemon, please!"), texts)

    def test_spring_lines(self):
        out = tool.Lines()
        tool.world("rainbow", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("host", "What colour is the unicorn?"), ("host", "It's pink!"), ("rabbit", "Blue, please!"), ("host", "城堡是什么颜色呀？")]:
            self.assertIn(want, texts)

    def test_mirror_lines(self):
        out = tool.Lines()
        tool.world("rainbow", out)
        texts = {x["text"] for x in out.all.values()}
        for want in ["Look! It's a unicorn!", "How many feet does it have?", "It has two pink ears!", "Where's its nose?", "它有几只耳朵呀？"]:
            self.assertIn(want, texts)

    def test_parade_lines(self):
        out = tool.Lines()
        tool.world("rainbow", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("unicorn", "Two blue balloons, please!"), ("rabbit", "One red balloon, please!"), ("host", "That's an orange balloon!")]:
            self.assertIn(want, texts)

    def test_doing_lines(self):
        out = tool.Lines()
        tool.world("park", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in ["What is it doing?", "It's swimming!", "It's sleeping. What is it?", "It's a cat!", "It's an elephant!"]:
            self.assertIn(("host", want), texts)

    def test_tent_lines(self):
        out = tool.Lines()
        tool.world("park", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in ["What is it?", "It's brown!", "It has two ears!", "It has a tail!", "That's a dog!", "It's a dog!", "Three!"]:
            self.assertIn(("host", want), texts)

    def test_welcome_lines(self):
        out = tool.Lines()
        tool.world("castle", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("princess", "How are you?"), ("dragon", "I'm sad!"), ("knight", "Hello! I'm a knight!"), ("host", "Let's dance!")]:
            self.assertIn(want, texts)

    def test_patrol_lines(self):
        out = tool.Lines()
        tool.world("ocean", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in ("Where is the shark?", "Here is the turtle!", "It's an octopus!", "It's dancing!", "It's sleeping. What is it?"):
            self.assertIn(("host", want), texts)

    def test_feast_lines(self):
        out = tool.Lines()
        tool.world("castle", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("host", "It's a pear!"), ("host", "They are grapes!"), ("host", "They are strawberries! Yummy!"), ("knight", "Yummy! Thank you!")]:
            self.assertIn(want, texts)

    def test_tale_lines(self):
        for world, wants in (("ocean", [("turtle_small", "Where is my mommy?"), ("turtle_big", "I'm here!"), ("whale", "I'm a whale!")]),
                             ("castle", [("dragon", "I like strawberries!"), ("host", "Where is the dragon?")])):
            out = tool.Lines()
            tool.world(world, out)
            texts = {(x["who"], x["text"]) for x in out.all.values()}
            for want in wants:
                self.assertIn(want, texts)

    def test_tidy_lines(self):
        out = tool.Lines()
        tool.world("ocean", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("octopus", "Where is the pencil?"), ("octopus", "Put it in the bag, please!"), ("host", "It's under the chair!"), ("host", "It's a ruler!")]:
            self.assertIn(want, texts)

    def test_toys_lines(self):
        out = tool.Lines()
        tool.world("toyroom", out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("robot", "I have a car!"), ("doll", "Four pencils, please!"), ("host", "Who has the ball?"), ("teddy_bear", "I don't have a toy.")]:
            self.assertIn(want, texts)

    def test_pants_are_always_many(self):
        self.assertEqual(tool.describe("pants", "red"), "Red pants!")
        self.assertEqual(tool.thats("shorts"), "Those are shorts!")
        self.assertEqual(tool.it_is("blocks"), "They're blocks")
        self.assertEqual(tool.it_is("balloon", True), "They're balloons")

    def test_one_and_many_agree(self):
        """单复数、不可数的词，每个世界的每一句都查。"""
        many = "|".join(sorted({tool.plural(w) for w in ("shoe", "sock", "shell", "balloon", "apple", "bean", "carrot")} | tool.PAIRS))
        bad = re.compile("|".join([
            rf"\b(That's|It's|This is) (a |an )?(two|three|four|five|{many})\b",
            r"\b(That's|It's) some\b",
            rf"\b(Where|colou?r) is (the|my) (\w+ )?({many})\b",
            rf"\b[Aa]n? (\w+ )?({many})\b",
            r"\b[Aa] ([aeio]|um)", r"\b[Aa]n ([^aeiou]|uni)",
            r"\bOne \w+s\b",
        ]))
        for want in ["That's two shoes!", "It's some corn.", "Where is the red pants?", "It's a apple!"]:
            self.assertTrue(bad.search(want), want)
        for path in sorted((tool.APP / "Resources" / "worlds").glob("*/world.json")):
            out = tool.Lines()
            tool.world(path.parent.name, out)
            wrong = sorted({x["text"] for x in out.all.values() if x["language"] == "en-US" and bad.search(x["text"])})
            self.assertEqual(wrong, [], path.parent.name)
        self.assertEqual(tool.plural("pants"), "pants")
        self.assertEqual(tool.plural("t-shirt"), "t-shirts")
        self.assertEqual(tool.measures()["t-shirt"], "件")

    def test_daily_lines(self):
        self.assertEqual(set(tool.day_lines()), {"arrives", "grows", "thanks", "planted", "sleepy", "night"})
        both = tool.Lines()
        tool.shared(both)
        tool.world("forest", both)
        texts = {(x["who"], x["text"]) for x in both.all.values()}
        for want in [("host", "Look! What's this?"), ("host", "晚安！"), ("host", "A red flower!"), ("host", "红色的小花"),
                     ("owl", "Hello! I'm an owl!"), ("host", "这是猫头鹰，它说你好！"), ("fish", "I'm sleepy!"), ("host", "小鱼困了！"),
                     ("rabbit", "You gave me a red apple!"), ("rabbit", "An apple!"), ("host", "兔子记得你昨天给它画了红色的苹果！"),
                     ("fish", "You painted me blue!"), ("host", "小鱼记得你上次把它涂成了蓝色！")]:
            self.assertIn(want, texts)
        self.assertNotIn(("fish", "A surprise!"), texts)

    def test_kid_lines(self):
        out = tool.Lines()
        tool.shared(out)
        texts = {(x["who"], x["text"]) for x in out.all.values()}
        for want in [("kid", "Hello! Color me!"), ("kid", "Jump! Jump!"), ("kid", "Sit down!"), ("kid", "Go to the tree!"),
                     ("host", "Say: Go to the tree!"), ("host", "Pigtails!"), ("host", "裙子"), ("host", "坐下")]:
            self.assertIn(want, texts)
        self.assertNotIn(("kid", "Fly!"), texts)

    def test_island_lines_match_what_the_app_says(self):
        """小岛（IslandWish.swift）：a / an、单复数、还差几个，都和 App 说的一样。"""
        out = tool.Lines()
        tool.island(out)
        said = {x["text"] for x in out.all.values()}
        for text in ("I want an orange fence, please!", "One more tree, please!", "Two more trees, please!", "Two shells, please!", "Stairs, please!",
                     "I want blue stairs, please!", "Wow, an apple! Thank you!", "Wow, a small orange house!", "兔子说：还要一棵树！", "兔子说：哇，蓝色的门！谢谢你！"):
            self.assertIn(text, said)
        self.assertFalse([t for t in said if "{" in t or " a stairs" in t or "a orange" in t or "one more trees" in t.lower()])


if __name__ == "__main__":
    unittest.main()
