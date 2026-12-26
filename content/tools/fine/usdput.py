"""把 refine.py 做好的网格写进内容包的 usdz：只换这几个元素的网格，骨架、动作、材质、别的元素一个字节的意思都不改。
blender -b --python usdput.py -- 原来的.usdz 新的.usdz 元素 元素…（网格在 mesh/<元素>.npz）"""
import os, sys, tempfile, zipfile, numpy as np
from pathlib import Path
from pxr import Gf, Sdf, Usd, UsdGeom, UsdSkel, Vt
H = Path(os.environ.get('FINE_WORK', Path(__file__).parent)); src, out, *ids = sys.argv[sys.argv.index('--') + 1:]
def put(stage, ID):
    z = np.load(H / f'mesh/{ID}.npz', allow_pickle=True); prim = next(p for p in stage.Traverse() if p.IsA(UsdGeom.Mesh) and p.GetName() == f'el_{ID}'); mesh = UsdGeom.Mesh(prim); api = UsdGeom.PrimvarsAPI(prim)
    yup = lambda p: np.c_[p[:, 0], -p[:, 2], p[:, 1]]       # glb 是 Y 朝上，usdz 里网格自己是 Z 朝上
    old = np.array(mesh.GetPointsAttr().Get()); P = np.r_[yup(z['P']), yup(z['iP'])]; print(ID, '包围盒差（米）', np.abs(np.r_[old.min(0) - P.min(0), old.max(0) - P.max(0)]).max().round(3))
    F = np.r_[z['F'], z['iF'] + len(z['P'])]; N = np.r_[z['N'].reshape(-1, 3), z['iN'][z['iF'].ravel()]]; U = np.r_[z['U'].reshape(-1, 2), z['iU'][z['iF'].ravel()]].copy(); a = len(z['F'])
    U[:, 1] = 1 - U[:, 1]
    names = {c.GetName(): UsdGeom.Subset(c) for c in prim.GetChildren() if c.IsA(UsdGeom.Subset)}; assert set(names) == {f'paint_{ID}', 'ink'}, names
    mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(P.astype(np.float32))); mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy(np.full(len(F), 3, np.int32))); mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(F.astype(np.int32).ravel()))
    mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(yup(N).astype(np.float32))); mesh.SetNormalsInterpolation('faceVarying'); mesh.GetExtentAttr().Set(Vt.Vec3fArray([Gf.Vec3f(*map(float, P.min(0))), Gf.Vec3f(*map(float, P.max(0)))]))
    uv, at = np.unique(U.astype(np.float32), axis=0, return_inverse=True); v = api.GetPrimvar('paint'); v.Set(Vt.Vec2fArray.FromNumpy(uv)); v.SetIndices(Vt.IntArray.FromNumpy(at.ravel().astype(np.int32)))
    names[f'paint_{ID}'].GetIndicesAttr().Set(Vt.IntArray(list(range(a)))); names['ink'].GetIndicesAttr().Set(Vt.IntArray(list(range(a, len(F)))))
    ji = api.GetPrimvar('skel:jointIndices')
    if ji and ji.HasValue():
        sk = UsdSkel.Skeleton(next(p for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton))); order = [j.split('/')[-1] for j in sk.GetJointsAttr().Get()]; assert not api.GetPrimvar('skel:joints').HasValue()
        where = np.array([order.index(b) for b in z['bones']]); W = np.r_[z['B'], z['iB']]; k = np.argsort(-W, 1)[:, :3]; w = np.take_along_axis(W, k, 1); w[w < .004] = 0; w /= w.sum(1, keepdims=True); jw = api.GetPrimvar('skel:jointWeights')
        ji.Set(Vt.IntArray.FromNumpy(np.where(w > 0, where[k], 0).astype(np.int32).ravel())); jw.Set(Vt.FloatArray.FromNumpy(w.astype(np.float32).ravel())); ji.SetElementSize(3); jw.SetElementSize(3)
with tempfile.TemporaryDirectory() as d:
    d = Path(d)
    with zipfile.ZipFile(src) as z: names = z.namelist(); z.extractall(d)
    stage = Usd.Stage.Open(str(d / names[0]))
    for i in ids: put(stage, i)
    stage.GetRootLayer().Export(str(d / 'fresh.usdc'))
    with Sdf.ZipFileWriter.CreateNew(str(d / 'out.usdz')) as z:
        for n in names: z.AddFile(str(d / ('fresh.usdc' if n == names[0] else n)), n)
    Path(out).parent.mkdir(parents=True, exist_ok=True); Path(out).write_bytes((d / 'out.usdz').read_bytes()); print('写好', out, Path(out).stat().st_size)
    del stage
