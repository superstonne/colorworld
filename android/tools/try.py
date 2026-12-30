"""在模拟器里真的用手指画一遍兔子：填色、画笔、魔法笔、撤销、橡皮、画好了，再关掉重开看画还在不在。
用法：python3 try.py <adb> <截图文件夹> <截图前缀> <兔子在世界里的 x> <y>"""
import io
import json
import pathlib
import re
import subprocess
import sys
import time

from PIL import Image

adb, out, name, x, y = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
APP = "com.colorworld.app"


def sh(*words):
    return subprocess.run([adb, *words], capture_output=True, timeout=120).stdout


def log():
    return sh("logcat", "-d", "-s", "ColorWorld").decode(errors="replace")


def wait(text, count=1, most=150):
    for _ in range(most // 3):
        if log().count(text) >= count:
            return
        time.sleep(3)
    sys.exit(f"没等到：{text}\n{log()[-3000:]}")


def shot(what):
    time.sleep(4)
    (out / f"{name}-{what}.png").write_bytes(sh("exec-out", "screencap", "-p"))


def tap(px, py):
    sh("shell", "input", "tap", str(int(px)), str(int(py)))
    time.sleep(1.5)


def spots():
    """按钮都把自己的位置记在日志里，手机和平板摆法不一样也找得到。"""
    return {m[0]: tuple(map(int, m[1:])) for m in re.findall(r"画板 (\S+) (-?\d+) (-?\d+) (\d+) (\d+)", log())}


def start():
    sh("shell", "am", "force-stop", APP)
    sh("logcat", "-c")
    sh("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity", "--ez", "vulkan", "true")
    wait("第一帧")
    time.sleep(45)


def saved():
    text = sh("shell", "run-as", APP, "cat", "files/worlds/forest/rabbit/art.json").decode(errors="replace")
    return json.loads(text)


def ink(px, py):
    """笔迹层上这一点有没有颜色。"""
    data = sh("exec-out", "run-as", APP, "cat", "files/worlds/forest/rabbit/brush.png")
    return Image.open(io.BytesIO(data)).convert("RGBA").getpixel((px * 2, py * 2))


start()
tap(x, y)
wait("画板 画纸")
time.sleep(5)
key = spots()
cx, cy, w, h = key["画纸"]


def at(px, py):
    return cx - w / 2 + px * w / 800, cy - h / 2 + py * h / 600


def press(what):
    tap(*key[what][:2])


def drag(a, b):
    p, q = at(*a), at(*b)
    sh("shell", "input", "swipe", *(str(int(v)) for v in (*p, *q)), "700")
    time.sleep(1.5)


shot("board-blank")
press("黄"); tap(*at(387, 230))  # 脸
press("粉"); tap(*at(446, 111))  # 右耳朵
tap(*at(60, 60))  # 点在兔子外面，什么也不该变
press("蓝"); press("画笔"); drag((390, 440), (700, 300))  # 从肚子画到外面，只该留在肚子里
press("红"); press("魔法笔"); shot("board-magic"); press("爱心笔"); drag((290, 60), (325, 180))  # 左耳朵
press("绿"); press("蜡笔"); drag((290, 420), (290, 470))  # 左手
press("紫"); press("填色"); tap(*at(387, 545))  # 脚
shot("board-drawn")
time.sleep(2)
before = saved()
press("撤销")
time.sleep(2)
after = saved()
assert len(before["log"]) == 6 and len(after["log"]) == 5, (len(before["log"]), len(after["log"]))
assert sorted(after["fills"].values()) == ["#ff8fa3", "#ffd60a"], after["fills"]
assert after["hasBrush"] and [s["tool"] for s in after["log"]] == ["fill", "fill", "pen", "magic", "crayon"], after["log"]
assert ink(420, 427) == (10, 132, 255, 255), ink(420, 427)  # 肚子里有
for spot in ((520, 383), (620, 338), (680, 309)):  # 手上、兔子外面都不许有
    assert ink(*spot)[3] == 0, (spot, ink(*spot))
press("橡皮"); drag((390, 420), (390, 470))  # 擦掉肚子上的一段
shot("board-erased")
assert ink(392, 439)[3] == 0, "橡皮没擦掉"
press("画好了")
wait("涂好 rabbit")
time.sleep(60)
shot("alive")
assert saved()["isAwake"]

start()
wait("涂好 rabbit")
time.sleep(45)
shot("again")
tap(x, y)
wait("画板 画纸")
shot("board-again")
again = saved()
assert len(again["log"]) == 6 and again["isAwake"], again
print("画了一遍，关掉重开都还在")
