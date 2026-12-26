"""减面：把 refine.py 做好的精细网格收成更少的面。只合并已有的点，留下来的点朝向、贴图坐标、骨头都不变，所以涂色不会移位。
python slim.py 元素 涂色面数 描边面数 [元素 涂色面数 描边面数 …]      描边写 0 就跟表面用同一套三角形。从 mesh-full/ 读，写进 mesh/ 和新世界的 glb"""
import sys, json, heapq, numpy as np, numba as nb
import refine as R, scipy.sparse as sp
from scipy.sparse import csgraph
from scipy.spatial import cKDTree
H, W, OUT = R.H, R.W, R.OUT; D = 11

@nb.njit(cache=True)
def wedges(F, N, U, S, nv):      # 同一个点上朝向、贴图坐标几乎一样的面角算一个
    head = np.full(nv, -1); nxt = np.full(len(F) * 3, -1); wid = np.full(len(F) * 3, -1); rep = []
    for c in range(len(F) * 3):
        v = F[c // 3, c % 3]; k = head[v]
        while k >= 0:
            r = rep[k]
            if (N[c] * N[r]).sum() > .985 and np.abs(U[c] - U[r]).max() < .0008 and S[c // 3] == S[r // 3]: break
            k = nxt[k]
        if k < 0: k = len(rep); rep.append(c); nxt[k] = head[v]; head[v] = k
        wid[c] = k
    return wid, np.array(rep)

@nb.njit(cache=True)
def run(P, F, W, X, lock, want):
    nf, nv, nw = len(F), len(P), len(X); d = X.shape[1]; A = np.zeros((nw, d, d)); b = np.zeros((nw, d)); c0 = np.zeros(nw)
    head = np.full(nv, -1); tail = np.full(nv, -1); nxt = np.full(nf * 3, -1); live = np.ones(nf, nb.boolean); ver = np.zeros(nv, np.int64); F = F.copy(); W = W.copy()
    for f in range(nf):
        p, q, r = X[W[f, 0]], X[W[f, 1]], X[W[f, 2]]; e1 = q - p; L = np.sqrt((e1 * e1).sum())
        ar = np.sqrt((np.cross(P[F[f, 1]] - P[F[f, 0]], P[F[f, 2]] - P[F[f, 0]]) ** 2).sum()) / 2
        if L > 1e-12:
            e1 = e1 / L; e2 = r - p; e2 = e2 - e1 * (e1 * e2).sum(); L2 = np.sqrt((e2 * e2).sum())
            e2 = e2 / L2 if L2 > 1e-12 else e2 * 0; pe1 = (p * e1).sum(); pe2 = (p * e2).sum()
            for k in range(3):
                w = W[f, k]
                for i in range(d):
                    b[w, i] += ar * (pe1 * e1[i] + pe2 * e2[i] - p[i])
                    for j in range(d): A[w, i, j] += ar * ((1. if i == j else 0.) - e1[i] * e1[j] - e2[i] * e2[j])
                c0[w] += ar * ((p * p).sum() - pe1 ** 2 - pe2 ** 2)
        for k in range(3):
            v = F[f, k]; c = 3 * f + k
            if head[v] < 0: head[v] = c
            else: nxt[tail[v]] = c
            tail[v] = c
    def corners(v):
        out = []; c = head[v]
        while c >= 0:
            if live[c // 3]: out.append(c)
            c = nxt[c]
        return out
    # 开口和接缝：沿着边再立一道墙，别被吃掉
    for v in range(nv):
        for c in corners(v):
            f, k = c // 3, c % 3; o = F[f, (k + 1) % 3]; same = False
            for g in corners(o):
                if F[g // 3, (g % 3 + 1) % 3] == v and W[g // 3, g % 3] == W[f, (k + 1) % 3] and W[g // 3, (g % 3 + 1) % 3] == W[f, k]: same = True
            if not same:
                e = P[o] - P[v]; n = np.cross(e, np.cross(P[F[f, 1]] - P[F[f, 0]], P[F[f, 2]] - P[F[f, 0]])); l = np.sqrt((n * n).sum())
                if l > 1e-15:
                    n = n / l; t = (n * P[v]).sum(); w2 = (e * e).sum()
                    for w in (W[f, k], W[f, (k + 1) % 3]):
                        for i in range(3):
                            b[w, i] -= w2 * t * n[i]
                            for j in range(3): A[w, i, j] += w2 * n[i] * n[j]
                        c0[w] += w2 * t * t
    def price(u, v):      # u 并到 v；不行就返回 -1
        if lock[u]: return -1., [0], [0]
        a, z = [0], [0]; a.pop(); z.pop(); shared = 0; cu = corners(u); ring = set(); ring.add(-1)
        for c in cu:
            f, k = c // 3, c % 3; ring.add(F[f, (k + 1) % 3]); ring.add(F[f, (k + 2) % 3])
            for m in range(3):
                if F[f, m] == v:
                    shared += 1; hit = False
                    for i in range(len(a)):
                        if a[i] == W[f, k]:
                            hit = True
                            if z[i] != W[f, m]: return -1., a, z
                    if not hit: a.append(W[f, k]); z.append(W[f, m])
        if shared == 0: return -1., a, z
        seen = set(); seen.add(-1); common = 0
        for c in corners(v):
            for m in range(3):
                o = F[c // 3, m]
                if o != v and o not in seen:
                    seen.add(o)
                    if o in ring: common += 1
        if common != shared: return -1., a, z
        for c in cu:
            f, k = c // 3, c % 3; o1, o2 = F[f, (k + 1) % 3], F[f, (k + 2) % 3]
            if W[f, k] not in a: return -1., a, z
            if o1 == v or o2 == v: continue
            n0 = np.cross(P[o1] - P[u], P[o2] - P[u]); n1 = np.cross(P[o1] - P[v], P[o2] - P[v]); l0 = np.sqrt((n0 * n0).sum()); l1 = np.sqrt((n1 * n1).sum())
            if (n0 * n1).sum() < .55 * l0 * l1: return -1., a, z
            long = max(((P[o1] - P[v]) ** 2).sum(), ((P[o2] - P[v]) ** 2).sum(), ((P[o1] - P[o2]) ** 2).sum())
            if l1 < .06 * long and l1 < l0: return -1., a, z
        s = 0.
        for i in range(len(a)):
            x = X[z[i]]; w = a[i]; t = c0[w]
            for p in range(d):
                t += 2 * b[w, p] * x[p]; q = 0.
                for r in range(d): q += A[w, p, r] * x[r]
                t += q * x[p]
            s += t
        return max(s, 0.) + 1e-9 * ((P[u] - P[v]) ** 2).sum(), a, z
    heap = [(0., 0, 0, 0, 0)]; heap.pop()
    def push(u):
        done = set(); done.add(-1)
        for c in corners(u):
            for m in range(3):
                o = F[c // 3, m]
                if o != u and o not in done:
                    done.add(o)
                    for s, t in ((u, o), (o, u)):
                        e, _, _ = price(s, t)
                        if e >= 0: heapq.heappush(heap, (e, s, t, ver[s], ver[t]))
    for v in range(nv): push(v)
    n = nf; last = 0.
    while n > want and heap:
        e, u, v, i, j = heapq.heappop(heap)
        if ver[u] != i or ver[v] != j or head[u] < 0: continue
        e, a, z = price(u, v)
        if e < 0: continue
        last = e
        for i in range(len(a)):
            A[z[i]] += A[a[i]]; b[z[i]] += b[a[i]]; c0[z[i]] += c0[a[i]]
        for c in corners(u):
            f, k = c // 3, c % 3
            if F[f, 0] == v or F[f, 1] == v or F[f, 2] == v: live[f] = False; n -= 1; continue
            for i in range(len(a)):
                if a[i] == W[f, k]: W[f, k] = z[i]; break
            F[f, k] = v
        nxt[tail[v]] = head[u]; tail[v] = tail[u]; head[u] = -1; ver[u] += 1; ver[v] += 1; push(v)
    return F[live], W[live], np.where(live)[0], last

def slim(P, F, N, U, B, want, size, uvm, side, lock, nw=.03):
    q, inv = np.unique(P.round(6), axis=0, return_inverse=True); inv = inv.ravel(); first = np.zeros(len(q), int); first[inv] = np.arange(len(P)); G = inv[F]; ok = (G[:, 0] != G[:, 1]) & (G[:, 1] != G[:, 2]) & (G[:, 0] != G[:, 2]); F, G, N, U, side = F[ok], G[ok], N[ok], U[ok], side[ok]
    cn, cu = N.reshape(-1, 3).astype(float), U.reshape(-1, 2).astype(float); w, rep = wedges(G, cn, cu, side, len(q)); src = F.ravel()[rep]
    X = np.c_[P[src] - P.mean(0), cu[rep] * uvm, cn[rep] * size * nw, (B[src] @ np.random.default_rng(1).normal(size=(B.shape[1], 3))) * size * .03]
    lk = lock[first].copy(); comp = csgraph.connected_components(sp.coo_matrix((np.ones(len(G) * 3), (G.ravel(), np.roll(G, -1, 1).ravel())), shape=(len(q),) * 2), directed=False)[1]
    for k in range(3):      # 每一块最外面的点留着，外框不变：烘草木时按外框认哪块是叶子
        o = np.lexsort((q[:, k], comp)); e = np.r_[True, comp[o][1:] != comp[o][:-1]]; lk[o[e]] = True; lk[o[np.r_[e[1:], True]]] = True
    X = np.ascontiguousarray(X); f, wf, keep, last = run(np.ascontiguousarray(q.astype(float)), G.astype(np.int64), w.reshape(-1, 3), X, lk, want)
    return first[f], cn[rep][wf], cu[rep][wf], side[keep], last

def one(ID, FACES, INK):
    z = dict(np.load(H / f'mesh-full/{ID}.npz', allow_pickle=True)); world = json.load(open(W / 'world.json', encoding='utf8')); E = next(e for e in world['elements'] if e['id'] == ID); actor = E['kind'] == 'actor'
    mpp = E['paintCamera']['orthoHeight'] / 1200; P, F, B = z['P'].astype(float), z['F'].astype(int), z['B'].astype(float); size = np.ptp(P, 0).max(); names = [str(n) for n in z['bones']]
    hide = [i for i, n in enumerate(names) if n.startswith('cr') and n != 'crN' or n.startswith('lid')]; lk = lambda b: b[:, hide].sum(1) > .5 if hide else np.zeros(len(b), bool)
    F, N, U, _, e1 = slim(P, F, z['N'], z['U'], B, FACES, size, np.array([1600, 1200]) * mpp * 2, np.zeros(len(F), int), lk(B))
    iP, iF, iB = z['iP'].astype(float), z['iF'].astype(int), z['iB'].astype(float); iN, iU = z['iN'].astype(float), z['iU'].astype(float)
    if INK: iF, cN, cU, _, e2 = slim(iP, iF, iN[iF], iU[iF], iB, INK, size, np.array([0, 0]), np.zeros(len(iF), int), lk(iB), .02)
    else:      # 描边外壳直接用收好的表面往外挪一层，两层一模一样，描边才粗细均匀
        _, c = csgraph.connected_components(sp.coo_matrix((np.ones(len(iF) * 3), (iF.ravel(), np.roll(iF, -1, 1).ravel())), shape=(len(iP),) * 2), directed=False)
        tick = (np.bincount(c[iF[:, 0]], minlength=c.max() + 1)[c[iF[:, 0]]] <= 12) | lk(iB)[iF].all(1); hull = np.unique(iF[~tick]); G = F[~lk(B)[F].all(1)]
        q, w = np.unique(P.round(5), axis=0, return_inverse=True); w = w.ravel(); n = np.zeros((len(q), 3)); e = [P[G[:, (k + 1) % 3]] - P[G[:, k]] for k in range(3)]
        for k in range(3): a, b = R.unit(e[k]), R.unit(-e[k - 1]); np.add.at(n, w[G[:, k]], np.cross(e[k], -e[k - 1]) / np.linalg.norm(np.cross(e[k], -e[k - 1]), axis=1, keepdims=True).clip(1e-12) * np.arccos((a * b).sum(1).clip(-1, 1))[:, None])
        n = R.unit(n)[w]; th = iU[hull][cKDTree(iP[hull]).query(P)[1], 0]; o = len(P); P2 = P + n * (th + size * .0018)[:, None]
        iF2 = np.r_[G[:, ::-1], iF[tick] + o]; cN = np.r_[-n, iN][iF2]; cU = np.r_[np.c_[th, 0 * th], iU][iF2]; iP, iB, iF = np.r_[P2, iP], np.r_[B, iB], iF2
    def pack(P, F, N, U, B): c = np.c_[F.ravel(), (N.reshape(-1, 3) * 300).round(), (U.reshape(-1, 2) * 1e5).round()]; _, i, j = np.unique(c, axis=0, return_index=True, return_inverse=True); return P[F.ravel()[i]], N.reshape(-1, 3)[i], U.reshape(-1, 2)[i], j.reshape(-1, 3), B[F.ravel()[i]]
    use, j = np.unique(F, return_inverse=True); xP, xN, xU, xI, xB = pack(iP, iF, cN, cU, iB)
    np.savez_compressed(H / f'mesh/{ID}.npz', P=P[use], F=j.reshape(-1, 3), N=N, U=U, B=B[use], iP=xP, iF=xI, iN=xN, iU=xU, iB=xB, bones=z['bones'], shift=z['shift'])
    name = f'actor_{ID}.glb' if actor else 'scene.glb'; g = R.Glb(OUT / name); nd = next(n for n in g.j['nodes'] if n.get('name') == f'el_{ID}')
    for p in g.j['meshes'][nd['mesh']]['primitives']:
        ink = g.j['materials'][p['material']]['name'] == 'ink'; a, n, u, i, w = (xP, xN, xU, xI, xB) if ink else pack(P, F, N, U, B)
        p['attributes'] = dict(POSITION=g.put(a.astype('<f4'), 'VEC3', 34962), NORMAL=g.put(n.astype('<f4'), 'VEC3', 34962), TEXCOORD_0=g.put(u.astype('<f4'), 'VEC2', 34962)); p['indices'] = g.put(i.astype('<u4').reshape(-1, 1), 'SCALAR', 34963)
        if actor: k = np.argsort(-w, 1)[:, :4]; v = np.take_along_axis(w, k, 1); p['attributes'].update(JOINTS_0=g.put(k.astype(np.uint8), 'VEC4', 34962), WEIGHTS_0=g.put((v / v.sum(1, keepdims=True)).astype('<f4'), 'VEC4', 34962))
    g.save(OUT / name); print(ID, '涂色面', len(z['F']), '变', len(F), '描边面', len(z['iF']), '变', len(xI), '点', len(z['P']), '变', len(use), flush=True)

if __name__ == '__main__':
    a = sys.argv[1:]
    for k in range(0, len(a), 3): one(a[k], int(a[k + 1]), int(a[k + 2]))
