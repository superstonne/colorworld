"""小人的动作：全部用公式算，一条时间轴，24 帧/秒，每段首尾接得上。"""
import numpy as np

from shapes import BONES

FPS = 24
# 名字 → 几帧。循环的段最后一帧接回第一帧
LENGTHS = [("idle", 72), ("idle2", 72), ("walk", 24), ("run", 16), ("jump", 26), ("wave", 44), ("sit", 18), ("sitting", 72), ("stand", 16), ("happy", 40)]
LOOPS = {"idle", "idle2", "walk", "run", "sitting"}


def ranges():
    out, at = {}, 1
    for name, n in LENGTHS:
        out[name] = [at, at + n]            # 含两头；循环段两头的姿势一样
        at += n + 1
    return out


def rot(axis, degrees):
    a = np.radians(degrees)
    c, s = np.cos(a), np.sin(a)
    m = np.eye(3)
    i, j = {"x": (1, 2), "y": (2, 0), "z": (0, 1)}[axis]
    m[i, i] = m[j, j] = c
    m[i, j], m[j, i] = -s, s
    return m


def ease(t):
    t = np.clip(t, 0, 1)
    return t * t * (3 - 2 * t)


def keys(t, *points):
    """几个 (时间, 数) 之间平滑过渡。"""
    if t <= points[0][0]:
        return points[0][1]
    for (a, x), (b, y) in zip(points, points[1:]):
        if t <= b:
            return x + (y - x) * ease((t - a) / (b - a))
    return points[-1][1]


class Pose:
    def __init__(self):
        self.turn = {b: np.eye(3) for b in BONES}
        self.size = {b: np.ones(3) for b in BONES}
        self.lift = 0.0                     # 离地多高；0 是正好踩着地
        self.arms(30, 30)

    def arms(self, left, right, swing=(0, 0), elbow=(12, 12)):
        """left、right：手放下多少度（0 是斜着张开，30 自然垂下，-90 举过头）；swing：往前摆；elbow：往前弯。"""
        for s, side, down, fore, bend in ((1, "L", left, swing[0], elbow[0]), (-1, "R", right, swing[1], elbow[1])):
            self.turn["arm" + side] = rot("y", -fore) @ rot("x", -s * down)
            self.turn["fore" + side] = rot("y", -bend)
            # 头大手短：举起来时胳膊拉长一点，手才不会埋进脸里
            self.size["arm" + side] = np.ones(3) * (1 + 0.28 * ease((10 - down) / 70))

    def legs(self, left, right, knee=(0, 0), spread=0):
        """往前抬多少度，膝盖弯多少度。"""
        for s, side, up, bend in ((1, "L", left, knee[0]), (-1, "R", right, knee[1])):
            self.turn["leg" + side] = rot("x", s * spread) @ rot("y", -up)
            self.turn["shin" + side] = rot("y", bend)

    def head(self, nod=0, look=0, tip=0):
        """nod 点头，look 往左看，tip 歪头。"""
        self.turn["head"] = rot("z", look) @ rot("x", tip) @ rot("y", nod)

    def hair(self, back=0, side=0):
        """头发跟在动作后面晃。"""
        for b in ("hairL", "hairR", "hairB"):
            self.turn[b] = rot("y", back) @ rot("x", side)

    def blink(self, k):
        self.size["eyes"] = np.array([1, 1, 1 - 0.92 * k])

    def squash(self, k):
        """压扁（正）或拉长（负）。"""
        self.size["hips"] = np.array([1 + k * 0.5, 1 + k * 0.5, 1 - k])


def blinking(f, *at):
    return max([max(0.0, 1 - abs(f - k) / 2.2) for k in at] + [0.0])


def pose(name, t):
    """t 从 0 到 1。"""
    p, w = Pose(), 2 * np.pi * t
    s, c = np.sin(w), np.cos(w)
    if name == "idle":
        breathe = np.sin(w * 2)
        p.squash(0.012 * breathe)
        p.arms(30 + 2.5 * breathe, 30 + 2.5 * breathe, (2 * s, -2 * s))
        p.turn["chest"] = rot("x", 1.5 * s)
        p.head(1.5 * np.sin(w * 2 - 0.6), 3 * s, 2.5 * s)
        p.hair(1.5 * np.sin(w * 2 - 1.2), 2 * np.sin(w - 0.7))
        p.blink(blinking(t * 72, 20, 50))
    elif name == "idle2":                   # 左看看右看看，脚尖踮一踮
        look = keys(t, (0, 0), (0.15, 32), (0.38, 32), (0.55, -30), (0.8, -30), (1, 0))
        p.head(keys(t, (0, 0), (0.15, -6), (0.8, -6), (1, 0)), look, look * 0.12)
        p.turn["chest"] = rot("z", look * 0.3)
        p.arms(30, 30, (look * 0.4, -look * 0.4))
        p.hair(0, -look * 0.15)
        p.squash(0.012 * np.sin(w * 2))
        p.blink(blinking(t * 72, 8, 32, 62))
    elif name in ("walk", "run"):
        fast = name == "run"
        swing, knee = (46, 62) if fast else (30, 34)
        # 往前迈的腿弯着收，往后蹬的腿伸直
        left, right = swing * s, -swing * s
        p.legs(left, right, (knee * max(0, c) ** 1.2 + 4, knee * max(0, -c) ** 1.2 + 4))
        if fast:
            p.arms(24, 24, (-44 * s, 44 * s), (62, 62))
        else:
            p.arms(27, 27, (-28 * s, 28 * s), (16, 16))
        lean = -13 if fast else -3
        p.turn["hips"] = rot("z", (7 if fast else 5) * -s) @ rot("x", 2.5 * c)
        p.turn["chest"] = rot("z", (13 if fast else 9) * s) @ rot("y", -lean)
        p.head(lean * 0.75 + 2 * np.cos(2 * w), -6 * s, -2 * c)
        hop = abs(s) if fast else 0
        p.hair((16 if fast else 4) + (9 if fast else 5) * np.cos(2 * w - 0.9), 5 * np.sin(w - 0.6))
        p.lift = 0.05 * (1 - hop) if fast else 0
        p.squash(0.03 * np.cos(2 * w + np.pi) if fast else 0.012 * np.cos(2 * w + np.pi))
    elif name == "jump":                    # 蹲、起、收腿、落地、站好
        crouch = keys(t, (0, 0), (0.17, 1), (0.28, -0.35), (0.62, -0.1), (0.74, 0.8), (1, 0))
        air = np.clip((t - 0.24) / 0.44, 0, 1)
        p.lift = 0.30 * 4 * air * (1 - air)
        tuck = np.sin(air * np.pi)
        bend = max(crouch, 0)
        p.legs(26 * bend + 24 * tuck, 26 * bend + 10 * tuck, (52 * bend + 50 * tuck, 52 * bend + 34 * tuck), 6 * tuck)
        up = keys(t, (0, 30), (0.17, 40), (0.34, -64), (0.55, -56), (0.76, 14), (1, 30))
        p.arms(up, up, (keys(t, (0, 0), (0.17, -38), (0.32, 0), (1, 0)),) * 2, (keys(t, (0, 12), (0.3, 6), (1, 12)),) * 2)
        p.squash(0.10 * crouch)
        p.turn["chest"] = rot("y", 12 * bend)
        p.head(keys(t, (0, 0), (0.17, 8), (0.35, -14), (0.6, -6), (0.76, 8), (1, 0)))
        p.hair(keys(t, (0, 0), (0.2, -6), (0.34, 26), (0.52, -4), (0.66, -30), (0.8, 12), (1, 0)))
        p.blink(blinking(t * 26, 19))
    elif name == "wave":                    # 举起右手左右挥
        up = keys(t, (0, 0), (0.18, 1), (0.82, 1), (1, 0))
        flap = np.sin((t - 0.18) / 0.64 * np.pi * 6) * keys(t, (0.16, 0), (0.26, 1), (0.74, 1), (0.84, 0))
        p.arms(30, 30 - 92 * up, (4 * up, 16 * up), (12, 12 * (1 - up)))
        p.turn["foreR"] = rot("x", 26 * flap + 16 * up) @ p.turn["foreR"]
        p.turn["chest"] = rot("x", 4 * up)
        p.head(-3 * up, 0, -9 * up + 2 * flap)
        p.hair(0, 5 * flap)
        p.squash(0.02 * np.sin(t * np.pi * 4) * up)
        p.blink(blinking(t * 44, 6, 38))
    elif name in ("sit", "sitting", "stand"):
        k = {"sit": keys(t, (0, 0), (1, 1)), "sitting": 1.0, "stand": keys(t, (0, 1), (1, 0))}[name]
        mid = np.sin(k * np.pi)
        kick = 7 * s if name == "sitting" else 0
        p.legs(88 * k + kick * 0.5, 88 * k - kick * 0.5, (38 * mid + 8 * k + max(kick, 0), 38 * mid + 8 * k + max(-kick, 0)), 9 * k)
        p.arms(30 - 2 * k, 30 - 2 * k, (30 * mid - 24 * k, 30 * mid - 24 * k), (12 - 6 * k,) * 2)
        breathe = np.sin(w * 2) if name == "sitting" else 0
        p.turn["hips"] = rot("y", 16 * mid - 5 * k)
        p.turn["chest"] = rot("y", 6 * mid + 3 * k) @ rot("x", 2 * s if name == "sitting" else 0)
        p.head(-6 * mid + 1.5 * breathe, 8 * s if name == "sitting" else 0, 5 * s if name == "sitting" else 0)
        p.hair(1.5 * breathe - 8 * mid, 2 * np.sin(w - 0.8) if name == "sitting" else 0)
        p.squash(0.012 * breathe)
        if name == "sitting":
            p.blink(blinking(t * 72, 25, 58))
    elif name == "happy":                   # 举着双手蹦两下
        beat = (t * 2) % 1
        air = np.clip((beat - 0.22) / 0.56, 0, 1)
        on = keys(t, (0, 0), (0.12, 1), (0.86, 1), (1, 0))
        p.lift = 0.13 * 4 * air * (1 - air)
        low = max(0, np.cos(beat * 2 * np.pi)) * on
        p.legs(18 * low, 18 * low, (36 * low + 26 * np.sin(air * np.pi),) * 2, 5 * on)
        p.arms(30 - 94 * on, 30 - 94 * on, (6 * on, 6 * on), (12 * (1 - on),) * 2)
        p.head(-6 * on, 0, 8 * np.sin(w) * on)
        p.turn["chest"] = rot("x", -5 * np.sin(w) * on)
        p.squash(0.05 * low - 0.02 * np.sin(air * np.pi))
        p.hair(14 * np.cos(beat * 2 * np.pi - 0.6) * on)
        p.blink(on * keys(t, (0.1, 0), (0.16, 0.9), (0.8, 0.9), (0.9, 0)))
    return p


def skeleton(p, sole):
    """每根骨头的局部平移、转、缩放。sole(变换) 量出最低点，脚一直踩在地上。"""
    names = list(BONES)
    local = {}
    for b in names:
        parent, at = BONES[b]
        offset = np.array(at, float) - (np.array(BONES[parent][1], float) if parent else 0)
        local[b] = [offset, p.turn[b], p.size[b]]
    local["hips"][0] = local["hips"][0].copy()
    low = sole(world(local))
    local["hips"][0][2] += p.lift - low
    return local


def world(local):
    out = {}
    for b, (parent, _) in BONES.items():
        at, turn, size = local[b]
        m = np.eye(4)
        m[:3, :3] = turn * size
        m[:3, 3] = at
        out[b] = out[parent] @ m if parent else m
    return out


def skin(points, weights, matrices):
    """按骨头把点挪到该去的地方。"""
    out = np.zeros_like(points)
    names = list(BONES)
    for k, b in enumerate(names):
        w = weights[:, k]
        on = w > 0
        if not on.any():
            continue
        q = points[on] - np.array(BONES[b][1], float)
        out[on] += w[on, None] * (q @ matrices[b][:3, :3].T + matrices[b][:3, 3])
    return out


def quaternion(m):
    w = np.sqrt(max(0, 1 + m[0, 0] + m[1, 1] + m[2, 2])) / 2
    x = np.sqrt(max(0, 1 + m[0, 0] - m[1, 1] - m[2, 2])) / 2
    y = np.sqrt(max(0, 1 - m[0, 0] + m[1, 1] - m[2, 2])) / 2
    z = np.sqrt(max(0, 1 - m[0, 0] - m[1, 1] + m[2, 2])) / 2
    return np.array([w, np.copysign(x, m[2, 1] - m[1, 2]), np.copysign(y, m[0, 2] - m[2, 0]), np.copysign(z, m[1, 0] - m[0, 1])])
