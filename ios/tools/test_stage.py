"""舞台玩法的规矩：不让孩子干等。运行：python -m unittest discover -s ios/tools -p "test_*.py" """
import re
import unittest
from pathlib import Path

APP = Path(__file__).resolve().parent.parent / "ColorWorld"
# 非走到不可的：去做一件事、凑过去吃、骑上去。等的时候照样有人应声
FREE = {"DoingPlay.swift", "DrawPlay.swift"}


def stages() -> dict[str, str]:
    """用 StageShow 演的玩法，去掉注释。"""
    out = {}
    for path in APP.rglob("*.swift"):
        text = path.read_text(encoding="utf-8")
        if path.name != "StageShow.swift" and "StageShow(" in text:
            out[path.name] = re.sub(r"//.*", "", text)
    return out


def calls(text: str, name: str) -> list[str]:
    """每一处 name( 到配对的右括号。"""
    found = []
    for m in re.finditer(re.escape(name) + r"\(", text):
        depth, i = 1, m.end()
        while depth:
            depth += {"(": 1, ")": -1}.get(text[i], 0)
            i += 1
        found.append(text[m.start():i])
    return found


class Stage(unittest.TestCase):
    def test_every_walk_has_an_end(self):
        """走太久的要停下来接着演：每个 .go 都写 within。"""
        plays = stages()
        self.assertGreater(len(plays), 8)
        for name, text in plays.items():
            if name not in FREE:
                for one in calls(text, ".go"):
                    self.assertIn("within:", one, f"{name}：{one}")

    def test_everyone_can_be_borrowed(self):
        """请谁来只看 canCome：自己在演小故事的也请得动，不会点了没反应。"""
        for name, text in stages().items():
            self.assertFalse("canPlay(" in text, name)


if __name__ == "__main__":
    unittest.main()
