import importlib.util
import json
import shutil
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location("same_save", Path(__file__).with_name("same-save.py"))
same_save = importlib.util.module_from_spec(spec)
spec.loader.exec_module(same_save)


class SameSaveTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.root)
        old = self.root / "old"
        cat = old / "worlds/forest/cat"
        cat.mkdir(parents=True)
        (cat / "art.json").write_text(json.dumps({"fills": {"1": "#fff"}, "painted": ["1", "2"], "log": [], "hasBrush": True, "isAwake": True, "look": 4}))
        (cat / "brush.png").write_bytes(b"png")
        (old / "progress.json").write_text(json.dumps({"unlocked": ["forest", "rainbow"], "guarded": ["forest"]}))
        (old / "language.json").write_text(json.dumps({"cat": {"heard": 3, "trials": [1]}}))
        (old / "worlds/_kid").mkdir()
        (old / "worlds/_kid/look.json").write_text(json.dumps({"hair": "bun"}))
        self.old, self.new = old, self.root / "new"
        shutil.copytree(old, self.new)

    def change(self, path, **values):
        file = self.new / path
        file.write_text(json.dumps({**json.loads(file.read_text()), **values}))

    def wrong(self):
        return same_save.compare(self.old, self.new)[0]

    def test_same_and_more_is_fine(self):
        self.change("worlds/forest/cat/art.json", look=5, painted=["2", "1"], more=1)
        self.change("progress.json", unlocked=["forest", "rainbow", "farm"])
        self.assertEqual(same_save.compare(self.old, self.new), ([], 1))

    def test_the_kid_is_kept(self):
        self.change("worlds/_kid/look.json", hair="long")
        self.assertEqual(self.wrong(), ["worlds/_kid/look.json 变了"])
        (self.new / "worlds/_kid/look.json").unlink()
        self.assertEqual(self.wrong(), ["worlds/_kid/look.json 没了"])

    def test_lost_things_are_found(self):
        self.change("worlds/forest/cat/art.json", fills={}, isAwake=False)
        (self.new / "worlds/forest/cat/brush.png").unlink()
        self.change("progress.json", unlocked=["forest"])
        self.change("language.json", cat={"heard": 0, "trials": []})
        self.assertEqual(len(self.wrong()), 5)
        shutil.rmtree(self.new / "worlds")
        self.assertTrue(any("画没了" in line for line in self.wrong()))

    def test_only_the_broken_things_may_go(self):
        words = {"cat": {"heard": 3, "trials": [1]}, "dog": {"heard": 1, "trials": []}}
        (self.old / "language.json").write_text(json.dumps(words))
        broken = same_save.damage(self.new)
        self.assertEqual(broken, ("cat", "worlds/forest/cat"))
        (self.old / "broken.json").write_text(json.dumps(broken))
        wrong = lambda: same_save.compare_broken(self.old, self.new)[0]
        # 刚弄坏、App 还没补：线算没了
        self.assertIn("worlds/forest/cat：hasBrush 变了", wrong())
        (self.new / "worlds/forest/cat/art.json").write_text(json.dumps({"fills": {}, "hasBrush": True, "isAwake": True}))
        (self.new / "language.json").write_text(json.dumps({"dog": words["dog"]}))
        self.assertEqual(wrong(), [])
        (self.new / "language.json").write_text("{}")
        self.assertEqual(wrong(), ["词 dog 的记录少了"])


if __name__ == "__main__":
    unittest.main()
