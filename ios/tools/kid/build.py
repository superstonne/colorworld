#!/usr/bin/env python3
"""做小人的资源：12 个骨骼模型、12 张涂色纸、挑选用的小图、kid.json。

用法：python ios/tools/kid/build.py              全部重做，写进 ios/ColorWorld/Resources/kid
      python ios/tools/kid/build.py --look 图.png  只画一张样图；--film 图.png 看每段动作
需要：pip install numpy scipy pillow usd-core
外形在 shapes.py，动作在 moves.py。模型的结构和动物的一样（docs/ASSET-CONTRACT.md）。
"""
import json
import sys
import zlib
from multiprocessing import Pool
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter
from scipy import ndimage as nd
from scipy.spatial import cKDTree

sys.path.insert(0, str(Path(__file__).parent))
import moves
import shapes
from shapes import BONES, INK, SKIN, WHITE

HERE = Path(__file__).resolve()
OUT = HERE.parents[2] / "ColorWorld/Resources/kid"
W, H = 1600, 1200
TALL, MID = 1.10, 0.485         # 涂色相机：拍多高（米）、中心多高
PIXEL = H / TALL
INKED = (0x33, 0x2E, 0x3D)
HALF = 5.0                      # 线稿半宽（像素），和 thin-lines.py 改细以后一样
TONES = ["#ffe3cf", "#fbd0ae", "#eab38a", "#cf9268", "#a56d49", "#74492f"]


# ---- 把零件拼成一张网 ----

class Mesh:
    def __init__(self, hair, outfit):
        parts = shapes.body() + shapes.OUTFITS[outfit]() + shapes.HAIRS[hair]()
        self.parts, self.outfit = parts, outfit
        names = list(BONES)
        points, faces, weights, owner = [], [], [], []
        base = 0
        for k, p in enumerate(parts):
            points.append(p.points)
            faces.append(p.faces + base)
            for w in p.weights:
                weights.append([w.get(b, 0) for b in names])
            owner += [k] * len(p.faces)
            base += len(p.points)
        self.points, self.faces, self.owner = np.vstack(points), np.vstack(faces), np.array(owner)
        self.weights = np.array(weights)
        self.weights /= self.weights.sum(1, keepdims=True)
        self.region = np.array([p.region for p in parts])[self.owner]
        self.normals = normals(self.points, self.faces)
        self.line = np.concatenate([np.broadcast_to(p.line, len(p.points)) for p in parts])

    @property
    def triangles(self):
        f = self.faces
        a, b = f[:, [0, 1, 2]], f[f[:, 2] != f[:, 3]][:, [0, 2, 3]]
        return np.vstack([a, b]), np.concatenate([np.arange(len(f)), np.flatnonzero(f[:, 2] != f[:, 3])])


def normals(points, faces):
    n = np.zeros_like(points)
    for i, j, k in ((0, 1, 2), (0, 2, 3)):
        c = np.cross(points[faces[:, j]] - points[faces[:, i]], points[faces[:, k]] - points[faces[:, i]])
        for q in (i, j, k):
            np.add.at(n, faces[:, q], c)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)


def raster(screen, triangles, w, h, facing=0):
    """深度图：每个像素是哪个三角形（-1 没有）和重心坐标。screen 是 (x 像素, y 像素, 越大越近)。"""
    depth = np.full((h, w), -np.inf)
    which = np.full((h, w), -1, int)
    bary = np.zeros((h, w, 3), np.float32)
    for k, t in enumerate(triangles):
        a, b, c = screen[t]
        area = (b[0] - a[0]) * (c[1] - a[1]) - (b[1] - a[1]) * (c[0] - a[0])
        if abs(area) < 1e-9 or facing * area > 0:
            continue
        x0, x1 = max(int(min(a[0], b[0], c[0])), 0), min(int(max(a[0], b[0], c[0])) + 2, w)
        y0, y1 = max(int(min(a[1], b[1], c[1])), 0), min(int(max(a[1], b[1], c[1])) + 2, h)
        if x0 >= x1 or y0 >= y1:
            continue
        xs, ys = np.arange(x0, x1) + 0.5, (np.arange(y0, y1) + 0.5)[:, None]
        v = ((xs - a[0]) * (c[1] - a[1]) - (ys - a[1]) * (c[0] - a[0])) / area
        u = ((b[0] - a[0]) * (ys - a[1]) - (b[1] - a[1]) * (xs - a[0])) / area
        s = 1 - u - v
        z = s * a[2] + v * b[2] + u * c[2]
        ok = (s >= -1e-6) & (u >= -1e-6) & (v >= -1e-6) & (z > depth[y0:y1, x0:x1])
        depth[y0:y1, x0:x1][ok] = z[ok]
        which[y0:y1, x0:x1][ok] = k
        bary[y0:y1, x0:x1][ok] = np.stack([s, v, u], -1)[ok]
    return depth, which, bary


def on_paper(points):
    """正面看过去，落在纸上的哪个像素。"""
    return np.stack([W / 2 + points[:, 1] * PIXEL, H / 2 - (points[:, 2] - MID) * PIXEL], 1)


# ---- 涂色纸 ----

def star(cy, cx, r):
    return [(cx + r * k * np.sin(a), cy - r * k * np.cos(a)) for a, k in ((i * np.pi / 5, 1 if i % 2 == 0 else 0.55) for i in range(10))]


def sheet(mesh):
    """返回 labels（每个像素的色块编号）和 lines（RGBA 线稿）。"""
    tris, face = mesh.triangles
    screen = np.column_stack([on_paper(mesh.points), mesh.points[:, 0]])
    seen = np.isin(mesh.region[face], [INK, WHITE], invert=True)       # 眼睛是另外画的
    _, which, _ = raster(screen, tris[seen], W, H)
    face = face[seen]
    part = np.where(which >= 0, mesh.owner[face[which]], -1)
    labels = np.where(which >= 0, mesh.region[face[which]], 1).astype(np.uint16)
    labels = tidy(labels)
    decal = shapes.DECALS[mesh.outfit]
    names = [p.name for p in mesh.parts]
    if decal:
        number, host, shape, (y, z), size = decal
        cx, cy = on_paper(np.array([[0, y, z]]))[0]
        r = size * PIXEL
        stamp = Image.new("L", (W, H))
        pen = ImageDraw.Draw(stamp)
        if shape == "star":
            pen.polygon(star(cy, cx, r), fill=255)
            stamp = stamp.filter(ImageFilter.GaussianBlur(5))
        else:
            pen.rounded_rectangle([cx - r, cy - r * 0.8, cx + r, cy + r * 0.85], r * 0.4, fill=255)
        ok = np.isin(part, [names.index(host)])
        labels[(np.array(stamp) > 127) & nd.binary_dilation(ok, iterations=3)] = number
    lines, border = draw_lines(labels, part, names, decal[0] if decal else None)
    return labels, lines, border


def tidy(labels):
    """交界磨圆，小碎片并到旁边。"""
    ids = np.unique(labels)
    best, out = np.full(labels.shape, -1.0, np.float32), labels.copy()
    for k in ids:
        soft = nd.gaussian_filter((labels == k).astype(np.float32), 4)
        take = soft > best
        best[take], out[take] = soft[take], k
    for k in ids:
        parts, n = nd.label(out == k)
        if n < 2:
            continue
        size = nd.sum(out == k, parts, range(1, n + 1))
        for i in np.flatnonzero(size < 500):
            spot = parts == i + 1
            ring = nd.binary_dilation(spot, iterations=3) & ~spot
            values, count = np.unique(out[ring], return_counts=True)
            out[spot] = values[count.argmax()]
    return out


def borders(labels):
    edge = np.zeros(labels.shape, bool)
    v = labels[:, 1:] != labels[:, :-1]
    edge[:, 1:] |= v
    edge[:, :-1] |= v
    v = labels[1:] != labels[:-1]
    edge[1:] |= v
    edge[:-1] |= v
    return edge


def draw_lines(labels, part, names, decal):
    """返回线稿，和模型上不用画的那些线（零件的边，模型自己有描边）。"""
    edge = borders(labels)
    border = edge.copy()
    if decal:
        border &= ~nd.binary_dilation(labels == decal, iterations=2)
    # 同一个色块里也要有线的地方：头发绺、裤腿中间、蝴蝶结
    for a, b in (("tuft", "hair"), ("trouserL", "trouserR"), ("bowL", "knot"), ("bowR", "knot"), ("hair", "back"), ("bib", "seat"),
                 ("sleeveL", "torso"), ("sleeveR", "torso")):
        ia, ib = [i for i, n in enumerate(names) if n == a], [i for i, n in enumerate(names) if n == b]
        if not ia or not ib:
            continue
        near = nd.binary_dilation(np.isin(part, ia)) & np.isin(part, ib)
        edge |= near
        border |= near
    curls = np.isin(part, [i for i, n in enumerate(names) if n == "curl"])
    if curls.any():                        # 一团一团的卷，每团都勾边
        puff = borders(np.where(curls, part, -1)) & curls & nd.binary_erosion(labels == labels[curls].max(), iterations=2)
        edge |= puff
        border |= puff
    dist = nd.distance_transform_edt(~edge)
    soft = nd.gaussian_filter(np.clip(HALF - dist + 0.5, 0, 1), 1.4)
    alpha = np.clip((soft - 0.5) * 2.2 + 0.5, 0, 1)
    out = Image.fromarray(np.dstack([np.full((H, W, 3), INKED, np.uint8), (alpha * 255).astype(np.uint8)]), "RGBA")
    face_marks(out)
    return np.array(out), border


def face_marks(image, eyes=True):
    """脸：眼睛、眉毛、小鼻子、笑着的嘴、红扑扑的脸蛋。画大一倍再缩小，边才平滑。"""
    k = 2
    big = Image.new("RGBA", (W * k, H * k), INKED + (0,))
    pen = ImageDraw.Draw(big, "RGBA")

    def at(az, el):
        x, y = on_paper(shapes.on_head(az, el)[None])[0]
        return x * k, y * k

    def oval(x, y, rx, ry, color):
        pen.ellipse([x - rx * k, y - ry * k, x + rx * k, y + ry * k], fill=color)
    for s in (1, -1):
        x, y = at(s * 0.70, -0.40)
        oval(x, y, 34, 21, (255, 128, 140, 105))
        x, y = at(s * shapes.EYE_AZ, shapes.EYE_EL)
        if eyes:
            oval(x, y, 29, 45, INKED + (255,))
            oval(x + 11 * k, y - 17 * k, 12.5, 14.5, (255, 255, 255, 255))
            oval(x - 11 * k, y + 18 * k, 6.5, 7.5, (255, 255, 255, 255))
        x, y = at(s * 0.43, 0.20)
        pen.arc([x - 27 * k, y - 13 * k, x + 27 * k, y + 33 * k], 214 if s > 0 else 222, 318 if s > 0 else 326, fill=INKED + (255,), width=9 * k)
    x, y = at(0, -0.27)
    oval(x, y, 11, 7, (214, 110, 96, 150))
    # 嘴：上边平、下边圆的笑，里面有舌头
    x, y = at(0, -0.44)
    rx, ry = 33 * k, 34 * k
    mouth = Image.new("L", big.size)
    ImageDraw.Draw(mouth).pieslice([x - rx, y - ry, x + rx, y + ry], 0, 180, fill=255)
    mouth = mouth.filter(ImageFilter.GaussianBlur(4 * k)).point(lambda v: 255 if v > 120 else 0)
    big.paste(INKED + (255,), mask=mouth)
    tongue = Image.new("L", big.size)
    ImageDraw.Draw(tongue).ellipse([x - 19 * k, y + 14 * k, x + 19 * k, y + 44 * k], fill=255)
    big.paste((240, 104, 108, 255), mask=Image.fromarray(np.minimum(np.array(tongue), np.array(mouth.filter(ImageFilter.MinFilter(9))))))
    image.alpha_composite(big.resize((W, H), Image.LANCZOS))


# ---- 贴图坐标：正面直接照着纸，看不见的地方借自己这一块的颜色 ----

def paint_uv(mesh, labels, border):
    """每个面每个角在纸上的位置（像素）。零件边上的线留给描边外壳，不印在模型上；衣服上的小图案和脸照印。"""
    flat = on_paper(mesh.points)
    clear = nd.distance_transform_edt(~border)
    decal = shapes.DECALS[mesh.outfit]
    host = decal and mesh.region[mesh.owner == [q.name for q in mesh.parts].index(decal[1])][0]
    lined = decal and nd.binary_dilation(labels == decal[0], iterations=9)
    allowed, edges, plain = {}, {}, {}
    for r in np.unique(mesh.region):
        if r <= 0:
            continue
        own = labels == r
        if r == host:
            own |= labels == decal[0]
        ok = own & (clear > HALF + 3)
        if ok.sum() < 60:
            ok = own
        assert ok.any(), f"色块 {r} 在正面看不见"
        allowed[r] = ok
        spots = np.argwhere(ok & ~nd.binary_erosion(ok))
        edges[r] = (cKDTree(spots), spots)
        inner = ok & ~lined if r == host else ok
        spots = np.argwhere(inner & (nd.distance_transform_edt(inner) > 4))[::5]
        if len(spots) < 5:
            spots = np.argwhere(inner)
        plain[r] = (cKDTree(spots), spots)
    corners = flat[mesh.faces]                                          # (面, 4, 2)
    uv = corners.copy()
    p = mesh.points[mesh.faces]
    n = np.cross(p[:, 1] - p[:, 0], p[:, 2] - p[:, 0]) + np.cross(p[:, 2] - p[:, 0], p[:, 3] - p[:, 0])
    n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-12)
    head = [q.name for q in mesh.parts].index("head")
    marks = np.concatenate([on_paper(shapes.on_head(s * shapes.EYE_AZ, shapes.EYE_EL)[None]) for s in (1, -1)])
    ids = np.round(corners).astype(int)
    ix, iy = np.clip(ids[..., 0], 0, W - 1), np.clip(ids[..., 1], 0, H - 1)
    for f in range(len(mesh.faces)):
        r = mesh.region[f]
        if r <= 0:
            uv[f] = (12, 12)                                            # 纸角永远是白的
            continue
        same = allowed[r][iy[f], ix[f]]
        if n[f, 0] > 0.10:
            q = corners[f].copy()
            tree, spots = edges[r]
            if not same.all():                                          # 伸到线上、别人那块的角收回来
                q[~same] = spots[tree.query(q[~same][:, ::-1])[1]][:, ::-1]
            fits = np.ptp(q, 0).max() < np.ptp(corners[f], 0).max() * 1.3 + 8 and np.abs(q - corners[f]).max() < 26
            # 眼睛底下的皮肤不带眼睛：眨眼时露出来是干净的
            eyed = mesh.owner[f] == head and any((np.hypot(*((q - e) / (31, 47)).T) < 1.0).any() for e in marks)
            if fits and not eyed:
                uv[f] = q
                continue
            if eyed:
                uv[f] = np.clip((corners[f] - corners[f].mean(0)) * 0.04, -3, 3) + below_eye(corners[f].mean(0), marks)
                continue
        uv[f] = borrow(plain[r], corners[f])
    return uv


def below_eye(m, marks):
    """眼睛下面那一条干净的皮肤。"""
    e = marks[np.abs(marks[:, 0] - m[0]).argmin()]
    return np.array([e[0] + (12 if e[0] < W / 2 else -12), e[1] + 54])


def borrow(tree, corners):
    tree, spots = tree
    m = corners.mean(0)
    y, x = spots[tree.query(m[::-1])[1]]
    return np.clip((corners - m) * 0.04, -3, 3) + (x, y)


# ---- 看一眼 ----

def picture(mesh, uv, paper, points, eye=(1, 0, 0), size=(500, 640), span=1.15, middle=(0, 0, 0.5), back=(226, 238, 214), ink=0.011):
    """不用显卡的小渲染：贴上涂色纸，两档明暗，加描边。"""
    eye = np.array(eye, float) / np.linalg.norm(eye)
    right = np.cross([0, 0, 1.0], eye)
    right /= np.linalg.norm(right)
    up = np.cross(eye, right)
    ss = 2
    w, h = size[0] * ss, size[1] * ss
    k = h / span

    def flat(p):
        q = p - np.array(middle)
        return np.column_stack([w / 2 + q @ right * k, h / 2 - q @ up * k, q @ eye])
    n = normals(points, mesh.faces)
    tris, face = mesh.triangles
    depth, which, bary = raster(flat(points), tris, w, h, facing=1)
    shell = points + n * np.where(mesh.line > 0, ink, 0)[:, None]
    lined = tris[mesh.line[tris].max(1) > 0]
    around, _, _ = raster(flat(shell), lined[:, [0, 2, 1]], w, h, facing=1)
    out = np.zeros((h, w, 3)) + back
    hit = which >= 0
    t, b = which[hit], bary[hit]
    f = face[t]
    split = np.zeros(len(tris), int)
    split[len(mesh.faces):] = 1
    pick = np.where(split[t][:, None] == 0, [0, 1, 2], [0, 2, 3])
    at = (np.take_along_axis(uv[f], pick[..., None], 1) * b[..., None]).sum(1)
    color = paper[np.clip(at[:, 1], 0, H - 1).astype(int), np.clip(at[:, 0], 0, W - 1).astype(int)].astype(float)
    color[mesh.region[f] == INK] = INKED
    nn = (n[tris[t]] * b[..., None]).sum(1)
    nn /= np.linalg.norm(nn, axis=1, keepdims=True)
    sun = eye * 0.5 + right * -0.35 + np.array([0, 0, 0.8])
    lit = nn @ (sun / np.linalg.norm(sun))
    shade = 0.74 + 0.26 * shapes.smooth(-0.15, 0.55, lit)
    out[hit] = color * shade[:, None] * np.array([1.0, 0.985 + 0, 0.97]) ** (1 - shade[:, None])
    out[(around > depth) & (around > -np.inf)] = INKED
    return Image.fromarray(np.clip(out, 0, 255).astype(np.uint8)).resize(size, Image.LANCZOS)


SAMPLE = {SKIN: TONES[1], 10: "#8a5a3c", 12: "#d9803f", 13: "#ff6f91", 14: "#4a3b52", 15: "#ffd45e", 16: "#5b3a2e",
          20: "#ffd45e", 21: "#ff7a59", 22: "#4c8fe0", 23: "#ff6b5e", 26: "#ff9fc0", 27: "#ffb7d0", 28: "#8e6bff", 29: "#8e6bff",
          30: "#fff1c9", 31: "#5aa7e8", 32: "#ffd45e", 33: "#ffc02e"}


def colored(labels, lines, fills):
    table = np.full((64, 3), 255, np.uint8)
    for r, c in fills.items():
        table[r] = tuple(int(c[i:i + 2], 16) for i in (1, 3, 5))
    base = table[labels].astype(float)
    a = lines[..., 3:].astype(float) / 255
    return (base * (1 - a) + lines[..., :3] * a).astype(np.uint8)


def stand(mesh, name="idle", t=0.0):
    sole = lambda m: moves.skin(mesh.points, mesh.weights, m)[:, 2].min()
    local = moves.skeleton(moves.pose(name, t), sole)
    return moves.skin(mesh.points, mesh.weights, moves.world(local))


def glance(combo):
    m = Mesh(*combo)
    labels, lines, border = sheet(m)
    uv = paint_uv(m, labels, border)
    paper = colored(labels, lines, SAMPLE)
    print(*combo, len(m.triangles[0]), "三角形", {int(k): int(v) for k, v in zip(*np.unique(labels, return_counts=True))})
    return picture(m, uv, paper, stand(m), (1, 0.35, 0.18)), picture(m, uv, paper, stand(m), (-1, 0.5, 0.25)), paper


def look(path):
    combos = [("short", "pants"), ("tails", "dress"), ("long", "dress"), ("curly", "overalls")]
    page = Image.new("RGB", (2000, 1900), (226, 238, 214))
    with Pool() as pool:
        done = pool.map(glance, combos)
    for i, (front, behind, paper) in enumerate(done):
        page.paste(front, (i * 500, 0))
        page.paste(behind, (i * 500, 640))
        page.paste(Image.fromarray(paper).crop((250, 0, 1350, 1200)).resize((500, 545)), (i * 500, 1300))
    page.save(path)


# ---- 写文件 ----

def usdz(mesh, uv, blank, path):
    """和动物模型一样的结构：SkelRoot 里一根骨架、一段动画、一张网，外加脚下的影子。"""
    import tempfile
    from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdSkel, UsdUtils, Vt
    work = Path(tempfile.mkdtemp())
    (work / "textures").mkdir()
    Image.fromarray(blank).resize((800, 600), Image.LANCZOS).quantize(64).save(work / "textures/paint_kid.png")
    y, x = np.mgrid[-1:1:128j, -1:1:128j]
    alpha = np.clip(1 - np.hypot(x, y), 0, 1) ** 1.4 * 0.42
    Image.fromarray(np.dstack([np.full((128, 128, 3), (40, 34, 60), np.uint8), (alpha * 255).astype(np.uint8)]), "RGBA").save(work / "textures/shadow_soft.png")

    stage = Usd.Stage.CreateNew(str(work / "kid.usdc"))
    UsdGeom.SetStageUpAxis(stage, UsdGeom.Tokens.y)
    UsdGeom.SetStageMetersPerUnit(stage, 1)
    spans = moves.ranges()
    last = max(b for _, b in spans.values())
    stage.SetTimeCodesPerSecond(moves.FPS)
    stage.SetFramesPerSecond(moves.FPS)
    stage.SetStartTimeCode(1)
    stage.SetEndTimeCode(last)
    root = UsdGeom.Xform.Define(stage, "/root")
    stage.SetDefaultPrim(root.GetPrim())
    root.AddRotateXYZOp().Set(Gf.Vec3f(-90, 0, 0))

    def material(name, texture=None, color=None, clear=False):
        m = UsdShade.Material.Define(stage, f"/root/_materials/{name}")
        s = UsdShade.Shader.Define(stage, f"/root/_materials/{name}/Surface")
        s.CreateIdAttr("UsdPreviewSurface")
        for key, value in (("roughness", 1.0), ("metallic", 0.0), ("specular", 0.0)):
            s.CreateInput(key, Sdf.ValueTypeNames.Float).Set(value)
        if color:
            s.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(*color))
        if texture:
            read = UsdShade.Shader.Define(stage, f"/root/_materials/{name}/UV")
            read.CreateIdAttr("UsdPrimvarReader_float2")
            read.CreateInput("varname", Sdf.ValueTypeNames.String).Set("paint")
            t = UsdShade.Shader.Define(stage, f"/root/_materials/{name}/Image")
            t.CreateIdAttr("UsdUVTexture")
            t.CreateInput("file", Sdf.ValueTypeNames.Asset).Set(f"./textures/{texture}")
            t.CreateInput("sourceColorSpace", Sdf.ValueTypeNames.Token).Set("sRGB")
            t.CreateInput("wrapS", Sdf.ValueTypeNames.Token).Set("clamp")
            t.CreateInput("wrapT", Sdf.ValueTypeNames.Token).Set("clamp")
            t.CreateInput("st", Sdf.ValueTypeNames.Float2).ConnectToSource(read.CreateOutput("result", Sdf.ValueTypeNames.Float2))
            s.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).ConnectToSource(t.CreateOutput("rgb", Sdf.ValueTypeNames.Float3))
            if clear:
                s.CreateInput("opacity", Sdf.ValueTypeNames.Float).ConnectToSource(t.CreateOutput("a", Sdf.ValueTypeNames.Float))
        m.CreateSurfaceOutput().ConnectToSource(s.CreateOutput("surface", Sdf.ValueTypeNames.Token))
        return m
    skin = material("paint_kid", "paint_kid.png")
    ink = material("ink", color=(0.0115, 0.0115, 0.013))
    soft = material("shadow_soft", "shadow_soft.png", clear=True)

    # 骨架
    UsdSkel.Root.Define(stage, "/root/Kid")
    rig = UsdSkel.Skeleton.Define(stage, "/root/Kid/Rig")
    names = list(BONES)
    full = {}
    for b in names:
        parent = BONES[b][0]
        full[b] = f"{full[parent]}/{b}" if parent else b
    joints = Vt.TokenArray([full[b] for b in names])
    rig.CreateJointsAttr(joints)

    def shift(v):
        return Gf.Matrix4d(1).SetTranslate(Gf.Vec3d(*map(float, v)))
    at = {b: np.array(BONES[b][1], float) for b in names}
    rig.CreateBindTransformsAttr(Vt.Matrix4dArray([shift(at[b]) for b in names]))
    rig.CreateRestTransformsAttr(Vt.Matrix4dArray([shift(at[b] - (at[BONES[b][0]] if BONES[b][0] else 0)) for b in names]))
    clip = UsdSkel.Animation.Define(stage, "/root/Kid/Rig/Moves")
    clip.CreateJointsAttr(joints)
    before = None
    low = mesh.points[:, 2] < 0.36                                      # 量脚踩没踩着地，只看下半身
    points, weights = mesh.points[low], mesh.weights[low]
    sole = lambda m: moves.skin(points, weights, m)[:, 2].min()
    turns, shifts, sizes = clip.CreateRotationsAttr(), clip.CreateTranslationsAttr(), clip.CreateScalesAttr()
    for name, (a, b) in spans.items():
        for f in range(a, b + 1):
            local = moves.skeleton(moves.pose(name, (f - a) / (b - a)), sole)
            q = np.array([moves.quaternion(local[k][1]) for k in names])
            if before is not None:
                q[(q * before).sum(1) < 0] *= -1
            before = q
            turns.Set(Vt.QuatfArray([Gf.Quatf(*map(float, v)) for v in q]), f)
            shifts.Set(Vt.Vec3fArray([Gf.Vec3f(*map(float, local[k][0])) for k in names]), f)
            sizes.Set(Vt.Vec3hArray([Gf.Vec3h(*map(float, local[k][2])) for k in names]), f)
    UsdSkel.BindingAPI.Apply(rig.GetPrim()).CreateAnimationSourceRel().SetTargets([clip.GetPath()])

    # 网：涂色的面在前，描边外壳和眼睛在后
    painted = mesh.region != INK
    shell = np.flatnonzero(mesh.line[mesh.faces].max(1) > 0)
    order = np.concatenate([np.flatnonzero(painted), np.flatnonzero(~painted)])
    n = len(mesh.points)
    points = np.vstack([mesh.points, mesh.points + mesh.normals * mesh.line[:, None]])
    counts, index, st, norm = [], [], [], []

    def add(corners, where, normal):
        flat = [0, 1, 2] if corners[2] == corners[3] else [0, 1, 2, 3]
        counts.append(len(flat))
        for c in flat:
            index.append(int(corners[c]))
            st.append(where[c])
            norm.append(normal[c])
    for f in order:
        q = mesh.faces[f]
        where = np.column_stack([uv[f][:, 0] / W, 1 - uv[f][:, 1] / H]) if painted[f] else np.zeros((4, 2))
        add(q, where, mesh.normals[q])
    for f in shell:                                                     # 外壳法线朝里、面翻过来，uv.x 写外扩多少米
        q = mesh.faces[f]
        q = np.array([q[0], q[2], q[1], q[1]]) if q[2] == q[3] else q[[0, 3, 2, 1]]
        add(q + n, np.column_stack([mesh.line[q], np.zeros(4)]), -mesh.normals[q])
    UsdGeom.Xform.Define(stage, "/root/Kid/el_kid")
    net = UsdGeom.Mesh.Define(stage, "/root/Kid/el_kid/el_kid")
    net.CreateDoubleSidedAttr(False)
    net.CreateSubdivisionSchemeAttr("none")
    net.CreatePointsAttr(Vt.Vec3fArray.FromNumpy(points.astype(np.float32)))
    net.CreateExtentAttr(Vt.Vec3fArray([Gf.Vec3f(*map(float, points.min(0))), Gf.Vec3f(*map(float, points.max(0)))]))
    net.CreateFaceVertexCountsAttr(Vt.IntArray(counts))
    net.CreateFaceVertexIndicesAttr(Vt.IntArray(index))
    net.CreateNormalsAttr(Vt.Vec3fArray.FromNumpy(np.array(norm, np.float32)))
    net.SetNormalsInterpolation("faceVarying")
    UsdGeom.PrimvarsAPI(net).CreatePrimvar("paint", Sdf.ValueTypeNames.TexCoord2fArray, "faceVarying").Set(Vt.Vec2fArray.FromNumpy(np.array(st, np.float32)))
    bind = UsdSkel.BindingAPI.Apply(net.GetPrim())
    top = np.argsort(-mesh.weights, 1)[:, :3]
    much = np.take_along_axis(mesh.weights, top, 1)
    much /= much.sum(1, keepdims=True)
    bind.CreateJointIndicesPrimvar(False, 3).Set(Vt.IntArray(np.where(much > 0, top, 0).ravel().tolist() * 2))
    bind.CreateJointWeightsPrimvar(False, 3).Set(Vt.FloatArray(much.ravel().astype(float).tolist() * 2))
    bind.CreateGeomBindTransformAttr(Gf.Matrix4d(1))
    bind.CreateSkeletonRel().SetTargets([rig.GetPath()])
    k = int(painted.sum())
    UsdShade.MaterialBindingAPI.Apply(net.GetPrim()).Bind(skin)
    for name, faces, m in (("paint_kid", range(k), skin), ("ink", range(k, len(counts)), ink)):
        part = UsdGeom.Subset.CreateGeomSubset(net, name, "face", Vt.IntArray(list(faces)), "materialBind", "nonOverlapping")
        UsdShade.MaterialBindingAPI.Apply(part.GetPrim()).Bind(m)

    UsdGeom.Xform.Define(stage, "/root/shadow_kid")
    pad = UsdGeom.Mesh.Define(stage, "/root/shadow_kid/shadow_kid")
    r, z = 0.27, 0.004
    corners = [(-r, -r, z), (r, -r, z), (r, r, z), (-r, r, z)]
    pad.CreateDoubleSidedAttr(True)
    pad.CreateSubdivisionSchemeAttr("none")
    pad.CreatePointsAttr(Vt.Vec3fArray([Gf.Vec3f(*c) for c in corners]))
    pad.CreateExtentAttr(Vt.Vec3fArray([Gf.Vec3f(*corners[0]), Gf.Vec3f(*corners[2])]))
    pad.CreateFaceVertexCountsAttr(Vt.IntArray([4]))
    pad.CreateFaceVertexIndicesAttr(Vt.IntArray([0, 1, 2, 3]))
    pad.CreateNormalsAttr(Vt.Vec3fArray([Gf.Vec3f(0, 0, 1)] * 4))
    pad.SetNormalsInterpolation("faceVarying")
    UsdGeom.PrimvarsAPI(pad).CreatePrimvar("paint", Sdf.ValueTypeNames.TexCoord2fArray, "faceVarying").Set(Vt.Vec2fArray([Gf.Vec2f(0, 0), Gf.Vec2f(1, 0), Gf.Vec2f(1, 1), Gf.Vec2f(0, 1)]))
    UsdShade.MaterialBindingAPI.Apply(pad.GetPrim()).Bind(soft)
    stage.GetRootLayer().Save()
    path.parent.mkdir(parents=True, exist_ok=True)
    path.unlink(missing_ok=True)
    assert UsdUtils.CreateNewUsdzPackage(str(work / "kid.usdc"), str(path))


def icon(mesh, uv, paper, keep, middle, span, path, pose=("idle", 0.0)):
    """挑选用的小图：只画 keep 里的零件，背景透明。pose 是哪段动作的几成处。"""
    shown = [i for i, p in enumerate(mesh.parts) if keep(p)]
    part = Mesh.__new__(Mesh)
    part.__dict__.update(mesh.__dict__)
    on = np.isin(mesh.owner, shown)
    part.faces, part.owner, part.region = mesh.faces[on], mesh.owner[on], mesh.region[on]
    points = stand(mesh, *pose)
    layers = [np.array(picture(part, uv[on], paper, points, (1, 0.28, 0.12), (320, 320), span, middle, back, 0.014)).astype(float) for back in ((0, 0, 0), (255, 255, 255))]
    alpha = np.clip(1 - (layers[1] - layers[0]).mean(-1) / 255, 0, 1)
    color = np.where(alpha[..., None] > 0.004, layers[0] / np.maximum(alpha[..., None], 0.004), 0)
    color[alpha < 0.97] = INKED                                       # 最外一圈都是描边，不留白毛边
    Image.fromarray(np.dstack([np.clip(color, 0, 255), alpha * 255]).astype(np.uint8), "RGBA").save(path, optimize=True)


# 挑中时念什么（英文、中文）。
SAY = {"short": ("Short hair", "短头发"), "tails": ("Pigtails", "两根小辫子"), "long": ("Long hair", "长头发"), "curly": ("Curly hair", "卷头发"),
       "pants": ("Pants", "裤子"), "dress": ("Dress", "裙子"), "overalls": ("Overalls", "背带裤")}

# 动作按钮的小图：动作的几成处、看多高的地方、上下看多宽（米）
ACTIONS = {"jump": (0.5, 0.78, 1.5), "wave": (0.45, 0.56, 1.4), "sit": (1.0, 0.42, 1.15), "happy": (0.35, 0.62, 1.45)}

# 每个世界里小人从哪走出来、走到哪 [x, z]；goals 是「去哪儿」的口令，element 是世界里的东西。没写的世界没有小人。
WORLDS = {"forest": {
    "door": [-0.9, -0.35], "spot": [-0.6, 0.6],
    "goals": [
        {"id": "go-tree", "say": "Go to the tree", "zh": "走到树那儿", "move": "go", "to": "tree1", "for": ["kid"],
         "hears": ["go to the tree", "tree", "trees", "three", "free", "chree"]},
        {"id": "go-house", "say": "Go to the house", "zh": "走到房子那儿", "move": "go", "to": "cottage", "for": ["kid"],
         "hears": ["go to the house", "house", "home", "horse", "how"]},
    ]}}


# 小人自己说的话。told 是主播转述的中文，见 Voice.hostSpeaksChinese。
LINES = {
    "blank": {"en": "Hello! Color me!", "zh": "你好！给我涂上颜色吧！", "told": "它说：给我涂上颜色吧！"},
    "ready": {"en": "Hello! Let's play!", "zh": "你好！我们一起玩吧！", "told": "它说：我们一起玩吧！"},
}


def make(combo):
    hair, outfit = combo
    mesh = Mesh(hair, outfit)
    labels, lines, border = sheet(mesh)
    uv = paint_uv(mesh, labels, border)
    name = f"{hair}-{outfit}"
    folder = OUT / "sheets" / name
    folder.mkdir(parents=True, exist_ok=True)
    pack = zlib.compressobj(9, zlib.DEFLATED, -15)
    (folder / "labels.bin").write_bytes(pack.compress(labels.astype("<u2").tobytes()) + pack.flush())
    Image.fromarray(lines, "RGBA").save(folder / "lines.png", optimize=True)
    inside = [int(r) for r in np.unique(labels) if r > 1]
    (folder / "sheet.json").write_text(json.dumps({"inside": inside, "thin": True}) + "\n", encoding="utf-8")
    usdz(mesh, uv, colored(labels, lines, {}), OUT / "models" / f"{name}.usdz")
    small = [r for r in inside if (labels == r).sum() < 80 * 40]
    assert not small, f"{name} 有太小的色块 {small}"
    paper = colored(labels, lines, SAMPLE)
    body = {"head", "earL", "earR", "eyeL", "eyeR", "sparkL", "sparkR"}
    if outfit == "pants":
        icon(mesh, uv, paper, lambda p: p.name in body or 10 <= p.region < 20, (0, 0, 0.70), 0.86, OUT / f"hair-{hair}.png")
    if hair == "short":
        icon(mesh, uv, paper, lambda p: p.region >= 20, (0, 0, 0.235), 0.56, OUT / f"outfit-{outfit}.png")
    if (hair, outfit) == ("short", "pants"):
        # 动作按钮：没涂色的小人摆出那个样子
        blank = colored(labels, lines, {})
        for name, at in ACTIONS.items():
            icon(mesh, uv, blank, lambda p: True, (0, 0, at[1]), at[2], OUT / f"act-{name}.png", (name, at[0]))
    return len(mesh.triangles[0]), inside


def everything():
    combos = [(h, o) for h in shapes.HAIRS for o in shapes.OUTFITS]
    (OUT / "models").mkdir(parents=True, exist_ok=True)
    with Pool() as pool:
        done = dict(zip(combos, pool.map(make, combos, chunksize=1)))
    regions = lambda pick, low, high: sorted({r for c, (_, ids) in done.items() if pick(c) for r in ids if low <= r < high})
    info = {
        "hairs": [{"id": h, "say": SAY[h][0], "zh": SAY[h][1], "regions": regions(lambda c: c[0] == h, 10, 20)} for h in shapes.HAIRS],
        "outfits": [{"id": o, "say": SAY[o][0], "zh": SAY[o][1], "regions": regions(lambda c: c[1] == o, 20, 64)} for o in shapes.OUTFITS],
        "skin": SKIN, "tones": TONES,
        "height": TALL, "middle": MID,
        "fps": moves.FPS, "moves": moves.ranges(),
        "stride": {"walk": 0.55, "run": 1.12},
        "worlds": WORLDS, "lines": LINES,
    }
    (OUT / "kid.json").write_text(json.dumps(info, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    for c, (n, ids) in done.items():
        print(*c, n, "三角形（不算描边）", ids)


def film(path):
    """每段动作抽 6 帧排成一张，检查姿势。"""
    with Pool() as pool:
        rows = pool.map(strip, [(n, ("tails", "dress") if i % 2 else ("short", "pants")) for i, (n, _) in enumerate(moves.LENGTHS)], chunksize=1)
    page = Image.new("RGB", (6 * 210, 230 * len(rows)))
    for y, row in enumerate(rows):
        for x, one in enumerate(row):
            page.paste(one, (x * 210, y * 230))
    page.save(path)


def strip(job):
    name, combo = job
    m = Mesh(*combo)
    labels, lines, border = sheet(m)
    uv, paper = paint_uv(m, labels, border), colored(labels, lines, SAMPLE)
    return [picture(m, uv, paper, stand(m, name, t / 6 if name in moves.LOOPS else t / 5), (1, 0.4, 0.15), (210, 230), 1.5, (0, 0, 0.62)) for t in range(6)]


if __name__ == "__main__":
    if sys.argv[1:2] == ["--look"]:
        look(sys.argv[2])
    elif sys.argv[1:2] == ["--film"]:
        film(sys.argv[2])
    else:
        everything()
