"""小人的外形：一个身体、4 种发型、3 套衣服，都用公式捏出来，不依赖 Blender。

坐标：x 是脸朝的方向，y 是小人自己的左手边，z 朝上，单位米，脚底在 z = 0。
每个零件是一张四边形网格，记着属于哪个色块、跟着哪几根骨头动。
"""
from dataclasses import dataclass, field

import numpy as np
from scipy.interpolate import CubicSpline, PchipInterpolator

HEAD = np.array([0.0, 0.0, 0.685])
SKULL = np.array([0.226, 0.252, 0.230])

# 色块编号写死：换发型、换衣服时，同一件东西的编号不变，孩子涂的颜色才跟着走
SKIN = 2
WHITE = 0        # 眼睛里的高光，永远是白的
INK = -1

# 骨头：名字 → (爸爸, 关节在哪)
BONES = {
    "root": (None, (0, 0, 0)),
    "hips": ("root", (0, 0, 0.25)),
    "chest": ("hips", (0, 0, 0.33)),
    "head": ("chest", (0, 0, 0.475)),
    "eyes": ("head", (0.2, 0, 0.66)),
    "hairL": ("head", (-0.02, 0.235, 0.80)),
    "hairR": ("head", (-0.02, -0.235, 0.80)),
    "hairB": ("head", (-0.12, 0, 0.66)),
    "armL": ("chest", (0, 0.092, 0.432)),
    "foreL": ("armL", (0, 0.165, 0.372)),
    "armR": ("chest", (0, -0.092, 0.432)),
    "foreR": ("armR", (0, -0.165, 0.372)),
    "legL": ("hips", (0, 0.068, 0.245)),
    "shinL": ("legL", (0, 0.076, 0.145)),
    "legR": ("hips", (0, -0.068, 0.245)),
    "shinR": ("legR", (0, -0.076, 0.145)),
}


@dataclass
class Part:
    name: str
    region: int
    points: np.ndarray                      # (n, 3)
    faces: np.ndarray                       # (m, 4)，三角形的最后一个角重复
    weights: list                           # 每个点 {骨头: 多少}
    line: float = 0.02                      # 描边外壳往外多少米，0 是没有
    inside: bool = field(default=False)     # 看不见的，不进网格


def smooth(a, b, x):
    t = np.clip((x - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def grid_faces(rows, cols, closed=True):
    """rows 圈、每圈 cols 个点连成四边形。"""
    out = []
    for r in range(rows - 1):
        for c in range(cols if closed else cols - 1):
            d = (c + 1) % cols
            out.append((r * cols + c, r * cols + d, (r + 1) * cols + d, (r + 1) * cols + c))
    return out


def rings_to_part(name, region, rings, weigh, line=0.02, caps=(True, True)):
    """一圈一圈的点串成一个封口的零件。"""
    rings = [np.asarray(r, float) for r in rings]
    cols = len(rings[0])
    points = np.concatenate(rings)
    faces = grid_faces(len(rings), cols)
    if caps[0]:
        points = np.vstack([points, rings[0].mean(0)])
        k = len(points) - 1
        faces += [(k, (c + 1) % cols, c, c) for c in range(cols)]
    if caps[1]:
        points = np.vstack([points, rings[-1].mean(0)])
        k, base = len(points) - 1, (len(rings) - 1) * cols
        faces += [(k, base + c, base + (c + 1) % cols, base + (c + 1) % cols) for c in range(cols)]
    faces = np.array(faces)
    # 面一律朝外：算出来的体积是负的就整个翻过来
    a, b, c = points[faces[:, 0]], points[faces[:, 1]], points[faces[:, 2]]
    d = points[faces[:, 3]]
    m = points.mean(0)
    volume = np.einsum("ij,ij->i", np.cross(b - a, c - a), a - m).sum() + np.einsum("ij,ij->i", np.cross(c - a, d - a), a - m).sum()
    if volume < 0:
        faces = np.array([(q[0], q[2], q[1], q[1]) if q[2] == q[3] else (q[0], q[3], q[2], q[1]) for q in faces])
    return Part(name, region, points, faces, [weigh(p) for p in points], line)


def rigid(bone):
    return lambda p: {bone: 1.0}


def between(low, high, z0, z1, axis=2):
    """两根骨头之间慢慢过渡。"""
    def weigh(p):
        k = float(smooth(z0, z1, p[axis]))
        return {b: w for b, w in ((low, 1 - k), (high, k)) if w > 0.01}
    return weigh


def ball(name, region, center, radii, weigh, rows=10, cols=14, line=0.02, squash=None, turn=None):
    """椭球。squash 可以再改一改每个点；turn 是 3×3 的转向。"""
    rings = []
    for r in range(1, rows):
        a = np.pi * r / rows
        ring = []
        for c in range(cols):
            b = 2 * np.pi * c / cols
            p = np.array([np.sin(a) * np.cos(b), np.sin(a) * np.sin(b), np.cos(a)]) * radii
            if turn is not None:
                p = turn @ p
            p = p + center
            ring.append(squash(p) if squash else p)
        rings.append(ring)
    part = rings_to_part(name, region, rings, weigh, line)
    for k, z in ((-2, 1), (-1, -1)):        # 两头鼓起来，不是平的
        p = np.array([0, 0, z]) * radii
        p = (turn @ p if turn is not None else p) + center
        part.points[k] = squash(p) if squash else p
    return part


def tube(name, region, spine, sizes, weigh, cols=12, line=0.018, flat=1.0, fine=0):
    """沿一条线的管子，sizes 是每处的粗细。flat：前后压扁几成；fine：中间再补成几圈，弯得更圆。"""
    spine = np.asarray(spine, float)
    if fine:
        at, more = np.arange(len(spine)), np.linspace(0, len(spine) - 1, fine)
        spine, sizes = CubicSpline(at, spine)(more), np.maximum(PchipInterpolator(at, sizes)(more), 0.003)
    rings = []
    for k, p in enumerate(spine):
        way = spine[min(k + 1, len(spine) - 1)] - spine[max(k - 1, 0)]
        way /= np.linalg.norm(way)
        side = np.cross(way, [1.0, 0, 0])
        side /= max(np.linalg.norm(side), 1e-6)
        front = np.cross(side, way)
        rings.append([p + sizes[k] * (np.cos(b) * side + flat * np.sin(b) * front) for b in np.arange(cols) * 2 * np.pi / cols])
    return rings_to_part(name, region, rings, weigh, line)


def loft(name, region, levels, weigh, cols=22, line=0.02, wave=None):
    """一层一层的椭圆：levels 是 (z, x 半径, y 半径, x 中心)。"""
    rings = []
    for k, (z, rx, ry, cx) in enumerate(levels):
        ring = []
        for c in range(cols):
            b = 2 * np.pi * c / cols
            s = 1 + (wave(b, k / max(len(levels) - 1, 1)) if wave else 0)
            ring.append((cx + rx * s * np.cos(b), ry * s * np.sin(b), z))
        rings.append(ring)
    return rings_to_part(name, region, rings, weigh, line)


# ---- 身体 ----

def on_head(az, el, out=0.0):
    """头上的一点：az 从正前方往左转，el 往上抬（弧度）。"""
    d = np.array([np.cos(el) * np.cos(az), np.cos(el) * np.sin(az), np.sin(el)])
    return HEAD + d * (SKULL + out)


def face_shape(p):
    """脸颊鼓一点。"""
    q = p - HEAD
    puff = np.exp(-((q[2] + 0.085) / 0.085) ** 2)
    return HEAD + q * np.array([1 + 0.03 * puff * (q[0] > 0), 1 + 0.045 * puff, 1])


EYE_AZ, EYE_EL = 0.42, -0.13


def body():
    parts = [ball("head", SKIN, HEAD, SKULL, rigid("head"), rows=22, cols=36, line=0.022, squash=face_shape)]
    for s, side in ((1, "L"), (-1, "R")):
        parts.append(ball("ear" + side, SKIN, HEAD + (-0.005, s * 0.25, -0.02), (0.028, 0.036, 0.046), rigid("head"), 7, 10, 0.016))
        eye = on_head(s * EYE_AZ, EYE_EL)
        out = (eye - HEAD) / SKULL ** 2
        out /= np.linalg.norm(out)
        across = np.cross([0, 0, 1.0], out)
        across /= np.linalg.norm(across)
        turn = np.stack([out, across, np.cross(out, across)], 1)
        parts.append(ball("eye" + side, INK, eye + out * 0.002, (0.011, 0.029, 0.042), rigid("eyes"), 8, 14, 0, turn=turn))
        for dy, dz, r in ((0.010, 0.016, 0.0115), (-0.010, -0.017, 0.006)):
            spot = eye + out * 0.0105 + turn @ np.array([0, dy, dz])
            parts.append(ball("spark" + side, WHITE, spot, (0.004, r, r * 1.15), rigid("eyes"), 6, 10, 0, turn=turn))
        shoulder, elbow = np.array(BONES["arm" + side][1]), np.array(BONES["fore" + side][1])
        way = (elbow - shoulder) / np.linalg.norm(elbow - shoulder)
        wrist = elbow + way * 0.055

        def bend(p, a="arm" + side, f="fore" + side, o=elbow, w=way):
            k = float(smooth(-0.025, 0.025, (p - o) @ w))
            return {b: v for b, v in ((a, 1 - k), (f, k)) if v > 0.01}
        spots = [0.0, 0.04, 0.075, 0.095, 0.12, 0.142, 0.158, 0.176, 0.194, 0.207, 0.214]
        parts.append(tube("arm" + side, SKIN, [shoulder + way * t for t in spots],
                          [0.034, 0.035, 0.034, 0.033, 0.031, 0.031, 0.036, 0.042, 0.040, 0.027, 0.008], bend, 14))
        parts.append(ball("thumb" + side, SKIN, wrist + way * 0.018 + (0.022, -s * 0.026, 0.018), (0.016, 0.017, 0.022), rigid("fore" + side), 6, 8, 0.008))
        hip, knee = np.array(BONES["leg" + side][1]), np.array(BONES["shin" + side][1])
        parts.append(tube("leg" + side, SKIN, [hip, (hip + knee) / 2, knee + (0, 0, 0.02), knee, knee - (0, 0, 0.02), (0, s * 0.082, 0.06)],
                          [0.05, 0.046, 0.042, 0.041, 0.040, 0.038], between("shin" + side, "leg" + side, 0.12, 0.17), 12))
    return parts


def shoes(region, tall=0.0):
    parts = []
    for s, side in ((1, "L"), (-1, "R")):
        def flat(p):
            return np.array([p[0], p[1], max(p[2], 0.004)])
        parts.append(ball("shoe" + side, region, (0.026, s * 0.086, 0.036), (0.086, 0.058, 0.048), rigid("shin" + side), 10, 16, 0.018, squash=flat))
        parts.append(tube("cuff" + side, region, [(0, s * 0.084, 0.045), (0, s * 0.083, 0.075 + tall), (0, s * 0.083, 0.09 + tall)],
                          [0.05, 0.05, 0.047], rigid("shin" + side), 14, 0.016))
    return parts


# ---- 衣服 ----

TRUNK = between("hips", "chest", 0.26, 0.36)


def sleeves(region, long, wide, puff=0.0):
    parts = []
    for s, side in ((1, "L"), (-1, "R")):
        a, b = np.array(BONES["arm" + side][1]), np.array(BONES["fore" + side][1])
        way = (b - a) / np.linalg.norm(b - a)
        spots = np.linspace(-0.03, long, 6)
        sizes = [0.034 + (wide - 0.034) * float(smooth(-0.03, long * 0.7, t)) + puff * np.sin(np.clip((t + 0.03) / (long + 0.03), 0, 1) * np.pi) for t in spots]

        def weigh(p, arm="arm" + side, a=a, w=way):
            k = float(smooth(-0.03, 0.025, (p - a) @ w))
            return {n: v for n, v in (("chest", 1 - k), (arm, k)) if v > 0.01}
        parts.append(tube("sleeve" + side, region, [a + way * t for t in spots], sizes, weigh, 14))
    return parts


def trouser(side, s, region, bottom, wide):
    hip = BONES["leg" + side][1]
    top = np.array(hip) + (0, 0, 0.02)
    end = np.array([0, s * 0.082, bottom])

    def weigh(p):
        up = float(smooth(0.20, 0.27, p[2]))
        k = float(smooth(0.17, 0.12, p[2]))
        w = {"hips": up, "leg" + side: (1 - up) * (1 - k), "shin" + side: (1 - up) * k}
        return {b: v for b, v in w.items() if v > 0.01}
    levels = np.linspace(0, 1, 6)
    return tube("trouser" + side, region, [top + (end - top) * t for t in levels], [0.062 + (wide - 0.062) * t for t in levels], weigh, 14)


def torso(region, levels):
    return loft("torso", region, levels, TRUNK)


def outfit_pants():
    """T 恤和短裤。胸前的星星是印上去的（见 decals）。"""
    parts = [torso(20, [(0.225, 0.100, 0.128, 0), (0.24, 0.108, 0.137, 0), (0.30, 0.104, 0.130, 0), (0.36, 0.096, 0.118, 0), (0.42, 0.082, 0.102, 0), (0.465, 0.062, 0.078, 0)])]
    parts += sleeves(20, 0.075, 0.056)
    parts.append(loft("seat", 22, [(0.17, 0.05, 0.075, 0), (0.185, 0.088, 0.118, 0), (0.22, 0.097, 0.126, 0), (0.26, 0.09, 0.12, 0)], rigid("hips")))
    parts += [trouser("L", 1, 22, 0.135, 0.064), trouser("R", -1, 22, 0.135, 0.064)]
    return parts + shoes(23)


def outfit_dress():
    """泡泡袖的裙子，胸前一个蝴蝶结。"""
    parts = [torso(26, [(0.285, 0.092, 0.112, 0), (0.31, 0.094, 0.115, 0), (0.36, 0.092, 0.112, 0), (0.42, 0.080, 0.100, 0), (0.465, 0.062, 0.078, 0)])]
    parts += sleeves(26, 0.062, 0.05, 0.018)

    def weigh(p):
        low = float(smooth(0.27, 0.16, p[2]))
        side = float(smooth(-0.1, 0.1, p[1]))
        w = {"hips": 1 - 0.55 * low, "legL": 0.55 * low * side, "legR": 0.55 * low * (1 - side)}
        return {b: v for b, v in w.items() if v > 0.01}
    parts.append(loft("skirt", 27, [(0.325, 0.090, 0.110, 0), (0.30, 0.106, 0.130, 0), (0.25, 0.138, 0.165, 0), (0.20, 0.162, 0.192, 0), (0.155, 0.176, 0.208, 0), (0.15, 0.165, 0.197, 0), (0.19, 0.12, 0.15, 0)],
                      weigh, 32, 0.02, wave=lambda b, t: 0.045 * np.cos(b * 8) * smooth(0.1, 0.65, np.array(t))))
    for s, side in ((1, "L"), (-1, "R")):
        a = 0.28 * s
        turn = np.array([[1, 0, 0], [0, np.cos(a), -np.sin(a)], [0, np.sin(a), np.cos(a)]])
        parts.append(ball("bow" + side, 28, (0.092, s * 0.036, 0.402), (0.022, 0.038, 0.027), rigid("chest"), 8, 10, 0.013, turn=turn))
    parts.append(ball("knot", 28, (0.104, 0, 0.40), (0.018, 0.016, 0.018), rigid("chest"), 7, 9, 0.012))
    return parts + shoes(29)


def outfit_overalls():
    """背带裤：长裤、胸前一块布、两条背带，雨靴。"""
    levels = [(0.24, 0.094, 0.120, 0), (0.30, 0.094, 0.120, 0), (0.36, 0.092, 0.113, 0), (0.42, 0.082, 0.102, 0), (0.465, 0.062, 0.078, 0)]
    parts = [torso(30, levels)]
    parts += sleeves(30, 0.075, 0.054)
    parts.append(loft("seat", 31, [(0.165, 0.05, 0.075, 0), (0.18, 0.092, 0.122, 0), (0.22, 0.106, 0.134, 0), (0.28, 0.105, 0.131, 0), (0.325, 0.102, 0.125, 0), (0.332, 0.092, 0.115, 0)], between("hips", "chest", 0.27, 0.36)))
    parts += [trouser("L", 1, 31, 0.085, 0.057), trouser("R", -1, 31, 0.085, 0.057)]
    # 胸前那块布：贴着身子的一片
    front, back, zs = [], [], np.linspace(0.31, 0.418, 5)
    rings = []
    for z in zs:
        rx = np.interp(z, [l[0] for l in levels], [l[1] for l in levels])
        ry = np.interp(z, [l[0] for l in levels], [l[2] for l in levels])
        half = 0.70 - 0.12 * (z - 0.31) / 0.108
        angles = np.linspace(-half, half, 7)
        lift = 0.002 + 0.010 * float(smooth(0.31, 0.35, z))
        out = [((rx + lift) * np.cos(a), (ry + lift) * np.sin(a), z) for a in angles]
        rings.append(out + [((rx - 0.008) * np.cos(a), (ry - 0.008) * np.sin(a), z) for a in angles[::-1]])
    parts.append(rings_to_part("bib", 31, rings, TRUNK, 0.014))
    for s, side in ((1, "L"), (-1, "R")):
        spine = [(0.092, s * 0.050, 0.395), (0.086, s * 0.054, 0.425), (0.066, s * 0.056, 0.455), (0.03, s * 0.055, 0.474), (-0.02, s * 0.052, 0.474),
                 (-0.066, s * 0.046, 0.45), (-0.092, s * 0.036, 0.40), (-0.105, s * 0.028, 0.33)]
        parts.append(tube("strap" + side, 31, spine, [0.0155] * len(spine), rigid("chest"), 8, 0.012))
    return parts + shoes(33, 0.03)


# ---- 头发 ----

def cap(region, hairline, thick, rows=13, cols=44, bulge=None, weigh=None, line=0.022):
    """头发壳：从头顶一圈圈盖下来，到发际线收边。hairline(az) 是那个方向盖到多低，thick 是多厚。"""
    rings = []
    for r in range(1, rows + 3):
        ring = []
        for c in range(cols):
            az = 2 * np.pi * c / cols
            low = hairline(az if az <= np.pi else az - 2 * np.pi)
            t = min(r / rows, 1.0)
            el = np.pi / 2 - (np.pi / 2 - low) * t
            d = np.array([np.cos(el) * np.cos(az), np.cos(el) * np.sin(az), np.sin(el)])
            k = thick * (1 - 0.25 * t ** 4)
            if bulge:
                k += bulge(az if az <= np.pi else az - 2 * np.pi, el, t)
            if r == rows + 1:
                k *= 0.45
                d = d + np.array([0, 0, -0.035])
            if r == rows + 2:
                k = -0.03
            ring.append(HEAD + d / (np.linalg.norm(d) if r <= rows else 1) * (SKULL + k))
        rings.append(ring)
    part = rings_to_part("hair", region, rings, weigh or rigid("head"), line)
    part.line = np.full(len(part.points), line)
    part.line[(rows) * cols:(rows + 2) * cols] = 0      # 收边往里折的那两圈不描，额头上才没有多余的细线
    part.line[-1] = 0
    return part


def line_of(points):
    """发际线：给几处 (az 度, el 度)，中间平滑连起来。"""
    az = np.radians([p[0] for p in points])
    el = np.radians([p[1] for p in points])
    return lambda a: float(np.interp(a, az, el))


def bangs(a, spans, deep):
    """一绺一绺的刘海：spans 是每绺的左右边（度），绺的中间比两边低。"""
    d = np.degrees(a)
    for lo, hi in spans:
        if lo <= d < hi:
            return -np.radians(deep) * np.sin((d - lo) / (hi - lo) * np.pi) ** 0.7
    return 0.0


def hair_short():
    """短发：往一边梳的刘海，头顶翘起一小撮。"""
    base = line_of([(-180, -40), (-125, -36), (-104, -22), (-88, 6), (-72, 2), (-60, 20), (-20, 33), (30, 27), (58, 17), (72, 2), (88, 6), (104, -22), (125, -36), (180, -40)])
    spans = [(-60, -32), (-32, 2), (2, 34), (34, 62)]

    def low(a):
        return base(a) + bangs(a, spans, 13)

    def bulge(az, el, t):
        return 0.012 * np.sin(az * 2 + 0.6) * t + 0.008 * np.cos(az * 7 + 3 * t) * smooth(0.3, 1, np.array(t))
    parts = [cap(10, low, 0.044, cols=52, bulge=bulge)]
    top = HEAD + (0, 0, SKULL[2] + 0.02)
    for (x, y, h, lx, ly, w) in ((-0.02, 0.01, 0.075, -0.045, 0.03, 0.036), (0.0, -0.025, 0.055, 0.0, -0.05, 0.03)):
        spine = [top + (x + lx * t * t, y + ly * t, h * np.sin(t * 1.35)) for t in np.linspace(0, 1, 6)]
        parts.append(tube("tuft", 10, spine, [w, w * 0.95, w * 0.8, w * 0.58, w * 0.33, w * 0.08], rigid("head"), 10, 0.016, fine=8))
    return parts


def hair_tails():
    """两个小辫子：中分，用小球扎着。"""
    base = line_of([(-180, -36), (-125, -30), (-104, -16), (-88, 8), (-74, 0), (-56, 14), (-4, 47), (0, 50), (4, 47), (56, 14), (74, 0), (88, 8), (104, -16), (125, -30), (180, -36)])
    spans = [(-74, -40), (-40, -2), (2, 40), (40, 74)]

    def low(a):
        return base(a) + bangs(a, spans, 9)
    parts = [cap(12, low, 0.036, cols=52, bulge=lambda az, el, t: -0.014 * np.exp(-(np.sin(az) / 0.10) ** 2) * smooth(0.0, 0.35, np.array(t)))]
    for s, side in ((1, "L"), (-1, "R")):
        o = np.array(BONES["hair" + side][1])
        parts.append(ball("tie" + side, 13, o + (0, s * 0.028, 0.002), (0.036, 0.032, 0.036), rigid("head"), 8, 12, 0.015))

        def weigh(p, b="hair" + side, o=o, s=s):
            k = float(smooth(0.02, 0.07, (p[1] - o[1]) * s))
            return {n: v for n, v in (("head", 1 - k), (b, k)) if v > 0.01}
        spine = [o + (0, s * y, z) for y, z in ((0.035, 0.004), (0.062, 0.004), (0.092, -0.018), (0.112, -0.058), (0.118, -0.105), (0.108, -0.148), (0.092, -0.176))]
        parts.append(tube("tail" + side, 12, spine, [0.02, 0.044, 0.056, 0.062, 0.055, 0.036, 0.006], weigh, 16, fine=14))
    return parts


def hair_long():
    """长头发披在背后，戴一个发箍。"""
    base = line_of([(-180, -30), (-104, -26), (-92, -8), (-78, -10), (-64, 8), (-50, 22), (0, 27), (50, 22), (64, 8), (78, -10), (92, -8), (104, -26), (180, -30)])
    spans = [(-50, -25), (-25, 0), (0, 25), (25, 50)]

    def low(a):
        return base(a) + bangs(a, spans, 11)
    parts = [cap(14, low, 0.036, cols=52)]

    def weigh(p):
        k = float(smooth(0.66, 0.46, p[2]))
        return {n: v for n, v in (("head", 1 - k), ("hairB", k)) if v > 0.01}
    levels = [(0.86, 0.10, 0.17, -0.10), (0.80, 0.135, 0.225, -0.10), (0.70, 0.145, 0.262, -0.105), (0.60, 0.135, 0.268, -0.12), (0.51, 0.115, 0.262, -0.135), (0.43, 0.090, 0.245, -0.145), (0.385, 0.062, 0.215, -0.145), (0.37, 0.035, 0.17, -0.142)]
    parts.append(loft("back", 14, levels, weigh, 30, wave=lambda b, t: 0.03 * np.cos(b * 9) * smooth(0.4, 0.9, np.array(t))))
    spine = []
    for a in np.linspace(-1.8, 1.8, 21):       # 两头藏进耳朵后面的头发里
        out = 0.034 - 0.06 * smooth(1.45, 1.8, abs(a))
        spine.append(HEAD + np.array([0.075 - 0.05 * smooth(1.2, 1.8, abs(a)), np.sin(a) * (SKULL[1] + out), np.cos(a) * (SKULL[2] + out)]))
    parts.append(tube("band", 15, spine, [0.021] * 21, rigid("head"), 8, 0.013))
    return parts


def hair_curly():
    """蓬蓬的小卷：一团团小球鼓出来。"""
    base = line_of([(-180, -34), (-118, -30), (-100, -14), (-86, 10), (-70, 6), (-52, 22), (0, 30), (52, 22), (70, 6), (86, 10), (100, -14), (118, -30), (180, -34)])
    spots, n = [], 40
    for k in range(n):                      # 均匀撒在头上的小卷
        z = 1 - (k + 0.5) / n * 1.62
        a = k * 2.399963
        spots.append((np.sqrt(max(0, 1 - z * z)) * np.cos(a), np.sqrt(max(0, 1 - z * z)) * np.sin(a), z))
    spots = np.array(spots)

    def bulge(az, el, t):
        d = np.array([np.cos(el) * np.cos(az), np.cos(el) * np.sin(az), np.sin(el)])
        near = np.arccos(np.clip(spots @ d, -1, 1)).min()
        return 0.068 * np.sqrt(max(0, 1 - (near / 0.36) ** 2)) * (1 - 0.5 * t ** 8)
    parts = [cap(16, base, 0.040, rows=18, cols=52, bulge=lambda *x: 0.3 * bulge(*x))]
    # 一大团一大团的卷，像云朵
    puffs = [(0, 34, 0.066), (38, 32, 0.066), (-38, 32, 0.066), (74, 20, 0.066), (-74, 20, 0.066), (20, 62, 0.082), (-28, 60, 0.082), (75, 52, 0.082), (-78, 52, 0.082),
             (108, 14, 0.074), (-108, 14, 0.074), (180, 78, 0.088), (130, 44, 0.086), (-130, 44, 0.086), (180, 36, 0.090), (145, 4, 0.080), (-145, 4, 0.080), (180, -8, 0.080), (118, -20, 0.056), (-118, -20, 0.056), (155, -30, 0.055), (-155, -30, 0.055)]
    for az, el, size in puffs:
        parts.append(ball("curl", 16, on_head(np.radians(az), np.radians(el), 0.018), (size,) * 3, rigid("head"), 8, 12, 0.018))
    return parts


# 画板上两个一排：小辫子伸得最宽，放在左边一列，选中时不会贴到画。
HAIRS = {"tails": hair_tails, "short": hair_short, "long": hair_long, "curly": hair_curly}
OUTFITS = {"pants": outfit_pants, "dress": outfit_dress, "overalls": outfit_overalls}
# 印在衣服正面的小图案：衣服 → (色块编号, 印在哪个零件上, 形状, 中心 y z, 大小)
DECALS = {"pants": (21, "torso", "star", (0, 0.345), 0.055), "dress": None, "overalls": (32, "bib", "pocket", (0, 0.365), 0.043)}
