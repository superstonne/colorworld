"""动物穿的衣服。一件衣服是几张网格，每张网格有两个样子：挂着的（hang）和穿着的（wear）。
两个样子点数、顺序一样，涂色纸照挂着的投影，所以纸上画的一笔在两个样子上落在同一处。

穿着的不靠眼睛调：直接从动物身体的公式往外鼓一层，骨头的权重也用身体自己的那一份，动起来和身体一起弯。
坐标是动物自己的：面朝 +X，左手边 +Y，z 朝上，单位米，静止姿势。只用 numpy，Blender 和普通 Python 都能跑。
"""
from dataclasses import dataclass
import numpy as np

A, B, C, D = 'main', 'second', 'trim', 'extra'


def vec(*a):
    return np.array(a, float)


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


def sm(a, b, x):
    t = np.clip((np.asarray(x, float) - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)


def ellipsoid(c, r):
    c, r = vec(*c), np.broadcast_to(np.asarray(r, float), 3)

    def f(p):
        q = (p - c) / r
        k0, k1 = np.linalg.norm(q, axis=-1), np.linalg.norm(q / r, axis=-1)
        return k0 * (k0 - 1) / np.maximum(k1, 1e-9)
    return f


def capsule(a, b, ra, rb):
    a, b = vec(*a), vec(*b)

    def f(p):
        t = np.clip((p - a) @ (b - a) / ((b - a) @ (b - a)), 0, 1)
        return np.linalg.norm(p - a - t[..., None] * (b - a), axis=-1) - (ra + (rb - ra) * t)
    return f


def union(fs, k):
    def f(p):
        d = fs[0](p)
        for g in fs[1:]:
            e = g(p)
            h = np.clip(.5 + .5 * (e - d) / k, 0, 1)
            d = e * (1 - h) + d * h - k * h * (1 - h)
        return d
    return f


class Rabbit:
    """和 forest/blender/src_v4_1/actors.py 的 rabbit() 是同一套公式，乘上它的大小。"""
    K = .490
    id = 'rabbit'
    head, skull = vec(.015, 0, .797), vec(.264, .328, .264)

    def __init__(s):
        k = s.K
        f = union([ellipsoid((0, 0, .84), (.35, .39, .42)), ellipsoid((.05, 0, .72), (.36, .41, .30)), capsule((0, .20, .62), (.0, .23, .22), .19, .165), capsule((0, -.20, .62), (.0, -.23, .22), .19, .165)], .10)
        s.body = lambda p: f(np.asarray(p) / k) * k
        h = union([ellipsoid((.03, 0, 1.63), (.54, .67, .54)), ellipsoid((.12, .30, 1.45), (.36, .30, .28)), ellipsoid((.12, -.30, 1.45), (.36, .30, .28))], .12)
        s.face = lambda p: h(np.asarray(p) / k) * k
        s.arm = {'R': (vec(.02, -.30, 1.00) * k, vec(.10, -.52, .72) * k, .130 * k), 'L': (vec(.02, .30, .96) * k, vec(.12, .62, .98) * k, .125 * k)}
        s.leg = {n: (vec(0, y * .20, .62) * k, vec(0, y * .23, .22) * k, .19 * k, .165 * k) for n, y in (('L', 1), ('R', -1))}
        s.foot = {n: (vec(.09, y * .25, .13) * k, vec(.35, .245, .20) * k) for n, y in (('L', 1), ('R', -1))}

    def trunk(s, p):
        """身子和两条腿之间怎么分，和模型一样。"""
        t = 1 - sm(.36 * s.K, .64 * s.K, p[:, 2])
        l = sm(-.07 * s.K, .07 * s.K, p[:, 1])
        return {'body': 1 - t, 'legL': t * l, 'legR': t * (1 - l)}


@dataclass
class Part:
    name: str
    region: str
    hang: np.ndarray
    wear: np.ndarray
    faces: np.ndarray
    bones: dict                 # 骨头 → 每个点多少
    cols: int
    twin: np.ndarray            # 背面的点对应正面哪个点（贴图用正面的）
    line: float = .036          # 描边外扩多少米；和兔子自己的线（.041）一样粗，App 凑近时一起收细
    lining: int = 0             # 最后几圈是里子，不描边


DETAIL = 1.      # 挂着的、画涂色纸时用细一点的网格（见 fine）；穿着的用 1


def even(n):
    return 2 * round(n * DETAIL / 2)


def denser(P, k):
    """圈与圈之间补上几圈，轮廓更圆。"""
    from scipy.interpolate import PchipInterpolator
    n = len(P)
    if k <= 1 or n < 3:
        return P
    return PchipInterpolator(np.arange(n), P, axis=0)(np.linspace(0, n - 1, round((n - 1) * k) + 1))


def around(n):
    """一圈的角度；和 x 轴对称。"""
    return (np.arange(n) + .5) * 2 * np.pi / n


def sheet(name, region, hang, wear, bones, line=.036, caps=(False, False), lining=0):
    """rings × cols 的点阵 → 四边形，面朝外。hang、wear 都是 (圈, 列, 3)。"""
    hang, wear = denser(np.asarray(hang, float), DETAIL), denser(np.asarray(wear, float), DETAIL)
    R, n = hang.shape[:2]
    i, j = np.meshgrid(np.arange(R - 1), np.arange(n), indexing='ij')
    f = np.stack([i * n + j, i * n + (j + 1) % n, (i + 1) * n + (j + 1) % n, (i + 1) * n + j], -1).reshape(-1, 4)
    h, w = hang.reshape(-1, 3), wear.reshape(-1, 3)
    tw = (np.arange(R)[:, None] * n + (n // 2 - 1 - np.arange(n)) % n)      # 前后对称：角度 a ↔ π − a
    front = np.cos(around(n)) > 0
    twin = np.where(front, np.arange(R * n).reshape(R, n), tw).ravel()
    for end, on in ((0, caps[0]), (R - 1, caps[1])):
        if on:
            k = len(h)
            h, w = np.vstack([h, hang[end].mean(0)]), np.vstack([w, wear[end].mean(0)])
            twin = np.append(twin, k)
            a, b = end * n + np.arange(n), end * n + (np.arange(n) + 1) % n
            f = np.vstack([f, np.stack([np.full(n, k), b, a, np.full(n, -1)], 1) if end == 0 else np.stack([np.full(n, k), a, b, np.full(n, -1)], 1)])
    q = np.where(f >= 0, f, f[:, :1])
    a, b, c, d = (w[q[:, k]] for k in range(4))
    m = w.mean(0)
    if (np.einsum('ij,ij->i', np.cross(c - a, d - b), (a + b + c + d) / 4 - m)).sum() < 0:
        f = np.where(f[:, 3:] >= 0, f[:, ::-1], f[:, [2, 1, 0, 3]])
    b = {k: np.asarray(v(w) if callable(v) else np.full(len(w), float(v))) for k, v in bones.items()} if isinstance(bones, dict) else bones(w)
    return Part(name, region, h, w, f, b, n, twin, line(w) if callable(line) else line, lining)


def reach(f, z, ang, out, cx=0.):
    """从 (cx, 0, z) 朝 ang 走多远，离表面正好 out。从外往里找，凹进去的地方不会卡住。"""
    z, ang, out = np.broadcast_arrays(np.asarray(z, float), ang, out)
    d = np.stack([np.cos(ang), np.sin(ang), 0 * ang], -1)
    o = np.stack([np.full(z.shape, cx), 0 * z, z], -1)
    r = np.full(z.shape, .55)
    for _ in range(70):
        g = f((o + d * r[..., None]).reshape(-1, 3)).reshape(z.shape) - out
        r = np.maximum(r - g * .8, .004)
    return r


def rims(n, z, r, thick, up=None, m=6):
    """领口、袖口、下摆那一圈卷边：z、r 是每个角度的高度和半径。返回 (m+1, n, 3)。"""
    a = around(n)
    out = []
    for t in np.arange(m + 1) * 2 * np.pi / m:
        q, h = r + thick * np.cos(t), z + (up or thick) * np.sin(t)
        out.append(np.stack([q * np.cos(a), q * np.sin(a), np.broadcast_to(h, a.shape)], -1))
    return np.array(out)


def fat(P, k):
    """一圈卷边在纸上宽一点，好涂；穿着的不变。"""
    c = P[:-1].mean(0)
    return c + (P - c) * k


def flat(P, x=.42):
    """挂着的样子前后压扁。"""
    return P * (x, 1, 1)


def well(P):
    """领口往里凹一点再封住。"""
    c = P[0].mean(0)
    return np.concatenate([[c + (P[0] - c) * (.86, .86, 1) - (0, 0, .022)], P])


# ---- 上衣 ----

def shoulder(p):
    """肩膀那里被袖子盖住，描边收细，免得从袖子里冒出来。"""
    return .036 - .030 * sm(.42, .47, p[:, 2]) - .016 * (1 - sm(.29, .35, p[:, 2]))      # 下摆也细一点，远看黑线才不会浮在裤子上

def falls(z, r):
    """布从肚子最鼓的地方直着垂下来，不往里收。z 从上到下。"""
    return np.maximum.accumulate(r, 0) * .82 + r * .18


def torso(w, name, region, zs, out, n=28, drop=True):
    n = even(n)
    a = around(n)
    Z = np.repeat(np.asarray(zs, float)[:, None], n, 1)
    r = reach(w.body, Z, a[None], np.asarray(out, float)[:, None] if np.ndim(out) else out)
    if drop:
        r = falls(Z, r)
    P = np.stack([r * np.cos(a), r * np.sin(a), Z], -1)
    return P, r


def frame(way):
    side = unit(np.cross(way, (1., 0, 0)))
    return np.cross(side, way), side          # 前、旁


def sleeve(w, s, region, trim, long, grow, cuff, n=10):
    """一只袖子：肩膀那头是圆的，藏在衣服里，绕着肩关节转也不会裂开。"""
    n = even(n)
    k = 1 if s == 'L' else -1
    a, b, ra = w.arm[s]
    L = np.linalg.norm(b - a)
    ha, hb = vec(0, k * .165, .474), vec(0, k * .315, .424) if long < .8 else vec(0, k * .275, .345)      # 挂着时往斜下方伸，长袖垂得低
    ang = around(n)

    wide = lambda t: np.where(t > 0, t * (2.4 if long < .5 else 1.75 if long < .8 else 1.95), t)      # 挂着时袖子细一点、长一点

    def tube(ts, rs, a, b):
        way = unit(b - a)
        fr, sd = frame(way)
        return np.array([a + way * t + r * (np.cos(ang)[:, None] * fr + np.sin(ang)[:, None] * sd) for t, r in zip(ts, rs)])
    end = L * long
    base = ra + .010
    ts = np.array([-.80 * base, -.45 * base, .18 * L, end * .72, end])
    rs = np.array([.60 * base, .92 * base, base + grow * .5, base + grow * .9, base + grow])
    cloth = sheet('sleeve' + s, region, flat(tube(wide(ts), rs * .74, ha, hb), .5) - (.065, 0, 0), tube(ts, rs, a, b), {'arm' + s: 1.}, caps=(True, False))
    r = rs[-1]
    end_ = r * .74
    cts = end + np.array([-.35, -1., -.1, .9, .5, .2]) * cuff
    crs = r + np.array([-.6, .3, 1., .35, -.8, -1.6]) * cuff
    crs[-1] = ra * .80
    band = sheet('cuff' + s, trim, flat(tube(wide(np.full(6, end)) + (cts - end) * 2.2, end_ + (crs - r), ha, hb), .5) - (.065, 0, 0), tube(cts, crs, a, b), {'arm' + s: 1.}, caps=(False, True))
    return [cloth, band]


def tshirt(w):
    zs = np.array([.548, .528, .512, .490, .452, .402, .358, .320, .298, .288])
    out = np.array([.006, .014, .018, .022, .024, .025, .025, .026, .027, .019])
    P, r = torso(w, 'body', A, zs, out, 26)
    n = even(20)
    R = rims(n, .531 + .006 * np.cos(around(n) + np.pi), reach(w.body, np.full(n, .528), around(n), .019), .012)
    c = P[-1].mean(0)
    P = np.concatenate([P, [c + (P[-1] - c) * (.90, .90, 1) + (0, 0, .006), c + (P[-1] - c) * (.76, .76, 1) + (0, 0, .012)]])      # 下摆往里折，才有边线，也不透光
    return [sheet('body', A, flat(well(P)), well(P), w.trunk, line=shoulder, caps=(True, False)), sheet('collar', C, flat(fat(R, 1.4), .5), R, {'body': 1.})] + sleeve(w, 'L', B, C, .60, .016, .010) + sleeve(w, 'R', B, C, .60, .016, .010)


def sweater(w):
    zs = np.array([.548, .522, .492, .452, .402, .360, .325, .305, .296])
    out = np.array([.010, .021, .030, .034, .036, .036, .036, .034, .026])
    P, r = torso(w, 'body', A, zs, out, 22)
    n = even(18)
    a = around(n)
    R = rims(n, .534 + .004 * np.cos(a + np.pi), reach(w.body, np.full(n, .528), a, .024), .021, .018, 5)
    H = rims(n, np.full(n, .290), reach(w.body, np.full(n, .345), a, .026), .016, .020, 4)
    return [sheet('body', A, flat(well(P)), well(P), w.trunk, line=shoulder, caps=(True, False)), sheet('collar', C, flat(fat(R, 1.7), .5), R, {'body': 1.}), sheet('hem', C, flat(fat(H, 1.5)), H, w.trunk)] + sleeve(w, 'L', B, C, .98, .022, .015) + sleeve(w, 'R', B, C, .98, .022, .015)


# ---- 下装 ----

def waist(w, z, out, thick, n=24):
    n = even(n)
    a = around(n)
    return rims(n, np.full(n, z), reach(w.body, np.full(n, z), a, out), thick, thick * 1.5, 5)


def legs(w, region, trim, low, wide, cuff, n=16):
    n = even(n)
    out = []
    for s, k in (('L', 1), ('R', -1)):
        a, b, ra, rb = w.leg[s]
        ang = around(n)

        def rings(zs, rs):
            P = []
            for z, r in zip(zs, rs):
                c = a + (b - a) * np.clip((a[2] - z) / (a[2] - b[2]), 0, 1.4)
                y = c[1] + r * np.sin(ang)
                P.append(np.stack([c[0] + r * np.cos(ang), k * np.maximum(k * y, .0025), np.full(n, z)], -1))      # 两条裤腿中间不互相穿过去
            return np.array(P)
        r0 = ra + .006
        zs = np.array([.292, .262, .5 * (.262 + low), low + .006, low])
        rs = np.array([r0 - .010, r0 + .004, r0 + wide * .6, r0 + wide, r0 + wide - .002])
        P = rings(zs, rs)
        hang = lambda P: flat(P + (0, k * .012 * 1, 0), .5)
        out.append(sheet('leg' + s, region, hang(P), P, w.trunk))
        c = low + np.array([1., .8, -.1, -.9, -.8, .2]) * cuff
        q = rs[-1] + np.array([-.7, .55, 1., .5, -.7, -2.]) * cuff
        P = rings(c, q)
        out.append(sheet('turn' + s, trim, hang(P), P, w.trunk, caps=(False, True)))
    return out


def seat(w, region, top, n=28):
    zs = np.array([top, .335, .305, .275, .245, .212])
    P, r = torso(w, 'seat', region, zs, np.array([.007, .009, .010, .011, .009, .006]), n, drop=False)
    for i in range(1, len(r)):                      # 裤裆那里别跟着两腿之间的缝凹进去
        r[i] = np.maximum(r[i], r[i - 1] * .95)
    c = around(r.shape[1])
    P = np.stack([r * np.cos(c), P[..., 1], P[..., 2]], -1)
    return sheet('seat', region, flat(P, .5), P, w.trunk, caps=(False, True))


def shorts(w):
    W = waist(w, .362, .009, .008)
    return [seat(w, A, .368), sheet('waist', B, flat(W, .5), W, {'body': 1.})] + legs(w, A, C, .188, .016, .011)


def pants(w):
    W = waist(w, .362, .009, .008)
    parts = [seat(w, A, .368), sheet('waist', B, flat(W, .5), W, {'body': 1.})] + legs(w, A, C, .128, .020, .012)
    for p in parts:      # 兔子的腿短，纸上把裤腿拉长、分开，才认得出是长裤
        z = p.hang[:, 2].copy()
        d = np.maximum(.262 - z, 0)
        p.hang[:, 2] = z - d * 1.9
        if p.name[-1] in 'LR':
            k = 1 if p.name[-1] == 'L' else -1
            p.hang[:, 1] = k * (.108 + (np.abs(p.hang[:, 1]) - .108) * (1 - 1.0 * d)) + k * d * .22
    return parts


def swing(w, much=.72):
    """裙摆跟着两条腿晃一点。"""
    def f(p):
        t, l = much * (1 - sm(.15, .31, p[:, 2])), sm(-.12, .12, p[:, 1])
        return {'body': 1 - t, 'legL': t * l, 'legR': t * (1 - l)}
    return f


def flare(w, zs, rx, ry, folds, deep, n=32, wave0=.35):
    n = even(n)
    a = around(n)
    P = []
    for i, (z, x, y) in enumerate(zip(zs, rx, ry)):
        t = max(0, i / (len(zs) - 1) - wave0) / (1 - wave0)
        s = 1 + deep * t * np.cos(folds * a)
        P.append(np.stack([x * s * np.cos(a), y * s * np.sin(a), np.full(n, z)], -1))
    return np.array(P)


def hollow(P):
    """裙子的里子：从下摆往里翻，一直到腰。坐下时前摆会翘起来，看到的是里子，不是描边。"""
    top, mid, hem = P[0], P[len(P) // 2], P[-1]
    inn = lambda R, k, h: np.concatenate([(R.mean(0) + (R - R.mean(0)) * (k, k, 1) + (0, 0, h))[None]])
    return np.concatenate([P, inn(hem, .955, .004), inn(mid, .93, 0), inn(top, .86, -.01)])


def skirt(w):
    P = flare(w, [.352, .325, .292, .258, .214, .168, .136], [.200, .204, .207, .230, .254, .275, .284], [.210, .214, .217, .242, .270, .293, .302], 10, .036, wave0=.45)
    a = around(P.shape[1])
    for i, o in enumerate((.007, .010, .014)):     # 上半截贴着身子，前后不一样鼓
        q = reach(w.body, P[i, :, 2], a, o)
        P[i, :, :2] = np.stack([q * np.cos(a), q * np.sin(a)], -1)
    W = waist(w, .357, .011, .008, 28)
    return [sheet('skirt', A, flat(hollow(P), .5), hollow(P), swing(w), caps=(False, True), lining=3), sheet('waist', B, flat(fat(W, 1.25), .56), W, {'body': 1.})]


def dress(w):
    zs = np.array([.548, .520, .485, .430, .372])
    P, r = torso(w, 'top', B, zs, np.array([.006, .015, .019, .021, .019]), 22)
    Q = flare(w, [.390, .360, .300, .230, .152], [.196, .224, .250, .276, .298], [.208, .237, .266, .294, .318], 6, .040, 24)
    Q[..., 0] *= np.where(Q[..., 0] < 0, .86, 1)      # 后面收一点，尾巴露得出来
    Q = hollow(Q)
    n = even(18)
    a = around(n)
    R = rims(n, .531 + .006 * np.cos(a + np.pi), reach(w.body, np.full(n, .528), a, .018), .012, None, 4)
    T = rims(n, np.full(n, .382), reach(w.body, np.full(n, .382), a, .023), .012, .017, 4)
    return [sheet('top', B, flat(well(P)), well(P), w.trunk, line=shoulder, caps=(True, False)), sheet('skirt', A, flat(Q, .42), Q, swing(w, .30), caps=(False, True), lining=3), sheet('collar', C, flat(fat(R, 1.4), .5), R, {'body': 1.}), sheet('belt', C, flat(fat(T, 1.3), .56), T, {'body': 1.})] + sleeve(w, 'L', B, C, .42, .020, .009) + sleeve(w, 'R', B, C, .42, .020, .009)


# ---- 帽子 ----

def cap(w):
    """鸭舌帽。耳朵从帽子里穿出来，帽檐在眼睛上面。"""
    n, c = even(32), w.head
    a = around(n)
    front = np.cos(a)
    rim = .948 + .008 * front                       # 帽口前面高一点
    P = []
    edge0 = reach(w.face, rim, a, .014, c[0])
    for t in (0, .07, .20, .36, .52, .68, .83, .95):
        k = np.pi / 2 * t
        z = rim + .162 * np.sin(k)
        r = edge0 * np.cos(k) ** .82                      # 圆鼓鼓的帽身，再保证哪里都不低于头顶
        r = np.maximum(r, reach(w.face, np.minimum(z, 1.056), a, .010, c[0]) * (z < 1.056))
        P.append(np.stack([c[0] + r * np.cos(a), r * np.sin(a), z], -1))
    P = np.array(P)[::-1]
    dome = sheet('dome', A, flat(P - (c[0], 0, 0), .8), P, {'head': 1.}, caps=(True, False))
    # 帽檐：一片月牙，上下两层连成一圈
    m, wide = 2 * even(12), 1.02
    b = np.linspace(-wide, wide, m // 2)
    base = reach(w.face, .948 + .008 * np.cos(b), b, .012, c[0])
    def edge(t, up):
        far = .150 * t * np.cos(b / wide * np.pi / 2) ** .5
        z = .948 + .008 * np.cos(b) + .010 + up - .13 * far - .7 * far ** 2
        return np.stack([c[0] + base * np.cos(b) + far, base * np.sin(b) * (1 + .10 * t), z], -1)
    L = []
    for t, h in ((-.12, .006), (0, .008), (.35, .008), (.7, .007), (.93, .006), (1., .0015)):
        q = edge(max(t, 0), h) - (.02 * (t < 0), 0, 0)
        L.append(np.concatenate([q, edge(max(t, 0), -h)[::-1] - (.02 * (t < 0), 0, 0)]))
    L = np.array(L)
    Q = L - (c[0], 0, 0)
    drop = np.maximum(Q[..., 0] - .18, 0)           # 挂着时帽檐往下斜，纸上才画得开
    H = Q * (.8, 1, 1) - np.stack([0 * drop, 0 * drop, drop * .30], -1)
    brim = sheet('brim', B, H, L, {'head': 1.}, caps=(False, True))
    k = np.arange(m)
    rows = len(brim.wear) // m
    brim.twin = np.append((np.arange(rows)[:, None] * m + np.where(k < m // 2, k, m - 1 - k)).ravel(), rows * m)
    k = around(10)
    top = P[0].mean(0)
    U = np.array([np.stack([top[0] + r * np.cos(k), r * np.sin(k), np.full(10, top[2] + h)], -1) for r, h in ((.010, .018), (.022, .013), (.027, .003), (.022, -.008))])
    button = sheet('button', C, flat(U - (c[0], 0, 0), .8), U, {'head': 1.}, caps=(True, False))
    # 挂着时转过 34 度，帽檐伸向一边，一眼认得出；看不见的那半边用看得见的镜像
    step = 3
    g = step * 2 * np.pi / 32
    R = np.array([[np.cos(g), -np.sin(g), 0], [np.sin(g), np.cos(g), 0], [0, 0, 1]])
    if DETAIL == 1:
        k = np.arange(n)
        far = np.cos(a + g) <= 1e-6
        col = np.where(far, (n // 2 - 1 - k - 2 * step) % n, k)
        rows = len(P)
        dome.twin = np.append((np.arange(rows)[:, None] * n + col).ravel(), rows * n)
    for p in (dome, brim, button):
        p.hang = p.hang * (1.25, 1, 1) @ R.T
    return [dome, brim, button]


# ---- 袜子 ----

def foot_rings(w, s, xs, out, n, side=1):
    """沿着脚的方向切一圈一圈。角度 0 朝脚的外侧。"""
    c, r = w.foot[s]
    a = around(n)
    k = 1 if s == 'L' else -1
    P = []
    for x, o in zip(xs, out):
        R = r + o
        q = np.sqrt(max(1 - (x / 1.0) ** 2, .0))
        P.append(np.stack([np.full(n, c[0] + x * R[0]), c[1] + k * R[1] * q * np.cos(a), np.maximum(c[2] + R[2] * q * np.sin(a), -.006)], -1))
    return np.array(P)


def sideways(P, c, s, flat_=.8, up=False):
    """袜子挂着时侧面朝外：脚尖朝左，一双并排。"""
    k = 1 if s == 'L' else -1
    q = P - (c[0], c[1], 0)
    if up:
        t = (P[..., 2] - .108) / (.163 - .108)
        q = q * (1, 1, 0) * .72 + np.stack([0 * t + .015, 0 * t, .05 + .27 * t], -1)
    else:
        q = q * (.80, .72, .74)
    return np.stack([k * q[..., 1] * flat_, -q[..., 0] + k * .165, q[..., 2]], -1)


def sock(w):
    out = []
    for s in 'LR':
        c, r = w.foot[s]
        n = even(14)
        bone = {'foot' + s: 1.}
        for name, reg, xs, o, caps in (('toe', B, (.985, .90, .74, .56), (.007, .010, .011, .010), (True, False)), ('foot', A, (.56, .25, -.1, -.42, -.62), (.008,) * 5, (False, False)), ('heel', B, (-.62, -.80, -.93, -.99), (.010, .011, .010, .007), (False, True))):
            P = foot_rings(w, s, xs, o, n)
            out.append(sheet(name + s, reg, sideways(P, c, s), P, bone, caps=caps))
        # 袜筒：角度 0 也朝外侧
        a, b, ra, rb = w.leg[s]
        k = 1 if s == 'L' else -1
        ang = around(n)
        ring = lambda z, q: np.stack([(a + (b - a) * np.clip((a[2] - z) / (a[2] - b[2]), 0, 1.5))[0] + q * np.sin(ang), (a + (b - a) * np.clip((a[2] - z) / (a[2] - b[2]), 0, 1.5))[1] + k * q * np.cos(ang), np.full(n, z)], -1)
        P = np.array([ring(z, q) for z, q in ((.100, .091), (.106, .091), (.111, .091), (.116, .091), (.132, .091), (.146, .092))])
        out.append(sheet('leg' + s, A, sideways(P, c, s, up=True), P, bone))
        P = np.array([ring(.150 + dz, .118 + q) * (1.12, 1, 1) + (.030, 0, 0) for dz, q in ((-.026, -.004), (-.022, .012), (0, .020), (.018, .014), (.022, -.004), (.010, -.034))])
        P[..., 2] -= .13 * np.maximum(P[..., 0] - .06, 0)      # 前面搭在脚背上，站着也看得见
        H = np.array([ring(.163 + dz, .096 + q) for dz, q in ((-.012, -.002), (-.010, .006), (0, .009), (.009, .006), (.011, -.003), (.004, -.014))])      # 纸上是直直的一圈
        out.append(sheet('top' + s, C, sideways(H, c, s, up=True), P, bone, caps=(False, True)))
    return out


# ---- 鞋子（纸是镇上那双旧的，挂着的样子照它的模型来，色块名字也用它的）----

def shoes(w):
    toe, heel = ellipsoid((.115, 0, .095), (.120, .100, .080)), ellipsoid((-.065, 0, .135), (.115, .088, .125))
    old = union([toe, heel], .05)
    sole = union([ellipsoid((.115, 0, .035), (.138, .118, .050)), ellipsoid((-.065, 0, .035), (.132, .104, .050))], .05)
    out = []
    for s in 'LR':
        k, (c, r) = 1 if s == 'L' else -1, w.foot[s]
        n = even(16)
        a = around(n)
        bone = {'foot' + s: 1.}
        side = np.stack([0 * a, np.cos(a), np.sin(a)], -1)

        def slice_(f, x, z0):
            """旧鞋在前后位置 x 的一圈。"""
            o, t = np.array([x, 0, z0]), np.full(n, .30)
            for _ in range(60):
                t = np.maximum(t - f(o + side * t[:, None]) * .8, .002)
            return o + side * t[:, None]
        xs = np.array([.985, .90, .72, .46, .12, -.22, -.55, -.80, -.95])
        H = np.array([slice_(old, .028 + .200 * x, .100 + .020 * (x < 0)) for x in xs])
        P = foot_rings(w, s, xs, np.array([.014, .019, .022, .022, .022, .022, .022, .021, .016]), n)
        P[..., 2] = np.maximum(P[..., 2], .004)
        place = lambda Q: Q * (1, k, 1) + (0, k * .145, 0)
        out.append(sheet('shoe' + s, 'shoe', place(H), P, bone, line=.030, caps=(True, True)))
        # 鞋口：一圈软边，围着脚脖子
        ang = around(even(14))
        ax, ay = w.leg[s][1][:2]
        ring = lambda R, z: np.stack([ax + R * np.cos(ang), ay + R * np.sin(ang), np.full(len(ang), z)], -1)
        old_ring = lambda R, z: np.stack([-.070 + R * 1.25 * np.cos(ang), R * np.sin(ang), np.full(len(ang), z)], -1)
        P = np.array([ring(R, z) for R, z in ((.112, .100), (.115, .128), (.109, .140), (.100, .134))])
        H = np.array([old_ring(R, z) for R, z in ((.080, .170), (.078, .205), (.072, .220), (.066, .215))])
        out.append(sheet('mouth' + s, 'shoe', H + (0, k * .145, 0), P, bone, line=.030, caps=(False, True)))
        # 鞋底
        m = even(18)
        b = around(m)
        foot = lambda g, z: np.stack([c[0] + (r[0] + g) * np.cos(b), c[1] + (r[1] + g) * np.sin(b), np.full(m, z)], -1)
        o = np.stack([np.cos(b), np.sin(b), 0 * b], -1)

        def round_(z):
            t = np.full(m, .30)
            for _ in range(60):
                t = np.maximum(t - sole(np.array([.028, 0, z]) + o * t[:, None]) * .8, .002)
            return np.array([.028, k * .145, z]) + o * t[:, None]
        P = np.array([foot(g, z) for g, z in ((.010, .040), (.026, .034), (.030, .012), (.024, -.013))])
        H = np.array([round_(z) for z in (.074, .060, .035, .006)])
        out.append(sheet('sole' + s, 'sole', H, P, bone, line=.030, caps=(False, True)))
        # 两根鞋带，横在脚背上
        for j, (x, y0, z0) in enumerate(((.42, .055, .196), (.68, .110, .186))):
            q = np.linspace(-.62, .62, 5)
            top = np.sqrt(1 - x * x)
            line = np.stack([np.full(5, c[0] + x * (r[0] + .022)), c[1] + (r[1] + .024) * top * np.sin(q), c[2] + (r[2] + .026) * top * np.cos(q)], -1)
            was = np.stack([np.full(5, y0), k * .145 + np.linspace(-.052, .052, 5), z0 - .022 * np.linspace(-1, 1, 5) ** 2], -1)
            e = around(6)
            tube = lambda L, R: np.array([p + R * h * np.stack([np.cos(e), 0 * e, np.sin(e)], -1) for p, h in zip(L, (.55, 1, 1, 1, .55))])
            out.append(sheet(f'lace{j}{s}', 'lace', tube(was, .017), tube(line, .013), bone, line=.010, caps=(True, True)))
    for p in out:
        p.twin = np.arange(len(p.wear))           # 纸上是从正前方看的，没有镜像
    return out


# 编号 → (怎么做, 穿在哪, 念什么, 中文, 挂着时左右、上下各拉长几倍)
WEAR = {
    'tshirt': (tshirt, 'top', 'T-shirt', 'T 恤', (.90, 1.30)),
    'cap': (cap, 'head', 'cap', '帽子', (1, 1.28)),
    'shorts': (shorts, 'bottom', 'shorts', '短裤', (.88, 1.20)),
    'skirt': (skirt, 'bottom', 'skirt', '半身裙', (.92, 1.35)),
    'sweater': (sweater, 'top', 'sweater', '毛衣', (.90, 1.30)),
    'socks': (sock, 'socks', 'sock', '袜子', (1, 1)),
    'dress': (dress, 'whole', 'dress', '连衣裙', (.88, 1.18)),
    'pants': (pants, 'bottom', 'pants', '长裤', (.80, 1.42)),
    'shoes': (shoes, 'shoes', 'shoe', '鞋子', (1, 1)),
}


def make(id, animal, detail=1.):
    """一件衣服的所有零件。detail 大于 1：网格细一点，挂着的和涂色纸用。"""
    global DETAIL
    DETAIL = detail
    try:
        parts = WEAR[id][0](animal)
    finally:
        DETAIL = 1.
    y, z = WEAR[id][4]
    for p in parts:
        p.hang = p.hang * (1, y, z)
    return parts
