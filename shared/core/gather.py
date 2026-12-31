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
# 这几个管小动物怎么过日子，用到一点 RealityKit；安卓那边有替身（Sources/RealityKit），所以也能原样抄
STAGE = {"World/Actor.swift", "World/Aisle.swift", "World/Role.swift", "World/Stories.swift", "Island/IslandWalker.swift", "Days/DayBedtime.swift", "Talk/TalkMoves.swift"}

# 小玩法：玩的规则和画面都原样抄，要的 App、世界、喷漆这些在 Port/Games.swift、Port/Stage.swift 里有替身
GAMES = {"World/StageShow.swift", "World/Thing.swift"} | {f"{d}/{n}.swift" for d, names in {
    "Doing": "DoingPlay DoingScene Outing", "Feast": "FeastPlay FeastScene", "Movie": "MoviePlay MovieScene", "Parade": "ParadePlay ParadeScene",
    "Patrol": "PatrolPlay PatrolScene", "Spring": "SpringPlay SpringScene", "Tale": "PlotShow SkillShow TalePlay TaleScene", "Tent": "Hiding TentPlay",
    "Tidy": "TidyPlay TidyScene", "Toys": "ToysPlay ToysScene", "Welcome": "WelcomePlay WelcomeScene",
    "Talk/Buddy": "Buddy BuddyPace BuddyStore BuddyNotice BuddyLearned",
    "Mirror": "MirrorPlay MirrorScene", "Draw": "DrawPlay DrawScene DrawnToy Riding"}.items() for n in names.split()}
STAGE |= GAMES


def ported(body):
    """小玩法那几个文件：界面留在苹果那边；等几秒、现在几点都问世界自己的钟（Port/Stage.swift 的 Beat）。"""
    body = re.sub(r"^(?:private )?struct \w+: View \{\n.*?^\}\n", "", body, flags=re.S | re.M)
    body = re.sub(r"^struct DrawnInk \{\n.*?^\}\n", "", body, flags=re.S | re.M)      # 读画布的两处，Port/Drawing.swift 里另有一份
    body = re.sub(r"^    /// 每一块里都是些什么颜色的点。\n    private static func dots\(.*?^    \}\n", "", body, flags=re.S | re.M)
    body = body.replace("import SwiftUI\n", "import Foundation\n").replace("import UIKit\n", "import Foundation\n")
    body = body.replace("import AVFoundation\n", "")
    if "import Foundation\n" not in body:
        body = "import Foundation\n" + body
    body = re.sub(r"(?<!@MainActor)\n(    )((?:private )?final class \w+)", r"\n\1@MainActor \2", body)      # 苹果那边 Entity 的规矩松一点
    # 小伙伴聊天：今天是哪天、隔了多久再来，要问真的钟；存档本来就在 App 自己的文件夹里，不进系统备份
    body = re.sub(r"(BuddyWire\.day|LanguageBook\.dayNumber)\(Date\(\)\)", r"\1(Date.now)", body)
    body = body.replace("ended = Date()", "ended = Date.now").replace("Date().timeIntervalSince(ended)", "Date.now.timeIntervalSince(ended)")
    body = body.replace("[.atomic, .completeFileProtection]", ".atomic")
    body = re.sub(r"\n        var stay = URLResourceValues\(\)\n.*?setResourceValues\(stay\)", "", body, flags=re.S).replace("guard var file, let data", "guard let file, let data")
    body = re.sub(r"^struct BuddyPace\b", "@MainActor struct BuddyPace", body, flags=re.M)      # 它问的是世界自己的钟
    for old, new in {
        "可以到系统「设置 → 通用 → 键盘」里打开「启用听写」，加上中文和英语键盘，连着 Wi-Fi 等它下载好再试。": "把话变成字要在这台设备里做，它的内存太小了（要 3 GB 以上）。",
        "「设置 → App → ColorWorld」": "「设置 → 应用 → ColorWorld」",
    }.items():
        assert "struct BuddyWire" in body or "func setOn(_ on: Bool)" not in body or old in body, old
        body = body.replace(old, new)
    return body.replace("Task.sleep(", "Beat.sleep(").replace(": Date = Date()", ": Date = Beat.clock()").replace("Date()", "Beat.now()")


text = {f: f.read_text(encoding="utf-8") for f in IOS.rglob("*.swift")}
for f in text:
    if f.relative_to(IOS).as_posix() in GAMES:
        text[f] = ported(text[f])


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

keep = {f for f, t in text.items() if imports(t) <= SHARED or f.relative_to(IOS).as_posix() in STAGE}
total = len(keep)
dropped = {}
own = set().union(*(set(re.findall(DECL, strip(f.read_text(encoding="utf-8")))) for f in PORT.glob("*.swift")))
while True:
    have = set().union(*(top[f] for f in keep)) | own
    away = set().union(*(top[f] for f in text if f not in keep)) - have
    # 3D 世界的替身（Port/Acting.swift）只有动作和小故事要问的几样，别的文件用到它还是不能共用
    bad = {f: sorted(used[f] & (away if f.relative_to(IOS).as_posix() in STAGE else away | {"World3D"}) - inner[f]) for f in keep}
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
    # UIKit 只用来问「减弱动态效果」，Port.swift 里有；留着这行，规则里 canImport(UIKit) 的几段会以为在苹果上
    to.write_text(text[f].replace("import UIKit\n", "import Foundation\n").replace("import RealityKit\nimport simd\n", "import Foundation\nimport RealityKit\nimport simd\n"), encoding="utf-8", newline="\n")

for f in PORT.glob("*.swift"):
    shutil.copy(f, OUT / f.name)

print(f"不碰界面的 {total} 个，能独立共用的 {len(keep)} 个，共 {sum(text[f].count(chr(10)) for f in keep)} 行")
for f, need in sorted(dropped.items()):
    print(f"  还不能共用：{f.relative_to(IOS).as_posix()}，要用到 {'、'.join(need)}")
lost = {f.relative_to(IOS).as_posix() for f in dropped} & STAGE
assert not lost, f"这几个一定要能共用：{lost}"
