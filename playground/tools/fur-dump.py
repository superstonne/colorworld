"""把一只动物按某几帧摆好，倒成网页好读的数：python fur-dump.py <模型.usdz> <存到哪.bin> <帧> [帧 …]（用 Blender 自带的 Python 跑）。

文件：4 字节头长 + JSON 头 + float32。每帧每种材质一段，一个角 8 个数：位置、法线、贴图坐标。坐标已经是 Y 朝上。
"""
import json
import struct
import sys

import numpy as np
from pxr import Usd, UsdGeom, UsdSkel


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


def dump(path, out, frames):
    stage = Usd.Stage.Open(path)
    skin = next(p for p in stage.Traverse() if p.IsA(UsdGeom.Mesh) and UsdGeom.PrimvarsAPI(p).HasPrimvar("skel:jointIndices"))
    mesh, api = UsdGeom.Mesh(skin), UsdGeom.PrimvarsAPI(skin)
    root = UsdSkel.Root.Find(skin)
    cache = UsdSkel.Cache()
    cache.Populate(root, Usd.PrimDefaultPredicate)
    query = cache.GetSkinningQuery(skin)
    skeleton = cache.GetSkelQuery(UsdSkel.BindingAPI(skin).GetInheritedSkeleton())
    P = np.array(mesh.GetPointsAttr().Get(), np.float64)
    c = np.array(mesh.GetFaceVertexIndicesAttr().Get())
    tri, face = fans(np.array(mesh.GetFaceVertexCountsAttr().Get()))
    N = np.array(mesh.GetNormalsAttr().Get(), np.float64)
    if mesh.GetNormalsInterpolation() == "vertex":
        N = N[c]
    uv = api.GetPrimvar("paint")
    UV = np.array(uv.Get())
    UV = UV[np.array(uv.GetIndices())] if uv.IsIndexed() else UV
    bones = np.array(api.GetPrimvar("skel:jointIndices").Get()).reshape(len(P), -1)
    weights = np.array(api.GetPrimvar("skel:jointWeights").Get(), np.float64).reshape(len(P), -1)
    mapper = query.GetJointMapper()
    bind = np.array(query.GetGeomBindTransform(), np.float64)
    parts = {c.GetName(): np.array(UsdGeom.Subset(c).GetIndicesAttr().Get()) for c in skin.GetChildren() if c.IsA(UsdGeom.Subset)}
    data, head = [], {"parts": []}
    for frame in frames:
        t = Usd.TimeCode(frame)
        x = skeleton.ComputeSkinningTransforms(t)
        x = np.array(mapper.Remap(x, 1, type(x)()) if mapper and not mapper.IsIdentity() else x, np.float64)
        place = np.array(UsdGeom.Xformable(skeleton.GetPrim()).ComputeLocalToWorldTransform(t), np.float64)
        M = np.einsum("vk,vkij->vij", weights, x[bones])
        at = np.einsum("vi,vij->vj", np.c_[P, np.ones(len(P))] @ bind, M) @ place
        n = np.einsum("vi,vij->vj", N @ bind[:3, :3], M[c][:, :3, :3]) @ place[:3, :3]
        n /= np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)
        soup = np.c_[at[c][:, :3], n, UV].astype("<f4")
        for name, faces in parts.items():
            k = tri[np.isin(face, faces)].ravel()
            head["parts"].append({"frame": frame, "name": name, "corners": len(k)})
            data.append(soup[k].tobytes())
    text = json.dumps(head).encode()
    text += b" " * (-len(text) % 4)
    with open(out, "wb") as f:
        f.write(struct.pack("<I", len(text)) + text + b"".join(data))


if __name__ == "__main__":
    dump(sys.argv[1], sys.argv[2], [float(v) for v in sys.argv[3:]])
