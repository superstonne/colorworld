"""对照表放得进安装包，别的一个字节不变。里面的数字是编的。"""
import importlib.util
import json
import tempfile
import unittest
import zipfile
from pathlib import Path

spec = importlib.util.spec_from_file_location("add_course", Path(__file__).with_name("add-course.py"))
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)


class AddCourse(unittest.TestCase):
    names = {"a": "甲", "b": "乙"}

    def test_names_become_ids(self) -> None:
        self.assertEqual(tool.starts({"worlds": {"乙": [40, 41], "甲": [30, 32]}}, self.names), {"a": 30, "b": 40})
        for worlds in ({"甲": [30, 32]}, {"甲": [30, 32], "乙": [40, 41], "丙": [50, 50]}, {"甲": [40, 41], "乙": [30, 32]}):
            self.assertRaises(ValueError, tool.starts, {"worlds": worlds}, self.names)

    def test_every_world_has_a_name(self) -> None:
        self.assertEqual(len(tool.names()), len(set(tool.names().values())))
        self.assertGreaterEqual(len(tool.names()), 9)

    def test_only_one_file_is_added(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            old, new = Path(folder) / "old.ipa", Path(folder) / "new.ipa"
            with zipfile.ZipFile(old, "w") as z:
                info = zipfile.ZipInfo("Payload/X.app/X")
                info.external_attr = 0o100755 << 16
                z.writestr(info, b"\x00app")
            tool.add(old, {"a": 30}, new)
            with zipfile.ZipFile(new) as z:
                self.assertEqual(set(z.namelist()), {"Payload/X.app/X", "Payload/X.app/course.json"})
                self.assertEqual((z.read("Payload/X.app/X"), z.getinfo("Payload/X.app/X").external_attr), (b"\x00app", 0o100755 << 16))
                self.assertEqual(json.loads(z.read("Payload/X.app/course.json")), {"a": 30})
            self.assertRaises(ValueError, tool.add, old, {}, old)


if __name__ == "__main__":
    unittest.main()
