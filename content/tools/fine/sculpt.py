"""每个元素的浮雕，单位都是画板像素（1600×1200）。正数鼓起来，负数凹下去。照着海螺设计图定的位置。"""
import numpy as np
from scipy import ndimage
yy, xx = np.mgrid[0:1200, 0:1600].astype(float)
step = lambda x: (lambda t: t * t * (3 - 2 * t))(np.clip(x, 0, 1))
def seg(pts):      # 到折线的距离
    d = np.full(xx.shape, 1e9)
    for (ax, ay), (bx, by) in zip(pts, pts[1:]):
        vx, vy = bx - ax, by - ay; t = np.clip(((xx - ax) * vx + (yy - ay) * vy) / max(vx * vx + vy * vy, 1e-9), 0, 1); d = np.minimum(d, np.hypot(xx - ax - t * vx, yy - ay - t * vy))
    return d
groove = lambda pts, w, d: -d * np.exp(-(seg(pts) / w) ** 2)
def curve(p0, p1, p2, n=10): t = np.linspace(0, 1, n)[:, None]; return ((1 - t) ** 2 * np.array(p0) + 2 * t * (1 - t) * np.array(p1) + t * t * np.array(p2)).tolist()
dome = lambda x, y, rx, ry, h: h * np.sqrt(np.clip(1 - ((xx - x) / rx) ** 2 - ((yy - y) / ry) ** 2, 0, 1))
plate = lambda x, y, rx, ry, h, e=.25: h * step((1 - np.hypot((xx - x) / rx, (yy - y) / ry)) / e)

class Paper:
    def __init__(s, reg, line, actor):
        s.reg, s.line = reg, line; edge = np.zeros(reg.shape, bool); edge[:-1] |= reg[:-1] != reg[1:]; edge[:, :-1] |= reg[:, :-1] != reg[:, 1:]
        s.wall = edge if actor else edge | line; s.d = ndimage.distance_transform_edt(~s.wall & (reg > 0)); s.comp, s.n = ndimage.label(s.d > 2)
    def at(s, x, y): return s.comp == s.comp[int(y), int(x)]
    def puff(s, m, h, w): return np.where(m, h * step(s.d / w), 0)
    def pillow(s, m, h): t = np.clip(s.d / s.d[m].max(), 0, 1); return np.where(m, h * np.sin(np.pi / 2 * step(t * .5) * 2), 0)      # 整块圆圆地鼓起来，边上不陡
    def hollow(s, m, depth, wide=.6, long=.84, up=.04):       # 一个干净的椭圆浅窝，顺着这块的长轴
        y, x = np.nonzero(m); c = np.array([x.mean(), y.mean()]); Q = np.c_[x, y] - c; ax = np.linalg.svd(Q[::7], full_matrices=False)[2]; ax[0] *= -np.sign(ax[0][1]); a, b = (Q @ ax.T).T; L = np.percentile(np.abs(a), 99.5); W = np.percentile(np.abs(b), 99.5)
        g = np.zeros(xx.shape); r = np.hypot((a - up * L) / (L * long), b / (W * wide)); g[y, x] = -depth * step((1 - r) / .55); return g
    def vein(s, m, w, depth, cut=.12):      # 顺着形状中线的一道沟
        y, x = np.nonzero(m); c = np.array([x.mean(), y.mean()]); Q = np.c_[x, y] - c; ax = np.linalg.svd(Q[::7], full_matrices=False)[2]; a, b = (Q @ ax.T).T; k = np.polyfit(a, b, 2); g = np.zeros(xx.shape)
        e = np.minimum(a - a.min(), a.max() - a) / np.ptp(a); g[y, x] = -depth * np.exp(-((b - np.polyval(k, a)) / w) ** 2) * step((e - cut) / .1); return g

def build(ID, reg, line, actor):
    p = Paper(reg, line, actor); base = ID.rstrip('0123456789'); h = globals().get(ID, globals().get(base, plain))(p); return ndimage.gaussian_filter(h, 2.2)

def plain(p): return sum((p.puff(p.comp == i, 7, 30) for i in range(1, p.n + 1) if (p.comp == i).sum() > 5000), np.zeros(xx.shape))

LOBES = dict(rabbit=[dict(at=(800, 384), dir=(-1, -.5), out=.05, len=58, rad=24, bend=-.25), dict(at=(800, 384), dir=(-.1, -1), out=-.05, len=72, rad=28, bend=-.22), dict(at=(804, 384), dir=(1, -.45), out=.05, len=54, rad=23, bend=.2)])
LOBES['cat'] = [dict(at=(870, 196), dir=(-1, -.55), out=.05, len=46, rad=20, bend=-.25), dict(at=(875, 196), dir=(0, -1), out=0, len=60, rad=24, bend=-.15), dict(at=(880, 196), dir=(1, -.55), out=.05, len=46, rad=20, bend=.25)]
LOBES['dog'] = [dict(at=(716, 84), dir=(1, -.25), out=.05, len=48, rad=22, bend=.3), dict(at=(704, 84), dir=(-1, -.4), out=.05, len=56, rad=24, bend=-.3), dict(at=(712, 84), dir=(.5, -1), out=0, len=66, rad=26, bend=.3)]
class Zero(dict): __missing__ = lambda s, k: 0.
FLAT = {'butterfly', 'tuft1', 'tuft2', 'tuft3', 'tuft4', 'tuft5', 'tuft'}
INKFLAT = {'cottage'}      # 描边外壳不跟着浮雕起伏，不然圆点里会露出黑线
SHADE = Zero()      # 不再另加阴影贴图：朝向算准以后，光自己就看得出凹凸
def toes(*feet, w=26, up=74, deep=8): return sum((sum(groove(curve((cx + d, y + 8), (cx + d, y - up * .6), (cx + d * .8, y - up)), 6, deep) for d in (-w, w)) for cx, y in feet), np.zeros(xx.shape))

def rabbit(p):
    h = p.hollow(p.at(610, 220), 20) + p.hollow(p.at(895, 200), 20)
    h += np.where(p.at(780, 850), plate(785, 890, 125, 130, 12, 1), 0)         # 圆肚皮
    for cx in (690, 860): h += sum(groove(curve((cx + d, 1140), (cx + d, 1090), (cx + d * .8, 1062)), 7, 8) for d in (-26, 26))     # 脚趾
    return h

def cottage(p):
    h = np.where(p.at(700, 330), 0, plain(p))      # 伞盖本身不动，圆点从线里面鼓起来
    for x, y in ((666, 408), (400, 478), (268, 465), (1000, 443), (1190, 475), (866, 258), (800, 614)): m = p.at(x, y); h += p.pillow(m, 4 if x in (268, 1190) else 9 if x == 866 else 13)      # 靠边的圆点不能鼓高，圈线会歪
    door = p.at(760, 1000); h += np.where(door, sum(groove([(x, 760), (x, 1080)], 5, 9) for x in (738, 784)) + groove([(830, 760), (830, 915)], 5, 9) + groove([(830, 1022), (830, 1080)], 5, 9), 0); h += p.pillow(p.at(842, 966), 16)
    wall = p.reg == p.reg[1010, 470]; s = np.zeros(xx.shape)
    for x, y, rx, ry in ((428, 1000, 34, 26), (440, 1052, 38, 28), (492, 1072, 40, 26), (560, 1092, 44, 24), (468, 1022, 30, 24), (1076, 1010, 34, 26), (1066, 1056, 38, 26), (1018, 1078, 38, 24), (1046, 1030, 26, 20)): s = np.maximum(s, dome(x, y, rx, ry, 16))
    h += np.where(wall, s, 0); return h + np.where(p.at(790, 1095), groove([(800, 1060), (806, 1150)], 6, 9), 0)

def flower(p):
    h = np.zeros(xx.shape); C = []
    for i in range(1, p.n + 1):
        m = p.comp == i
        if m.sum() < 400: continue
        y, x = np.nonzero(m); C.append((m, np.array([x.mean(), y.mean()]), p.d[m].max(), np.linalg.svd(np.c_[x - x.mean(), y - y.mean()][::7], full_matrices=False)))
    hearts = []
    for k, (m, c, R, sv) in enumerate(C):
        o = [q[1] - c for j, q in enumerate(C) if j != k and 1.5 * R < np.hypot(*(q[1] - c)) < 3.6 * R and q[2] > .6 * R]
        if len(o) >= 4 and np.hypot(*np.mean(o, 0)) < 1.1 * R and R < .85 * np.median([q[2] for j, q in enumerate(C) if j != k and np.hypot(*(q[1] - c)) < 3.6 * R]): hearts.append((k, c, R))
    print('花心', len(hearts), '块', len(C))
    for k, (m, c, R, sv) in enumerate(C):
        own = [q for q in hearts if q[0] == k]; mine = [q for q in hearts if np.hypot(*(q[1] - c)) < 3.6 * q[2]]; ratio = sv[1][0] / sv[1][1]; ax = sv[2][0]
        if own: h += p.pillow(m, R * .4)
        elif mine and ratio < 2.2:      # 花瓣：从花心往外一道浅沟
            q = min(mine, key=lambda q: np.hypot(*(q[1] - c))); d = (c - q[1]) / np.hypot(*(c - q[1])); h += p.pillow(m, R * .32)
        else: h += p.pillow(m, R * .2)
    return h

def cat(p):
    return plate(875, 536, 105, 56, 8, .8) + toes((803, 1139), (955, 1139), (629, 1135), (1124, 1135))

def dog(p):
    h = plate(709, 455, 100, 70, 6, .9) + toes((647, 1133), (848, 1146), (1135, 1107))
    return h + p.pillow(p.at(480, 300), 12) + p.pillow(p.at(960, 300), 12) + p.pillow(p.at(727, 706), 9)

def feathers(p, m, lines, h): return p.pillow(m, h) + np.where(m, sum(groove(curve(*l), 9, 6) for l in lines), 0)
def duck(p): return feathers(p, p.at(987, 830), [((870, 800), (1030, 800), (1200, 730)), ((830, 965), (980, 985), (1120, 905))], 16)
def bird(p): return feathers(p, p.at(1000, 740), [((880, 800), (1000, 850), (1150, 850)), ((960, 620), (1080, 670), (1160, 740))], 15)
def bird_big(p): return p.pillow(p.at(1000, 740), 12)      # 翅膀只鼓起来，不刻浅沟：远看像脏印
bird_small = bird_big        # 彩虹王国的两只鸟和森林的鸟用同一张涂色纸
def unicorn(p):       # 尾巴三绺圆圆鼓起来，顺着毛各一道浅沟；鬃毛鼓一点，刘海不动，鼓了会出折面
    h = p.pillow(p.at(860, 560), 9)
    for x, y in ((500, 400), (480, 520), (480, 720)): h += p.pillow(p.at(x, y), 12)
    return h + np.where(p.at(500, 400), groove(curve((600, 500), (470, 330), (355, 620)), 10, 5), 0)
def fish(p):
    t = p.at(1335, 400); f = p.at(640, 250); q = p.at(800, 800)
    return p.pillow(q, 14) + np.where(t, groove([(1160, 590), (1420, 380)], 12, 4) + groove([(1140, 560), (1330, 340)], 12, 4) + groove([(1190, 740), (1330, 890)], 12, 4), 0) + np.where(f, groove([(560, 380), (600, 190)], 12, 4) + groove([(850, 370), (890, 220)], 12, 4), 0)
def frog(p): return p.pillow(p.at(803, 861), 18) + toes((543, 1139), (1057, 1139), (290, 1135), (1310, 1135), w=30, up=60)
def butterfly(p): return sum(p.pillow(p.at(x, y), 11) for x, y in ((373, 373), (464, 562), (1226, 373), (1132, 562), (495, 907), (1102, 907)))

def leafy(p, lo=2500, puff=9):       # 每片叶子中间一道叶脉，别的圆圆鼓起来
    h = np.zeros(xx.shape)
    for i in range(1, p.n + 1):
        m = p.comp == i
        if m.sum() < lo: continue
        y, x = np.nonzero(m); s = np.linalg.svd(np.c_[x - x.mean(), y - y.mean()][::7], full_matrices=False)[1]; h += p.pillow(m, puff)
        if s[0] / s[1] > 3: h += p.vein(m, 7, 10)
    return h
def tuft(p): return leafy(p)
def banana(p):
    h = np.zeros(xx.shape)
    for i in range(1, p.n + 1):
        m = p.comp == i; n = m.sum()
        if n < 2500: continue
        y = np.nonzero(m)[0].mean(); x = np.nonzero(m)[1].mean(); fruit = y > 480 and n < 30000
        h += p.pillow(m, 13 if fruit else 8 if y < 480 else 0)
    return h
def bumps(p, lo=350): return sum((p.pillow(p.comp == i, 9 if (p.comp == i).sum() < 6000 else 7) for i in range(1, p.n + 1) if (p.comp == i).sum() > lo), np.zeros(xx.shape))
mushrooms = apple = orange = bumps
