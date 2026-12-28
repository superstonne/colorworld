"""书桌、椅子、书包、垃圾桶和文具：海底和玩具房共用。尺寸按孩子看得清放大过，说明见各函数。

世界的 world.py 里：parts, marks = school.make('pencil', p, k)。p 是底面中心，正面朝 -Y。
文具都是竖着站的：放桌上、桌下、椅下、书包里、桶里只要平移，不用转。色块名改了孩子的旧画会对不上。
"""
from kit import *

TABLE = .78      # 桌面高
SEAT = .72       # 椅面高
BAG = (.60, .05, .26)       # 书包口高、口的中心偏后、里面能放多深
BIN = (.76, .0, .34)        # 桶口高、口的中心、里面能放多深


def rbox(c, half, r=.05, n=16):
    x, y, z = half
    P = soft([(-x + r, -z + r), (x - r, -z + r), (x - r, z - r), (-x + r, z - r)], .008, n)
    v, f, nn = plate(P, y - r, r, arc=2, inner=(.5,))
    return v + vec(*c), f, nn


def star5(R, k=.55):
    return [(R * (1 if i % 2 == 0 else k) * cos(radians(90 + 36 * i)), R * (1 if i % 2 == 0 else k) * sin(radians(90 + 36 * i))) for i in range(10)]


def one(s):
    """一件东西的各部分贴在一起，相接处不另画线。"""
    for o in s:
        o.noseam = True
    return s


def stack(rows, n=30):
    """一节一节往上摞的圆柱：(色块, 下半径, 上半径, 下 z, 上 z)。"""
    return [Solid(turned((0, 0, 0), [(0, a), (r0, a), (r1, b), (0, b)], min(.014, .45 * min(r0, r1), .3 * (b - a)), n, .1), reg) for reg, r0, r1, a, b in rows]


def revolve(P, n=44):
    """绕竖轴转一圈，P 从底面中心沿外壁向上、再沿内壁向下，可以是空心的。"""
    a = np.linspace(0, 2 * pi, n + 1)[:-1]
    m = len(P)
    v = np.array([(max(x, .0005) * cos(t), max(x, .0005) * sin(t), z) for t in a for x, z in P])
    f = np.array([(i * m + j, (i + 1) % n * m + j, (i + 1) % n * m + j + 1, i * m + j + 1) for i in range(n) for j in range(m - 1)])
    return v, f, normals(v, f)


def loft(P, n=56):
    """圆角方的口袋：P 是一圈圈 (半宽, 半厚, 高)，先沿外壁向上、再沿内壁向下。"""
    a = np.linspace(0, 2 * pi, n + 1)[:-1]
    c, d = np.sign(np.cos(a)) * np.abs(np.cos(a)) ** .42, np.sign(np.sin(a)) * np.abs(np.sin(a)) ** .42
    m = len(P)
    v = np.array([(max(x, .0005) * c[i], max(y, .0005) * d[i], z) for i in range(n) for x, y, z in P])
    f = np.array([(i * m + j, (i + 1) % n * m + j, (i + 1) % n * m + j + 1, i * m + j + 1) for i in range(n) for j in range(m - 1)])
    return v, f, normals(v, f)


def pencil():
    """六棱的长铅笔，削口是波浪形的，笔尖朝上。"""
    z = np.r_[np.linspace(.13, .34, 6), np.linspace(.352, .412, 11), np.linspace(.428, .52, 6)]
    rr = np.where(z < .375, .058, .058 - (z - .375) / .145 * .049)
    n, a = 48, np.linspace(0, 2 * pi, 49)[:-1]
    six = lambda t: .97 / np.cos((np.degrees(t) + 30) % 60 / 180 * pi - pi / 6) * .5 + .5      # 圆角的六边形
    v, f, _ = revolve(list(zip(rr, z)) + [(0, .526)], n)
    v = v * np.stack([np.where(v[:, 2] < .40, six(np.arctan2(v[:, 1], v[:, 0])), 1)] * 2 + [np.ones(len(v))], 1)
    def reg(p):
        t = np.arctan2(p[:, 1], p[:, 0])
        return np.where(p[:, 2] > .468, 2, np.where(p[:, 2] > .382 + .013 * np.cos(6 * t + pi), 1, 0))
    s = stack((('eraser', .056, .058, 0, .085), ('band', .066, .066, .075, .140))) + [Solid((v, f, normals(v, f)), ['body', 'wood', 'tip'], reg=reg)]
    return one(s), []


def crayon():
    """粗短的蜡笔，头是平的，外面包一圈纸。"""
    s = one(stack((('wax', .078, .078, 0, .055), ('paper', .088, .088, .045, .310), ('wax', .078, .078, .300, .345), ('wax', .058, .044, .335, .420))))
    a = np.radians(np.linspace(-150, -30, 14))
    return s, [dict(p=np.stack([.090 * np.cos(a), .090 * np.sin(a), z + .012 * np.sin(np.linspace(0, 6 * pi, 14)) * (i == 1)], 1), on='paper', w=.7, taper=.9) for i, z in enumerate((.095, .18, .265))]


def pen():
    """钢笔：长笔杆，宽笔夹，金色的笔尖朝上。"""
    s = stack((('cap', .058, .064, 0, .205), ('ring', .074, .074, .195, .235), ('body', .062, .056, .225, .365), ('grip', .046, .038, .355, .420)))
    nib = soft([(-.038, .0), (.038, .0), (.058, .045), (.0, .155), (-.058, .045)], .008, 40)
    s.append(Solid(plate(nib, .006, .014, arc=2), 'nib').moved(t=(0, 0, .405)))
    s.append(Solid(plate(soft([(-.021, .05), (.021, .05), (.021, .200), (-.021, .200)], .012, 24), .008, .010, arc=2), 'ring', ink=.6).moved(t=(0, -.066, 0)))
    return one(s), [dict(p=np.array([(0, -.024, .465), (0, -.024, .540)]), on='nib', w=.55, taper=.7)]


def ruler():
    s = [Solid(rbox((0, 0, .275), (.082, .022, .275), .016, 40), 'ruler')]
    m = [dict(p=np.array([(-.076, -.0235, z), (-.076 + (.078 if i % 2 == 0 else .045), -.0235, z)]), on='ruler', w=.6, taper=.9) for i, z in enumerate(np.linspace(.06, .49, 9))]
    return s, m


def book():
    """厚厚的一本，转过来一点，书脊和书页都看得见。"""
    s = [Solid(rbox((.004, .0, .215), (.160, .066, .195), .012, 24), 'page')]
    s += [Solid(rbox((0, y, .22), (.178, .017, .22), .014, 26), 'cover') for y in (-.076, .076)]
    s.append(Solid(rbox((-.168, 0, .22), (.020, .093, .22), .016, 24), 'back'))
    s.append(Solid(plate(soft(star5(.100), .01, 36), .006, .012, arc=2), 'star', ink=.7).moved(t=(.012, -.099, .23)))
    R = rot((0, 0, 1), 30)
    return one([o.moved(R) for o in s]), []


def table():
    s = [Solid(rbox((0, 0, TABLE - .045), (.74, .36, .045), .04, 34), 'top')]
    for x in (-1, 1):
        for y in (-1, 1):
            s.append(Solid(sweep([(x * (.60 if y < 0 else .44), y * .24, TABLE - .07), (x * (.64 if y < 0 else .46), y * .26, -.03)], .050, n=6, m=10), 'leg'))
    return one(s), []


def chair():
    s = [Solid(rbox((0, 0, SEAT - .045), (.40, .34, .045), .035, 28), 'seat')]
    for x in (-.31, .31):
        s.append(Solid(sweep([(x, -.26, SEAT - .04), (x * 1.06, -.28, -.03)], .045, n=6, m=9), 'leg'))
        s.append(Solid(sweep([(x * 1.04, .31, -.03), (x, .29, SEAT), (x, .33, 1.12)], .050, n=10, m=9), 'leg'))
    s.append(Solid(rbox((0, .270, 1.08), (.385, .040, .165), .035, 30), 'back'))
    return one(s), []


def bag():
    """背包：口朝上敞着，盖子翻在后面，前面一个小口袋。"""
    H, y0, deep = BAG
    b = H - deep - .04
    out = [(.0, .0, .0), (.16, .10, .0), (.29, .17, .0), (.335, .215, .03), (.355, .235, .09)] + [(.36 - .012 * u, .24 - .010 * u, .09 + (H - .09) * u) for u in np.linspace(.12, 1, 8)]
    ins = [(.300, .180, z) for z in np.linspace(H, b + .02, 7)] + [(.15, .09, b), (0, 0, b)]
    s = [Solid(loft(out + ins), ['bag', 'inside'], reg=lambda p: ((np.abs(p[:, 0] / .343) ** 5 + np.abs(p[:, 1] / .223) ** 5 < 1) & (p[:, 2] > b - .02)).astype(int))]
    s.append(Solid(rbox((0, .27, H + .13), (.31, .035, .19), .030, 34), 'flap').moved(rot((1, 0, 0), -12), (0, -.05, .06)))
    s.append(Solid(rbox((0, -.255, .19), (.235, .060, .135), .045, 30), 'pocket'))
    s[-1].noring = True
    s.append(Solid(ball((0, -.318, .245), .042, None, 14, 9), 'button', ink=.7))
    for x in (-1, 1):
        s.append(Solid(sweep([(x * .34, .16, H - .06), (x * .47, .06, .38), (x * .36, .10, .10)], .045, .030, side=(0, 1, 0), n=16, m=9), 'strap'))
    return one(s), []


def bin():
    """敞口的垃圾桶，盖子靠在后面。"""
    H, _, deep = BIN
    r = lambda z: .255 + .075 * z / H
    b = H - deep - .03
    out = [(0, .0), (.12, .0), (.235, .0), (.255, .02)] + [(r(z), z) for z in np.linspace(.08, H, 9)]
    ins = [(r(z) - .055, z) for z in np.linspace(H, b + .02, 7)] + [(.12, b), (0, b)]
    s = [Solid(revolve(out + ins), ['bin', 'inside'], reg=lambda p: ((np.hypot(p[:, 0], p[:, 1]) < r(p[:, 2]) - .010) & (p[:, 2] > b - .02)).astype(int))]
    a = np.linspace(0, 2 * pi, 49)
    s.append(Solid(sweep(np.stack([.320 * np.cos(a), .320 * np.sin(a), 0 * a + H], 1), .034, .034, side=(0, 0, 1), n=48, m=9), 'rim'))
    s.append(Solid(turned((0, 0, 0), [(0, 0), (.345, 0), (.32, .05), (.10, .09), (0, .09)], .02, 40, .12), 'lid').moved(rot((1, 0, 0), 78), (0, .44, H + .12)))
    s.append(Solid(rbox((0, -.300, .045), (.085, .075, .030), .022, 24), 'pedal'))
    ln = [dict(p=np.array([(1.004 * r(z) * sin(q), -1.004 * r(z) * cos(q), z) for z in np.linspace(.17, H - .13, 8)]), on='bin', w=.7, taper=.8) for q in np.radians((-52, -26, 0, 26, 52))]
    return one(s), ln


ALL = dict(pencil=pencil, crayon=crayon, pen=pen, ruler=ruler, book=book, table=table, chair=chair, bag=bag, bin=bin)


SMALL = ('pencil', 'crayon', 'pen', 'ruler', 'book')


def make(id, p, k=1., turn=0.):
    s, m = ALL[id]()
    k *= 1.18 if id in SMALL else 1.      # 文具约 0.52 到 0.61 米高，全景里也认得出
    p, R = vec(*p), rot((0, 0, 1), turn)
    out = []
    for o in s:
        q = o.moved(R, p, k)
        for a in ('noseam', 'clean', 'noring'):
            if hasattr(o, a):
                setattr(q, a, getattr(o, a))
        if o.reg is not None:
            q.reg = lambda v, r=o.reg: r((v - p) @ R / k)
        out.append(q)
    return out, [dict(q, p=(q['p'] * k) @ R.T + p) for q in m]
