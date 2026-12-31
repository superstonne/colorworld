"""每样东西的剪影竖着占最长一边的几成，写进 android/app/src/main/assets/tall.json。

放电影、说话时她的画鼓成立体的站在台上，规则要先知道它有多高。线稿改了、加了世界就再跑一次：python android/tools/tall.py
"""
import json
import zlib
from pathlib import Path

import numpy

ROOT = Path(__file__).resolve().parents[2]
WORLDS = ROOT / "ios/ColorWorld/Resources/worlds"
out = {}
for file in sorted(WORLDS.glob("*/world.json")):
    for one in json.loads(file.read_text(encoding="utf-8"))["elements"]:
        folder = file.parent / one["sheet"]
        inside = json.loads((folder / "sheet.json").read_text(encoding="utf-8"))["inside"]
        labels = numpy.frombuffer(zlib.decompress((folder / "labels.bin").read_bytes(), -15), "<u2").reshape(1200, 1600)
        rows, columns = numpy.nonzero(numpy.isin(labels, inside))
        high, wide = int(numpy.ptp(rows)) + 1, int(numpy.ptp(columns)) + 1
        out[f"{file.parent.name}/{one['id']}"] = round(high / max(high, wide), 3)
(ROOT / "android/app/src/main/assets/tall.json").write_text(json.dumps(out, indent=0, sort_keys=True), encoding="utf-8", newline="\n")
print(len(out), "样")
