"""蔬菜和水果的形状：农场和城堡共用。每样约 0.55 米高，站在 p 上、正面朝 -Y，返回 (部件, 印在上面的线)。

世界的 world.py 里：parts, marks = produce.make('lemon', p, k)。色块名见各函数，改名会让孩子的旧画对不上。
"""
from kit import *


def leaf(P, w, normal=(0, -1, .3), region='leaf', th=.022, n=9):
    o = Solid(sweep([vec(*q) for q in P], bulge(th, .4), bulge(w, .5, .6), side=normal, n=n, m=6), region)
    o.noring = True
    return o


def stick(P, r=.026, region='stem'):
    o = Solid(sweep([vec(*q) for q in P], rod(r, .2), n=6, m=8), region)
    o.noring = True
    return o


def smooth(prof, n=15):
    """旋转体的轮廓：几个控制点连成圆滑的曲线。"""
    from scipy.interpolate import PchipInterpolator
    P = np.array(prof, float)
    t = np.r_[0, np.cumsum(np.hypot(*np.diff(P, axis=0).T))]
    return [tuple(q) for q in PchipInterpolator(t, P)(np.linspace(0, t[-1], n))]


def on_ball(c, r, q):
    """画在椭球正面的线：q 是 (左右, 上下)，-1..1。"""
    q = np.array(q, float)
    y = np.sqrt(np.clip(1 - (q ** 2).sum(1), .02, 1))
    return np.stack([c[0] + q[:, 0] * r[0], c[1] - y * r[1] * 1.02, c[2] + q[:, 1] * r[2]], 1)


def beans():
    """一个剥开的豆荚，里面四颗豆子；后面靠着一个没剥开的。"""
    s, m = [], []
    s.append(Solid(sweep([(-.20, .10, .06), (-.13, .12, .30), (.06, .13, .50), (.27, .13, .60)], bulge(.085, .30), bulge(.070, .30), side=(0, 1, 0), n=16, m=12), 'pod2'))
    P = spline([vec(-.34, -.02, .34), vec(-.20, -.04, .15), vec(.04, -.05, .10), vec(.26, -.04, .20), vec(.36, -.02, .40)], 40)
    s.append(Solid(sweep(P[::4], bulge(.10, .26), bulge(.135, .26), side=(0, 0, 1), n=20, m=14), 'pod1'))
    for i, u in enumerate((.24, .42, .59, .76)):
        c = P[int(u * 39)]
        s.append(Solid(ball(c + (0, -.085, .035), .083 if i in (1, 2) else .074, n=16, m=10), f'bean{i % 2 + 1}'))
        s[-1].noring = True
    s.append(stick([(.34, -.02, .37), (.37, -.01, .46), (.43, 0, .50)], .024))
    s.append(stick([(.25, .13, .58), (.32, .13, .63), (.38, .13, .63)], .022))
    return s, m


def onion():
    """圆圆的洋葱，皮是一瓣深一瓣浅，头上冒两根绿芽。"""
    r = lambda p: (np.floor((np.degrees(np.arctan2(p[:, 0], -p[:, 1])) + 27) / 54).astype(int) % 2)
    b = Solid(turned((0, 0, 0), smooth([(0, .0), (.13, .02), (.225, .10), (.245, .20), (.19, .31), (.09, .39), (.035, .46), (0, .47)]), .030, 40, .05), ['skin1', 'skin2'], reg=r)
    s = [b]
    for a, h in ((-1, .20), (1, .24)):
        s.append(leaf([(a * .012, 0, .45), (a * .035, -.01, .45 + h * .5), (a * .13, -.01, .45 + h)], .045, (1, 0, 0) if a > 0 else (-1, 0, 0), 'sprout', .036))
    return s, []


def potato():
    """后面一整个，前面切开半个，露出浅色的芯。"""
    def lump(c, r, t, k):
        v, f, n = ball((0, 0, 0), r, None, 24, 15)
        v = v * (1 + k * np.sin(v[:, :1] * 11 + 1) + k * np.cos(v[:, 2:] * 13))
        R = rot((0, 1, 0), t)
        return v @ R.T + vec(*c), f
    c, r = vec(-.07, .10, .27), vec(.255, .19, .225)
    s = [Solid(lump(c, r, -24, .035), 'skin1')]
    d = vec(.13, -.12, .19)
    R = rot((0, 1, 0), 14)
    face = lambda p: ((((p - d) @ R)[:, [0, 2]] / (.182, .140)) ** 2).sum(1) < 1
    q = turned((0, 0, 0), [(0, -.05), (.95, -.05), (.80, .08), (.45, .15), (0, .17)], .05, 36, .12)
    v = q[0] @ rot((1, 0, 0), -90).T * (.200, 1, .158)
    h = Solid((v @ R.T + d, q[1]), ['skin2', 'flesh'], reg=lambda p: (face(p) & (p[:, 1] < d[1] - .02)).astype(int))
    s.append(h)
    m = [dict(p=on_ball(c, r, [(x + .07 * cos(t), z + .05 * sin(t)) for t in np.linspace(pi * 1.05, pi * 1.95, 7)]), on='skin1', w=.7, taper=.5) for x, z in ((-.55, .28), (-.05, .62), (-.62, -.25))]
    return s, m


def pineapple():
    """胖身子上画着菱形格，头顶一丛尖叶子。"""
    c, r = vec(0, 0, .25), vec(.215, .215, .25)
    s = [Solid(turned((0, 0, 0), smooth([(0, .0), (.11, .01), (.18, .10), (.20, .22), (.18, .35), (.11, .45), (0, .47)]), .026, 32, .05), 'body')]
    P = np.array([(z, x) for x, z in ((.10, -.03), (.20, .06), (.222, .13), (.226, .22), (.222, .31), (.185, .42), (.12, .48))])
    m = []
    for g in (-1, 1):
        for k in range(-2, 3):
            z = np.linspace(.03, .455, 16)
            a = g * (z - .24) / .30 * .95 + k * .62
            ok = np.abs(a) < 1.25
            R = np.interp(z, P[:, 0], P[:, 1])
            if ok.sum() > 3:
                m.append(dict(p=np.stack([R * np.sin(a), -R * np.cos(a) * 1.02, z], 1)[ok], on='body', w=.62, taper=.9))
    for i, (x, h, y, w) in enumerate(((-.23, .15, .03, .055), (.23, .15, .03, .055), (-.13, .25, .02, .06), (.13, .25, .02, .06), (0, .31, 0, .068), (-.09, .13, -.06, .052), (.09, .13, -.06, .052))):
        s.append(leaf([(x * .22, y, .46), (x * .55, y, .47 + h * .62), (x * 1.1, y - .01, .47 + h)], w, (0, 1, 0), f'leaf{1 + (i >= 4)}', .024, 8))
    return s, m


def mango():
    """歪歪的腰子形，一边晒红了，带一片叶子。"""
    P = [(-.13, 0, .10), (-.075, 0, .22), (.02, 0, .33), (.12, 0, .40)]
    f = lambda w: (lambda u: w * sqrt(max(.0004, 1 - abs(2 * u - 1) ** 2.4)) * (1.06 - .22 * u))
    b = Solid(sweep([(-.21, 0, .06), (-.12, 0, .16), (.01, 0, .30), (.17, 0, .47)], f(.205), f(.185), side=(1, 0, -.7), n=28, m=26), ['skin', 'blush'], reg=lambda p: (np.hypot((p[:, 0] - .16) / .19, (p[:, 2] - .30) / .26) < 1).astype(int))
    return [b, stick([(.12, 0, .45), (.15, 0, .52), (.17, 0, .57)], .028), leaf([(.15, -.02, .54), (.02, -.05, .63), (-.16, -.06, .60)], .080)], []


def lemon():
    """一个整的柠檬带叶子，前面靠着半个切开的。"""
    R = rot((0, 1, 0), 62)
    v, f, n = turned((0, 0, 0), smooth([(0, -.295), (.022, -.27), (.10, -.19), (.155, -.07), (.158, .0), (.155, .07), (.10, .19), (.022, .27), (0, .295)], 23), .026, 30, .05)
    c = vec(-.04, .10, .26)
    s = [Solid((v @ R.T + c, f), 'lemon'), stick([(.19, .10, .40), (.24, .10, .45)], .024), leaf([(.21, .08, .42), (.12, .04, .54), (-.05, .02, .56)], .070)]
    d = vec(.12, -.13, .175)
    q = turned((0, 0, 0), [(0, -.04), (.140, -.04), (.10, .07), (0, .11)], .032, 36, .035)
    ring = lambda p: ((np.hypot(p[:, 0] - d[0], p[:, 2] - d[2]) < .138) & (p[:, 1] < d[1] - .01)).astype(int)
    h = Solid((q[0] @ rot((1, 0, 0), -90).T + d, q[1]), ['rind', 'inside'], reg=ring)
    s.append(h)
    m = [dict(p=np.array([d + (.030 * cos(a), -.078, .030 * sin(a)), d + (.112 * cos(a), -.078, .112 * sin(a))]), on='inside', w=.6, taper=.8) for a in np.radians(np.arange(6) * 60 + 30)]
    return s, m


def grapes():
    """一串葡萄，一颗深一颗浅，上面一片叶子一截梗。"""
    s = []
    rows = ((.095, (0,)), (.215, (-.088, .088)), (.335, (-.176, 0, .176)), (.445, (-.110, .110)))
    for j, (z, X) in enumerate(rows):
        for i, x in enumerate(X):
            s.append(Solid(ball((x, -.03 + .05 * abs(x) / .18 - .012 * (3 - j), z), .098, n=18, m=12), f'grape{(i + j) % 2 + 1}'))
            s[-1].noring = True
    for x, z in ((-.09, .30), (.09, .30), (0, .42)):
        s.append(Solid(ball((x, .11, z), .095, n=12, m=9), 'grape2'))
        s[-1].noring = True
    s += [stick([(0, .02, .49), (0, .02, .57), (.05, .02, .64)], .030), leaf([(.01, -.02, .54), (-.11, -.06, .60), (-.25, -.07, .57)], .088), leaf([(.02, -.02, .54), (.10, -.05, .58), (.20, -.06, .56)], .066)]
    return s, []


def pear():
    """上小下大的梨，一边透着红，带一片叶子。"""
    b = Solid(turned((0, 0, 0), smooth([(0, .0), (.12, .01), (.21, .10), (.215, .19), (.155, .31), (.095, .42), (.05, .485), (0, .49)]), .030, 34, .05), ['skin', 'blush'], reg=lambda p: (np.hypot((p[:, 0] - .15) / .125, (p[:, 2] - .19) / .15) < 1).astype(int))
    # turned 只收凸轮廓，把脖子掐细一点才像梨
    z = b.v[:, 2]
    k = 1 - .16 * np.exp(-((z - .345) / .085) ** 2)
    b.v = b.v * np.stack([k, k, k * 0 + 1], 1)
    b.n = normals(b.v, b.f)
    return [b, stick([(0, 0, .50), (.01, 0, .57), (.05, 0, .63)], .028), leaf([(.02, -.02, .56), (.13, -.04, .64), (.28, -.05, .60)], .080)], []


ALL = dict(beans=beans, onion=onion, potato=potato, pineapple=pineapple, mango=mango, lemon=lemon, grapes=grapes, pear=pear)


def make(id, p, k=1.):
    s, m = ALL[id]()
    p = vec(*p)
    low = min(o.v[:, 2].min() for o in s)
    out = []
    for o in s:
        q = o.moved(t=p - vec(0, 0, low * k), k=k)
        if o.reg is not None:
            q.reg = lambda v, r=o.reg: r((v - p) / k + vec(0, 0, low))
        out.append(q)
    return out, [dict(q, p=(q['p'] - vec(0, 0, low)) * k + p) for q in m]
