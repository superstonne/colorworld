"""安装包里带哪些录音：shared/core 的 Check 已经写好一份会念到的单子，这里再添上小玩法里会说的。

小玩法的句子从 ios/tools/voice-lines.py 拿，和当初录音用的是同一份，不用再写一遍。
用法：python3 android/tools/voices.py voices.txt [heard.txt]
heard.txt 是 Check 把小玩法真的玩一遍时听到的，有不在单子里的就报错。
"""
import importlib.util
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("voice_lines", ROOT / "ios/tools/voice-lines.py")
tool = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tool)

listed = Path(sys.argv[1])
known = {line for line in listed.read_text(encoding="utf-8").splitlines() if line}
out = tool.Lines()
for file in sorted((ROOT / "ios/ColorWorld/Resources/worlds").glob("*/world.json")):
    pack = json.loads(file.read_text(encoding="utf-8"))
    for play in (tool.spring, tool.parade, tool.doing, tool.tent, tool.welcome, tool.patrol, tool.feast, tool.tale, tool.tidy, tool.toys, tool.movie, tool.coming):
        play(pack, out)
new = {f"{one['language']}|{'slow' if one['slow'] else 'normal'}|{one['text']}" for one in out.all.values()}
voices = ROOT / "ios/ColorWorld/Resources/voices/shared"


def has(line: str) -> bool:
    language, pace, text = line.split("|", 2)
    return (voices / f"{tool.number(text, language, pace == 'slow')}.m4a").exists()


missing = sorted(line for line in new if not has(line))
print(f"小玩法 {len(new)} 句，没录过的 {len(missing)} 句")
for line in missing[:20]:
    print("  没录过：" + line)
listed.write_text("\n".join(sorted(known | new)) + "\n", encoding="utf-8")

if len(sys.argv) > 2:
    heard = {line for line in Path(sys.argv[2]).read_text(encoding="utf-8").splitlines() if line}
    lost = sorted(line for line in heard - known - new)
    for line in lost:
        print(f"错  玩的时候念了单子里没有的（{'录过' if has(line) else '没录过'}）：{line}")
    print(f"玩的时候听到 {len(heard)} 句，单子里没有的 {len(lost)} 句")
