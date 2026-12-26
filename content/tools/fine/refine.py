"""把旧模型做精细：旧零件、骨骼、涂色画板全部不动，只在旧表面上加圆润和浮雕。
浮雕画在涂色画板的坐标里（1600×1200），所以永远和线稿对得上，孩子的旧画一笔不挪。
python refine.py 元素 涂色面数 描边面数      浮雕写在 sculpt.py"""
import os, sys, json, struct, importlib, numpy as np
from pathlib import Path
from PIL import Image, ImageDraw
from scipy import ndimage
from scipy.spatial import cKDTree
import scipy.sparse as sp, scipy.sparse.csgraph
sculpt = importlib.import_module(os.environ.get('FINE_SCULPT', 'sculpt'))
# FINE_WORK 工作文件夹（mesh/ 写在这里）；FINE_OLD、FINE_NEW 是 playground/public/worlds/ 下的旧世界和新世界（先整个复制一份）；FINE_SCULPT 浮雕写在哪个模块
H = Path(os.environ.get('FINE_WORK', Path(__file__).parent)); W = Path(os.environ.get('FINE_OLD', H / 'app/playground/public/worlds/forest-v4_1')); OUT = Path(os.environ.get('FINE_NEW', H / 'app/playground/public/worlds/forest-new'))
unit = lambda v: v / np.linalg.norm(v, axis=-1, keepdims=True).clip(1e-9)

class Glb:
    T = {5121: 'u1', 5123: '<u2', 5125: '<u4', 5126: '<f4'}; N = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4, 'MAT4': 16}
    def __init__(s, f):
        b = open(f, 'rb').read(); n = struct.unpack('<I', b[12:16])[0]; s.j = json.loads(b[20:20 + n]); s.b = bytearray(b[28 + n:])
    def get(s, i):
        a = s.j['accessors'][i]; v = s.j['bufferViews'][a['bufferView']]; t = np.dtype(s.T[a['componentType']]); k = s.N[a['type']]
        o = v.get('byteOffset', 0) + a.get('byteOffset', 0); st = v.get('byteStride', 0)
        if st and st != t.itemsize * k: return np.stack([np.frombuffer(s.b, t, k, o + r * st) for r in range(a['count'])])
        return np.frombuffer(s.b, t, a['count'] * k, o).reshape(-1, k).copy()
    def put(s, x, kind, target):
        while len(s.b) % 4: s.b.append(0)
        x = np.ascontiguousarray(x); s.j['bufferViews'].append(dict(buffer=0, byteOffset=len(s.b), byteLength=x.nbytes, target=target)); s.b += x.tobytes()
        a = dict(bufferView=len(s.j['bufferViews']) - 1, componentType={'f4': 5126, 'u4': 5125, 'u2': 5123, 'u1': 5121}[x.dtype.str[1:]], count=len(x), type=kind)
        if kind == 'VEC3' and target == 34962: a.update(min=x.min(0).tolist(), max=x.max(0).tolist())
        s.j['accessors'].append(a); return len(s.j['accessors']) - 1
    def save(s, f):
        while len(s.b) % 4: s.b.append(0)
        s.j['buffers'][0]['byteLength'] = len(s.b); t = json.dumps(s.j, separators=(',', ':')).encode(); t += b' ' * (-len(t) % 4)
        open(f, 'wb').write(struct.pack('<4sII', b'glTF', 2, 28 + len(t) + len(s.b)) + struct.pack('<I4s', len(t), b'JSON') + t + struct.pack('<I4s', len(s.b), b'BIN\0') + s.b)


def soft_corners(P, F, deg=64):     # 按夹角重算每个面角的朝向：转折小的抹圆，大的留成硬边
    fn = np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]]); un = unit(fn); lim = np.cos(np.radians(deg)); at = [[] for _ in P]; [at[v].append(i) for i, t in enumerate(F) for v in t]; CN = np.zeros((len(F), 3, 3))
    for i, t in enumerate(F):
        for k, v in enumerate(t): j = np.array(at[v]); CN[i, k] = fn[j[un[j] @ un[i] > lim]].sum(0)
    return unit(CN)
def lobe(base, tip, rad, bend, view, n=10, m=8):     # 一撮毛：圆头、尖尾、带一点弯
    ax = tip - base; L = np.linalg.norm(ax); a = ax / L; b = unit(np.cross(a, view)); c = np.cross(b, a); P, F = [base - a * rad * .3], []
    for i in range(1, n):
        t = i / n; ctr = base + ax * t + b * bend * L * t * t; w = rad * min(1, (3 * t) ** .5) * (1 - t ** 2.6) ** .6
        P += [ctr + (b * np.cos(x) + c * np.sin(x) * .75) * w for x in np.arange(m) * 2 * np.pi / m]
    P.append(base + ax + b * bend * L); e = len(P) - 1; q = lambda i, j: 1 + i * m + j % m
    for j in range(m):
        F += [(0, q(0, j + 1), q(0, j)), (e, q(n - 2, j), q(n - 2, j + 1))]
        for i in range(n - 2): F += [(q(i, j), q(i, j + 1), q(i + 1, j)), (q(i + 1, j), q(i, j + 1), q(i + 1, j + 1))]
    P, F = np.array(P), np.array(F); v = np.einsum('ij,ij->', P[F[:, 0]] - P.mean(0), np.cross(P[F[:, 1]] - P.mean(0), P[F[:, 2]] - P.mean(0))); return P, F if v > 0 else F[:, ::-1]

def run(ID, FACES, INK):
    world = json.load(open(W / 'world.json', encoding='utf8')); E = next(e for e in world['elements'] if e['id'] == ID); actor = E['kind'] == 'actor'
    FILE = f'actor_{ID}.glb' if actor else 'scene.glb'; old = Glb(W / FILE); g = Glb(W / FILE) if actor or not (OUT / FILE).exists() else Glb(OUT / FILE)
    mat = lambda G, p: G.j['materials'][p['material']]['name']; node = next(n for n in old.j['nodes'] if n.get('name') == f'el_{ID}'); shift = np.array(node.get('translation', [0, 0, 0]), float)
    prims = {mat(old, p): p for p in old.j['meshes'][node['mesh']]['primitives']}; op = prims[f'paint_{ID}']; at = op['attributes']
    OP, OUV, ON, OI = old.get(at['POSITION']).astype(float), old.get(at['TEXCOORD_0']).astype(float), old.get(at['NORMAL']).astype(float), old.get(op['indices']).reshape(-1, 3).astype(int)
    c = E['paintCamera']; eye, look, up = (np.array(c[k], float) for k in ('position', 'lookAt', 'up')); f = unit(look - eye); r = unit(np.cross(f, up)); u = np.cross(r, f); hh = c['orthoHeight']
    proj = lambda p: np.stack([((p + shift - eye) @ r / (hh * 4 / 3) + .5) * 1600, (.5 - (p + shift - eye) @ u / hh) * 1200], -1)
    size = np.ptp(OP, 0).max(); mpp = hh / 1200     # 画板上一个像素是几米
    # ---- 浮雕 ----
    a = np.array(Image.open(W / f'paint/{ID}/regions.png').convert('RGB')).astype(int); reg = a[..., 0] << 16 | a[..., 1] << 8 | a[..., 2]; line = np.array(Image.open(W / f'paint/{ID}/lines.png').convert('RGBA'))[..., 3] > 100
    R = sculpt.build(ID, reg, line, actor) * mpp          # 单位：米
    now = [R]; R2 = ndimage.gaussian_filter(ndimage.grey_closing(R, 31), 5)       # 描边外壳不跟着细沟走
    def relief(px): return ndimage.map_coordinates(now[0], [px[..., 1].ravel() - .5, px[..., 0].ravel() - .5], order=1, mode='nearest').reshape(px.shape[:-1])
    # ---- 焊起来的点 + 每个面角自己的贴图坐标和朝向 ----
    q, wid = np.unique(OP.round(5), axis=0, return_inverse=True); wid = wid.ravel(); P0 = np.zeros((len(q), 3)); P0[wid] = OP; F0 = wid[OI]
    if actor:
        names = [old.j['nodes'][k]['name'] for k in old.j['skins'][0]['joints']]
        def full(at, n): J, w = old.get(at['JOINTS_0']).astype(int), old.get(at['WEIGHTS_0']).astype(float); M = np.zeros((n, len(names))); [np.add.at(M, (np.arange(n), J[:, k]), w[:, k]) for k in range(4)]; return M / M.sum(1, keepdims=True)
        fw = full(at, len(OP)); B0 = np.zeros((len(q), len(names))); B0[wid] = fw; hide = [i for i, n in enumerate(names) if n.startswith('cr') and n != 'crN' or n.startswith('lid')]; frozen0 = (B0[:, hide].sum(1) > .5)[F0].all(1)
        # 上一行：crN 是独角兽的脖子，不是胡萝卜，要一起做细
    else: B0 = np.zeros((len(q), 1)); frozen0 = np.zeros(len(F0), bool)
    good = (F0[:, 0] != F0[:, 1]) & (F0[:, 1] != F0[:, 2]) & (F0[:, 0] != F0[:, 2]); F0, OI, frozen0 = F0[good], OI[good], frozen0[good]
    U0 = OUV[OI]; C0 = soft_corners(P0, F0); C0[frozen0] = unit(ON[OI[frozen0]]); d = np.hypot(*np.moveaxis(U0 * (1600, 1200) - proj(P0[F0]), -1, 0)); s0 = np.ones(len(P0)); s0[F0[d > 5]] = 0; s0[F0[frozen0]] = 0      # 被挡住、朝后的地方不做浮雕，边上慢慢收
    # 眼皮底下的脸一点都不能鼓，不然闭眼时眼皮盖不住眼睛
    eye_ = np.zeros((1200, 1600), bool); lidv = [i for i, n in enumerate(names) if n.startswith('lid')] if actor else []
    if lidv:
        im = Image.new('L', (1600, 1200)); dr = ImageDraw.Draw(im); [dr.polygon([tuple(x) for x in t], fill=255) for t in proj(P0[F0[(B0[:, lidv].sum(1) > .5)[F0].all(1)]])]; eye_ = np.array(im) > 0
    calm = sculpt.step((ndimage.distance_transform_edt(~eye_) - 6) / 130) if eye_.any() else np.ones((1200, 1600)); now[0] = R = R * calm; R2 = R2 * calm
    keep = lambda p: ndimage.map_coordinates(calm, [proj(p)[:, 1] - .5, proj(p)[:, 0] - .5], order=1, mode='nearest')
    # 从涂色相机看，每个像素露在最前面的是哪个零件：被别的零件挡住的地方不做浮雕
    cc = sp.csgraph.connected_components(sp.coo_matrix((np.ones(len(F0) * 3), (F0.ravel(), np.roll(F0, -1, 1).ravel())), shape=(len(P0),) * 2), directed=False)[1]; T = P0[F0]; ar = np.linalg.norm(np.cross(T[:, 1] - T[:, 0], T[:, 2] - T[:, 0]), axis=1); rg = np.random.default_rng(2)
    fi = rg.choice(len(F0), 900000, p=ar / ar.sum()); bw = rg.dirichlet((1, 1, 1), len(fi)); sm_ = np.einsum('ij,ijk->ik', bw, T[fi]); px = (proj(sm_) / 2).astype(int).clip(0, (799, 599)); o = np.argsort(-((sm_ + shift - eye) @ f)); top = np.full((600, 800), 1e9); top[px[o, 1], px[o, 0]] = ((sm_ + shift - eye) @ f)[o]; top = ndimage.median_filter(top, 5) + size * .02
    for l in sculpt.LOBES.get(ID, []):      # 另加的小零件（头顶的毛）：照直投影取颜色，画板外的取最近的色块
        px = proj(P0); vis = np.where(s0 > 0)[0]; near = vis[np.argsort(np.hypot(*(px[vis] - l['at']).T))[:6]]; k = near[np.argmin((P0[near] + shift - eye) @ f)]
        o = P0[k] - unit(np.cross(r, u)) * 0; dirv = r * l['dir'][0] - u * l['dir'][1] - f * l['out']; LP, LF = lobe(o - unit(dirv) * l['rad'] * mpp * .5, o + unit(dirv) * l['len'] * mpp, l['rad'] * mpp, l['bend'], f)
        own = reg == reg[int(l['at'][1]) + 25, int(l['at'][0])]; core = ndimage.binary_erosion(own & ~line, iterations=9); yy, xx = ndimage.distance_transform_edt(~core, return_distances=False, return_indices=True); q = proj(LP).round().astype(int).clip(0, (1599, 1199)); luv = np.c_[xx[q[:, 1], q[:, 0]], yy[q[:, 1], q[:, 0]]] / (1600, 1200)
        F0 = np.r_[F0, LF + len(P0)]; U0 = np.r_[U0, luv[LF]]; C0 = np.r_[C0, soft_corners(LP, LF)]; frozen0 = np.r_[frozen0, np.zeros(len(LF), bool)]; B0 = np.r_[B0, B0[[k] * len(LP)]]; s0 = np.r_[s0, np.zeros(len(LP))]; cc = np.r_[cc, np.full(len(LP), cc.max() + 1)]; P0 = np.r_[P0, LP]
    def seen(P, c): q = (proj(P) / 2).astype(int).clip(0, (799, 599)); return (P + shift - eye) @ f <= top[q[:, 1], q[:, 0]]
    def heights(P, S, c): return relief(proj(P)) * S * S * (3 - 2 * S) * seen(P, c)
    def vnorm(P, F, CN): n = np.zeros_like(P); np.add.at(n, F.ravel(), CN.reshape(-1, 3)); return unit(n)
    def tess(tol, tolh, small, limit=60000):
        P, F, UV, CN, B, fz, S = P0, F0, U0, C0, B0, frozen0, s0; C = cc
        for level in range(6):
            VN = vnorm(P, F, CN); h = heights(P, S, C); ed = np.sort(np.stack([F, np.roll(F, -1, 1)], -1).reshape(-1, 2), 1); E_, inv, cnt = np.unique(ed, axis=0, return_inverse=True, return_counts=True); inv = inv.ravel()
            A, Z = P[F].reshape(-1, 3), P[np.roll(F, -1, 1)].reshape(-1, 3); na, nz = CN.reshape(-1, 3), np.roll(CN, -1, 1).reshape(-1, 3); m = (A + Z) / 2
            pa = ((m - A) * na).sum(1)[:, None] * na; pz = ((m - Z) * nz).sum(1)[:, None] * nz; bulge = -.5 * (pa + pz) * (1 if level < 3 else 0); ln = np.linalg.norm(A - Z, axis=1); bl = np.linalg.norm(bulge, axis=1); bulge *= np.minimum(1, .14 * ln / bl.clip(1e-9))[:, None]
            s1 = np.zeros((len(E_), 3)); np.add.at(s1, inv, bulge); mean = s1 / cnt[:, None]
            fst = np.zeros(len(E_), int); fst[inv] = np.arange(len(inv)); swap = F.ravel()[fst[inv]] != F.ravel(); da = np.where(swap[:, None], nz, na); dz = np.where(swap[:, None], na, nz); hard = np.zeros(len(E_), bool); hard[inv[((da * da[fst[inv]]).sum(1) < .93) | ((dz * dz[fst[inv]]).sum(1) < .93)]] = True; hard |= cnt == 1
            hi = np.where(hard)[0]; out = {}; pe = P[E_]
            for e in hi: a, b = E_[e]; d = unit(pe[e, 1] - pe[e, 0]); out.setdefault(a, []).append(d); out.setdefault(b, []).append(-d)
            for e in hi:        # 硬边自己沿着棱线走弧：圆片的边圆起来，方角还是方角
                a, b = E_[e]; v = pe[e, 1] - pe[e, 0]; L_ = np.linalg.norm(v); d = v / L_
                def tan(w, d): c = [x for x in out[w] if x @ -d > .72]; return unit(d - max(c, key=lambda x: x @ -d)) if c else d
                mean[e] = (tan(a, d) + tan(b, -d)) * L_ / 8 if level < 3 else 0
            ts = np.linspace(.125, .875, 7); SA, SZ = S[F].ravel(), S[np.roll(F, -1, 1)].ravel(); sm = SA[:, None] * (1 - ts) + SZ[:, None] * ts; hs = relief(proj(A)[:, None] * (1 - ts[:, None]) + proj(Z)[:, None] * ts[:, None]) * sm * sm * (3 - 2 * sm); cE = C[F].ravel(); hs *= np.stack([seen(P0_, cE) for P0_ in np.moveaxis(A[:, None] * (1 - ts[:, None]) + Z[:, None] * ts[:, None], 1, 0)], 1); ha, hz = h[F].ravel(), h[np.roll(F, -1, 1)].ravel(); e = np.abs(hs - (ha[:, None] * (1 - ts) + hz[:, None] * ts)).max(1)
            err = np.zeros(len(E_)); np.maximum.at(err, inv, e); L = np.zeros(len(E_)); L[inv] = ln; bent = np.linalg.norm(mean, axis=1); fe = np.zeros(len(E_), bool); fe[inv[fz.repeat(3)]] = True
            if lidv: mean *= keep((P[E_[:, 0]] + P[E_[:, 1]]) / 2)[:, None]
            if ID in sculpt.FLAT: mean[:] = 0; bent = np.zeros(len(E_))      # 薄片本来就够圆，再鼓会变成波浪边
            mark = ((bent > tol * np.where(hard, .35, 1.4 if actor else .7)) | (err > tolh * (1 if actor else .9))) & (L > small) & ~fe
            if not mark.any(): break
            while True:     # 两条边要切就三条都切，免得出细长三角
                M = mark[inv].reshape(-1, 3); two = (M.sum(1) == 2); add = inv.reshape(-1, 3)[two][~M[two]]; add = add[~mark[add]]
                if not len(add): break
                mark[add] = True
            M = mark[inv].reshape(-1, 3); nid = np.full(len(E_), -1); nid[mark] = len(P) + np.arange(mark.sum()); a_, b_ = E_[mark].T
            P = np.r_[P, (P[a_] + P[b_]) / 2 + mean[mark]]; B = np.r_[B, (B[a_] + B[b_]) / 2]; S = np.r_[S, (S[a_] + S[b_]) / 2]; C = np.r_[C, C[a_]]; mid = nid[inv].reshape(-1, 3); UM = (UV + np.roll(UV, -1, 1)) / 2; NM = unit(CN + np.roll(CN, -1, 1))
            k = M.sum(1); z = k == 0; FF, UU, NN, ZZ = [F[z]], [UV[z]], [CN[z]], [fz[z]]
            t = k == 3
            for ix in ((0, 3, 5), (3, 1, 4), (5, 4, 2), (3, 4, 5)):
                x = np.concatenate([F[t], mid[t]], 1); FF.append(x[:, ix]); UU.append(np.concatenate([UV[t], UM[t]], 1)[:, ix]); NN.append(np.concatenate([CN[t], NM[t]], 1)[:, ix]); ZZ.append(fz[t])
            for i in range(3):
                t = (k == 1) & M[:, i]; j, l = (i + 1) % 3, (i + 2) % 3
                for pick in ((i, 3 + i, l), (3 + i, j, l)): FF.append(np.concatenate([F[t], mid[t]], 1)[:, pick]); UU.append(np.concatenate([UV[t], UM[t]], 1)[:, pick]); NN.append(np.concatenate([CN[t], NM[t]], 1)[:, pick]); ZZ.append(fz[t])
            F, UV, CN, fz = np.concatenate(FF), np.concatenate(UU), np.concatenate(NN), np.concatenate(ZZ)
            if len(F) > limit: break
        VN = vnorm(P, F, CN); return P + VN * heights(P, S, C)[:, None], F, UV, CN, B, VN, fz, S
    def fit(budget, floor):
        lo, hi = -5., -1.3; best = None
        for _ in range(8):
            t = (lo + hi) / 2; X = tess(size * 10 ** t, size * 10 ** t * .8, size * floor, budget * 3)
            if len(X[1]) > budget: lo = t
            else: hi = t; best = X
        X = best or X; return X[:6] + (size * 10 ** (hi if best else lo), X[6], X[7])
    P, F, UV, CN, B, _, tol1, FZ, SS = fit(FACES, .006)
    # ---- 朝向：同一处、同一侧的面一起平均，硬边保留 ----
    fn = np.cross(P[F[:, 1]] - P[F[:, 0]], P[F[:, 2]] - P[F[:, 0]]); key = np.c_[F.ravel(), (CN.reshape(-1, 3) * 40).round()]; _, inv = np.unique(key, axis=0, return_inverse=True); inv = inv.ravel(); n = np.zeros((inv.max() + 1, 3)); np.add.at(n, inv, fn.repeat(3, 0)); n = unit(n)[inv]; z = FZ.repeat(3); n[z] = unit(CN.reshape(-1, 3))[z]; inv = np.where(z, inv.max() + 1 + np.arange(len(inv)), inv)      # 眼皮的朝向照旧，睁眼时才看不出来
    # 朝向直接算：原来圆滑的朝向，按浮雕的坡度偏一点。不从切碎的三角形里量，白纸上才没有皱痕
    up_ = lambda m, q: ndimage.map_coordinates(m, [q[:, 1] - .5, q[:, 0] - .5], order=1, mode='nearest')
    q = proj(P); el = np.linalg.norm(q[F] - q[np.roll(F, -1, 1)], axis=2); ew = np.zeros(len(P)); ec = np.zeros(len(P)); np.add.at(ew, F.ravel(), (el + np.roll(el, 1, 1)).ravel() / 2); np.add.at(ec, F.ravel(), 1); near = (ew / ec.clip(1) * .45).clip(2, 32)      # 面有多大，坡度就看多宽：大面上不冒尖刺
    lv = np.log2(near) - 1; gs = np.zeros((2, len(P)))
    for k in range(5):
        w_ = (1 - np.abs(lv - k)).clip(0); gy, gx = np.gradient(ndimage.gaussian_filter(R, 2. ** (k + 1))); gs += w_ * np.stack([up_(gx, q), up_(gy, q)])
    G_ = (gs[0][:, None] * r - gs[1][:, None] * u) / mpp * (SS * SS * (3 - 2 * SS) * seen(P - vnorm(P, F, CN) * heights(P, SS, None)[:, None], None))[:, None]
    n0 = unit(CN.reshape(-1, 3)); G_ = G_[F.ravel()]; G_ -= n0 * (G_ * n0).sum(1)[:, None]; slope = np.linalg.norm(G_, axis=1); G_ *= np.minimum(1, 1.1 / slope.clip(1e-9))[:, None]; n = np.where(z[:, None], n0, unit(n0 - G_)); key = np.c_[F.ravel(), (n * 200).round()]; inv = np.unique(key, axis=0, return_inverse=True)[1].ravel()
    flip = (n * CN.reshape(-1, 3)).sum(1) < 0; print(ID, '朝向反了的角', flip.sum()); V, i, j = np.unique(np.c_[F.ravel(), inv, (UV.reshape(-1, 2) * 1e5).round()], axis=0, return_index=True, return_inverse=True); vP, vN, vU, vI = P[F.ravel()[i]], n[i], UV.reshape(-1, 2)[i], j.reshape(-1, 3); vB = B[F.ravel()[i]]
    # ---- 描边：外壳重做，零件相接处的小线段照旧 ----
    ik = prims['ink']['attributes']; IP, IT, IN, II = old.get(ik['POSITION']).astype(float), old.get(ik['TEXCOORD_0']).astype(float), old.get(ik['NORMAL']).astype(float), old.get(prims['ink']['indices']).reshape(-1, 3).astype(int)
    _, comp = sp.csgraph.connected_components(sp.coo_matrix((np.ones(len(II) * 3), (II.ravel(), np.roll(II, -1, 1).ravel())), shape=(len(IP),) * 2), directed=False); tick = np.bincount(comp[II[:, 0]], minlength=comp.max() + 1)[comp[II[:, 0]]] <= 12
    if actor: lidink = (full(ik, len(IP))[:, hide].sum(1) > .5)[II].all(1); tick |= lidink        # 眼皮、胡萝卜的描边照旧
    now[0] = R2 * (ID not in sculpt.INKFLAT); F0, U0, C0, frozen0 = (x[~frozen0] for x in (F0, U0, C0, frozen0)); hP, hF, _, _, hB, hN, tol2, _, _ = fit(INK, .012); hN = vnorm(hP, hF, np.cross(hP[hF[:, 1]] - hP[hF[:, 0]], hP[hF[:, 2]] - hP[hF[:, 0]])[:, None].repeat(3, 1)); solid = np.unique(II[~tick]); th = IT[solid][cKDTree(IP[solid]).query(hP)[1], 0]
    if actor and ID not in sculpt.FLAT: tick = lidink if (B0[:, [i for i in hide if names[i].startswith('cr')]].sum() > 0 or ID == 'rabbit') else (full(ik, len(IP))[:, [i for i in hide if not names[i].startswith('cr')]].sum(1) > .5)[II].all(1)      # 零件相接处那些交叉的小线段像缝线，不要了；外壳自己就把零件分开
    if ID == 'unicorn': cc = comp[II[:, 0]]; nc = comp.max() + 1; lo, hi = np.full((nc, 3), 9.), np.full((nc, 3), -9.); np.minimum.at(lo, comp[II.ravel()], IP[II.ravel()]); np.maximum.at(hi, comp[II.ravel()], IP[II.ravel()]); tick |= ((hi - lo).max(1) < .055)[cc] & (lo[cc, 1] > 1.5) | ((hi[:, 1] < .17) & (lo[:, 1] > .1))[cc]      # 角上的螺旋线、蹄子一圈的线是画在模型上的，要留着
    kp = np.unique(II[tick]); mp = np.zeros(len(IP), int); mp[kp] = np.arange(len(kp)) + len(hP)
    xP, xN, xU, xI = np.r_[hP + hN * (th + min((tol1 + tol2) * .7, size * .0018))[:, None], IP[kp]], np.r_[-hN, IN[kp]], np.r_[np.c_[th, 0 * th], IT[kp]], np.r_[hF[:, ::-1], mp[II[tick]]]; xB = np.r_[hB, full(ik, len(IP))[kp]] if actor else None
    def write(name, P, N, U, I, w):
        nd = next(n for n in g.j['nodes'] if n.get('name') == f'el_{ID}'); p = next(p for p in g.j['meshes'][nd['mesh']]['primitives'] if mat(g, p) == name)
        p['attributes'] = dict(POSITION=g.put(P.astype('<f4'), 'VEC3', 34962), NORMAL=g.put(N.astype('<f4'), 'VEC3', 34962), TEXCOORD_0=g.put(U.astype('<f4'), 'VEC2', 34962)); p['indices'] = g.put(I.astype('<u4').reshape(-1, 1), 'SCALAR', 34963)
        if w is not None: k = np.argsort(-w, 1)[:, :4]; v = np.take_along_axis(w, k, 1); p['attributes'].update(JOINTS_0=g.put(k.astype(np.uint8), 'VEC4', 34962), WEIGHTS_0=g.put((v / v.sum(1, keepdims=True)).astype('<f4'), 'VEC4', 34962))
    (H / 'mesh').mkdir(exist_ok=True); np.savez_compressed(H / f'mesh/{ID}.npz', P=P, F=F, N=n.reshape(-1, 3, 3), U=UV, B=B, iP=xP, iF=xI, iN=xN, iU=xU, iB=xB if actor else np.zeros((len(xP), 1)), bones=names if actor else [], shift=shift)      # 给 usdput.py 写进 usdz
    write(f'paint_{ID}', vP, vN, vU, vI, vB if actor else None); write('ink', xP, xN, xU, xI, xB)
    g.save(OUT / FILE); print(ID, '误差 毫米', round(tol1 * 1000, 2), round(tol2 * 1000, 2), '涂色面', len(OI), '变', len(vI), '描边面', len(II), '变', len(xI), '小线段', tick.sum(), '最高浮雕（米）', round(float(np.abs(R).max()), 3))
    # ---- 凹处的柔影，只进贴图，不进画板 ----
    s = np.zeros(R.shape); Rp = R / mpp
    for sg, lim, amt in ((4, 1.6, .5), (10, 3.5, .5)): s += np.clip((ndimage.gaussian_filter(Rp, sg) - Rp) / lim - .1, 0, 1) * amt
    T = UV * (1600, 1200); bad = (np.hypot(*np.moveaxis(T - proj(P[F]), -1, 0)) > 5).any(1); m = Image.new('L', (1600, 1200)); dr = ImageDraw.Draw(m); [dr.polygon([tuple(p) for p in t], 1, 1) for t in T[bad]]; m = np.array(m)      # 背面借用的地方不压暗
    s *= 1 - ndimage.gaussian_filter(ndimage.binary_dilation(m > 0, iterations=3).astype(float), 3)
    s = ndimage.gaussian_filter(s * (reg > 0), 1.2) * sculpt.SHADE.get(ID.rstrip('0123456789'), .36); im = np.zeros((1200, 1600, 4), np.uint8); im[..., :3] = (84, 48, 74); im[..., 3] = (s * 255).astype(np.uint8); Image.fromarray(im).save(OUT / f'paint/{ID}/shade.png')

if __name__ == '__main__': run(sys.argv[1], int(sys.argv[2]), int(sys.argv[3]))
