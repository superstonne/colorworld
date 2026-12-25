"""voice-lines.py 的测试。运行：python -m unittest discover -s ios/tools -p "test_*.py" """
import importlib.util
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


if __name__ == "__main__":
    unittest.main()
