#!/usr/bin/env python3
"""把 garments.py 里的衣服做成动物能穿的模型：content/worlds/<世界>/wear/<动物>/<id>.usdz（约定见 docs/WEAR.md）。

python ios/tools/wear/wear.py <世界> <画板文件夹> [id…]
画板文件夹里每件衣服一个子文件夹（lines.png、regions.png、camera.json，由世界的 bake.py 做出来），外加 _wear.json（挂在哪、多大）。
骨头、静止姿势和整条时间轴直接沿用动物自己的 usdz，只换掉里面的网。需要：pip install numpy scipy pillow usd-core
"""
import json
import shutil
import sys
import tempfile
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
from scipy.ndimage import distance_transform_edt, label

sys.path.insert(0, str(Path(__file__).parent))
import garments as G

ROOT = Path(__file__).resolve().parents[3]
W, H = 1600, 1200
ANIMAL = {'rabbit': (G.Rabbit, 'forest')}


def paper(folder, points):
    """世界里的点（z 朝上）落在涂色纸的哪个像素。"""
    c = json.loads((folder / 'camera.json').read_text(encoding='utf-8'))
    bl = lambda v: np.array([v[0], -v[2], v[1]])
    eye, look, up = bl(c['position']), bl(c['lookAt']), bl(c['up'])
    z = G.unit(eye - look)
    y = G.unit(up)
    x = np.cross(y, z)
    k = H / c['orthoHeight']
    q = points - look
    return np.stack([q @ x * k + W / 2, H / 2 - q @ y * k], 1)


def normals(v, f):
    n = np.zeros_like(v)
    q = np.where(f >= 0, f, f[:, :1])
    c = np.cross(v[q[:, 2]] - v[q[:, 0]], v[np.where(f[:, 3] >= 0, f[:, 3], f[:, 0])] - v[q[:, 1]])
    c = np.where((f[:, 3] >= 0)[:, None], c, np.cross(v[q[:, 1]] - v[q[:, 0]], v[q[:, 2]] - v[q[:, 0]]))
    for k in range(4):
        np.add.at(n, q[:, k][f[:, k] >= 0], c[f[:, k] >= 0])
    return G.unit(n)


MIX = np.array([(a, b, 6 - a - b) for a in range(7) for b in range(7 - a)], float) / 6


def tidy(folder, parts, uv):
    """贴图坐标：每个面的每个角一份 (面, 4, 2)。落在别人的色块上的点，挪到自己色块里最近的干净处；
    整个面有一点压到墨线或别的色块的，就缩到旁边干净的一小片上，免得墨线被拉成黑道。返回收拾过的面占多少。"""
    reg = np.array(Image.open(folder / 'regions.png').convert('RGB')).astype(int) @ (65536, 256, 1)
    ink = np.array(Image.open(folder / 'lines.png').convert('RGBA'))[..., 3] > 40
    pal = {n: int(h, 16) for n, h in json.loads((folder / 'names.json').read_text(encoding='utf-8')).items()}
    out, bad = [], []
    pix = lambda q: (q[..., 1].astype(int).clip(0, H - 1), q[..., 0].astype(int).clip(0, W - 1))
    for p, q in zip(parts, uv):
        spot, _ = label(reg == pal[p.region])      # 同一种颜色可能分成几块（领口里看到的后背、另一只袖子）：只用这个零件自己落得最多的那块
        hit = spot[pix(q)]
        own = (spot == np.bincount(hit[hit > 0]).argmax()) & ~ink
        clean = own                                # 面只要不压墨线；点再往里站几个像素，两点连起来的直边才不会蹭到弯的墨线
        deep = distance_transform_edt(own)
        deep = deep > min(9, .4 * deep.max())
        _, (ay, ax) = distance_transform_edt(~deep, return_indices=True)
        near = lambda z: np.where(deep[pix(z)][..., None], z, np.stack([ax[pix(z)] + .5, ay[pix(z)] + .5], -1))
        q = near(q)
        f = np.where(p.faces >= 0, p.faces, p.faces[:, :1])
        c = q[f]
        tri = np.concatenate([np.einsum('kj,fjx->fkx', MIX, c[:, t]) for t in ([0, 1, 2], [0, 2, 3])], 1)
        no = ~clean[pix(tri)].all(1)
        mid = near(c.mean(1))
        for k in (.9, .75, .5, .25, .1, 0.):                # 能留多大留多大
            small = mid[:, None] + (c - c.mean(1, keepdims=True)) * k
            t = np.concatenate([np.einsum('kj,fjx->fkx', MIX, small[:, a]) for a in ([0, 1, 2], [0, 2, 3])], 1)
            ok = no & (clean[pix(t)].all(1) | (k == 0))
            c[ok] = small[ok]
            bad.append(ok.sum())
            no &= ~ok
        out.append(c)
    return out, sum(bad) / sum(len(p.faces) for p in parts)


def shown(folder, parts, uv):
    """纸上能涂的地方（不算墨线）有多少出现在穿着的衣服上：把每个面在纸上的样子画出来量。"""
    reg = np.array(Image.open(folder / 'regions.png').convert('RGB')).astype(int) @ (65536, 256, 1)
    ink = np.array(Image.open(folder / 'lines.png').convert('RGBA'))[..., 3] > 40
    im = Image.new('1', (W, H))
    d = ImageDraw.Draw(im)
    for c in uv:
        for q in c:
            d.polygon([tuple(x) for x in q], fill=1)
    can = (reg != 0) & ~ink
    if '--map' in sys.argv:      # 看不到的地方涂红，存一张图
        o = np.where(can[..., None], 255, 90).repeat(3, 2).astype(np.uint8)
        o[can & ~np.array(im)] = (255, 0, 0)
        Image.fromarray(o).resize((800, 600)).save(folder / 'seen.png')
    # 离画过的地方 12 像素以内也算：那是墨线旁边的一道窄边，比一笔细得多
    return float((distance_transform_edt(~np.array(im)) <= 12)[can].mean())


def build(world, folder, id, animal='rabbit'):
    from pxr import Gf, Sdf, Usd, UsdGeom, UsdShade, UsdSkel, UsdUtils, Vt
    kind, home = ANIMAL[animal]
    parts = G.make(id, kind())
    place = json.loads((folder / '_wear.json').read_text(encoding='utf-8'))[id]
    R, t, k = np.array(place['turn']), np.array(place['at']), place['size']
    uv, worst = tidy(folder / id, parts, [paper(folder / id, (p.hang[p.twin] * k) @ R.T + t) for p in parts])
    V = np.vstack([p.wear for p in parts])
    off = np.cumsum([0] + [len(p.wear) for p in parts])
    F = np.vstack([np.where(p.faces >= 0, p.faces + o, -1) for p, o in zip(parts, off)])
    N = np.vstack([normals(p.wear, p.faces) for p in parts])
    seen = shown(folder / id, parts, uv)
    UV = np.vstack(uv) / (W, H)
    UV[..., 1] = 1 - UV[..., 1]
    line = np.concatenate([np.broadcast_to(p.line, len(p.wear)) for p in parts])
    # 描边外壳：外扩、翻面、法线朝里；宽度写进 u（见各世界的 ink.py）
    V2, N2 = np.vstack([V, V + N * line[:, None]]), np.vstack([N, -N])
    turned = np.where(F[:, 3:] >= 0, F[:, ::-1], F[:, [2, 1, 0, 3]])
    keep = np.concatenate([(p.faces[:, 3] >= 0) & (p.faces.min(1, where=p.faces >= 0, initial=10 ** 9) < len(p.wear) - 1 - max(p.lining, 1) * p.cols if p.lining else True) for p in parts])
    turned = turned[keep]             # 封口的三角、裙子的里子藏在里面，不描边
    F2 = np.vstack([F, np.where(turned >= 0, turned + len(V), -1)])

    src = ROOT / f'ios/ColorWorld/Resources/worlds/{home}/actors/{animal}.usdz'
    out = ROOT / f'content/worlds/{world}/wear/{animal}/{id}.usdz'
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        zipfile.ZipFile(src).extract(f'{animal}.usdc', tmp)
        (tmp / f'{animal}.usdc').rename(tmp / f'{id}.usdc')
        (tmp / 'textures').mkdir()
        white, ink = Image.new('RGB', (W, H), 'white'), Image.open(folder / id / 'lines.png')
        white.paste(ink.convert('RGBA'), mask=ink.convert('RGBA'))
        white.resize((800, 600), Image.LANCZOS).save(tmp / f'textures/paint_{id}.png', optimize=True)
        st = Usd.Stage.Open(str(tmp / f'{id}.usdc'))
        root = next(p for p in st.Traverse() if p.IsA(UsdSkel.Root)).GetPath()
        bones = next(p for p in st.Traverse() if p.IsA(UsdSkel.Skeleton))
        names = [str(j).split('/')[-1] for j in UsdSkel.Skeleton(bones).GetJointsAttr().Get()]
        old = f'el_{animal}'
        lay = st.GetRootLayer()
        edit = Sdf.BatchNamespaceEdit()
        edit.Add(root.AppendChild(old), root.AppendChild(f'el_{id}'))
        edit.Add(root.AppendChild(f'el_{id}').AppendChild(old), root.AppendChild(f'el_{id}').AppendChild(f'el_{id}'))
        edit.Add(Sdf.Path(f'/root/_materials/paint_{animal}'), Sdf.Path(f'/root/_materials/paint_{id}'))
        for gone in (f'/root/shadow_{animal}', '/root/_materials/shadow_soft'):
            if lay.GetPrimAtPath(gone):
                edit.Add(Sdf.Path(gone), Sdf.Path.emptyPath)
        assert lay.Apply(edit)
        st = Usd.Stage.Open(lay)
        tex = st.GetPrimAtPath(f'/root/_materials/paint_{id}/Image_Texture')
        tex.GetAttribute('inputs:file').Set(Sdf.AssetPath(f'./textures/paint_{id}.png'))
        for p in list(st.TraverseAll()):          # 名字里还写着原来那只动物的地方
            move = lambda ts: [Sdf.Path(str(t).replace(f'/root/_materials/paint_{animal}', f'/root/_materials/paint_{id}')) for t in ts]
            for r in p.GetRelationships():
                if r.GetTargets() != move(r.GetTargets()):
                    r.SetTargets(move(r.GetTargets()))
            for a in p.GetAttributes():
                if a.GetConnections() != move(a.GetConnections()):
                    a.SetConnections(move(a.GetConnections()))
                if a.GetName().startswith('userProperties:blender') and a.Get() in (old, f'paint_{animal}'):
                    a.Set(a.Get().replace(animal, id))
        mesh = UsdGeom.Mesh(st.GetPrimAtPath(root.AppendChild(f'el_{id}').AppendChild(f'el_{id}')))
        prim = mesh.GetPrim()
        for c in list(prim.GetChildren()):
            st.RemovePrim(c.GetPath())
        corner = F2[F2 >= 0]
        mesh.GetPointsAttr().Set(Vt.Vec3fArray.FromNumpy(V2.astype(np.float32)))
        mesh.GetFaceVertexCountsAttr().Set(Vt.IntArray.FromNumpy((F2 >= 0).sum(1).astype(np.int32)))
        mesh.GetFaceVertexIndicesAttr().Set(Vt.IntArray.FromNumpy(corner.astype(np.int32)))
        mesh.GetNormalsAttr().Set(Vt.Vec3fArray.FromNumpy(N2[corner].astype(np.float32)))
        lo, hi = V2.min(0), V2.max(0)
        mesh.GetExtentAttr().Set([Gf.Vec3f(*map(float, lo)), Gf.Vec3f(*map(float, hi))])
        pv = UsdGeom.PrimvarsAPI(prim).GetPrimvar('paint')
        shell = turned[turned >= 0]
        U2, at = np.unique(np.vstack([UV[F >= 0], np.column_stack([line[shell], 0 * shell])]).round(5), axis=0, return_inverse=True)
        pv.Set(Vt.Vec2fArray.FromNumpy(U2.astype(np.float32)))
        pv.SetIndices(Vt.IntArray.FromNumpy(at.ravel().astype(np.int32)))
        M = np.zeros((len(V), len(names)))
        for p, o in zip(parts, off):
            for b, v in p.bones.items():
                M[o:o + len(p.wear), names.index(b)] += v
        M /= M.sum(1, keepdims=True)
        M = np.vstack([M, M])
        top = np.argsort(-M, 1)[:, :4]
        w = np.take_along_axis(M, top, 1)
        w[w < 1e-4] = 0
        w /= w.sum(1, keepdims=True)
        top[w == 0] = 0
        api = UsdGeom.PrimvarsAPI(prim)
        api.GetPrimvar('skel:jointIndices').Set(Vt.IntArray.FromNumpy(top.ravel().astype(np.int32)))
        api.GetPrimvar('skel:jointWeights').Set(Vt.FloatArray.FromNumpy(w.ravel().astype(np.float32)))
        for name, idx in ((f'paint_{id}', np.arange(len(F))), ('ink', np.arange(len(F), len(F2)))):
            sub = UsdShade.MaterialBindingAPI(prim).CreateMaterialBindSubset(name, Vt.IntArray.FromNumpy(idx.astype(np.int32)))
            UsdShade.MaterialBindingAPI.Apply(sub.GetPrim()).Bind(UsdShade.Material(st.GetPrimAtPath(f'/root/_materials/{name}')))
        st.GetRootLayer().Export(str(tmp / f'n/{id}.usdc')) if (tmp / 'n').mkdir() is None else None
        shutil.move(str(tmp / 'textures'), str(tmp / 'n/textures'))
        del st, lay
        assert UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(tmp / f'n/{id}.usdc')), str(tmp / 'o.usdz'))
        shutil.copyfile(tmp / 'o.usdz', out)
    tris = int(((F2 >= 0).sum(1) - 2).sum())
    print(f'{id:8s} {tris} 个三角形，{out.stat().st_size // 1024} KB，{worst:.0%} 的面避开了墨线，纸上能涂的地方 {seen:.1%} 看得到')
    return tris


if __name__ == '__main__':
    world, folder = sys.argv[1], Path(sys.argv[2])
    for id in [a for a in sys.argv[3:] if a[0] != '-'] or [i for i in G.WEAR if (folder / i).exists()]:
        build(world, folder, id)
