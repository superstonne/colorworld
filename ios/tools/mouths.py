#!/usr/bin/env python3
"""给会开口的角色补上下巴：一根叫 jaw 的骨头，和两段新动作 talk（说话）、chew（嚼东西）。

谁要补：content/worlds/<id>/cast.json 里写了 "jaw": true 的角色。嘴在画的哪里也从那里的 mouth 来。

孩子的画不受影响：嘴是她画的那张纸上的，这里不加新的嘴，只让下嘴唇和下巴那一块的点跟着 jaw 动。
- 原来的每个点、每个贴图坐标、每种材质都不动；
- 嘴边的面太大，会切细一点，切出来的点就在原来的面上，贴图坐标按比例算，所以静止时一模一样；
- jaw 平时不动，原来的动作里只有开心（张大嘴笑）和睡觉（抿着嘴）用到它，别的骨头的动作一个数都不变。

build-world.py 打包时会自动做；只补已经打好的包：python ios/tools/build-world.py forest --mouths
"""
from __future__ import annotations

import math
import tempfile
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image

JAW = "jaw"
# 嘴边的面切到多细：边长不超过画上这么多像素（1600×1200 的画）
FINE = 13.0
# 张到最大时下嘴唇往下走嘴高的几成，抿住时往上走几成，嚼的时候左右磨几成
OPEN, SHUT, GRIND = 0.42, 0.62, 0.13
# 说话时一个音一个音地张合：每个音最大张到几成。一个音 5 帧，最后留 4 帧闭回平时的样子
SYLLABLES = (0.7, 0.35, 1.0, 0.5, 0.25, 0.85, 0.45, 0.95, 0.3, 0.7, 0.55, 1.0, 0.4)
CHEW_FRAMES = 13        # 0.55 秒一口，和 WishScene 里咬一口一样长


class MouthError(Exception):
    pass


def talk_curve(frames: int) -> list[float]:
    """每一帧下巴的位置：1 张到最大，0 平时，-1 抿住。头尾都是 0，接得上。"""
    out = []
    for f in range(frames):
        n, k = divmod(f, 5)
        if n >= len(SYLLABLES):
            out.append(0.0)
            continue
        wave = math.sin(math.pi * k / 5) ** 2 / math.sin(math.pi * 2 / 5) ** 2
        rest = 0.0 if n == 0 and k == 0 else -0.55
        out.append(rest + (SYLLABLES[n] - rest) * min(wave, 1.0))
    return out


def chew_curve() -> list[tuple[float, float]]:
    """嚼一口：（上下，左右）。先张大咬下去，再抿着嘴左右磨两下。"""
    keys = [(0, 1.0, 0), (2, 0.2, 0), (4, -1.0, 0.3), (6, -0.35, 1), (8, -1.0, 0), (10, -0.35, -1), (11.5, -0.4, -0.3), (13, 1.0, 0)]
    x = [k[0] for k in keys]
    return [(float(np.interp(f, x, [k[1] for k in keys])), float(np.interp(f, x, [k[2] for k in keys]))) for f in range(CHEW_FRAMES)]


def laugh(share: float) -> float:
    """开心时：很快张大嘴笑，最后收回来。share 是这段动作的几成。"""
    return max(0.0, min(1.0, share / 0.2, (1 - share) / 0.25))


def doze(share: float) -> float:
    """睡觉时抿着嘴，跟着呼吸轻轻动一点。"""
    return -0.8 + 0.18 * (1 - math.cos(share * 4 * math.pi)) / 2


def measure(picture: Image.Image, mouth: list[float]) -> tuple[float, float, float, float]:
    """嘴在画上的（中线, 上嘴唇, 嘴底, 半宽），0 到 1，y 从上往下。从嘴的中间往外找连着的深色和舌头。"""
    rgb = np.asarray(picture.convert("RGB")).astype(int)
    h, w = rgb.shape[:2]
    inside = rgb[..., 1] < 150      # 墨线和红舌头的绿都很低，纸是白的
    cx, cy = int(mouth[0] * w), int(mouth[1] * h)
    span_x, span_y = int(mouth[2] * w), int(mouth[3] * h)
    x0, x1, y0, y1 = max(cx - span_x, 0), min(cx + span_x, w), max(cy - span_y, 0), min(cy + span_y, h)
    box = inside[y0:y1, x0:x1]
    from scipy import ndimage

    labels, _ = ndimage.label(box)
    red = (rgb[..., 0] - rgb[..., 1] > 80)[y0:y1, x0:x1]
    if not red.any():
        raise MouthError("画上的嘴里没有舌头，找不到嘴")
    ry, rx = (int(np.median(v)) for v in np.nonzero(red))
    blob = labels == labels[ry, rx]
    if blob[0].any() or blob[-1].any() or blob[:, 0].any() or blob[:, -1].any():
        # 小狗的鼻子和嘴连着，可以碰到上边；别的边碰到说明 mouth 写小了
        if blob[-1].any() or blob[:, 0].any() or blob[:, -1].any():
            raise MouthError("嘴比 cast.json 里写的 mouth 大一倍还多")
    half = max(4, int(np.ptp(np.nonzero(red)[1]) * 0.8))
    tops = []
    for x in range(max(rx - half, 0), min(rx + half + 1, blob.shape[1])):
        y = ry
        if not blob[y, x]:
            continue
        while y > 0 and blob[y - 1, x]:
            y -= 1
        tops.append(y)
    columns = np.nonzero(blob)[1]
    return ((x0 + rx) / w, (y0 + float(np.median(tops))) / h, (y0 + int(np.nonzero(blob)[0].max())) / h, float(np.ptp(columns)) / 2 / w)


def smooth(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


class Lens:
    """涂色相机：把模型上的点变成画上的位置（像素，y 往下）和离镜头多远。"""

    def __init__(self, camera: dict, home: list[float]):
        eye, target = (np.array(camera[k], float) - np.array(home, float) for k in ("position", "lookAt"))
        ahead = target - eye
        self.ahead = ahead / np.linalg.norm(ahead)
        right = np.cross(self.ahead, np.array(camera["up"], float))
        self.right = right / np.linalg.norm(right)
        self.up = np.cross(self.right, self.ahead)
        self.eye = eye
        self.pixel = float(camera["orthoHeight"]) / 1200      # 一个像素多少米

    def see(self, points):
        d = points - self.eye
        return np.c_[d @ self.right / self.pixel + 800, 600 - d @ self.up / self.pixel], d @ self.ahead


def weights(at, deep, mouth, lip_depth, reach):
    """每个点跟着下巴动几成。上嘴唇 0，嘴底 1，再往下慢慢变小；往两边、往脑后也慢慢变小。"""
    cx, top, bottom, half = mouth
    tall = bottom - top
    x, y = np.abs(at[:, 0] - cx), at[:, 1]
    down = np.clip((y - top) / tall, 0, 1)
    down = 0.75 * down + 0.25 * smooth(down)
    chin = 1 - 0.8 * smooth((y - bottom) / (tall * 0.62))      # 到脸的轮廓线只剩两成，线才不会断
    below = 1 - smooth((y - bottom - tall * 0.62) / tall)
    side = 1 - smooth((x - half * 0.45) / (half * 1.5))
    back = 1 - smooth((deep - lip_depth - reach * 0.15) / (reach * 0.5))
    return down * chin * below * side * back


def refine(points, faces, wants):
    """把 wants 说太长的边从中间切开，一直切到够细。faces 是 (角的点号, 角的数据, 哪种材质, 原来第几个面)，返回新的面和每个新点是哪两个点的中间。"""
    def key(i):
        return tuple(np.round(points[i], 6))

    points = [np.array(p) for p in points]
    parents = []
    for _ in range(40):
        lengths = {}
        for corners, *_rest in faces:
            for a, b in zip(corners, corners[1:] + corners[:1]):
                k = frozenset((key(a), key(b)))
                if len(k) == 2 and k not in lengths:
                    lengths[k] = wants(points[a], points[b])
        cut = {k for k, v in lengths.items() if v > 1}
        if not cut:
            return np.array(points), faces, parents
        middles, out = {}, []
        for face in faces:
            corners, data, kind, origin = face
            edges = [(lengths.get(frozenset((key(a), key(b))), 0), n) for n, (a, b) in enumerate(zip(corners, corners[1:] + corners[:1]))]
            long, n = max(edges)
            if long <= 1:
                out.append(face)
                continue
            if len(corners) > 3:      # 先变成三角形，下一轮再切
                for j in range(1, len(corners) - 1):
                    out.append(([corners[0], corners[j], corners[j + 1]], [data[0], data[j], data[j + 1]], kind, origin))
                continue
            a, b, c = corners[n], corners[(n + 1) % 3], corners[(n + 2) % 3]
            da, db, dc = data[n], data[(n + 1) % 3], data[(n + 2) % 3]
            edge = (min(a, b), max(a, b))
            if edge not in middles:
                middles[edge] = len(points)
                points.append((points[a] + points[b]) / 2)
                parents.append(edge)
            m, dm = middles[edge], (da + db) / 2
            out += [([a, m, c], [da, dm, dc], kind, origin), ([m, b, c], [dm, db, dc], kind, origin)]
        faces = out
    raise MouthError("嘴边的面切不完")


def add(model: Path, element: dict, mouth: list[float]) -> dict[str, list[int]]:
    """给一个 usdz 补上下巴，返回新动作的帧段。已经补过的不再动。"""
    from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, UsdUtils, Vt

    eid = element["id"]
    anims = {k: v for k, v in element["anims"].items() if k not in ("talk", "chew")}
    last = max(v[1] for v in anims.values())
    idle = anims["idle"]
    talk = [last + 1, last + 1 + idle[1] - idle[0]]
    # 每段之间空一帧：一段的最后一帧会往下一帧过渡，要过渡到自己的开头
    chew = [talk[1] + 2, talk[1] + 1 + CHEW_FRAMES]
    added = {"talk": talk, "chew": chew}

    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        with zipfile.ZipFile(model) as z:
            names = z.namelist()
            z.extractall(folder)
        stage = Usd.Stage.Open(str(folder / names[0]))
        prims = list(stage.Traverse())
        skeleton = UsdSkel.Skeleton(next(p for p in prims if p.IsA(UsdSkel.Skeleton)))
        animation = UsdSkel.Animation(next(p for p in prims if p.IsA(UsdSkel.Animation)))
        joints = list(skeleton.GetJointsAttr().Get())
        if any(j.split("/")[-1] == JAW for j in joints):
            return added
        mesh = UsdGeom.Mesh(next(p for p in prims if p.IsA(UsdGeom.Mesh) and p.GetName() == f"el_{eid}"))
        prim = mesh.GetPrim()
        api = UsdGeom.PrimvarsAPI(prim)

        lens = Lens(element["paintCamera"], element["home"])
        matrix = np.array(UsdGeom.Xformable(prim).ComputeLocalToWorldTransform(1))
        points = np.array(mesh.GetPointsAttr().Get(), float)
        old_count = len(points)

        def see(p):
            p = np.atleast_2d(p)
            return lens.see((np.c_[p, np.ones(len(p))] @ matrix)[:, :3])

        picture = next(n for n in names if n.endswith(f"paint_{eid}.png"))
        cx, top, bottom, half = measure(Image.open(folder / picture), mouth)
        mouth_px = (cx * 1600, top * 1200, bottom * 1200, half * 1600)
        cx, top, bottom, half = mouth_px
        tall = bottom - top

        # 头是哪根骨头：嘴边的面全归它管
        ji_var, jw_var = api.GetPrimvar("skel:jointIndices"), api.GetPrimvar("skel:jointWeights")
        size = ji_var.GetElementSize()
        ji = np.array(ji_var.Get()).reshape(old_count, size)
        jw = np.array(jw_var.Get(), float).reshape(old_count, size)
        head = next(n for n, j in enumerate(joints) if j.split("/")[-1] == "head")
        on_head = (jw * (ji == head)).sum(1)

        # 面：点号、贴图坐标和法线（每个角各有一份）、材质
        counts = np.array(mesh.GetFaceVertexCountsAttr().Get())
        index = np.array(mesh.GetFaceVertexIndicesAttr().Get())
        paint = api.GetPrimvar("paint")
        uv, normals = np.array(paint.ComputeFlattened(), float), np.array(mesh.GetNormalsAttr().Get(), float)
        subsets = {c.GetName(): UsdGeom.Subset(c) for c in prim.GetChildren() if c.IsA(UsdGeom.Subset)}
        kind_of = {}
        for name, subset in subsets.items():
            kind_of.update((int(f), name) for f in subset.GetIndicesAttr().Get())
        starts = np.r_[0, np.cumsum(counts)]
        at, deep = see(points)
        faces, seen = [], []
        for f in range(len(counts)):
            a, b = starts[f], starts[f + 1]
            corners = [int(i) for i in index[a:b]]
            faces.append((corners, [np.r_[uv[c], normals[c]] for c in range(a, b)], kind_of[f], f))
            mapped = np.c_[uv[a:b, 0] * 1600, (1 - uv[a:b, 1]) * 1200]
            if kind_of[f].startswith("paint_") and np.abs(mapped - at[corners]).max() < 3 and on_head[corners].min() > 0.99:
                seen.append(corners)
        flat = {i for corners in seen for i in corners
                if abs(at[i][0] - cx) < half * 0.6 and top < at[i][1] < bottom}
        if not flat:
            raise MouthError(f"{eid}：嘴那里没有脸")
        lip = float(np.median([deep[i] for i in flat]))
        reach = float(np.ptp(deep[on_head > 0.99]))

        # 只切脸前面、嘴边的边
        area = (cx - half * 1.5, cx + half * 1.5, top - tall * 0.25, bottom + tall * 0.6)

        def long(p, q):
            s, d = see(np.array([p, q]))
            low, high = s.min(0), s.max(0)
            if high[0] < area[0] or low[0] > area[1] or high[1] < area[2] or low[1] > area[3] or max(d) > lip + reach * 0.3:
                return 0
            return float(np.linalg.norm(s[0] - s[1])) / FINE

        # 挨着的面也要一起切，不然会裂缝：整张可涂的皮都交给 refine，由 long 决定切哪里
        painted = [f for f in faces if f[2].startswith("paint_") and on_head[f[0]].min() > 0.99]
        others = [f for f in faces if not (f[2].startswith("paint_") and on_head[f[0]].min() > 0.99)]
        points, painted, parents = refine(points, painted, long)
        faces = sorted(others + painted, key=lambda f: f[3])

        # 新点的骨头：都在头上
        extra = len(points) - old_count
        ji = np.vstack([ji, np.tile([head] + [0] * (size - 1), (extra, 1))])
        jw = np.vstack([jw, np.tile([1.0] + [0.0] * (size - 1), (extra, 1))])
        at, deep = see(points)
        share = weights(at, deep, mouth_px, lip, reach) * (jw * (ji == head)).sum(1)
        share[share < 0.004] = 0
        new = len(joints)
        jw = np.where(ji == head, jw * (1 - np.divide(share, (jw * (ji == head)).sum(1), out=np.zeros(len(share)), where=share > 0))[:, None], jw)
        ji, jw = np.c_[ji, np.where(share > 0, new, 0)], np.c_[jw, share]

        # 写回网格
        mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points.astype(np.float32)))
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray([len(f[0]) for f in faces]))
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray([i for f in faces for i in f[0]]))
        data = np.array([d for f in faces for d in f[1]])
        n = data[:, 2:]
        n = n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(n.astype(np.float32)))
        spots, where = np.unique(data[:, :2].astype(np.float32), axis=0, return_inverse=True)
        paint.Set(Vt.Vec2fArray.FromNumpy(spots))
        paint.SetIndices(Vt.IntArray(where.ravel().tolist()))
        for name, subset in subsets.items():
            subset.GetIndicesAttr().Set(Vt.IntArray([i for i, f in enumerate(faces) if f[2] == name]))
        ji_var.Set(Vt.IntArray(ji.astype(int).ravel().tolist()))
        jw_var.Set(Vt.FloatArray(jw.ravel().tolist()))
        ji_var.SetElementSize(size + 1)
        jw_var.SetElementSize(size + 1)

        # 骨头：在嘴的中间，朝向和头一样
        binds, rests = list(skeleton.GetBindTransformsAttr().Get()), list(skeleton.GetRestTransformsAttr().Get())
        pivot = points[sorted(flat)].mean(0)
        turn = np.array(binds[head])
        bind = turn.copy()
        bind[3, :3] = pivot
        rest = bind @ np.linalg.inv(turn)
        skeleton.GetJointsAttr().Set(joints + [f"{joints[head]}/{JAW}"])
        skeleton.GetBindTransformsAttr().Set(Vt.Matrix4dArray(binds + [Gf.Matrix4d(bind.tolist())]))
        skeleton.GetRestTransformsAttr().Set(Vt.Matrix4dArray(rests + [Gf.Matrix4d(rest.tolist())]))
        names_attr = skeleton.GetJointNamesAttr()
        if names_attr.HasAuthoredValue() and names_attr.Get():
            names_attr.Set(list(names_attr.Get()) + [JAW])

        # 画上的下和右，换到头自己的方向
        to_head = np.linalg.inv(matrix[:3, :3]) @ np.linalg.inv(turn[:3, :3])
        down, right = -lens.up @ to_head * tall * lens.pixel, lens.right @ to_head * tall * lens.pixel

        def jaw(pose, side=0.0):
            step = pose * OPEN if pose > 0 else pose * SHUT
            return Gf.Vec3f(*(rest[3, :3] + down * step + right * side * GRIND).tolist())

        poses = {}
        for name, curve in (("happy", laugh), ("sleep", doze)):
            if name in anims:
                a, b = anims[name]
                poses.update({f: (curve((f - a) / (b - a)), 0.0) for f in range(a, b + 1)})
        spoken = talk_curve(talk[1] - talk[0] + 1)
        poses.update({talk[0] + n: (v, 0.0) for n, v in enumerate(spoken)})
        bites = chew_curve()
        poses.update({chew[0] + n: v for n, v in enumerate(bites)})
        poses[chew[1] + 1] = bites[0]
        end = chew[1] + 1

        def body(f):
            """新的帧里身体照哪一帧：说话时和待机一样，嚼的时候站好。"""
            if f <= last:
                return f
            return idle[0] + f - talk[0] if f <= talk[1] else idle[0]

        def rewrite(attr, make, tail, moves):
            times = set(attr.GetTimeSamples())
            old = {}
            wanted = set(times)
            if moves:
                wanted |= {f + d for f in poses if f <= last for d in (-1, 0, 1) if 1 <= f + d <= last}
            wanted |= {last} | set(range(last + 1, end + 1))
            if not times and not moves:
                value = attr.Get()
                attr.Set(make(list(value) + [tail(0)]))
                return
            for f in sorted(wanted):
                old[f] = list(attr.Get(body(f)))
            attr.Clear()
            for f, value in old.items():
                attr.Set(make(value + [tail(f)]), f)

        spin = Gf.Quatf(1)
        animation_joints = animation.GetJointsAttr()
        order = list(animation_joints.Get())
        if order != joints:
            raise MouthError(f"{eid}：动作里骨头的顺序和骨架不一样")
        rewrite(animation.GetTranslationsAttr(), Vt.Vec3fArray, lambda f: jaw(*poses.get(f, (0.0, 0.0))), True)
        rewrite(animation.GetRotationsAttr(), Vt.QuatfArray, lambda f: spin, False)
        rewrite(animation.GetScalesAttr(), Vt.Vec3hArray, lambda f: Gf.Vec3h(1), False)
        animation_joints.Set(joints + [f"{joints[head]}/{JAW}"])
        stage.SetEndTimeCode(end)
        # 导出一份新的：在原文件上存会留下旧数据，大一倍
        stage.GetRootLayer().Export(str(folder / "fresh.usdc"))

        # 按原来的顺序装回去；usdz 不压缩，64 字节对齐
        with Sdf.ZipFileWriter.CreateNew(str(folder / "out.usdz")) as z:
            for name in names:
                z.AddFile(str(folder / ("fresh.usdc" if name == names[0] else name)), name)
        model.write_bytes((folder / "out.usdz").read_bytes())
    triangles = sum(len(f[0]) - 2 for f in faces)
    print(f"  {eid:10s} 补上下巴：嘴高 {tall:.0f} 像素，多了 {extra} 个点，共 {triangles} 个三角形，{new + 1} 根骨头")
    return added
