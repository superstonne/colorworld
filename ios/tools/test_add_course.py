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

    def test_relay_address(self) -> None:
        for good in ("https://relay.example.com", " https://relay.example.com/ "):
            self.assertEqual(tool.relay({"address": good}), {"address": "https://relay.example.com"})
        for bad in (None, "", "relay.example.com", "http://relay.example.com", "https://a:b@relay.example.com", "https://relay.example.com/x"):
            self.assertRaises(ValueError, tool.relay, {"address": bad})

    def test_relay_code(self) -> None:
        place = "https://relay.example.com"
        self.assertEqual(tool.relay({"address": place, "code": " abcd-ef23 "}), {"address": place, "code": "ABCDEF23"})
        for bad in ("", "ABC", "ABCDEF234", "ABCDEF2!", None):
            self.assertRaises(ValueError, tool.relay, {"address": place, "code": bad})

    def test_only_these_files_are_added(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            old, new = Path(folder) / "old.ipa", Path(folder) / "new.ipa"
            with zipfile.ZipFile(old, "w") as z:
                info = zipfile.ZipInfo("Payload/X.app/X")
                info.external_attr = 0o100755 << 16
                z.writestr(info, b"\x00app")
            place = {"address": "https://relay.example.com"}
            tool.add(old, {"course.json": {"a": 30}, "relay.json": place}, new)
            with zipfile.ZipFile(new) as z:
                self.assertEqual(set(z.namelist()), {"Payload/X.app/X", "Payload/X.app/course.json", "Payload/X.app/relay.json"})
                self.assertEqual((z.read("Payload/X.app/X"), z.getinfo("Payload/X.app/X").external_attr), (b"\x00app", 0o100755 << 16))
                self.assertEqual(json.loads(z.read("Payload/X.app/course.json")), {"a": 30})
                self.assertEqual(json.loads(z.read("Payload/X.app/relay.json")), place)
            self.assertRaises(ValueError, tool.add, old, {}, old)
            # 拿我们家的包做给别人家的：课程和配对码都不留
            guest = Path(folder) / "guest.ipa"
            tool.add(new, {}, guest)
            with zipfile.ZipFile(guest) as z:
                self.assertEqual(z.namelist(), ["Payload/X.app/X"])


if __name__ == "__main__":
    unittest.main()
