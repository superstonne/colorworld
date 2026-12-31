"""量顺不顺：每秒画几张、最慢的一张隔了多久。先进森林（全涂好），再转岛、画画、换世界。
用法：python pace.py <adb>（模拟器或真机要开着，装好了 App）"""
import re
import subprocess
import sys
import threading
import time

adb = sys.argv[1]
APP = "com.colorworld.app"


def sh(*words):
    return subprocess.run([adb, "shell", *words], capture_output=True, timeout=120).stdout.decode(errors="replace")


def log():
    return subprocess.run([adb, "logcat", "-d", "-s", "ColorWorld"], capture_output=True).stdout.decode(errors="replace")


def wait(text, count=1):
    for _ in range(300):
        if log().count(text) >= count:
            return
        time.sleep(0.2)
    sys.exit("没等到：" + text)


def layer(is3d):
    names = [l.strip() for l in sh("dumpsys", "SurfaceFlinger", "--list").splitlines() if APP in l]
    if is3d:
        return next(n for n in names if n.startswith("SurfaceView") and "BLAST" in n)
    return [n for n in names if re.match(rf"(\w+ )?{APP}/{APP}\.MainActivity#", n)][-1]


def measure(what, act, is3d, seconds=6):
    """边做 act 边记每一张真正显示出来的时间。"""
    name = layer(is3d)
    sh("dumpsys", "SurfaceFlinger", "--latency-clear", f"'{name}'")
    seen, holes = set(), 0
    hand = threading.Thread(target=act)
    hand.start()
    end = time.time() + seconds
    while time.time() < end or hand.is_alive():
        rows = [l.split() for l in sh("dumpsys", "SurfaceFlinger", "--latency", f"'{name}'").splitlines()[1:]]
        new = {int(r[1]) for r in rows if len(r) == 3 and 0 < int(r[1]) < 2**62}
        # 系统只记最近 128 张：和上回一张都接不上，中间就漏看了，不能算卡
        if seen and new and not seen & new:
            holes += 1
        seen |= new
        time.sleep(0.4)
    times = sorted(seen)
    gaps = sorted((b - a) / 1e6 for a, b in zip(times, times[1:]))
    if not is3d:
        gaps = [g for g in gaps if g < 300]  # 手停着时画板不用重画，不算
    if len(gaps) < 10:
        return print(f"{what}：只看到 {len(gaps)} 张")
    if holes:
        print(f"（下面这项有 {holes} 处没接上，最慢一张不可信）")
    print(f"{what}：每秒 {1000 * len(gaps) / sum(gaps):.0f} 张，最慢一张隔 {gaps[-1]:.0f} 毫秒，"
          f"100 张里最慢的那张 {gaps[int(len(gaps) * 0.99)]:.0f} 毫秒，超过 34 毫秒的有 {sum(g > 34 for g in gaps)}/{len(gaps)} 张")


def swipe(*at, ms):
    sh("input", "swipe", *(str(int(v)) for v in at), str(ms))


width, height = sorted(map(int, re.findall(r"(\d+)x(\d+)", sh("wm", "size"))[-1]), reverse=True)


def spin():
    for _ in range(3):
        swipe(width * 0.7, height * 0.8, width * 0.35, height * 0.8, ms=900)
        swipe(width * 0.35, height * 0.8, width * 0.7, height * 0.8, ms=900)


sh("am", "force-stop", APP)
subprocess.run([adb, "logcat", "-c"])
print(re.search(r"TotalTime: (\d+)", sh("am", "start", "-W", "-n", f"{APP}/.MainActivity", "--es", "world", "forest", "--ez", "painted", "true"))[0])
wait("装好了")
time.sleep(3)
measure("森林，全涂好，小动物在走", lambda: time.sleep(5), True)
measure("转小岛", spin, True)

# 换世界：从宇宙点另一座岛，到它装好
def keys():
    return {m[0]: tuple(map(int, m[1:])) for m in re.findall(r"按钮 (\S+) (-?\d+) (-?\d+) \d+ \d+", log())}


def board_strokes():
    x, y = keys()["画纸"]
    for k in range(5):
        swipe(x - height * 0.3, y - height * 0.2 + k * 40, x + height * 0.3, y + height * 0.1 + k * 20, ms=700)


for n, world in enumerate(("castle", "ocean", "park"), 2):
    sh("input", "tap", *map(str, keys()["回到宇宙"]))
    wait(f"按钮 岛:{world}", n - 1)
    time.sleep(1.5)
    before = time.time()
    sh("input", "tap", *map(str, keys()[f"岛:{world}"]))
    wait("装好了", n)
    print(f"换到 {world}：从点小岛到能玩 {time.time() - before:.1f} 秒（里面有 0.4 秒是故意等的）")
    time.sleep(2)

sh("input", "swipe", str(width // 2), str(height // 2), str(width // 2), str(height // 2), "1300")  # 长按打开画板
wait("按钮 画纸")
time.sleep(1)
sh("input", "tap", *map(str, keys()["画笔"]))
measure("画画（画笔）", board_strokes, False)
sh("input", "tap", *map(str, keys()["蜡笔"]))
measure("画画（蜡笔）", board_strokes, False)
