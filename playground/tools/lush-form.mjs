// 模型按块分开：哪几块长叶子、每一块是木头还是石头、岛边在哪、日月星怎么磨圆。
// 只有纯计算，bake-lush.mjs 和 test/lush-form.test.mjs 共用。
// 传进来的 q = { P, N, uv, I } 都已经换成世界坐标：y 朝上，单位米。App 的 scene.usdz 里点是 Z 朝上的，所以种类和纹路坐标在这里算好再给它。

export const KIND = { none: 0, wood: 1, stone: 2, leaf: 3, soil: 4, mountain: 5, open: 6, sink: 7 }
const base = id => id.replace(/\d+$/, '')
const TREES = new Set(['tree', 'apple', 'orange', 'banana'])
/** 按 id 查表：先找整个 id，再找去掉编号的（tower1 用 tower 的）。 */
export const pick = (table, id) => table?.[id] ?? table?.[base(id)]

const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]], dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2]
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]]
const unit = v => { const l = Math.hypot(...v); return l > 1e-9 ? v.map(x => x / l) : [0, 1, 0] }
const at = (q, i) => [q.P[i * 3], q.P[i * 3 + 1], q.P[i * 3 + 2]]

/** 位置一样（4 位小数）的点算同一个：返回每个点的编号和一共几个。 */
export function weld(q) {
  const known = new Map(), ids = new Uint32Array(q.P.length / 3)
  for (let i = 0; i < ids.length; i++) {
    const k = at(q, i).map(v => Math.round(v * 1e4)).join()
    if (!known.has(k)) known.set(k, known.size)
    ids[i] = known.get(k)
  }
  return { ids, count: known.size }
}

/** 连在一起的三角形算一块：faces 是每个三角形第一个下标的位置，area 面积，y 重心高，low、high 外框，corners 用到的点。 */
export function pieces(q) {
  const { ids, count } = weld(q), up = Uint32Array.from({ length: count }, (_, i) => i)
  const root = k => { while (up[k] !== k) k = up[k] = up[up[k]]; return k }
  for (let f = 0; f < q.I.length; f += 3) for (const k of [1, 2]) { const r = root(ids[q.I[f]]), s = root(ids[q.I[f + k]]); if (r !== s) up[s] = r }
  const all = new Map()
  for (let f = 0; f < q.I.length; f += 3) {
    const r = root(ids[q.I[f]])
    if (!all.has(r)) all.set(r, { faces: [], corners: new Set(), area: 0, y: 0, low: [Infinity, Infinity, Infinity], high: [-Infinity, -Infinity, -Infinity] })
    const g = all.get(r), [a, b, c] = [0, 1, 2].map(k => at(q, q.I[f + k])), area = Math.hypot(...cross(sub(b, a), sub(c, a))) / 2
    g.faces.push(f)
    g.area += area
    g.y += area * (a[1] + b[1] + c[1]) / 3
    for (const k of [0, 1, 2]) g.corners.add(q.I[f + k])
    for (const p of [a, b, c]) for (const k of [0, 1, 2]) { g.low[k] = Math.min(g.low[k], p[k]); g.high[k] = Math.max(g.high[k], p[k]) }
  }
  return [...all.values()].map(g => ({ ...g, y: g.area > 0 ? g.y / g.area : g.low[1], wide: g.high[0] - g.low[0], tall: g.high[1] - g.low[1], deep: g.high[2] - g.low[2] }))
}

/** 哪几块长叶子，长多密（each）、多大（size）；frond：像香蕉叶那样从中间往外长。
 *  like：这样东西照森林里的哪一样长，写在 lush.src.json 里，例如 {"tree_big": "tree"}；没写就看它自己的 id。 */
export function leafy(own, list, like) {
  const id = pick(like, own) ?? own
  const out = [], name = base(id), most = Math.max(...list.map(g => g.area))
  const low = Math.min(...list.map(g => g.low[1])), top = Math.max(...list.map(g => g.high[1]))
  for (const g of list) {
    const isBush = ['tree1', 'apple', 'cottage'].includes(id) && g.tall >= 0.3 && g.tall <= 0.6 && g.wide / g.tall >= 1.5 && g.wide / g.tall <= 2.2 && g.deep / g.tall >= 1.15 && g.deep / g.tall <= 1.7
    if (isBush) out.push({ piece: g, each: 1.5, size: 0.75 })
    else if (name === 'banana') { if (g.area === most) out.push({ piece: g, each: 1.3, size: 1, frond: true }) }
    else if (id === 'tree3') { if (g.area > most * 0.4) out.push({ piece: g, each: 1.6, size: 0.7 }) }      // 松树三层都长
    else if (TREES.has(name) && g.area > most * 0.4 && g.y > low + (top - low) * 0.375) out.push({ piece: g, each: 1, size: 1 })
  }
  return out
}

/** 一堆点最长、次长、最薄的三个方向，和沿着它们从哪到哪。 */
export function axes(points) {
  const n = points.length, mid = [0, 1, 2].map(k => points.reduce((s, p) => s + p[k], 0) / n)
  const m = [0, 1, 2].map(i => [0, 1, 2].map(j => points.reduce((s, p) => s + (p[i] - mid[i]) * (p[j] - mid[j]), 0) / n)), v = [[1, 0, 0], [0, 1, 0], [0, 0, 1]]
  for (let round = 0; round < 40; round++) for (const [a, b] of [[0, 1], [0, 2], [1, 2]]) { // 雅可比法：一次次转到斜的那几项都是 0
    if (Math.abs(m[a][b]) < 1e-14) continue
    const turn = 0.5 * Math.atan2(2 * m[a][b], m[b][b] - m[a][a]), c = Math.cos(turn), s = Math.sin(turn)
    for (let k = 0; k < 3; k++) { const x = m[k][a], y = m[k][b]; m[k][a] = c * x - s * y; m[k][b] = s * x + c * y }
    for (let k = 0; k < 3; k++) { const x = m[a][k], y = m[b][k]; m[a][k] = c * x - s * y; m[b][k] = s * x + c * y }
    for (let k = 0; k < 3; k++) { const x = v[k][a], y = v[k][b]; v[k][a] = c * x - s * y; v[k][b] = s * x + c * y }
  }
  const [long, wide, thin] = [0, 1, 2].sort((a, b) => m[b][b] - m[a][a]).map(k => [v[0][k], v[1][k], v[2][k]])
  if (long[1] < 0) for (let k = 0; k < 3; k++) long[k] = -long[k]
  const span = way => { const d = points.map(p => dot(sub(p, mid), way)); return [Math.min(...d), Math.max(...d)] }
  return { mid, long, wide, thin, along: span(long), across: span(wide), through: span(thin) }
}

/** 这一块是什么做的。made：lush.src.json 里直接写明的，例如 {"tower": "stone"}；like 见 leafy。 */
export function kindOf(own, g, q, isLeafy, { like, made } = {}) {
  const told = pick(made, own)
  if (told !== undefined) return isLeafy ? KIND.none : KIND[told]
  const id = pick(like, own) ?? own, name = base(id)
  if (name === 'sand') return KIND.soil
  if (name === 'mountain') return KIND.mountain
  if (name === 'stone') return KIND.stone
  if (name === 'bridge' || name === 'fence') return KIND.wood
  if (isLeafy) return KIND.none
  if (name === 'cottage') return g.wide < 1.2 && g.tall > 0.6 ? KIND.wood : KIND.none
  if (name === 'leaves') return KIND.leaf
  if (name === 'flower') return g.deep < 0.025 ? KIND.leaf : KIND.none
  const thick = () => { const a = axes([...g.corners].map(i => at(q, i))); return a.through[1] - a.through[0] }
  if (name === 'tuft') return thick() > 0.06 ? KIND.wood : KIND.leaf      // 香蒲的棒和杆是圆的
  if (TREES.has(name)) {
    if (g.tall > 0.35 && g.wide > 0.2 && g.low[1] < g.tall) return KIND.wood
    return thick() > 0.06 ? KIND.none : KIND.leaf
  }
  return KIND.none
}

/** 每个点的纹路坐标：Map(点 → { p, kind, q })。没有纹路的块不在里面。 */
export function skin(id, q, list, leaves, rules) {
  const out = new Map(), grown = new Set(leaves.map(l => l.piece))
  for (const g of list) {
    const kind = kindOf(id, g, q, grown.has(g), rules)
    if (!kind) continue
    const corners = [...g.corners], frame = kind === KIND.wood || kind === KIND.leaf ? axes(corners.map(i => at(q, i))) : null
    for (const i of corners) {
      const p = at(q, i)
      let spot = p
      if (frame) {
        const d = sub(p, frame.mid), l = dot(d, frame.long), w = dot(d, frame.wide), length = frame.along[1] - frame.along[0]
        spot = kind === KIND.wood ? [l + g.y * 7, w, dot(d, frame.thin)]
          : [(l - frame.along[0]) / Math.max(length, 1e-6), (w - frame.across[0]) / Math.max(frame.across[1] - frame.across[0], 1e-6) * 2 - 1, length]
      }
      out.set(i, { p, kind, q: spot })
    }
  }
  return out
}

/** 每一块往哪个点收成一点（硬云缩进软云里）：Map(点 → { p, kind, q: 收到哪 })。 */
export function sinks(q, list, isDome = false) {
  const out = new Map()
  for (const g of list) {
    const to = [0, 1, 2].map(k => (g.low[k] + g.high[k]) / 2)
    if (isDome) to[1] = g.low[1]      // 云海是没有底的半球，收到底面中间
    for (const i of g.corners) out.set(i, { p: at(q, i), kind: KIND.sink, q: to })
  }
  return out
}

/** 岛边：朝外，而且往外 0.35 米就低下去 0.8 米以上。isOpen：不在路和水上；heightAt：那里的地面多高。 */
export function isEdge(s, heightAt, isOpen) {
  const out = Math.hypot(s.n[0], s.n[2])
  if (out <= 0.25 || s.n[1] <= -0.7 || !isOpen(s.p[0], s.p[2])) return false
  return heightAt(s.p[0] + s.n[0] / out * 0.35, s.p[2] + s.n[2] / out * 0.35) < s.p[1] - 0.8
}

/** 香蕉叶朝哪边长：从正中间往外，存成绕着法线转了多少（0 到 1）。和 LushMath.h 的 lushLeafAlong 用同一组方向。 */
export function frondTurn(s, mid) {
  const n = unit(s.n), r = unit(cross(n, [0.13, 1, 0.07])), f = cross(r, n), away = sub(s.p, mid)
  const turn = Math.atan2(dot(away, f), dot(away, r)) / (2 * Math.PI)
  return turn < 0 ? turn + 1 : turn
}

/** 每个三角形分四个。 */
export function split(q) {
  const P = [...q.P], uv = [...q.uv], I = [], known = new Map()
  const middle = (a, b) => {
    const k = a < b ? a * 1e6 + b : b * 1e6 + a
    if (!known.has(k)) {
      known.set(k, P.length / 3)
      for (let i = 0; i < 3; i++) P.push((P[a * 3 + i] + P[b * 3 + i]) / 2)
      for (let i = 0; i < 2; i++) uv.push((uv[a * 2 + i] + uv[b * 2 + i]) / 2)
    }
    return known.get(k)
  }
  for (let f = 0; f < q.I.length; f += 3) {
    const [a, b, c] = [q.I[f], q.I[f + 1], q.I[f + 2]], x = middle(a, b), y = middle(b, c), z = middle(c, a)
    I.push(a, x, z, x, b, y, z, y, c, x, y, z)
  }
  return { P: Float32Array.from(P), uv: Float32Array.from(uv), I: Uint32Array.from(I) }
}

/** 重新算每个点朝哪：同一个位置的点朝向一样。like 是原来的网格，用来看哪面朝外。 */
export function normals(q) {
  const { ids, count } = weld(q), sum = new Float64Array(count * 3), N = new Float32Array(q.P.length)
  for (let f = 0; f < q.I.length; f += 3) {
    const [a, b, c] = [0, 1, 2].map(k => at(q, q.I[f + k])), n = cross(sub(b, a), sub(c, a))
    for (let k = 0; k < 3; k++) for (let i = 0; i < 3; i++) sum[ids[q.I[f + k]] * 3 + i] += n[i]
  }
  for (let i = 0; i < ids.length; i++) N.set(unit([0, 1, 2].map(k => sum[ids[i] * 3 + k])), i * 3)
  return N
}

/** 磨圆：分四个，再来回抹 8 轮（先收 0.5 再放 0.53，大小不缩）。ball：最大的那块直接放到它外框的椭球面上（太阳）。 */
export function round(q, { ball = false } = {}) {
  const fine = split(q), { ids, count } = weld(fine), near = Array.from({ length: count }, () => new Set())
  for (let f = 0; f < fine.I.length; f += 3) for (const [a, b] of [[0, 1], [1, 2], [2, 0]]) { const x = ids[fine.I[f + a]], y = ids[fine.I[f + b]]; if (x !== y) { near[x].add(y); near[y].add(x) } }
  let spots = new Float64Array(count * 3)
  ids.forEach((w, i) => { for (let k = 0; k < 3; k++) spots[w * 3 + k] = fine.P[i * 3 + k] })
  for (let step = 0; step < 16; step++) {
    const much = step % 2 ? -0.53 : 0.5, to = spots.slice()
    near.forEach((set, w) => { if (set.size) for (let k = 0; k < 3; k++) { let s = 0; for (const o of set) s += spots[o * 3 + k]; to[w * 3 + k] += much * (s / set.size - spots[w * 3 + k]) } })
    spots = to
  }
  const net = { P: new Float32Array(fine.P.length), uv: fine.uv, I: fine.I }
  ids.forEach((w, i) => { for (let k = 0; k < 3; k++) net.P[i * 3 + k] = spots[w * 3 + k] })
  if (ball) {
    const big = pieces({ ...fine }).sort((a, b) => b.area - a.area)[0], mid = [0, 1, 2].map(k => (big.low[k] + big.high[k]) / 2), half = [0, 1, 2].map(k => (big.high[k] - big.low[k]) / 2)
    for (const i of big.corners) {
      const d = unit([0, 1, 2].map(k => (net.P[i * 3 + k] - mid[k]) / half[k]))
      for (let k = 0; k < 3; k++) net.P[i * 3 + k] = mid[k] + d[k] * half[k]
    }
  }
  net.N = normals(net)
  return net
}

/** 跟着形状走的描边外壳：往外 width 米，朝里。和模型里原来的外壳一个做法，见 Toon.metal 的 inkGeometry。 */
export function shell(q, width) {
  const { ids, count } = weld(q), P = new Float32Array(count * 3), N = new Float32Array(count * 3), uv = new Float32Array(count * 2), I = []
  ids.forEach((w, i) => { for (let k = 0; k < 3; k++) { P[w * 3 + k] = q.P[i * 3 + k] + q.N[i * 3 + k] * width; N[w * 3 + k] = -q.N[i * 3 + k] } uv[w * 2] = width })
  for (let f = 0; f < q.I.length; f += 3) { const t = [ids[q.I[f]], ids[q.I[f + 2]], ids[q.I[f + 1]]]; if (new Set(t).size === 3) I.push(...t) }
  return { P, N, uv, I: Uint32Array.from(I) }
}
