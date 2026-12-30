"""把不碰苹果界面的 Swift 规则抄进 Sources/Core，编成安卓能用的库。

规则现在还住在 ios/ColorWorld 里（没合并的分支太多，先不搬家），
所以每次编译前抄一份；抄来的不进仓库，要改就改 ios 里的那份。
"""
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "ios" / "ColorWorld"
OUT = Path(__file__).resolve().parent / "Sources" / "Core"
PORT = Path(__file__).resolve().parent / "Port"  # 安卓自己给的那几样，和 Core 编在一起
SHARED = {"Foundation", "simd"}

text = {f: f.read_text(encoding="utf-8") for f in IOS.rglob("*.swift")}


def imports(body):
    body = re.sub(r"#if canImport\(UIKit\).*?#endif", "", body, flags=re.S)
    return set(re.findall(r"^(?:@\w+ )?import (?:\w+ )?(\w+)", body, re.M))


def strip(body):
    """去掉注释、字符串和只给苹果编的那几段，免得里面的词被当成类型。"""
    body = re.sub(r"#if canImport\(UIKit\).*?#endif", "", body, flags=re.S)
    body = re.sub(r"/\*.*?\*/", " ", body, flags=re.S)
    body = re.sub(r"//[^\n]*", " ", body)
    return re.sub(r'"(?:\\.|[^"\\\n])*"', '""', body)


DECL = r"\b(?:struct|class|enum|protocol|actor|typealias)\s+([A-Z]\w*)"
top = {f: set(re.findall(r"^(?:[\w@()]+ )*?(?:struct|class|enum|protocol|actor|typealias)\s+([A-Z]\w*)", strip(t), re.M))
       for f, t in text.items()}
inner = {f: set(re.findall(DECL, strip(t))) for f, t in text.items()}
used = {f: set(re.findall(r"(?<![.\w])[A-Z]\w*", strip(t))) for f, t in text.items()}

keep = {f for f, t in text.items() if imports(t) <= SHARED}
total = len(keep)
dropped = {}
ported = set().union(*(set(re.findall(DECL, strip(f.read_text(encoding="utf-8")))) for f in PORT.glob("*.swift")))
while True:
    have = set().union(*(top[f] for f in keep)) | ported
    away = set().union(*(top[f] for f in text if f not in keep)) - have
    bad = {f: sorted(used[f] & away - inner[f]) for f in keep}
    bad = {f: need for f, need in bad.items() if need}
    if not bad:
        break
    dropped.update(bad)
    keep -= set(bad)

shutil.rmtree(OUT, ignore_errors=True)
OUT.mkdir(parents=True)
for f in keep:
    to = OUT / f.relative_to(IOS)
    to.parent.mkdir(parents=True, exist_ok=True)
    to.write_text(text[f], encoding="utf-8", newline="\n")

for f in PORT.glob("*.swift"):
    shutil.copy(f, OUT / f.name)

print(f"不碰界面的 {total} 个，能独立共用的 {len(keep)} 个，共 {sum(text[f].count(chr(10)) for f in keep)} 行")
for f, need in sorted(dropped.items()):
    print(f"  还不能共用：{f.relative_to(IOS).as_posix()}，要用到 {'、'.join(need)}")
