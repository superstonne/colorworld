"""海边小镇服装店里的 9 件衣服。和 shapes.py 一样用公式捏，骨头也是小人的那一套。

一件衣服一个模型、一张自己的涂色纸，穿在身上时几件叠着放：身体、上衣、下装、袜子、鞋、帽子。
所以多画一件只多一个模型，不用给每种搭配各做一个。
VIEW：涂色纸从哪边看。front 是正面；side 是侧面，左右两只用同一张画，里外都看得到。
"""
import numpy as np

import shapes
from shapes import BONES, HEAD, SKULL, TRUNK, ball, between, loft, rigid, rings_to_part, sleeves, smooth, torso, trouser, tube

A, B, C, D = 2, 3, 4, 5         # 每件衣服自己的色块编号


def paint(parts, region):
    for p in parts:
        p.region = region
    return parts


def ring(name, region, z, rx, ry, thick, weigh, cx=0.0, tilt=0.0):
    """一圈圆滚滚的边：领口、裤腰、下摆。"""
    n, m, rings = 28, 8, []
    for a in np.arange(m) * 2 * np.pi / m:
        k, up = thick * np.cos(a), thick * 0.9 * np.sin(a)
        rings.append([(cx + (rx + k) * np.cos(b), (ry + k) * np.sin(b), z + up - tilt * np.cos(b)) for b in np.arange(n) * 2 * np.pi / n])
    rings.append(rings[0])
    return rings_to_part(name, region, rings, weigh, 0.012, caps=(False, False))


def cuffs(region, long, size, thick):
    out = []
    for side in "LR":
        a, b = np.array(BONES["arm" + side][1]), np.array(BONES["fore" + side][1])
        way = (b - a) / np.linalg.norm(b - a)
        bone = "fore" if long > 0.1 else "arm"
        out.append(tube("cuff" + side, region, [a + way * (long + t) for t in (-0.012, -0.006, 0.010, 0.016)], [size * 0.9, size + thick, size + thick, size * 0.9], rigid(bone + side), 14, 0.012))
    return out


BODY = [(0.215, 0.100, 0.128, 0), (0.24, 0.108, 0.137, 0), (0.30, 0.105, 0.131, 0), (0.36, 0.097, 0.119, 0), (0.42, 0.083, 0.103, 0), (0.465, 0.062, 0.078, 0)]


def tshirt():
    return [torso(A, BODY)] + sleeves(B, 0.078, 0.060) + [ring("collar", C, 0.462, 0.064, 0.080, 0.011, rigid("chest"), tilt=0.012)] + cuffs(C, 0.076, 0.060, 0.004)


def sweater():
    body = [(z, rx + 0.012, ry + 0.014, c) for z, rx, ry, c in BODY]
    arms = []
    for side in "LR":                       # 袖子一直到手腕，胳膊肘会弯
        a, b = np.array(BONES["arm" + side][1]), np.array(BONES["fore" + side][1])
        way = (b - a) / np.linalg.norm(b - a)

        def bend(p, side=side, a=a, b=b, w=way):
            low, high = float(smooth(-0.03, 0.025, (p - a) @ w)), float(smooth(-0.025, 0.025, (p - b) @ w))
            return {n: v for n, v in (("chest", 1 - low), ("arm" + side, low * (1 - high)), ("fore" + side, low * high)) if v > 0.01}
        spots = [-0.03, 0.0, 0.03, 0.06, 0.085, 0.105, 0.125, 0.143]
        arms.append(tube("sleeve" + side, B, [a + way * t for t in spots], [0.036, 0.048, 0.054, 0.055, 0.053, 0.053, 0.054, 0.050], bend, 16))
    return [torso(A, body)] + arms + [ring("collar", C, 0.472, 0.066, 0.082, 0.019, rigid("chest"), tilt=0.006),
                                      ring("hem", C, 0.222, 0.108, 0.137, 0.014, rigid("hips"))] + cuffs(C, 0.140, 0.046, 0.009)


def seat(region, low=0.17):
    return loft("seat", region, [(low, 0.05, 0.075, 0), (low + 0.015, 0.092, 0.121, 0), (0.22, 0.104, 0.133, 0), (0.262, 0.100, 0.129, 0), (0.275, 0.092, 0.120, 0)], rigid("hips"))


def shorts():
    legs = [trouser("L", 1, A, 0.138, 0.067), trouser("R", -1, A, 0.138, 0.067)]
    return [seat(A)] + legs + [ring("waist", B, 0.258, 0.102, 0.131, 0.011, rigid("hips"))] + [leg_ring("turn" + s, C, k, 0.142, 0.066, 0.010) for k, s in ((1, "L"), (-1, "R"))]


def leg_ring(name, region, s, z, r, thick):
    side = "L" if s > 0 else "R"
    part = ring(name, region, z, r, r, thick, between("shin" + side, "leg" + side, 0.12, 0.17))
    part.points[:, 1] += s * np.interp(z, [0.05, 0.145, 0.245], [0.082, 0.076, 0.068])
    return part


def pants():
    legs = [trouser("L", 1, A, 0.075, 0.056), trouser("R", -1, A, 0.075, 0.056)]
    return [seat(A)] + legs + [ring("waist", B, 0.258, 0.102, 0.131, 0.011, rigid("hips"))] + [leg_ring("turn" + s, C, k, 0.076, 0.056, 0.011) for k, s in ((1, "L"), (-1, "R"))]


def swing(p):
    """裙摆跟着两条腿晃一点。"""
    low, side = float(smooth(0.27, 0.16, p[2])), float(smooth(-0.1, 0.1, p[1]))
    w = {"hips": 1 - 0.55 * low, "legL": 0.55 * low * side, "legR": 0.55 * low * (1 - side)}
    return {b: v for b, v in w.items() if v > 0.01}


def flare(levels, folds, deep):
    return loft("skirt", A, levels, swing, 48, 0.02, wave=lambda b, t: deep * np.cos(b * folds) * smooth(0.05, 0.6, np.array(t)))


def skirt():
    levels = [(0.282, 0.098, 0.126, 0), (0.265, 0.112, 0.140, 0), (0.225, 0.142, 0.172, 0), (0.18, 0.166, 0.198, 0), (0.142, 0.182, 0.216, 0), (0.137, 0.170, 0.204, 0), (0.18, 0.12, 0.15, 0)]
    return [flare(levels, 10, 0.055), ring("waist", B, 0.276, 0.104, 0.132, 0.013, rigid("hips"))]


def dress():
    top = [(0.285, 0.094, 0.114, 0), (0.31, 0.096, 0.117, 0), (0.36, 0.094, 0.114, 0), (0.42, 0.081, 0.101, 0), (0.465, 0.062, 0.078, 0)]
    levels = [(0.325, 0.092, 0.112, 0), (0.30, 0.108, 0.132, 0), (0.25, 0.140, 0.168, 0), (0.20, 0.166, 0.197, 0), (0.135, 0.186, 0.220, 0), (0.13, 0.174, 0.208, 0), (0.18, 0.12, 0.15, 0)]
    return [torso(B, top)] + sleeves(B, 0.060, 0.050, 0.020) + [flare(levels, 8, 0.045), ring("belt", C, 0.318, 0.096, 0.117, 0.012, TRUNK), ring("collar", C, 0.462, 0.064, 0.080, 0.011, rigid("chest"), tilt=0.012)]


def cap():
    """鸭舌帽：圆圆的帽身，前面一块帽檐，顶上一颗小扣子。"""
    middle, size = HEAD + (-0.012, 0, 0.035), SKULL + (0.062, 0.058, 0.058)
    rows, cols, rings = 9, 44, []
    for r in range(1, rows + 3):
        el = np.pi / 2 - (np.pi / 2 - 0.10) * min(r / rows, 1)
        k = {rows + 1: 0.985, rows + 2: 0.90}.get(r, 1.0)
        rings.append([middle + size * k * (np.cos(el) * np.cos(a), np.cos(el) * np.sin(a), np.sin(el)) - (0, 0, 0.012 * (r > rows)) for a in np.arange(cols) * 2 * np.pi / cols])
    dome = rings_to_part("dome", A, rings, rigid("head"), 0.02)
    # 帽檐：一片月牙，往前伸，两边往下弯
    rim, wide, layers = middle + (0, 0, size[2] * np.sin(0.13)), 1.12, []
    angles = np.linspace(-wide, wide, 19)

    def edge(far, up):
        out = []
        for a in angles:
            reach = far * np.cos(a / wide * np.pi / 2) ** 0.55
            out.append(rim + (np.cos(a) * (size[0] * 0.965 + reach), np.sin(a) * (size[1] * 0.965 + reach * 0.35), up - 0.055 * (np.sin(a) ** 2) - 0.10 * reach))
        return out
    for t in np.linspace(0, 1, 6):
        layers.append(edge(0.135 * t, 0.010) + edge(0.135 * t, -0.008)[::-1])
    brim = rings_to_part("brim", B, layers, rigid("head"), 0.015)
    return [dome, brim, ball("button", C, middle + (0, 0, size[2] + 0.004), (0.026, 0.026, 0.016), rigid("head"), 7, 12, 0.012)]


def pair(make):
    out = []
    for s, side in ((1, "L"), (-1, "R")):
        for p in make():
            p.points = p.points * (1, s, 1) + (0, s * 0.084, 0)
            if s < 0:
                p.faces = np.array([(q[0], q[2], q[1], q[1]) if q[2] == q[3] else (q[0], q[3], q[2], q[1]) for q in p.faces])
            p.name, p.weights = p.name + side, [{"shin" + side: 1.0}] * len(p.points)
            out.append(p)
    return out


def flat(p):
    return np.array([p[0], p[1], max(p[2], 0.012)])


def shoe():
    """球鞋：鞋底一圈，鞋头一块，一条粘带。"""
    none = rigid("root")

    def one():
        upper = ball("upper", A, (0.024, 0, 0.040), (0.088, 0.058, 0.052), none, 12, 20, 0.016, squash=flat)
        neck = tube("neck", A, [(-0.012, 0, 0.045), (-0.012, 0, 0.075), (-0.014, 0, 0.090)], [0.052, 0.052, 0.049], none, 16, 0.014)
        rings = [[(0.024 + (0.096 + k) * np.cos(a), (0.064 + k) * np.sin(a), z) for a in np.arange(28) * 2 * np.pi / 28] for z, k in ((0.002, -0.008), (0.005, 0.0), (0.022, 0.001), (0.027, -0.006))]
        sole = rings_to_part("sole", B, rings, none, 0.014)
        toe = ball("toe", C, (0.076, 0, 0.034), (0.045, 0.053, 0.034), none, 10, 18, 0.010, squash=flat)
        strap = tube("strap", C, [(0.030, y, z) for y, z in ((-0.058, 0.045), (-0.050, 0.070), (-0.028, 0.090), (0, 0.097), (0.028, 0.090), (0.050, 0.070), (0.058, 0.045))], [0.014] * 7, none, 8, 0.010)
        return [upper, neck, sole, toe, strap]
    return pair(one)


def sock():
    """袜子：袜口、袜筒、脚尖和脚跟。穿了鞋还看得见上面一截。"""
    none = rigid("root")

    def one():
        leg = tube("leg", A, [(-0.010, 0, z) for z in (0.030, 0.050, 0.080, 0.110, 0.138)], [0.040, 0.045, 0.0455, 0.047, 0.047], none, 16, 0.013)
        foot = ball("foot", A, (0.018, 0, 0.036), (0.072, 0.044, 0.036), none, 10, 18, 0.013, squash=flat)
        toe = ball("toe", B, (0.066, 0, 0.034), (0.034, 0.040, 0.031), none, 9, 16, 0.010, squash=flat)
        heel = ball("heel", B, (-0.030, 0, 0.034), (0.034, 0.041, 0.031), none, 9, 16, 0.010, squash=flat)
        top = ring("top", C, 0.136, 0.047, 0.047, 0.012, none, cx=-0.010)
        return [leg, foot, toe, heel, top]
    return pair(one)


# 名字 → (怎么捏, 从哪边画, 穿在哪, 念什么, 中文)
CLOTHES = {
    "tshirt": (tshirt, "front", "top", "T-shirt", "T 恤"),
    "sweater": (sweater, "front", "top", "sweater", "毛衣"),
    "dress": (dress, "front", "whole", "dress", "连衣裙"),
    "skirt": (skirt, "front", "bottom", "skirt", "半身裙"),
    "shorts": (shorts, "front", "bottom", "shorts", "短裤"),
    "pants": (pants, "front", "bottom", "pants", "长裤"),
    "cap": (cap, "front", "head", "cap", "帽子"),
    "sock": (sock, "side", "socks", "socks", "袜子"),
    "shoe": (shoe, "side", "shoes", "shoes", "鞋子"),
}


def under_cap(parts):
    """戴着帽子时，帽子里面的头发贴着头，不从帽子里冒出来。"""
    out = []
    for p in parts:
        if p.name in ("tuft",):
            continue
        q = (p.points - HEAD - (-0.012, 0, 0.035)) / (SKULL + (0.062, 0.058, 0.058))
        far = np.linalg.norm(q, axis=1)
        pull = np.where(q[:, 2] > 0.02, np.minimum(1, 0.93 / np.maximum(far, 1e-6)), 1)
        p.points = HEAD + (-0.012, 0, 0.035) + q * pull[:, None] * (SKULL + (0.062, 0.058, 0.058))
        out.append(p)
    return out


def dressed(hair, wear):
    """叠起来穿好的一整个小人（只为了看样子）。"""
    head = shapes.HAIRS[hair]()
    return shapes.body() + (under_cap(head) if "cap" in wear else head), [(w, CLOTHES[w][0]()) for w in wear]
