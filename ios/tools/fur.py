#!/usr/bin/env python3
"""给动物长毛：把一根根的毛、会反光的眼珠写进模型文件，放在 fur 文件夹里，原来的模型不动，家长能换回。

用法：python ios/tools/fur.py forest cat dog     不写哪只就是 fur.json 里这个世界的每一只
输出 ios/ColorWorld/Resources/worlds/<世界>/fur/
    actors/<只>.usdz   和原来同一副骨架、同样的动作和身形，去掉描边，多了毛和眼珠（多两根骨头 eye1、eye2，闭眼时把眼珠收进头里）
    <只>.png           贴在长毛动物身上的线：只留鼻子和嘴。画板上的涂色纸不变

毛为什么写在文件里：iPadOS 17 不能在 App 里现做带骨头的网格。
- 一片毛是四个三角形，上面画着九根左右的细毛（App 里用算式画，见 CoatShared.h），根连成一片，只有梢是分开的；
- 根长在原来的皮肤上，骨头和权重抄那里的，所以原来的动作直接能用；
- 贴图坐标也抄那里的，孩子把那里涂成什么颜色，毛就是什么颜色。

贴图坐标的整数部分带着画法要的数（Fur.metal 的 furGeometry 拆开），小数部分才是画上的位置：
    fur 那种材质    u 的整数：左边 0、右边 1，加 2 × 第几排（0 毛根、1 中间、2 毛梢），耳朵再加 8；
                    再加 16 × 穿着哪几类衣服时要藏起来（上衣 1、下装 2、连衣裙 4、帽子 8、袜子 16、鞋 32，能相加）；
                    v 的整数：0–31 这一片的随机数，加 32 是胡须，加 64 是闭着的眼睛那条线，加 96 是鼓起来的鼻头
                    v 到了 128 是嘴：u 是离嘴边多远（0–15），v 减 128 是在嘴里多高（0 最下面，31 最上面）
    eye 那种材质    u 的整数：眼珠上的 x + 64 × 半宽；v 同理是 y 和半高。x、y 是 0–62（31 在正中），半宽半高是画的 1/512

看的那一步用这边的 numpy 和 scipy，读写模型借 Blender 自带的 Python（只有它有 pxr），见 jaws.py。
"""
from __future__ import annotations

import io
import json
import os
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve()
ROOT = HERE.parents[2]
BLENDER = Path(os.environ.get("BLENDER_PYTHON", "C:/Program Files/Blender Foundation/Blender 5.2/5.2/python/bin/python.exe"))
W, H = 1600, 1200
BALL, SIZE = 31, 512      # 眼珠编码的格数，见上面
SLOTS = ("top", "bottom", "whole", "head", "socks", "shoes")      # 和 App 里 Wear.Slot 的先后一样


class FurError(Exception):
    pass


# MARK: 借 Blender 的那一半：读模型、写模型

def fans(counts):
    """多边形拆成三角形：每个三角形是第几号角（连着数），属于哪个面。"""
    first = np.r_[0, np.cumsum(counts)[:-1]]
    tri, face = [], []
    for n in np.unique(counts):
        f = np.flatnonzero(counts == n)
        for k in range(1, n - 1):
            tri.append(np.c_[first[f], first[f] + k, first[f] + k + 1])
            face.append(f)
    tri, face = np.concatenate(tri), np.concatenate(face)
    order = np.argsort(face, kind="stable")
    return tri[order], face[order]


def opened(model, folder):
    from pxr import Usd, UsdGeom, UsdSkel

    with zipfile.ZipFile(model) as z:
        names = z.namelist()
        z.extractall(folder)
    stage = Usd.Stage.Open(str(Path(folder) / names[0]))
    prims = list(stage.Traverse())
    mesh = next(p for p in prims if p.IsA(UsdGeom.Mesh) and UsdGeom.PrimvarsAPI(p).HasPrimvar("skel:jointIndices"))
    skeleton = UsdSkel.Skeleton(next(p for p in prims if p.IsA(UsdSkel.Skeleton)))
    animation = UsdSkel.Animation(next(p for p in prims if p.IsA(UsdSkel.Animation)))
    return stage, names, UsdGeom.Mesh(mesh), skeleton, animation


def read_model(model, out, folder):
    from pxr import UsdGeom

    stage, _, mesh, skeleton, animation = opened(model, folder)
    prim, api = mesh.GetPrim(), UsdGeom.PrimvarsAPI(mesh)
    P = np.array(mesh.GetPointsAttr().Get(), float)
    index = np.array(mesh.GetFaceVertexIndicesAttr().Get())
    tri, face = fans(np.array(mesh.GetFaceVertexCountsAttr().Get()))
    painted = next(c for c in prim.GetChildren() if c.GetName().startswith("paint_"))
    tri = tri[np.isin(face, np.array(UsdGeom.Subset(painted).GetIndicesAttr().Get()))]
    n = np.array(mesh.GetNormalsAttr().Get(), float)
    if mesh.GetNormalsInterpolation() == "vertex":
        n = n[index]
    uv = np.array(api.GetPrimvar("paint").ComputeFlattened(), float)
    ji, jw = api.GetPrimvar("skel:jointIndices"), api.GetPrimvar("skel:jointWeights")
    size = ji.GetElementSize()
    binds = np.array([np.array(b) for b in skeleton.GetBindTransformsAttr().Get()])
    T = animation.GetTranslationsAttr()
    times = T.GetTimeSamples()
    geom = api.GetPrimvar("skel:geomBindTransform")
    if geom and geom.Get() and not np.allclose(np.array(geom.Get()), np.eye(4), atol=1e-5):
        raise FurError("网格和骨架不在一个位置，还没做过这种")
    np.savez(out, points=P, corners=index[tri], normals=n[tri], uv=uv[tri], joints=np.array(ji.Get()).reshape(-1, size), weights=np.array(jw.Get(), float).reshape(-1, size),
             names=np.array([j.split("/")[-1] for j in skeleton.GetJointsAttr().Get()]), binds=binds, times=np.array(times), moves=np.array([np.array(T.Get(t)) for t in times]),
             place=np.array(UsdGeom.Xformable(prim).ComputeLocalToWorldTransform(1)))


def write_model(model, data, out, folder):
    from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, Vt

    d = np.load(data)
    stage, names, mesh, skeleton, animation = opened(model, folder)
    prim, api = mesh.GetPrim(), UsdGeom.PrimvarsAPI(mesh)
    points, corners, normals = d["points"], d["corners"], d["normals"]
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(points.astype(np.float32)))
    mesh.GetExtentAttr().Set(Vt.Vec3fArray.FromNumpy(np.array([points.min(0), points.max(0)], np.float32)))
    mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray([3] * len(corners)))
    mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(corners.ravel().astype(np.int32)))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(normals.reshape(-1, 3).astype(np.float32)))
    mesh.SetNormalsInterpolation("faceVarying")
    spots, where = np.unique(d["uv"].reshape(-1, 2).astype(np.float32), axis=0, return_inverse=True)
    paint = api.GetPrimvar("paint")
    paint.Set(Vt.Vec2fArray.FromNumpy(spots))
    paint.SetIndices(Vt.IntArray.FromNumpy(where.ravel().astype(np.int32)))
    for name in ("joints", "weights"):
        var = api.GetPrimvar("skel:jointIndices" if name == "joints" else "skel:jointWeights")
        var.Set((Vt.IntArray if name == "joints" else Vt.FloatArray).FromNumpy(d[name].ravel().astype(np.int32 if name == "joints" else np.float32)))
        var.SetElementSize(d[name].shape[1])
    kinds = d["kinds"]
    for child in list(prim.GetChildren()):
        if not child.IsA(UsdGeom.Subset):
            continue
        if child.GetName().startswith("paint_"):
            UsdGeom.Subset(child).GetIndicesAttr().Set(Vt.IntArray.FromNumpy(np.flatnonzero(kinds == 0).astype(np.int32)))
            old = UsdShade.MaterialBindingAPI(child).GetDirectBinding().GetMaterial()
        else:
            stage.RemovePrim(child.GetPath())
    scope = old.GetPrim().GetParent().GetPath()
    # 记号：没有贴图、绿和蓝是 0 的材质，红 0.5 是毛，1 是眼珠（Fur.swift 认它）
    for kind, name, red in ((1, "fur", 0.5), (2, "eye", 1.0)):
        material = UsdShade.Material.Define(stage, scope.AppendChild(name))
        shader = UsdShade.Shader.Define(stage, material.GetPath().AppendChild("mark"))
        shader.CreateIdAttr("UsdPreviewSurface")
        shader.CreateInput("diffuseColor", Sdf.ValueTypeNames.Color3f).Set(Gf.Vec3f(red, 0, 0))
        shader.CreateInput("roughness", Sdf.ValueTypeNames.Float).Set(1.0)
        material.CreateSurfaceOutput().ConnectToSource(shader.ConnectableAPI(), "surface")
        subset = UsdGeom.Subset.CreateGeomSubset(mesh, name, UsdGeom.Tokens.face, Vt.IntArray.FromNumpy(np.flatnonzero(kinds == kind).astype(np.int32)), "materialBind")
        UsdShade.MaterialBindingAPI.Apply(subset.GetPrim()).Bind(material)
    ink = scope.AppendChild("ink")
    if stage.GetPrimAtPath(ink):
        stage.RemovePrim(ink)

    # 收眼珠的骨头，一只眼睛一根：在头上，位置就是头的位置，只会往里退
    joints = list(skeleton.GetJointsAttr().Get())
    if list(animation.GetJointsAttr().Get()) != joints:
        raise FurError("动作里骨头的顺序和骨架不一样")
    head = next(i for i, j in enumerate(joints) if j.split("/")[-1] == "head")
    backs = d["back"]
    more = [f"eye{i + 1}" for i in range(backs.shape[1])]
    own = [f"{joints[head]}/{name}" for name in more]
    binds, rests = list(skeleton.GetBindTransformsAttr().Get()), list(skeleton.GetRestTransformsAttr().Get())
    skeleton.GetJointsAttr().Set(joints + own)
    skeleton.GetBindTransformsAttr().Set(Vt.Matrix4dArray(binds + [binds[head]] * len(own)))
    skeleton.GetRestTransformsAttr().Set(Vt.Matrix4dArray(rests + [Gf.Matrix4d(1)] * len(own)))
    labels = skeleton.GetJointNamesAttr()
    if labels.HasAuthoredValue() and labels.Get():
        labels.Set(list(labels.Get()) + more)
    animation.GetJointsAttr().Set(joints + own)
    back = {float(t): [Gf.Vec3f(*one.tolist()) for one in v] for t, v in zip(d["times"], backs)}
    for attr, make, tail in ((animation.GetTranslationsAttr(), Vt.Vec3fArray, back), (animation.GetRotationsAttr(), Vt.QuatfArray, Gf.Quatf(1)), (animation.GetScalesAttr(), Vt.Vec3hArray, Gf.Vec3h(1))):
        times = attr.GetTimeSamples()
        if not times:
            attr.Set(make(list(attr.Get()) + [Gf.Vec3f(0) if tail is back else tail] * len(own)))
            continue
        kept = {t: list(attr.Get(t)) for t in times}
        attr.Clear()
        for t, value in kept.items():
            attr.Set(make(value + (tail[t] if tail is back else [tail] * len(own))), t)
    fresh = Path(folder) / "fresh.usdc"
    stage.GetRootLayer().Export(str(fresh))
    packed = Path(folder) / "out.usdz"
    with Sdf.ZipFileWriter.CreateNew(str(packed)) as z:
        for name in names:
            z.AddFile(str(fresh if name == names[0] else Path(folder) / name), name)
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    Path(out).write_bytes(packed.read_bytes())


def lend(*job):
    """在 Blender 的 Python 里跑上面那两步。"""
    if not BLENDER.exists():
        raise SystemExit("长毛要 pxr：用环境变量 BLENDER_PYTHON 指到 Blender 自带的 python")
    # USD 在 Windows 上要到那边退出才放开文件，临时目录由这边来删
    with tempfile.TemporaryDirectory() as folder:
        run = subprocess.run([str(BLENDER), str(HERE), "--inside", *map(str, job), folder], capture_output=True, env={**os.environ, "PYTHONIOENCODING": "utf-8", "PYTHONDONTWRITEBYTECODE": "1"})
    if run.returncode:
        raise FurError(run.stdout.decode("utf-8", "replace") + run.stderr.decode("utf-8", "replace"))


# MARK: 看懂一张涂色纸

class Sheet:
    def __init__(self, folder: Path):
        from PIL import Image
        from scipy import ndimage

        self.labels = np.frombuffer(zlib.decompress((folder / "labels.bin").read_bytes(), -15), np.uint16).reshape(H, W)
        self.lines = np.asarray(Image.open(folder / "lines.png").convert("RGBA")).copy()
        inside = np.isin(self.labels, json.loads((folder / "sheet.json").read_text(encoding="utf-8"))["inside"])
        # 画上哪里是空的，就改取最近的有颜色的地方
        self.near = ndimage.distance_transform_edt(~inside, return_distances=False, return_indices=True)
        border = np.zeros((H, W), bool)
        border[:, :-1] |= self.labels[:, 1:] != self.labels[:, :-1]
        border[:-1] |= self.labels[1:] != self.labels[:-1]
        edge = self.edge = ndimage.distance_transform_edt(~border)
        blobs, n = ndimage.label(self.lines[..., 3] > 40, np.ones((3, 3)))
        least = ndimage.minimum(edge, blobs, np.arange(1, n + 1))
        self.blobs, self.marks = blobs, []
        for i, box in enumerate(ndimage.find_objects(blobs)):
            count = int((blobs[box] == i + 1).sum())
            y0, y1, x0, x1 = box[0].start, box[0].stop, box[1].start, box[1].stop
            if count >= 48:
                self.marks.append({"id": i + 1, "n": count, "cx": (x0 + x1) / 2, "cy": (y0 + y1) / 2, "w": x1 - x0, "h": y1 - y0, "free": least[i] >= 12})


# MARK: 一只

class Skin:
    """可涂的皮，摆成 y 朝上、和 App 里一样大。"""

    def __init__(self, data):
        self.place = data["place"]
        self.P = self.out(data["points"])
        self.C, self.uv = data["corners"], data["uv"].copy()
        self.uv[..., 1] = 1 - self.uv[..., 1]      # 从上往下数，和画一样
        turn = self.place[:3, :3] / np.linalg.norm(self.place[0, :3])
        self.turn = turn
        n = data["normals"] @ turn
        self.N = n / np.maximum(np.linalg.norm(n, axis=-1, keepdims=True), 1e-9)
        self.J, self.JW = data["joints"], data["weights"]
        self.names = [str(v) for v in data["names"]]
        self.rest = self.out(data["binds"][:, 3, :3])
        self.top = self.J[np.arange(len(self.J)), self.JW.argmax(1)]
        self.bone = self.top[self.C[:, 0]]
        self.tri = self.P[self.C]
        cross = np.cross(self.tri[:, 1] - self.tri[:, 0], self.tri[:, 2] - self.tri[:, 0])
        self.area = np.linalg.norm(cross, axis=1) / 2
        self.flat = cross / np.maximum(self.area * 2, 1e-12)[:, None]
        self.tall = float(np.ptp(self.P[:, 1]))
        self.crest = self.find_crest()

    def out(self, p):
        return (np.c_[p, np.ones(len(p))] @ self.place)[:, :3]

    def back(self, p):
        return (np.c_[p, np.ones(len(p))] @ np.linalg.inv(self.place))[:, :3]

    def find_crest(self):
        """头顶单独插着的一小撮头毛：哪些面是。"""
        from scipy.sparse import coo_matrix
        from scipy.sparse.csgraph import connected_components

        _, same = np.unique(np.round(self.P, 5), axis=0, return_inverse=True)
        c = same.ravel()[self.C]
        n = c.max() + 1
        _, piece = connected_components(coo_matrix((np.ones(len(c) * 2), (np.r_[c[:, 0], c[:, 1]], np.r_[c[:, 1], c[:, 2]])), shape=(n, n)), directed=False)
        piece, head = piece[c[:, 0]], self.on("head")
        out = np.zeros(len(c), bool)
        if not head.any():
            return out
        top, all_head = self.tri[head][..., 1].max(), self.area[head].sum()
        for k in np.unique(piece[head]):
            mine = piece == k
            if self.area[mine].sum() < all_head * 0.05 and self.tri[mine][..., 1].max() > top - self.tall * 0.03:
                out |= mine
        return out

    def on(self, *names):
        return np.isin(self.bone, [i for i, n in enumerate(self.names) if n in names])


def shoot(skin, start, way, faces=None):
    """从每个 start 沿 way 看出去先碰到第几个面、多远；没碰到是 -1。"""
    T = skin.tri if faces is None else skin.tri[faces]
    a, e1, e2 = T[:, 0], T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]
    hit, far = np.full(len(start), -1), np.full(len(start), np.inf)
    for i in range(0, len(start), 128):
        o, d = start[i:i + 128, None], way[i:i + 128, None]
        h = np.cross(d, e2[None])
        det = (e1[None] * h).sum(-1)
        with np.errstate(divide="ignore", invalid="ignore"):
            f = 1 / det
            s = o - a[None]
            u = f * (s * h).sum(-1)
            q = np.cross(s, e1[None])
            v = f * (d * q).sum(-1)
            t = f * (e2[None] * q).sum(-1)
        t = np.where((np.abs(det) > 1e-14) & (u >= 0) & (v >= 0) & (u + v <= 1) & (t > 1e-4), t, np.inf)
        k = t.argmin(1)
        far[i:i + 128] = t[np.arange(len(k)), k]
        hit[i:i + 128] = np.where(np.isfinite(far[i:i + 128]), k, -1)
    if faces is not None:
        hit = np.where(hit >= 0, np.asarray(faces)[hit], -1)
    return hit, far


def unit(v):
    return v / np.maximum(np.linalg.norm(v, axis=-1, keepdims=True), 1e-9)


class Coat:
    def __init__(self, world, element, style, data):
        self.id, self.style, self.skin = element["id"], style, Skin(data)
        self.sheet = Sheet(world / element["sheet"])
        self.rng = np.random.default_rng(sum(map(ord, element["id"])) * 31 + 7)
        self.data = data
        self.clothes = []      # (第几类, 这一件的面)：穿上时把压在底下、会戳出来的毛藏起来
        camera = element["paintCamera"]
        self.eye = unit(np.array(camera["position"], float) - np.array(camera["lookAt"], float))      # 涂色镜头在哪一边
        skin, tall = self.skin, self.skin.tall
        self.parts = []      # (点, 三角形, 法线, 贴图坐标, 抄哪个点的骨头 / 骨头号, 哪种材质)
        lids = [i for i, n in enumerate(skin.names) if n.startswith("lid")]
        self.lids = lids
        # 脸朝哪边：两片眼皮的正中间往前；只有一片的，脸就朝着正前面
        if len(lids) == 2:
            a, b = (skin.P[skin.top == i].mean(0) for i in lids)
            self.across, self.middle = unit(a - b), (a + b) / 2
        else:
            self.across, self.middle = np.array([0, 0, 1.0]), np.zeros(3)
        self.across[1] = 0
        self.across = unit(self.across)
        self.face = unit(np.cross(self.across, [0, 1.0, 0]))
        if self.face[0] < 0:      # 动物都是朝着 x 站的，头最多歪一点
            self.face = -self.face
        self.head = skin.on("head", "jaw")
        self.find_features()

    def locate(self, x, y):
        """画上一点（像素）对应脸上哪里：离涂色镜头最近的那一面。"""
        s = self.skin
        t = s.uv * [W, H]
        d1, d2, p = t[:, 1] - t[:, 0], t[:, 2] - t[:, 0], np.array([x, y]) - t[:, 0]
        det = d1[:, 0] * d2[:, 1] - d2[:, 0] * d1[:, 1]
        with np.errstate(all="ignore"):
            b, c = (p[:, 0] * d2[:, 1] - d2[:, 0] * p[:, 1]) / det, (d1[:, 0] * p[:, 1] - p[:, 0] * d1[:, 1]) / det
        b, c = np.nan_to_num(b, nan=9, posinf=9, neginf=-9), np.nan_to_num(c, nan=9, posinf=9, neginf=-9)
        ok = np.flatnonzero((np.abs(det) > 1e-9) & (b >= -1e-6) & (c >= -1e-6) & (b + c <= 1 + 1e-6) & self.head & (s.flat @ self.eye > 0))
        if not len(ok):
            return None
        w = np.c_[1 - b - c, b, c][ok]
        at = (s.tri[ok] * w[..., None]).sum(1)
        k = (at @ self.eye).argmax()
        return at[k], unit((s.N[ok[k]] * w[k][:, None]).sum(0)), ok[k], w[k]

    def find_features(self):
        sheet, skin = self.sheet, self.skin
        free = [m for m in sheet.marks if m["free"]]
        if len(self.lids) == 2:
            # 每片眼皮后面的那只眼睛：贴图坐标在哪，就找最近的一团墨
            best = []
            for lid in self.lids:
                spot = skin.uv[skin.bone == lid].reshape(-1, 2).mean(0) * [W, H]
                near = [m for m in free if m["h"] > m["w"] * 1.05]
                if near:
                    m = min(near, key=lambda m: np.hypot(m["cx"] - spot[0], m["cy"] - spot[1]))
                    best.append((np.hypot(m["cx"] - spot[0], m["cy"] - spot[1]), m))
            if "eye" in self.style:
                x, y = self.style["eye"][0] * W, self.style["eye"][1] * H
                best = [(0, min(sheet.marks, key=lambda m: np.hypot(m["cx"] - x, m["cy"] - y)))]
            self.eyes = [max((m for _, m in best), key=lambda m: m["n"])]
        else:
            pairs = [(a, b) for a in free for b in free if a["cx"] < b["cx"] and abs(a["cy"] - b["cy"]) < 12 and abs(a["w"] - b["w"]) < 12 and a["h"] > a["w"]]
            if not pairs:
                raise FurError(f"{self.id}：找不到一对眼睛")
            self.eyes = list(max(pairs, key=lambda p: p[0]["n"] + p[1]["n"]))
        low, mid, wide = self.eyes[0]["cy"], np.mean([e["cx"] for e in self.eyes]), self.eyes[0]["w"]
        if len(self.eyes) == 2:
            self.kept = [m for m in free if m not in self.eyes and m["cy"] > low and abs(m["cx"] - mid) < wide * 1.2]
        else:
            # 斜着的脸：鼻孔和嘴，用骨头认，别处的（身上的花纹）不算
            self.kept = [m for m in free if m not in self.eyes and m["cy"] > low + self.eyes[0]["h"] * 0.3 and self.locate(m["cx"], m["cy"]) is not None and abs(m["cx"] - mid) < wide * 9]

        if self.style.get("blush") == 0:      # 腮红只认得出近的那边：两边都不留，不要只红一边
            self.kept = [m for m in self.kept if sheet.lines[sheet.blobs == m["id"]][:, :3].mean(0).min() < 120]

    # MARK: 毛

    def grow(self):
        from scipy import ndimage

        st, s, sheet, tall, rng = self.style, self.skin, self.sheet, self.skin.tall, self.rng
        names = s.names
        ids = [m["id"] for m in self.kept]
        feature = np.isin(sheet.blobs, ids)
        yy, xx = np.mgrid[0:H, 0:W]
        for e in self.eyes:
            feature |= ((xx - e["cx"]) / e["w"] * 2) ** 2 + ((yy - e["cy"]) / e["h"] * 2) ** 2 < 1.02
        away = ndimage.distance_transform_edt(~feature)
        bald = np.isin(sheet.labels, st.get("bald", []))
        clear = ndimage.distance_transform_edt(~bald) if bald.any() else np.full((H, W), 1e4)
        length = np.full((H, W), 1.0, np.float32)
        for region, k in st.get("regions", {}).items():
            length[sheet.labels == int(region)] = k

        def by_bone(table, default):
            return np.array([table.get(n, table.get(n.rstrip("2"), table.get(n.rstrip("2LR"), default))) for n in names], float)

        dense = by_bone(st.get("dense", {}), 1.0) * [0 if n.startswith("lid") else 1 for n in names]
        # 先多撒几倍的根，算出每根能长多长，再挑：短的地方毛片小，要多留几片才盖得住
        want = s.area * dense[s.bone]
        want *= st["most"] * 10 / want.sum()
        many = np.floor(np.cumsum(want) + rng.random()).astype(int)
        tri = np.repeat(np.arange(len(want)), np.diff(np.r_[0, many]))
        b, c = rng.random(len(tri)), rng.random(len(tri))
        flip = b + c > 1
        b, c = np.where(flip, 1 - b, b), np.where(flip, 1 - c, c)
        w = np.c_[1 - b - c, b, c]
        p, n, uv = ((v[tri] * w[..., None]).sum(1) for v in (s.tri, s.N, s.uv))
        n = unit(n)
        corner = s.C[tri, w.argmax(1)]
        bone = s.top[corner]
        ix, iy = np.clip((uv[:, 0] * W).astype(int), 0, W - 1), np.clip((uv[:, 1] * H).astype(int), 0, H - 1)
        front = np.isin(bone, [i for i, m in enumerate(names) if m in ("head", "jaw")]) & (n @ self.face > -0.1)
        # 画上离五官多远（按 800 宽算，和当初调样子时一样）；另一边的眼睛按模型上的距离算
        gap = np.where(front, away[iy, ix] / 2, 99.0)
        t = s.uv[tri] * [W / 2, H / 2]
        flat = np.abs((t[:, 1, 0] - t[:, 0, 0]) * (t[:, 2, 1] - t[:, 0, 1]) - (t[:, 2, 0] - t[:, 0, 0]) * (t[:, 1, 1] - t[:, 0, 1])) / 2
        px = np.minimum(np.sqrt(s.area[tri] / np.maximum(flat, 1e-9)), tall * 0.012)      # 纸上一个像素在这里有多长
        room = np.where(front, np.maximum(gap - 1, 0.5) * px * 0.8 + tall * 0.001, 1e9)
        keep = gap >= st["bare"]
        near = np.clip((gap - st["bare"]) / st["fade"], 0, 1)
        for mid, x, y, z, rx, ry in self.domes:
            d = p - mid
            r = np.hypot(d @ x / rx, d @ y / ry)
            here = front & (np.abs(d @ z) < max(rx, ry) * 1.6)
            keep &= ~(here & (r < 1.04))
            rim = np.maximum(r - 1, 0.03) * min(rx, ry)
            room = np.where(here, np.minimum(room, rim * 1.1 + tall * 0.002), room)
            near = np.where(here, np.minimum(near, np.clip((r - 1.04) / 0.8, 0, 1)), near)
        edge = clear[iy, ix] / 2
        keep &= edge > 1
        room = np.minimum(room, np.maximum(edge, 0.5) * px * 1.6 + tall * 0.003)
        # 先碰到别的部件的背面：在里面，不长。一根根算太慢，按面算：一个面看中间和靠近三个角的地方
        mid = np.concatenate([s.tri.mean(1)] + [s.tri[:, k] * 0.8 + s.tri.mean(1) * 0.2 for k in range(3)])
        way = np.tile(s.flat, (4, 1))
        hit, _ = shoot(s, mid + way * tall * 0.004, way)
        inside = ((hit >= 0) & ((s.flat[hit] * way).sum(1) > 0)).reshape(4, -1)
        spot = np.where(w.max(1) > 0.6, w.argmax(1) + 1, 0)
        keep &= ~inside[spot, tri]
        size = by_bone(st.get("long", {}), st["length"])[bone] * length[iy, ix] * self.ruff(p, n, bone)
        keep &= size > 0
        long = np.maximum(np.minimum(size * (0.25 + 0.75 * near), room / tall), 0.007)
        # 撒匀：留下一片，就把它周围一圈里的都去掉。圈多大看毛片多大、要叠几层
        from scipy.spatial import cKDTree

        patch = long * self.breadth(long) * tall ** 2
        ring = np.sqrt(0.7 * patch / st["layers"] / np.maximum(dense[bone], 0.01))
        ring *= max(1, np.sqrt(s.area.sum() / len(p) * (0.7 / ring[keep] ** 2).sum() / st["most"]))      # 太多就把圈一起放大
        near_by, open_ = cKDTree(p), keep.copy()
        keep = np.zeros(len(p), bool)
        for i in rng.permutation(np.flatnonzero(open_)):
            if open_[i]:
                around = np.array(near_by.query_ball_point(p[i], ring[i]))
                open_[around[n[around] @ n[i] > 0]] = False
                keep[i] = True
        p, n, uv, corner, bone, near, room, size, ix, iy, front = (v[keep] for v in (p, n, uv, corner, bone, near, room, size, ix, iy, front))

        # 毛往哪边倒：头上从鼻子往外，别处从骨头根往梢，再加上往下垂的
        nose = self.nose
        on_head = np.isin(bone, [i for i, m in enumerate(names) if m in ("head", "jaw")])
        flow = unit(p - np.where(on_head[:, None], nose, s.rest[bone]))
        down = st["down"]
        fall = np.array([down.get(m, down.get(m.rstrip("2LR"), down["all"])) for m in names], float)
        # 三个数是往前、往上、往左；头上的跟着脸转
        ahead = np.where(on_head[:, None], self.face, [1.0, 0, 0])
        flow = flow + ahead * fall[bone, :1] + [0, 1, 0] * fall[bone, 1:2]
        flow = unit(flow - (flow * n).sum(1)[:, None] * n)
        # 一绺一绺的：附近的毛一起往左或往右偏，不是每根各偏各的
        wave = sum(np.sin(p @ (rng.normal(size=3) * k / tall) + rng.random() * 7) for k in (18, 31, 47)) / 3
        flow = unit(flow + np.cross(n, flow) * (wave * st["clump"] + (rng.random(len(p)) - 0.5) * st["mess"])[:, None])
        crest = s.crest[tri[keep]]
        flow = np.where(crest[:, None], unit([0, 1.0, 0] - n[:, 1:2] * n + 1e-6), flow)
        lit = np.where(crest[:, None], unit(n + [0, 0.7, 0]), n)      # 受光照头顶的算，不然一撮灰
        side = unit(np.cross(n, flow))
        ny, nx = sheet.near[0][iy, ix], sheet.near[1][iy, ix]
        moved = (ny != iy) | (nx != ix)
        uv = np.where(moved[:, None], np.c_[(nx + 0.5) / W, (ny + 0.5) / H], uv)
        # 身体表面撒满点：毛梢离皮肤多高，照最近的一点算，毛才会贴着身体弯
        pick = rng.choice(len(s.area), 60000, p=s.area / s.area.sum())
        w = rng.dirichlet([1, 1, 1], len(pick))[..., None]
        ground, up = (s.tri[pick] * w).sum(1), unit((s.N[pick] * w).sum(1))
        tree = cKDTree(ground)
        r = lambda: rng.random(len(p))
        long = np.minimum(tall * size * (0.25 + 0.75 * near), room) * (0.8 + 0.4 * r()) * np.where(crest, 0.8, 1)
        # 梢会伸到身体外面一大截的（耳朵根、腿缝里）剪短
        off, _ = tree.query(p + flow * long[:, None])
        long *= np.where(off > long * 0.5, 0.5, 1)
        wide = np.minimum(self.breadth(long / tall) * tall, room * 0.9)
        lift = st["lift"] * (0.6 + 0.8 * r())
        root = p - n * tall * 0.001
        rows = [root]
        for share in (0.5, 1.0):
            at = root + flow * (long * share)[:, None]
            far, k = tree.query(at, 4)
            q, m = ground[k].mean(1), unit(up[k].mean(1))
            high = long * lift * share ** 0.6 + np.minimum(tall * 0.0035, long * 0.12)
            # 飞出边缘的（耳朵边、脚尖）不拉回来，轮廓上才有绒毛
            on = np.clip(1 - (far[:, 0] - long * 0.25) / (long * 0.3 + 1e-9), 0, 1)[:, None]
            hug = at + m * (high - ((at - q) * m).sum(1))[:, None]
            rows.append(on * hug + (1 - on) * (at + n * high[:, None]))
        thin = np.isin(bone, [i for i, m in enumerate(names) if m.startswith("ear")])
        seed = np.floor(r() * 32)
        hide = self.tucked(p, n, rows, side * wide[:, None] * 0.4)
        P, UV = [], []
        for row, (at, share) in enumerate(zip(rows, (1.0, 1.0, 0.8))):
            for one in (0, 1):
                corner_at = at + side * (wide * share * (one - 0.5))[:, None]
                P.append(corner_at)
                spot = self.on_paper(uv)
                UV.append(spot + np.c_[one + 2 * row + 8 * thin + 16 * hide, seed])
        m = len(p)
        P, UV = np.concatenate(P), np.concatenate(UV)
        strip = np.array([(0, 2, 1), (1, 2, 3), (2, 4, 3), (3, 4, 5)])      # 正面朝外
        tris = (strip[None] * m + np.arange(m)[:, None, None]).reshape(-1, 3)
        shine = np.tile(lit, (6, 1))
        self.add(P, tris, shine[tris], UV[tris], np.tile(corner, 6), 1)
        return m

    def tucked(self, p, n, rows, side):
        """每片毛：穿着哪几类衣服时要藏起来。根在衣服里面的、毛从衣服里穿出来的都算。"""
        out = np.zeros(len(p), int)
        for slot, cloth in self.clothes:
            inner = lambda hit, way: (hit >= 0) & ((cloth.flat[hit] * way).sum(1) > 0)
            hit, far = shoot(cloth, p - n * self.skin.tall * 0.002, n)
            under = inner(hit, n) & (far < self.skin.tall * 0.06)
            for one in (-1, 0, 1):
                for a, b in zip(rows, rows[1:]):
                    a, b = a + side * one, b + side * one
                    way = unit(b - a)
                    hit, far = shoot(cloth, a, way)
                    under |= (hit >= 0) & (far < np.linalg.norm(b - a, axis=1) * 1.05)
            out |= under.astype(int) << slot
        return out

    def breadth(self, long):
        """毛片多宽（身高的几倍），短的跟着窄。"""
        return np.minimum(self.style["wide"], long * 0.8)

    def ruff(self, p, n, bone):
        """脸颊和胸口的毛长一点：别处是 1。"""
        s, st = self.skin, self.style
        soft = lambda a, b, x: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))
        out, name = np.ones(len(p)), np.array(s.names)[bone]
        head = np.isin(name, ("head", "jaw"))
        eyes = np.mean([d[0] for d in self.domes], 0)
        half = np.abs((s.P[np.isin(s.top, [s.names.index("head")])] - eyes) @ self.across).max()
        out += head * st.get("cheek", 0) * soft(0.5, 0.95, np.abs((p - eyes) @ self.across) / half) * soft(0.05, -0.12, (p - eyes)[:, 1] / s.tall)
        body = name == "body"
        if body.any():
            y = s.P[s.top == s.names.index("body")][:, 1]
            out += body * st.get("chest", 0) * soft(-0.1, 0.6, n @ [1.0, 0, 0]) * soft(0.3, 0.7, (p[:, 1] - y.min()) / np.ptp(y))
        return out

    @staticmethod
    def on_paper(uv):
        """贴图坐标：小数部分是画上的位置，从下往上数。留 1/4096 的边，不会进位。"""
        return np.stack([np.clip(uv[..., 0], 1 / 4096, 1 - 1 / 4096), np.clip(1 - uv[..., 1], 1 / 4096, 1 - 1 / 4096)], -1)

    def add(self, points, tris, normals, uv, bones, kind, joint=None):
        """bones：抄皮上哪个点；joint：整块跟着这一根骨头。"""
        self.parts.append((points, tris, normals, uv, bones, kind, joint))

    # MARK: 眼睛

    def place_eyes(self):
        """眼珠放在脸上哪里、多大。斜着的脸只认得准近的那只，另一只照着脸的正中间翻过去。"""
        st, s = self.style, self.skin
        self.domes = []
        self.eye_at = []
        for e in self.eyes:
            spots = [self.locate(e["cx"] + dx * e["w"], e["cy"] + dy * e["h"]) for dx, dy in ((0, 0), (-0.3, 0), (0.3, 0), (0, -0.3), (0, 0.3))]
            if any(v is None for v in spots):
                raise FurError(f"{self.id}：眼睛那里没有脸")
            mid, l, r, t, d = (v[0] for v in spots)
            x, y = unit(r - l), t - d
            z = unit(np.cross(x, y))
            rx, ry = np.linalg.norm(r - l) / 1.2, np.linalg.norm(t - d) / 1.2
            y = np.cross(z, x)
            self.domes.append([mid, x, y, z, rx * st["ball"], ry * st["ball"]])
            self.eye_at.append((e["cx"] / W, e["cy"] / H, e["w"] / 2 / W, e["h"] / 2 / H))
        if len(self.eyes) == 1:
            mid, x, y, z, rx, ry = self.domes[0]
            m = lambda v, at=0: v - 2 * ((v - at) @ self.across) * self.across
            there, way = m(mid, self.middle), m(z)
            # 落到那边的脸上
            faces = np.flatnonzero(self.head)
            hit, far = shoot(s, (there + way * s.tall * 0.1)[None], -way[None], faces)
            if hit[0] >= 0 and far[0] < s.tall * 0.2:
                there = there + way * (s.tall * 0.1 - far[0])
            self.domes.append([there, -m(x), m(y), way, rx, ry])
            spot = self.paper_at(there, way)
            self.eye_at.append((*spot, *self.eye_at[0][2:]))
        noses = [self.locate(m["cx"], m["cy"]) for m in sorted(self.kept, key=lambda m: m["cy"])]
        noses = [v[0] for v in noses if v is not None]
        self.nose = noses[0] if noses else np.mean([d[0] for d in self.domes], 0) + self.face * s.tall * 0.03 - [0, s.tall * 0.06, 0]

    def paper_at(self, p, way):
        s = self.skin
        hit, _ = shoot(s, (p + way * s.tall * 0.05)[None], -way[None], np.flatnonzero(self.head))
        if hit[0] < 0:
            return self.eye_at[0][:2]
        k = hit[0]
        e1, e2, q = s.tri[k][1] - s.tri[k][0], s.tri[k][2] - s.tri[k][0], p - s.tri[k][0]
        b, c = np.linalg.lstsq(np.c_[e1, e2], q, rcond=None)[0]
        return tuple(np.clip(s.uv[k][0] * (1 - b - c) + s.uv[k][1] * b + s.uv[k][2] * c, 0.02, 0.98))

    def eyeballs(self):
        st, s = self.style, self.skin
        rings, turns = 7, 22
        for (mid, x, y, z, rx, ry), (cx, cy, wx, wy) in zip(self.domes, self.eye_at):
            own = len(s.names) + sum(p[5] == 2 for p in self.parts)      # 收眼珠的骨头排在最后
            deep = max(rx, ry) * st["deep"]
            spots = [(0, 0)] + [(np.sin(a) * np.cos(b), np.sin(a) * np.sin(b)) for a in np.linspace(0, np.pi / 2, rings + 1)[1:] for b in np.linspace(0, 2 * np.pi, turns, endpoint=False)]
            grid = np.round(np.array(spots) * BALL) / BALL      # 对齐编码的格子
            lift = np.sqrt(np.maximum(1 - (np.array(spots) ** 2).sum(1), 0))
            p = mid - z * deep * st["sink"] + x * grid[:, :1] * rx + y * grid[:, 1:] * ry + z * lift[:, None] * deep
            n = unit(x * grid[:, :1] / rx + y * grid[:, 1:] / ry + z * lift[:, None] / deep)
            tris = [(0, 1 + k, 1 + (k + 1) % turns) for k in range(turns)]
            for r in range(rings - 1):
                a, b = 1 + r * turns, 1 + (r + 1) * turns
                for k in range(turns):
                    q = (k + 1) % turns
                    tris += [(a + k, b + k, b + q), (a + k, b + q, a + q)]
            tris = np.array(tris)
            if np.cross(p[tris[0][1]] - p[0], p[tris[0][2]] - p[0]) @ z < 0:
                tris = tris[:, ::-1]
            uv = self.on_paper(np.c_[cx + grid[:, 0] * wx, cy - grid[:, 1] * wy])
            half = np.round(np.array([wx, wy]) * SIZE)
            uv += np.round(grid * BALL) + BALL + 64 * half
            self.add(p, tris, n[tris], uv[tris], None, 2, own)
        self.lines()

    def lines(self):
        """闭着的眼睛：一条往下弯的弧线，画在眼皮外面，跟着眼皮从头里出来。"""
        s = self.skin
        moves, times = self.data["moves"], self.data["times"]
        frames = np.arange(len(times))
        shut = []
        for lid in self.lids:
            v = moves[:, lid]
            off = np.linalg.norm(v - v[0], axis=1)
            shut.append(off)
        self.shut = np.max(shut, 0)
        if self.shut.max() < s.tall * 0.005:
            raise FurError(f"{self.id}：眼皮不是推出来的，不知道什么时候闭眼")
        when = frames[self.shut.argmax()]
        for k, (mid, x, y, z, rx, ry) in enumerate(self.domes):
            lid = self.lids[0] if len(self.lids) == 1 else min(self.lids, key=lambda i: np.linalg.norm(s.P[s.top == i].mean(0) - mid))
            head = s.names.index("head")
            local = moves[when, lid] - moves[0, lid]
            step = local @ self.data["binds"][head][:3, :3] @ self.data["place"][:3, :3]
            faces = np.flatnonzero(s.bone == lid)
            at = np.linspace(-0.82, 0.82, 13)
            curve = -0.35 + 0.5 * at ** 2
            points = []
            for u, v in zip(at, curve):
                o = mid + x * u * rx + y * v * ry + z * s.tall * 0.3 - step
                hit, far = shoot(s, o[None], -z[None], faces)
                points.append(o - z * far[0] + z * s.tall * 0.002 if hit[0] >= 0 else None)
            good = [i for i, v in enumerate(points) if v is not None]
            if len(good) < 7:      # 眼皮比眼睛小：画在眼皮最外面那么高的地方
                high = ((s.tri[faces].reshape(-1, 3) + step - mid) @ z).max()
                points, good = [mid + x * u * rx + y * v * ry + z * (high + s.tall * 0.002) - step for u, v in zip(at, curve)], list(range(len(at)))
            points = np.array([points[i] for i in good])
            half = np.array([0.075 * (1 - 0.6 * abs(at[i]) ** 3) for i in good]) * ry
            p = np.concatenate([points + y * half[:, None], points - y * half[:, None]])
            m = len(points)
            tris = np.array([t for i in range(m - 1) for t in ((i, m + i, i + 1), (i + 1, m + i, m + i + 1))])
            uv = np.tile(self.on_paper(np.array(self.eye_at[k][:2])), (len(p), 1)) + [4, 64]
            self.add(p, tris, np.broadcast_to(z, (len(tris), 3, 3)), uv[tris], None, 1, lid)

    def nose_ink(self, m):
        """鼻子那块墨。狗的鼻子、人中、嘴连在一起：只要上面宽的那一段。"""
        from scipy import ndimage

        solid = ndimage.binary_fill_holes(self.sheet.blobs == m["id"])
        rows, most = solid.sum(1), 0
        for y in range(int(m["cy"] - m["h"] / 2), int(m["cy"] + m["h"] / 2) + 1):
            most = max(most, rows[y])
            if most > 20 and rows[y] < most * 0.35:
                solid[y:] = False
                break
        return solid

    def mouth(self):
        """嘴：盖在脸上的一层薄片，嘴边鼓一圈，舌头鼓起来，中间凹着（深浅是画出来的）。骨头照抄脸上的，下巴一动它就跟着张合。"""
        from scipy import ndimage

        s, tall = self.skin, self.skin.tall
        red = (self.sheet.lines[..., 0].astype(int) - self.sheet.lines[..., 1] > 60) & (self.sheet.lines[..., 3] > 200)
        found = [m for m in self.kept if (red & (self.sheet.blobs == m["id"])).sum() > 30]
        if not found:      # 只有一条线的嘴（鸭子、天鹅）不用做
            return
        m = max(found, key=lambda m: m["n"])
        hole = ndimage.binary_fill_holes(self.sheet.blobs == m["id"])
        if m is min(self.kept, key=lambda m: m["cy"]):      # 和鼻子连着的，去掉鼻子
            hole &= ~ndimage.binary_dilation(self.nose_ink(m), iterations=3)
        tongue = red & hole
        inside, outside = ndimage.distance_transform_edt(hole), ndimage.distance_transform_edt(~hole)
        bump = ndimage.gaussian_filter(np.sqrt(ndimage.distance_transform_edt(tongue)), 2)
        bump /= bump.max()
        ys, xs = np.nonzero(hole)
        step, edge = 5, 13
        gx, gy = np.arange(xs.min() - edge, xs.max() + edge + step, step), np.arange(ys.min() - edge, ys.max() + edge + step, step)
        nx = len(gx)
        X, Y = (v.ravel() for v in np.meshgrid(gx, gy))
        iy, ix = np.clip(Y, 0, H - 1), np.clip(X, 0, W - 1)
        near = outside[iy, ix] <= edge + step
        spots = [self.locate(x + 0.5, y + 0.5) if ok else None for x, y, ok in zip(X, Y, near)]
        good = np.array([v is not None for v in spots])
        size = s.J.shape[1]
        P, N, joints, weights = np.zeros((len(X), 3)), np.zeros((len(X), 3)), np.zeros((len(X), size), int), np.zeros((len(X), size))
        for i in np.flatnonzero(good):
            P[i], N[i], tri, w = spots[i]
            share = {}
            for c, k in zip(s.C[tri], w):
                for j, v in zip(s.J[c], s.JW[c]):
                    share[j] = share.get(j, 0) + v * k
            top = sorted(share.items(), key=lambda v: -v[1])[:size]
            total = sum(v for _, v in top)
            for q, (j, v) in enumerate(top):
                joints[i, q], weights[i, q] = j, v / total
        off, deep, up = outside[iy, ix], inside[iy, ix], bump[iy, ix]
        lip = np.where(deep > 0, np.clip(1 - deep / 5, 0, 1), np.sqrt(np.clip(1 - (off / edge) ** 2, 0, 1)))
        P = P + N * (tall * (0.0014 + 0.0022 * lip + 0.010 * up - 0.004 * (off > edge)))[:, None]
        cell = np.array([(j * nx + i, j * nx + i + 1, j * nx + nx + i, j * nx + nx + i + 1) for j in range(len(gy) - 1) for i in range(nx - 1)])
        cell = cell[good[cell].all(1) & (off[cell] < edge).any(1)]
        tris = np.concatenate([cell[:, [0, 1, 2]], cell[:, [1, 3, 2]]])
        flat = np.cross(P[tris[:, 1]] - P[tris[:, 0]], P[tris[:, 2]] - P[tris[:, 0]])
        turn = (flat * N[tris[:, 0]]).sum(1) < 0
        tris[turn], flat[turn] = tris[turn][:, ::-1], -flat[turn]
        smooth = np.zeros_like(P)
        for k in range(3):
            np.add.at(smooth, tris[:, k], flat)
        height = np.clip((ys.max() - Y) / max(ys.max() - ys.min(), 1), 0, 1)
        uv = self.on_paper(np.c_[(X + 0.5) / W, (Y + 0.5) / H]) + np.c_[np.round(np.clip(deep / 14, 0, 1) * 15), 128 + np.round(height * 31)]
        self.add(P, tris, unit(smooth)[tris], uv[tris], (joints, weights), 1)

    def nose_tip(self):
        """鼻头鼓起来：照着印的那块墨，中间高、边上贴着脸。墨还是那块墨，颜色从画上取。"""
        from scipy import ndimage

        st, s = self.style, self.skin
        if not st.get("nose") or not self.kept:
            return
        solid = self.nose_ink(min(self.kept, key=lambda m: m["cy"]))
        deep = ndimage.gaussian_filter(ndimage.distance_transform_edt(ndimage.binary_dilation(solid, iterations=5)), 3)
        ys, xs = np.nonzero(deep > 0.5)
        nx, ny = 17, 13
        gx, gy = np.meshgrid(np.linspace(xs.min() - 3, xs.max() + 3, nx), np.linspace(ys.min() - 3, ys.max() + 3, ny))
        spots = [self.locate(x, y) for x, y in zip(gx.ravel(), gy.ravel())]
        if any(v is None for v in spots):
            return
        base, out = np.array([v[0] for v in spots]), unit(np.mean([v[1] for v in spots], 0))
        across = np.linalg.norm(base[nx * (ny // 2)] - base[nx * (ny // 2) + nx - 1])
        rise = np.sqrt(np.clip(deep[np.clip(gy.astype(int), 0, H - 1), np.clip(gx.astype(int), 0, W - 1)] / deep.max(), 0, 1)).ravel()
        p = base + out * (rise * across * st["nose"] - s.tall * 0.002)[:, None]
        grid = p.reshape(ny, nx, 3)
        n = unit(np.cross(np.gradient(grid, axis=1), np.gradient(grid, axis=0))).reshape(-1, 3)
        n = np.where((n @ out < 0)[:, None], -n, n)
        tris = np.array([t for j in range(ny - 1) for i in range(nx - 1) for t in ((j * nx + i, j * nx + i + 1, j * nx + nx + i), (j * nx + i + 1, j * nx + nx + i + 1, j * nx + nx + i))])
        tris = tris[(rise[tris] > 0.02).any(1)]
        uv = self.on_paper(np.c_[gx.ravel() / W, gy.ravel() / H]) + [4, 96]
        self.add(p, tris, n[tris], uv[tris], None, 1, s.names.index("head"))

    def whiskers(self):
        st, s, rng = self.style, self.skin, self.rng
        if not st.get("whisker"):
            return
        gap, nose = self.eyes[1]["cx"] - self.eyes[0]["cx"], min(self.kept, key=lambda m: m["cy"])
        head = s.names.index("head")
        for one in (-1, 1):
            for k in range(4):
                at = self.locate(nose["cx"] + one * gap * (0.36 + 0.05 * (k % 2)), nose["cy"] + gap * (0.05 + k * 0.05))
                if at is None:
                    continue
                out = unit(self.face * 0.1 + [0, 0.2 - k * 0.14, 0] + self.across * (np.sign((at[0] - self.nose) @ self.across) or one))
                long, thin = s.tall * st["whisker"] * (0.85 + 0.3 * rng.random()), s.tall * 0.0011
                u = np.linspace(0, 1, 9)
                line = at[0] + out * (long * u)[:, None] - self.face * (0.25 * long * u ** 2)[:, None] - np.array([0, 1, 0]) * (0.22 * long * u ** 2)[:, None]
                ring = np.linspace(0, 2 * np.pi, 3, endpoint=False)
                a, b = unit(np.cross(out, [0, 1.0, 0])), [0, 1.0, 0]
                p = np.concatenate([line[i] + (np.cos(ring)[:, None] * a + np.sin(ring)[:, None] * b) * thin * (1 - u[i] * 0.85) for i in range(9)])
                tris = np.array([t for i in range(8) for q in range(3) for t in ((i * 3 + q, i * 3 + (q + 1) % 3, i * 3 + 3 + q), (i * 3 + 3 + q, i * 3 + (q + 1) % 3, i * 3 + 3 + (q + 1) % 3))])
                uv = np.tile([0.5, 0.5], (len(p), 1)) + [4, 32]
                self.add(p, tris, np.broadcast_to([0, 1.0, 0], (len(tris), 3, 3)), uv[tris], None, 1, head)

    # MARK: 合起来

    def bundle(self):
        s, d = self.skin, self.data
        self.place_eyes()
        hairs = self.grow()
        self.eyeballs()
        self.nose_tip()
        self.mouth()
        self.whiskers()
        used, corners = np.unique(d["corners"], return_inverse=True)
        points, faces, normals, uvs, kinds = [d["points"][used]], [corners.reshape(-1, 3)], [d["normals"]], [d["uv"]], [np.zeros(len(d["corners"]), int)]
        joints, weights = [d["joints"][used]], [d["weights"][used]]
        size, total = d["joints"].shape[1], len(used)
        for p, tris, n, uv, bones, kind, joint in self.parts:
            points.append(s.back(p)); faces.append(tris + total); total += len(p)
            normals.append(n @ s.turn.T); uvs.append(uv); kinds.append(np.full(len(tris), kind))
            if isinstance(bones, tuple):
                joints.append(bones[0]); weights.append(bones[1])
            elif joint is None:
                joints.append(d["joints"][bones]); weights.append(d["weights"][bones])
            else:
                joints.append(np.tile([joint] + [0] * (size - 1), (len(p), 1))); weights.append(np.tile([1.0] + [0.0] * (size - 1), (len(p), 1)))
        weights = np.concatenate(weights)
        # 权重化成 255 份：看不出差别，文件小一半
        whole = np.floor(weights * 255 + 0.5)
        whole[np.arange(len(whole)), weights.argmax(1)] += 255 - whole.sum(1)
        # 闭眼多少：眼珠往头里退
        share = np.clip(self.shut / self.shut.max() * 1.6, 0, 1)
        head = d["binds"][s.names.index("head")][:3, :3]
        steps = np.array([-z * max(rx, ry) * self.style["deep"] * 1.35 for _, _, _, z, rx, ry in self.domes]) @ np.linalg.inv(d["place"][:3, :3]) @ np.linalg.inv(head)
        return {"points": np.concatenate(points), "corners": np.concatenate(faces), "normals": np.concatenate(normals), "uv": np.concatenate(uvs), "kinds": np.concatenate(kinds),
                "joints": np.concatenate(joints), "weights": whole / 255, "times": d["times"], "back": share[:, None, None] * steps}, hairs

    def picture(self, out):
        """只留鼻子和嘴的线。"""
        from PIL import Image
        from scipy import ndimage

        own = np.isin(self.sheet.blobs, [m["id"] for m in self.kept])
        own |= np.isin(self.sheet.labels, self.style.get("lines", [])) & (self.sheet.edge > 9) & (self.sheet.lines[..., 3] > 40)
        lines = self.sheet.lines.copy()
        lines[..., 3] = np.where(ndimage.binary_dilation(own, iterations=4), lines[..., 3], 0)
        lines[lines[..., 3] == 0] = 0
        Image.fromarray(lines).save(out, optimize=True)


def styles(world_id):
    book = json.loads(HERE.with_name("fur.json").read_text(encoding="utf-8"))
    kinds, out = book["kinds"], {}
    for eid, own in book["worlds"].get(world_id, {}).items():
        own = {"like": own} if isinstance(own, str) else own
        chain, name = [own], own.get("like")
        while name:
            chain.append(kinds[name])
            name = kinds[name].get("like")
        style = {}
        for layer in reversed(chain):
            for k, v in layer.items():
                style[k] = {**style[k], **v} if isinstance(v, dict) and isinstance(style.get(k), dict) else v
        out[eid] = style
    return out


def make(world_id: str, only: list[str]) -> None:
    folder = ROOT / "ios/ColorWorld/Resources/worlds" / world_id
    elements = {e["id"]: e for e in json.loads((folder / "world.json").read_text(encoding="utf-8"))["elements"]}
    for eid, style in styles(world_id).items():
        if only and eid not in only:
            continue
        e = elements[eid]
        model = next(f for f in (folder / "fine" / e["file"], folder / e["file"]) if f.exists())
        with tempfile.TemporaryDirectory() as temp:
            before, after = Path(temp) / "before.npz", Path(temp) / "after.npz"
            lend("read", model, before)
            with np.load(before) as z:
                data = {k: z[k] for k in z.files}
            coat = Coat(folder, e, style, data)
            for file in sorted((folder / "wear" / eid).glob("*.usdz")):
                lend("read", file, before)
                with np.load(before) as z:
                    coat.clothes.append((SLOTS.index(elements[file.stem]["wear"]), Skin({k: z[k] for k in z.files})))
            made, hairs = coat.bundle()
            np.savez(after, **made)
            out = folder / "fur" / e["file"]
            lend("write", model, after, out)
        coat.picture(folder / "fur" / f"{eid}.png")
        print(f"  {world_id}/{eid:8s} {hairs} 片毛，一共 {len(made['corners'])} 个三角形（原来 {len(data['corners'])} 加描边），{out.stat().st_size / 1e6:.1f} MB（原来 {model.stat().st_size / 1e6:.1f}）；脸上留 {len(coat.kept)} 笔")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    if sys.argv[1:2] == ["--inside"]:
        {"read": read_model, "write": write_model}[sys.argv[2]](*sys.argv[3:])
    elif len(sys.argv) < 2:
        raise SystemExit(__doc__)
    else:
        make(sys.argv[1], sys.argv[2:])
