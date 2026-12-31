"""在模拟器里真的用手指玩一遍：没开的岛点不进去；进森林画兔子（填色、画笔、魔法笔、撤销、橡皮、画好了），涂天空，
关掉重开看画还在不在，答两个小任务，走一遍守护者的门打开下一个世界，实现小动物的三个愿望，喂小动物、点空地叫它过来、进家长中心、休息一下，看四个小故事，看傍晚和晚上、小动物睡觉，画四件每天的惊喜，最后九个世界逐个涂满颜色截图。
用法：python3 try.py <adb> <截图文件夹> <截图前缀>；ONLY=wish 只玩许愿，ONLY=more 只玩喂食到休息那几样，ONLY=story 只看小故事，ONLY=night 只看晚上，ONLY=gift 只玩每天的惊喜，ONLY=talk 只玩开口说和教小熊，ONLY=wear 只玩穿衣服，ONLY=farm 只种菜，ONLY=island 只玩我的小岛，ONLY=game 只玩小玩法，ONLY=chat 只聊天"""
import io
import json
import os
import pathlib
import re
import subprocess
import sys
import time

from PIL import Image

# 云端没有真显卡，要多等，也只能用 Vulkan。本机：FAST=1，默认用 OpenGL，和多数真机一样
FAST = "FAST" in os.environ
VULKAN = os.environ.get("VULKAN", "false" if FAST else "true")

adb, out, name = sys.argv[1], pathlib.Path(sys.argv[2]), sys.argv[3]
APP = "com.colorworld.app"


def sh(*words):
    return subprocess.run([adb, *words], capture_output=True, timeout=120).stdout


def rest(seconds):
    time.sleep(seconds * 0.2 if FAST and seconds > 3 else min(seconds, 1.5) if FAST else seconds)


def log():
    return sh("logcat", "-d", "-s", "ColorWorld").decode(errors="replace")


def wait(text, count=1, most=150):
    for _ in range(most // 3):
        if log().count(text) >= count:
            return
        rest(3)
    sys.exit(f"没等到：{text}\n{log()[-3000:]}")


def shot(what):
    rest(4)
    (out / f"{name}-{what}.png").write_bytes(sh("exec-out", "screencap", "-p"))


def tap(px, py):
    sh("shell", "input", "tap", str(int(px)), str(int(py)))
    rest(1.5)


def spots():
    """按钮都把自己的位置记在日志里，手机和平板摆法不一样也找得到。"""
    return {m[0]: tuple(map(int, m[1:])) for m in re.findall(r"按钮 (\S+) (-?\d+) (-?\d+) (\d+) (\d+)", log())}


def tap_rabbit(until, count=1):
    """它会走，还会被别的挡住：看它现在在哪就点哪，点着了（until 出现 count 次）为止。"""
    for _ in range(25):
        at = re.findall(r"在 rabbit (-?\d+) (-?\d+)", log())
        if at:
            tap(*map(int, at[-1]))
        rest(1.5)
        if log().count(until) >= count:
            return
    sys.exit(f"点不着兔子，没等到：{until}\n{log()[-3000:]}")


LUSH = os.environ.get("LUSH", "middle")  # low 是小内存机器的画法


def start(*words):
    sh("shell", "am", "force-stop", APP)
    sh("logcat", "-c")
    sh("shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity", "--ez", "vulkan", VULKAN, "--ez", "tell", "true", "--es", "lush", LUSH, *words)


def ready(count=1):
    """世界装好了，再等它把画都贴完、画出来。"""
    wait("装好了", count, 240)
    rest(15)


def saved():
    text = sh("shell", "run-as", APP, "cat", "files/worlds/forest/rabbit/art.json").decode(errors="replace")
    return json.loads(text)


def ink(px, py):
    """笔迹层上这一点有没有颜色。"""
    data = sh("exec-out", "run-as", APP, "cat", "files/worlds/forest/rabbit/brush.png")
    return Image.open(io.BytesIO(data)).convert("RGBA").getpixel((px * 2, py * 2))


def wishing():
    """小动物许愿：一样想吃的、换个颜色、一个惊喜。点泡泡去画，乌云送来，它跑过去吃掉。"""
    for kind in ("food", "color", "surprise"):
        start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "wish", "true")
        ready()
        wait("许愿 ")
        wait("按钮 去画")
        who, what, word = re.findall(r"许愿 (\S+) (\S+) ?(\S*)", log())[-1]
        assert what == kind, (what, kind)
        shot(f"wish-{kind}")
        tap(*spots()["去画"][:2])
        wait("打开画板 ")
        wait("按钮 画纸")
        rest(3)
        key = spots()
        x, y, w, h = key["画纸"]
        tap(*key["红"][:2])
        if kind != "surprise":
            tap(x, y)
        if kind != "color":
            if kind == "food":
                tap(*key["画笔"][:2])
            for (ax, ay), (bx, by) in [((-0.15, -0.1), (0.15, 0.15)), ((0.15, -0.15), (-0.15, 0.15)), ((-0.2, 0), (0.2, 0.02))]:
                sh("shell", "input", "swipe", *(str(int(v)) for v in (x + ax * w, y + ay * h, x + bx * w, y + by * h)), "500")
                rest(1)
            if kind == "surprise":
                tap(*key["蓝"][:2])
                sh("shell", "input", "swipe", *(str(int(v)) for v in (x - 0.1 * w, y + 0.2 * h, x + 0.12 * w, y + 0.22 * h)), "500")
        shot(f"wish-{kind}-board")
        tap(*key["画好了"][:2])
        if kind != "color":
            wait("送吃的")
            if FAST:
                time.sleep(2.4)
            (out / f"{name}-wish-{kind}-cloud.png").write_bytes(sh("exec-out", "screencap", "-p"))
            wait("咬一口")
            (out / f"{name}-wish-{kind}-eat.png").write_bytes(sh("exec-out", "screencap", "-p"))
            wait("咬一口", 4)
        wait("Thank you!")
        shot(f"wish-{kind}-thanks")
    print("三个愿望都实现了")


def more():
    """喂食、点空地、家长中心、休息。"""
    start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "feed", "true")
    ready()
    wait("按钮 吃的:")
    wait("出题 ")
    rest(6)
    shot("feed")
    asked = re.findall(r"出题 (.*)", log())[-1]
    plates = {k[3:]: v for k, v in spots().items() if k.startswith("吃的:")}
    right = next(f for f in plates if re.search(rf"\b{f}\b", asked))
    wrong = next((f for f in plates if f != right), None)
    assert asked.startswith("I want"), asked  # 第一次总是它自己说想吃什么
    x, y = map(int, re.findall(r"在 rabbit (-?\d+) (-?\d+)", log())[-1])
    # 拖一样别的给兔子：照样高兴，再说一遍要什么
    sh("shell", "input", "swipe", *(str(v) for v in (*plates[wrong][:2], x, y)), "900")
    wait("喂给 ")
    wait("for me! Yummy!")
    wait("出题 " + asked, 2)
    rest(3)
    tap(*plates[right][:2])
    wait("答对了")
    shot("feed-right")
    wait("收起小任务")
    start("--es", "world", "forest", "--ez", "painted", "true")  # 重新进来
    ready()
    high = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).height
    for k in range(60):  # 哪里是草地：从下面中间往两边找
        if log().count("许愿 ") > log().count("收起小任务"):  # 正许着愿，等它自己走开
            rest(3)
            time.sleep(1)
            continue
        px, py = width * (0.5 + 0.06 * (k % 7 - 3)), high * (0.62 + 0.04 * (k % 5))
        pen = spots().get("涂它")  # 点到石头这些会冒小画笔，别接着点到它
        if pen and max(abs(px - pen[0]), abs(py - pen[1])) < pen[2]:
            continue
        tap(px, py)
        rest(1)
        if "叫过来" in log():
            break
        if "打开画板" in log():
            sys.exit("点空地开了画板")
    wait("叫过来")
    if FAST:
        time.sleep(0.3)
    shot("call")
    hold = lambda what: sh("shell", "input", "swipe", *(str(v) for v in spots()[what][:2] * 2), "2600")
    tap(*spots()["家长"][:2])  # 点一下不该进去
    rest(2)
    assert "家长中心" not in log(), "点一下就进了家长中心"
    hold("家长")
    wait("家长中心 ")
    rest(3)
    shot("parent")
    for k in range(6):
        sh("shell", "input", "swipe", str(width // 2), str(int(high * 0.85)), str(width // 2), str(int(high * 0.2)), "300")
        rest(1)
    shot("parent-end")
    sh("shell", "input", "keyevent", "BACK")
    rest(3)
    shot("parent-closed")
    start("--es", "world", "forest", "--ez", "rest", "true")
    ready()
    wait("休息")
    wait("按钮 接着玩")
    rest(3)
    if FAST:
        time.sleep(4)
    shot("rest")
    hold("接着玩")
    wait("接着玩", 2)
    rest(4)
    print("喂食、点空地、家长中心、休息都走了一遍")


def stories():
    """动物小故事：打盹、玩水、问好、过桥，每个演一遍，中间截几张。"""
    start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "story", "true")
    ready()
    for k in range(1, 5):
        wait("小故事 ", k)
        kind = re.findall(r"小故事 (\w+)", log())[-1]
        n = 0
        while log().count("小故事散场") < k:
            n += 1
            if n > 90:
                sys.exit(f"小故事 {kind} 三分钟还没散场")
            if n % 5 == 0 and n <= 30:
                shot(f"story-{kind}-{n // 5}")
            time.sleep(2)
        print("小故事演完：" + kind)
    print("四个小故事都演完了")


def night():
    """白天黑夜：傍晚、夜里各看两个世界，再看小动物一只只睡着，点一下会醒。"""
    for world in ("forest", "castle", "rainbow"):
        for hour, what in ((12, "noon"), (18.2, "dusk"), (22, "night")):
            start("--es", "world", world, "--ez", "painted", "true", "--ef", "dayHour", str(hour))
            ready()
            shot(f"{what}-{world}")
    start("--es", "world", "forest", "--ef", "dayHour", "22")  # 没涂过的样子
    ready()
    shot("night-blank")
    start("--es", "world", "forest", "--ez", "painted", "true", "--ei", "preview", "2")
    ready()
    wait("说 I'm sleepy!")
    wait("说 Good night!", most=400)
    shot("asleep")
    tap_rabbit("点到 rabbit")
    shot("woken")
    print("傍晚、晚上、睡觉都看了一遍")


def put(path, text):
    """往 App 自己的文件夹里放一个小文件，当作以前留下的。"""
    folder = path.rsplit("/", 1)[0]
    subprocess.run([adb, "shell", f"run-as {APP} sh -c 'mkdir -p {folder} && cat > {path}'"], input=text.encode(), timeout=60, check=True)


def gifts():
    """每天的惊喜：小动物想起昨天的画，门口来蛋、小花、客人、信，都画一遍；再进来都还在，第二天花长大。"""
    yesterday = time.time() - 978307200 - 86400
    sh("shell", "am", "force-stop", APP)
    put("files/worlds/forest/rabbit/art.json", json.dumps({"isAwake": True, "mainColor": "#ff3b30", "updated": yesterday, "hasBrush": False,
                                                            "fills": {str(k): "#ff3b30" for k in range(2, 12)}, "painted": [], "log": [], "look": 5}))
    for kind in ("egg", "flower", "guest", "letter"):
        start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "gift", "true", "--ei", "giftAfter", "25" if kind == "egg" else "4")
        ready()
        if kind == "egg":
            wait("想起来 rabbit")
            if FAST:
                time.sleep(1)
            (out / f"{name}-gift-think.png").write_bytes(sh("exec-out", "screencap", "-p"))
        wait("小手 gift:")
        rest(5)
        shot(f"gift-{kind}")
        slot = re.findall(r"小手 (gift:\d+)", log())[-1]
        board = f"打开画板 {kind if kind == 'letter' else ''}"
        for _ in range(8): # 镜头正好这时退回去，就点偏了：看它现在在哪再点
            spot = re.findall(rf"在 {slot} (-?\d+) (-?\d+)", log())[-1]
            time.sleep(0.6)
            if re.findall(rf"在 {slot} (-?\d+) (-?\d+)", log())[-1] != spot:
                continue
            tap(*map(int, spot))
            time.sleep(2)
            if board in log():
                break
        wait(board)
        wait("按钮 画纸")
        rest(3)
        key = spots()
        x, y, w, h = key["画纸"]
        tap(*key["蓝"][:2])
        for dx, dy in ((0, 0.02), (0, 0.22), (-0.09, 0.1), (0.09, 0.1), (0, -0.15)):
            tap(x + dx * w, y + dy * h)
        tap(*key["红"][:2])
        tap(*key["画笔"][:2])
        sh("shell", "input", "swipe", *(str(int(v)) for v in (x - 0.12 * w, y + 0.18 * h, x + 0.12 * w, y + 0.14 * h)), "500")
        rest(1)
        shot(f"gift-{kind}-board")
        tap(*key["画好了"][:2])
        wait(f"打开惊喜 {kind}")
        if kind == "letter":
            wait("打开信 ")
            if FAST:
                time.sleep(1.2)
            shot("gift-letter-open")
            tap(width / 2, 60)
        else:
            if FAST:
                time.sleep(3.6 if kind != "flower" else 1.5)
            (out / f"{name}-gift-{kind}-open.png").write_bytes(sh("exec-out", "screencap", "-p"))
            time.sleep(8)
            shot(f"gift-{kind}-home")
    # 花是昨天种的：再进来当着她的面长大
    sh("shell", "am", "force-stop", APP)
    folders = sh("shell", "run-as", APP, "ls", "files/worlds/_days/gifts").decode().split()
    assert len(folders) == 4, folders
    for one in folders:
        gift = json.loads(sh("shell", "run-as", APP, "cat", f"files/worlds/_days/gifts/{one}/gift.json"))
        assert gift.get("opened"), gift
        if gift["kind"] == "flower":
            gift["opened"] = yesterday
            put(f"files/worlds/_days/gifts/{one}/gift.json", json.dumps(gift))
    start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "gift", "true", "--ei", "giftAfter", "40")
    ready()
    wait("说 Look! Your flower is growing!")
    if FAST:
        time.sleep(1)
    shot("gift-grown")
    assert log().count("摆好惊喜") >= 3, "住下来的没有都摆出来"
    print("四件惊喜都画了一遍，花也长大了")


def works():
    """我的创作：翻一遍，惊喜点了念名字，兔子点了就去森林看它；从宇宙里也打得开。"""
    start("--es", "world", "castle")
    ready()
    tap(*spots()["我的创作"][:2])
    wait("按钮 作品:art:")
    rest(4)
    time.sleep(2)
    shot("works")
    shown = {k: v for k, v in spots().items() if k.startswith("作品:")}
    gift = next((k for k in shown if k.startswith("作品:gift:")), None)
    assert gift, f"惊喜没有挂出来：{list(shown)}"
    said = log().count("!")  # 有录音是「说 …!」，没有是「系统读 …!」
    tap(*shown[gift][:2])
    wait("!", said + 1)
    tap(*shown["作品:art:rabbit"][:2])
    wait("去看 forest rabbit")
    rest(2)
    shot("works-visit")
    before = log().count("我的创作 ")
    tap(*spots()["回到宇宙"][:2])
    rest(3)
    time.sleep(2)
    tap(*spots()["我的创作"][:2])
    wait("我的创作 ", before + 2)
    rest(3)
    shot("works-universe")
    sh("shell", "input", "keyevent", "4")
    time.sleep(1.5)
    shot("works-closed")
    print("我的创作翻过了，也去看了兔子")


def talking():
    """开口说和教小熊（没开麦克风）：点泡泡它就做，二选一点一样，包裹等它自己打开，教小熊先点错再点对，中途返回；右下角的按钮。"""
    def play(what):
        start("--es", "world", "forest", "--ez", "painted", "true", "--es", "talk", what)
        wait("开口说 ")
    play("jump")
    wait("按钮 它自己做")
    shot("talk-say")
    tap(*spots()["它自己做"][:2])
    wait("说 Jump! Jump!")
    wait("开口说收场")
    play("call")
    wait("说 Here I am!")
    wait("开口说收场")
    play("choose")
    wait("可以点 -")
    shot("talk-choose")
    one = next(k for k in spots() if k.startswith("选:"))
    tap(*spots()[one][:2])
    wait("! Yummy!")
    wait("开口说收场")
    play("guess")
    wait("可以点 -")
    shot("talk-guess")
    wait("开口说收场")
    play("teach")
    wait("可以点 -")
    wait("按钮 颜料:")
    shot("teach-ask")
    hint = lambda: [k for k in spots() if k.startswith("颜料:")]
    colors = hint()
    asked = re.findall(r"Is it an? (\w+) ", log())
    for color in [f"颜料:{c}" for c in asked[:1]] + colors:  # 先点小熊认错的那个，再挨个点到对为止
        if log().count("答对了"):
            break
        if color in spots():
            tap(*spots()[color][:2])
            rest(5)
    wait("答对了")
    shot("teach-done")
    wait("开口说收场")
    # 平时：右下角两个按钮，点了就来；左上角返回
    start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "offers", "true")
    ready()
    wait("按钮 对小动物说话")
    shot("talk-offers")
    tap(*spots()["对小动物说话"][:2])
    wait("开口说 ")
    rest(2)
    tap(*spots()["回到宇宙"][:2])
    wait("开口说收场")
    assert "岛:" not in log(), "返回应该只收起开口说，不离开世界"
    print("开口说、教小熊都玩了一遍")


def farming():
    """农场岛：点小芽，挑胡萝卜，画好种下去，长出来一个个摘、数；小动物来要，先给错再给对，它吃掉；关掉重开，地里还是原样。"""
    def want(wrong=False):
        slots = re.findall(r"菜地该点 (gift:-?\d+) 别的 (gift:-?\d+)", log())
        return slots[-1][wrong] if slots else "gift:-1"

    def touch(slot):
        at = re.findall(rf"在 {slot} (-?\d+) (-?\d+)", log())
        if at:
            tap(*map(int, at[-1]))
        rest(1)

    def plant(word, first, second):
        for _ in range(12):
            touch("gift:21")  # 第 0 格是篮子，第 1 格是小芽
            rest(2)
            if f"按钮 种子:{word}" in log():
                break
        wait(f"按钮 种子:{word}")
        shot(f"farm-seeds-{word}")
        old = log().count(f"按钮 画纸")
        tap(*spots()[f"种子:{word}"][:2])
        wait("按钮 画纸", old + 1)
        rest(3)
        key = spots()
        x, y, w, h = key["画纸"]
        for color, at in ((first, ((0, 0.1), (0, 0), (0.05, 0.15))), (second, ((0, -0.22), (-0.06, -0.25), (0.06, -0.25)))):
            tap(*key[color][:2])
            for dx, dy in at:
                tap(x + dx * w, y + dy * h)
        tap(*key["红"][:2])
        tap(*key["画笔"][:2])
        sh("shell", "input", "swipe", *(str(int(v)) for v in (x - 0.1 * w, y + 0.08 * h, x + 0.1 * w, y + 0.02 * h)), "500")
        rest(1)
        shot(f"farm-{word}-board")
        tap(*key["画好了"][:2])
        wait(f"种下 {word}")
        wait("说 How many")
        time.sleep(1)
        shot(f"farm-{word}")

    def pick(until):
        for _ in range(40):
            if until in log():
                return
            touch(want())
        sys.exit(f"没等到：{until}\n{log()[-3000:]}")

    start("--es", "world", "farm", "--ez", "painted", "true")
    ready()
    shot("farm-empty")
    plant("carrot", "橙", "绿")
    pick("说 There are ")
    shot("farm-basket")
    wait(", please!")
    time.sleep(2)
    shot("farm-asked")
    pick("说 It's eating!")
    shot("farm-eating")
    rest(9)
    time.sleep(4)
    shot("farm-after")
    start("--es", "world", "farm", "--ez", "painted", "true")
    ready()
    shot("farm-again")
    print("种菜玩了一遍")


def dressing():
    """海边小镇：点挂着的衣服兔子就穿上、衣柜打开，脱下来、换回来，再改一件画好，衣柜里多一版；关掉重开还穿着。"""
    def touch(thing, seconds=None):
        at = re.findall(rf"在 {thing} (-?\d+) (-?\d+)", log())[-1]
        sh("shell", "input", "swipe", *at, *at, str(int(seconds * 1000))) if seconds else tap(*map(int, at))
    def pick(thing, until):
        for _ in range(8):
            touch(thing)
            rest(2)
            if until in log():
                return
        sys.exit(f"点不着 {thing}\n{log()[-3000:]}")
    start("--es", "world", "seaside", "--ez", "painted", "true")
    ready()
    shot("wear-before")
    pick("tshirt", "衣柜 tshirt 1 版")
    wait("rabbit 穿着 tshirt")
    wait("说 I'm wearing", 1)
    shot("wear-tshirt")
    pick("skirt", "衣柜 skirt 1 版")
    wait("rabbit 穿着 tshirt skirt" if "rabbit 穿着 tshirt skirt" in log() else "skirt")
    wait("说 I'm wearing", 2)
    shot("wear-skirt")
    pick("skirt", "按钮 脱下来")
    old = log().count("rabbit 穿着")
    tap(*spots()["脱下来"][:2])
    wait("rabbit 穿着", old + 1)
    shot("wear-off")
    tap(*spots()["版:0"][:2])
    wait("rabbit 穿着", old + 2)
    wait("说 I'm wearing", 3)
    # 改一件：长按打开画板，涂一块，画好了
    time.sleep(5)  # 镜头要先回到原来的地方，衣服在屏幕上才不动了
    for _ in range(6):
        touch("tshirt", 1.4)
        rest(3)
        if "打开画板 tshirt" in log():
            break
    wait("打开画板 tshirt")
    wait("按钮 画纸")
    rest(3)
    key = spots()
    x, y, w, h = key["画纸"]
    tap(*key["蓝"][:2])
    tap(x, y)
    tap(*key["红"][:2])
    tap(*key["画笔"][:2])
    sh("shell", "input", "swipe", *(str(int(v)) for v in (x - 0.12 * w, y + 0.1 * h, x + 0.12 * w, y - 0.06 * h)), "500")
    rest(1)
    old = log().count("rabbit 穿着")
    tap(*key["画好了"][:2])
    wait("rabbit 穿着", old + 1)
    wait("说 I'm wearing", 4)
    shot("wear-new")
    pick("tshirt", "衣柜 tshirt 2 版")
    shot("wear-rack")
    start("--es", "world", "seaside", "--ez", "painted", "true")
    ready()
    wait("rabbit 穿着 ")
    shot("wear-again")
    print("衣服都换了一遍")


def building():
    """我的小岛：从主页点进去，点一下放一块、拖出一排、从托盘拖一扇门上去，敲掉、撤销，看整座岛，画一张花纹拿在手里，小动物来要东西；关掉重开，搭的还在。"""
    def put(px, py, sound="小岛声 island-put"):
        old = log().count(sound)
        tap(px, py)
        for _ in range(8):
            if log().count(sound) > old:
                return True
            time.sleep(0.3)
        return False

    def drag(a, b, ms=700):
        sh("shell", "input", "swipe", *(str(int(v)) for v in (*a, *b)), str(ms))
        time.sleep(0.8)

    start("--ez", "painted", "true")
    wait("按钮 我的小岛")
    time.sleep(3)
    shot("isle-home")
    tap(*spots()["我的小岛"][:2])
    time.sleep(0.5)
    shot("isle-going")
    wait("小岛开了")
    time.sleep(4)
    shot("isle-open")
    w, h = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).size
    done = sum(put(w * x, h * y) for x, y in ((0.4, 0.5), (0.5, 0.5), (0.6, 0.55)))
    print("点了三下，放下", done, "块")
    assert done >= 2, "点空地放不下积木"
    drag((w * 0.35, h * 0.36), (w * 0.66, h * 0.36), 1100)
    shot("isle-row")
    key = spots()
    drag(key["岛:door"][:2], (w * 0.45, h * 0.42), 900)
    shot("isle-door")
    tap(*spots()["岛:roof"][:2])
    put(w * 0.5, h * 0.45)
    shot("isle-roof")
    key = spots()
    tap(*key["岛:拿走"][:2])
    shot("isle-hammer")
    print("敲掉", put(w * 0.5, h * 0.45, "小岛声 island-break"))
    tap(*key["岛:撤销"][:2])
    tap(*spots()["岛:拿走"][:2])
    tap(*spots()["岛:看整座岛"][:2])
    time.sleep(1.5)
    shot("isle-wide")
    tap(*spots()["岛:看整座岛"][:2])
    tap(*spots()["岛:转到另一边看"][:2])
    time.sleep(1.5)
    shot("isle-around")
    tap(*spots()["岛:看看屋里"][:2])
    shot("isle-peek")
    tap(*spots()["岛:看看屋里"][:2])
    # 花纹：点积木那一格，再点「画一张新的」
    tap(*spots()["岛:block"][:2])
    time.sleep(1)
    if "按钮 岛选:" not in log():
        tap(*spots()["岛:block"][:2])
    wait("按钮 岛选:")
    shot("isle-skins")
    last = max((k for k in spots() if k.startswith("岛选:")), key=lambda k: int(k[3:]))
    tap(*spots()[last][:2])
    wait("打开画板 block")
    wait("按钮 画纸")
    rest(3)
    key = spots()
    x, y, pw, ph = key["画纸"]
    tap(*key["红"][:2])
    tap(x, y)
    tap(*key["黄"][:2])
    tap(*key["画笔"][:2])
    sh("shell", "input", "swipe", *(str(int(v)) for v in (x - 0.12 * pw, y + 0.1 * ph, x + 0.12 * pw, y - 0.06 * ph)), "500")
    shot("isle-board")
    tap(*key["画好了"][:2])
    wait("小岛说 A ")
    time.sleep(1)
    shot("isle-painted")
    print("用新花纹放", put(w * 0.55, h * 0.7))
    shot("isle-new")
    tap(*spots()["岛:thing"][:2])
    time.sleep(1)
    put(w * 0.3, h * 0.55)
    shot("isle-thing")
    start("--es", "world", "mine", "--ez", "painted", "true", "--ez", "wish", "true")
    wait("小岛开了")
    wait("小岛要")
    time.sleep(1.5)
    shot("isle-wish")
    print("小岛玩了一遍")


# 每个世界里有哪些小玩法，见 shared/core/Port/Games.swift 的 doors
GAMES = {
    "castle": ["welcome", "feast", "tale"], "farm": ["tale", "draw"], "forest": ["skills", "tale"], "ocean": ["patrol", "tidy", "tale"], "park": ["tent", "tale", "doing"],
    "rainbow": ["spring", "parade", "tale", "mirror"], "seaside": ["tale", "draw"], "stars": ["movie", "recall", "tale"], "toyroom": ["feast", "toys-show", "toys-cup", "toys-gift", "toys-puzzle"],
}
ENDLESS = {"spring", "doing", "movie"}  # 这几样她不走就一直开着


def gaming():
    """小玩法：每一样都由 App 自己替她玩一遍（第三步故意错一次），中间截几张图；再用手指真的点几样。GAME=castle/feast 只玩一样，HANDS=1 只用手指。"""
    only = os.environ.get("GAME", "")
    bad = []
    for world, all in GAMES.items() if "HANDS" not in os.environ else ():
        for what in all:
            if only and only not in f"{world}/{what}":
                continue
            start("--es", "world", world, "--ez", "painted", "true", "--es", "game", what)
            ready()
            began = time.time()
            while "开始玩" not in log() and time.time() - began < 60:
                time.sleep(1)
            if "开始玩" not in log():
                bad.append(f"{world}/{what} 没开始")
                shot(f"game-{world}-{what}-none")
                continue
            began, k = time.time(), 0
            while "玩完了" not in log() and time.time() - began < (45 if what in ENDLESS else 240):
                if k < 8:
                    (out / f"{name}-game-{world}-{what}-{k}.png").write_bytes(sh("exec-out", "screencap", "-p"))
                    k += 1
                time.sleep(5 if k < 5 else 9)
            text = log()
            is_over = "玩完了" in text
            seen = re.findall(r"小玩法摆出 (\S+)", text)
            pieces = max(map(int, re.findall(r"台上有 (\d+) 件", text)), default=0)
            print(f"{world}/{what}：{'玩完了' if is_over else '还开着'}，{time.time() - began:.0f} 秒，摆出 {sorted(set(seen))}，台上最多 {pieces} 件，说了 {text.count('说 ')} 句，做不出 {re.findall('做不出 (.*)', text)[:3]}")
            if not is_over and what not in ENDLESS or "FATAL" in text or not sh("shell", "pidof", APP).strip():
                bad.append(f"{world}/{what} 没玩完")
    if not only or "HANDS" in os.environ:
        # 真的用手指：点盘子开水果宴，再点下面的水果；拼图从两边拖到自己那格
        start("--es", "world", "castle", "--ez", "painted", "true", "--es", "game", "feast", "--ez", "hands", "true")
        ready()
        wait("小玩法摆出 fruit")
        time.sleep(1.5)
        for _ in range(12):
            for key in [k for k in spots() if k.startswith("牌:")]:
                tap(*spots()[key][:2])
                time.sleep(1.2)
            if log().count("小玩法摆出 fruit") >= 1 and "玩完了" in log():
                break
        shot("game-hands-feast")
        start("--es", "world", "toyroom", "--ez", "painted", "true", "--es", "game", "toys-puzzle", "--ez", "hands", "true")
        ready()
        wait("小玩法摆出 jigsaw")
        time.sleep(1.5)
        shot("game-hands-puzzle")
        for x1, y1, x2, y2 in re.findall(r"按钮 拼图:\d+ (-?\d+) (-?\d+) (\d+) (\d+)", log()):
            sh("shell", "input", "swipe", x1, y1, x2, y2, "700")
            time.sleep(0.8)
        shot("game-hands-puzzle-done")
    print("小玩法玩了一遍" if not bad else f"有问题：{bad}")
    if bad:
        sys.exit(1)


def chatting():
    """和小动物聊天：不联网、不开麦克风，对着演好的几句走一遍，看按钮、动作和收场。"""
    start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "chat", "true")
    ready()
    time.sleep(6)
    tap_rabbit("开始聊天")
    began, seen, said = time.time(), [], 0
    while "聊天收场" not in log() and time.time() - began < 150:
        stage = (re.findall(r"聊天 (\w+)", log()) or [""])[-1]
        if stage == "ready" and "ready" in seen and said < 4:
            x, y = spots()["按住说话"][:2]
            sh("shell", "input", "swipe", str(x), str(y), str(x), str(y), "1500")
            said += 1
        if stage and stage not in seen:
            seen.append(stage)
            time.sleep(0.7)
            shot(f"chat-{stage}")
        time.sleep(0.5)
    print("聊天走过", seen, "收场了" if "聊天收场" in log() else "没有收场")
    if "聊天收场" not in log():
        sh("shell", "input", "keyevent", "4")
        wait("聊天收场", most=20)
    time.sleep(3)
    shot("chat-over")


if os.environ.get("ONLY") == "chat":
    chatting()
    sys.exit()
if os.environ.get("ONLY") == "game":
    gaming()
    sys.exit()
if os.environ.get("ONLY") == "island":
    building()
    sys.exit()
if os.environ.get("ONLY") == "wear":
    dressing()
    sys.exit()
if os.environ.get("ONLY") == "talk":
    talking()
    sys.exit()
if os.environ.get("ONLY") == "gift":
    width = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).width
    if "WORKS" not in os.environ:
        gifts()
    works()
    sys.exit()
if os.environ.get("ONLY") == "farm":
    width = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).width
    farming()
    sys.exit()
if os.environ.get("ONLY") == "night":
    night()
    sys.exit()
if os.environ.get("ONLY") == "story":
    stories()
    sys.exit()
if os.environ.get("ONLY") == "wish":
    wishing()
    sys.exit()
if os.environ.get("ONLY") == "more":
    width = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).width
    more()
    sys.exit()

start()
wait("按钮 岛:forest")
time.sleep(3)  # 等开场的图标收起来、屏幕横过来
width = Image.open(io.BytesIO(sh("exec-out", "screencap", "-p"))).width
shot("universe")
tap(*spots()["岛:forest"][:2])  # 新装的只开第一座，这座还锁着
rest(3)
assert "装好了" not in log(), "锁着的岛点进去了"
tap(*spots()["岛:castle"][:2])
shot("going")
ready()
start("--es", "world", "forest")
ready()
shot("forest-blank")
tap_rabbit("打开画板 rabbit")
wait("按钮 画纸")
wait("说 Rabbit!")
rest(5)
key = spots()
cx, cy, w, h = key["画纸"]


def at(px, py):
    return cx - w / 2 + px * w / 800, cy - h / 2 + py * h / 600


def press(what):
    tap(*key[what][:2])


def drag(a, b):
    p, q = at(*a), at(*b)
    sh("shell", "input", "swipe", *(str(int(v)) for v in (*p, *q)), "700")
    rest(1.5)


shot("board-blank")
press("黄"); tap(*at(387, 230))  # 脸
press("粉"); tap(*at(446, 111))  # 右耳朵
tap(*at(60, 60))  # 点在兔子外面，什么也不该变
press("蓝"); press("画笔"); drag((390, 440), (700, 300))  # 从肚子画到外面，只该留在肚子里
press("红"); press("魔法笔"); shot("board-magic"); press("爱心笔"); drag((290, 60), (325, 180))  # 左耳朵
press("绿"); press("蜡笔"); drag((290, 420), (290, 470))  # 左手
press("紫"); press("填色"); tap(*at(387, 545))  # 脚
shot("board-drawn")
rest(2)
before = saved()
press("撤销")
rest(2)
after = saved()
assert len(before["log"]) == 6 and len(after["log"]) == 5, (len(before["log"]), len(after["log"]))
assert sorted(after["fills"].values()) == ["#ff8fa3", "#ffd60a"], after["fills"]
assert after["hasBrush"] and [s["tool"] for s in after["log"]] == ["fill", "fill", "pen", "magic", "crayon"], after["log"]
assert all(abs(a - b) <= 2 for a, b in zip(ink(420, 427), (10, 132, 255, 255))), ink(420, 427)  # 肚子里有
for spot in ((520, 383), (620, 338), (680, 309)):  # 手上、兔子外面都不许有
    assert ink(*spot)[3] == 0, (spot, ink(*spot))
press("橡皮"); drag((390, 420), (390, 470))  # 擦掉肚子上的一段
shot("board-erased")
assert ink(392, 439)[3] == 0, "橡皮没擦掉"
press("画好了")
wait("涂好 rabbit")
rest(60)
wait("说 A ")  # 念她涂的颜色
shot("alive")
assert saved()["isAwake"]

start("--es", "world", "forest")
ready()
assert "涂好 rabbit" in log()
shot("again")
for turn in range(6):  # 涂过的先冒小画笔，点它才进画板；小画笔过一会儿自己收起来，没点着就再来
    tap_rabbit("点到 rabbit", log().count("点到 rabbit") + 1)
    wait("按钮 涂它")
    if turn == 0 and FAST:
        shot("pen")
    tap(*spots()["涂它"][:2])
    for _ in range(20):  # 慢的机器画板要等一会儿才开；急着再点，会点到画纸上多涂一块
        if "打开画板 rabbit" in log():
            break
        rest(1)
    else:
        continue
    break
wait("按钮 画纸")
shot("board-again")
again = saved()
assert len(again["log"]) == 6 and again["isAwake"], again
press("回到世界")
rest(10)

# 天空：点它，涂满，再画一笔
# 云端画得慢，小画笔可能没等点到就收起来了：没进画板就再来一次
for _ in range(4):
    pens = log().count("按钮 涂它")
    tap(width * 0.25, 40)
    wait("点到 sky")
    for _ in range(20):
        if log().count("按钮 涂它") > pens:
            break
        rest(1)
    else:
        continue
    tap(*spots()["涂它"][:2])
    rest(3)
    if "打开画板 sky" in log():
        break
wait("打开画板 sky")
rest(5)
press("粉"); press("填色"); tap(*at(400, 60)); press("紫"); press("画笔"); press("粗"); drag((20, 330), (780, 330))
shot("sky-board")
press("画好了")
wait("涂好 sky")
rest(20)
shot("sky")

# 小任务：先点错一个，不说错、再念一遍题；等小手指出来，点它
start("--es", "world", "forest", "--ez", "ask", "true")
ready()
wait("出题 ")
rest(2)
at = re.findall(r"在 mountain1 (-?\d+) (-?\d+)", log())[-1]  # 不会走，也不大会被挡
tap(*map(int, at))
if "答对了" not in log():  # 偶尔问的就是山
    wait("出题 ", 2)
    wait("小手 ")
    shot("task")
    target = re.findall(r"小手 (\S+)", log())[-1]
    for _ in range(25):
        at = re.findall(rf"在 {target} (-?\d+) (-?\d+)", log())
        tap(*map(int, at[-1]))
        if "答对了" in log():
            break
        rest(1.5)
wait("答对了")
shot("task-right")
wait("收起小任务")

# 看动作：谁在跳？点正在做的那只
start("--es", "world", "forest", "--ez", "painted", "true", "--ez", "act", "true")
ready()
wait("出题 Who is ")
wait("小手 ")
shot("act")
target = re.findall(r"小手 (\S+)", log())[-1]
for _ in range(10):
    at = re.findall(rf"在 {target} (-?\d+) (-?\d+)", log())
    tap(*map(int, at[-1]))
    if "答对了" in log():
        break
    rest(1.5)
wait("答对了")
wait("收起小任务")

# 守护者的门：主角都涂好了就长出来；点门，六个一个个找回来，门打开，下一座岛开锁
lost = set(re.findall("没有录音 (.*)", log()))
start("--es", "world", "castle", "--ez", "painted", "true", "--ez", "door", "true")
ready()
wait("门出现了")
rest(3)
shot("door")
wait("小手 door:guardian")
for _ in range(20):
    tap(*map(int, re.findall(r"在 door:guardian (-?\d+) (-?\d+)", log())[-1]))
    if "点到门" in log():
        break
    rest(1)
wait("点到门")
k = 0
while "门打开了" not in log():
    if "出题 " not in log().split("答对了")[-1]:  # 下一题还没出
        rest(1)
        continue
    k += 1
    for _ in range(90):  # 等小手指出来，指着谁点谁
        if log().count("答对了") >= k:
            break
        found = re.findall(r"小手 (\S+)", log().split("答对了")[-1])  # 点错了会再念一遍题，小手还指着
        if found:
            tap(*map(int, re.findall(rf"在 {found[-1]} (-?\d+) (-?\d+)", log())[-1]))
        rest(1)
    wait("答对了", k)
    if k == 3:
        shot("door-stars")
assert k == 6, k
wait("门打开了")
if FAST:
    time.sleep(1.5)
(out / f"{name}-door-open.png").write_bytes(sh("exec-out", "screencap", "-p"))
wait("新世界 toyroom")
rest(5)
shot("universe-unlocked")
tap(*spots()["岛:toyroom"][:2])
ready(2)
shot("toyroom-blank")
lost |= set(re.findall("没有录音 (.*)", log()))

wishing()
gaming()
more()
stories()
night()
gifts()
works()
talking()

# 云端那台平板太慢，九个世界只在手机上截
for world in "castle toyroom rainbow park ocean farm forest seaside stars".split() if FAST or name == "phone" else []:
    start("--es", "world", world, "--ez", "painted", "true")
    ready()
    shot(f"world-{world}")
    missing = re.findall(r"涂好 (\S+)，贴在 0 处", log())
    assert not missing, (world, missing)
    lost |= set(re.findall("没有录音 (.*)", log()))
lost = {l for l in lost if l.isascii()}  # 中文没录的让系统读，模拟器里不一定装了中文
assert not lost, lost
print("都玩了一遍")
