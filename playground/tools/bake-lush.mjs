// 给实景（会长的草、花、叶子，水和云）算好草、小花、树叶长在哪，水面离岸多远：node tools/bake-lush.mjs [世界]
// 读 content/worlds/<世界>/lush.src.json 和 public/worlds/<目录>/scene.glb（和 App 里的 scene.usdz 是同一份模型），
// 写出 lush.json、lush.bin、lush-form.bin（木纹石纹、磨圆的日月星、软云）、lush-demo.json，存到 content/worlds/<世界>/（build-world.py 打包时会带上），并直接放进 App 的内容包。
// 模型挪了位置以后要重算。怎么撒和样张 lush.js 一样；随机数的种子固定，每次算出来都一样。
import { spawnSync } from 'node:child_process'
import fs from 'node:fs'
import path from 'node:path'
import { fileURLToPath } from 'node:url'
import * as THREE from 'three'
import { Rng } from '../src/rules.js'
import * as form from './lush-form.mjs'

const APP = path.dirname(path.dirname(fileURLToPath(import.meta.url))), ROOT = path.dirname(APP)
const world = process.argv[2] ?? 'forest', dir = process.argv[3] ?? `${world}-v4_1`
const HOME = path.join(ROOT, 'content/worlds', world), PACK = path.join(ROOT, 'ios/ColorWorld/Resources/worlds', world), SOURCE = path.join(APP, 'public/worlds', dir)
const S = { short: { on: [], wide: 0, tall: 1 }, round: [], soft: [], water: [], clear: [], ...JSON.parse(fs.readFileSync(path.join(HOME, 'lush.src.json'), 'utf8')) }
S.land ??= [...S.grass.on, 'sand', 'path'] // 哪些算地面：水比它们低一点的地方是水底，不画水
for (const [id, kind] of Object.entries(S.made ?? {})) if (!(kind in form.KIND)) throw new Error(`made 里 ${id} 写的 ${kind} 不认识，只能是 ${Object.keys(form.KIND).join('、')}`)
const usual = new Rng(S.seed), rng = usual
const SIZE = 15, CELL = 4.5 // 岛的范围（米，中心在原点）；草一块多大，看不见的整块不画

/** 图片的原始像素。 */
function pixels(file, format, bytes) {
  const p = spawnSync('ffmpeg', ['-loglevel', 'error', '-i', file, '-f', 'rawvideo', '-pix_fmt', format, '-'], { maxBuffer: 1e9 })
  if (p.status || p.stdout.length % bytes) throw new Error(`读不出 ${file}：${p.stderr}`)
  return p.stdout
}

// ---- 模型：每个元素可涂的那部分，换算成世界坐标 ----
function readModel(file) {
  const b = fs.readFileSync(file), n = b.readUInt32LE(12), j = JSON.parse(b.subarray(20, 20 + n)), bin = b.subarray(28 + n)
  const read = i => {
    const a = j.accessors[i], v = j.bufferViews[a.bufferView], w = { SCALAR: 1, VEC2: 2, VEC3: 3, VEC4: 4 }[a.type], T = { 5126: Float32Array, 5125: Uint32Array, 5123: Uint16Array, 5121: Uint8Array }[a.componentType]
    const step = v.byteStride ?? w * T.BYTES_PER_ELEMENT, from = (v.byteOffset ?? 0) + (a.byteOffset ?? 0), out = new T(a.count * w)
    for (let k = 0; k < a.count; k++) out.set(new T(bin.buffer.slice(bin.byteOffset + from + k * step, bin.byteOffset + from + k * step + w * T.BYTES_PER_ELEMENT)), k * w)
    return a.normalized ? Float32Array.from(out, x => x / (T === Uint16Array ? 65535 : 255)) : out
  }
  const things = {}, inks = {}
  const visit = (i, parent) => {
    const o = j.nodes[i], m = new THREE.Matrix4()
    if (o.matrix) m.fromArray(o.matrix); else m.compose(new THREE.Vector3(...(o.translation ?? [0, 0, 0])), new THREE.Quaternion(...(o.rotation ?? [0, 0, 0, 1])), new THREE.Vector3(...(o.scale ?? [1, 1, 1])))
    m.premultiply(parent)
    if (o.mesh !== undefined) for (const p of j.meshes[o.mesh].primitives) {
      const name = j.materials[p.material].name.replace(/\.\d+$/, '')
      if (!name.startsWith('paint_') && !['ink', S.sea].includes(name)) continue // 地上的影子、宝石、灯：不涂也不长东西
      const id = name === 'ink' ? o.name?.replace(/^el_/, '') ?? '' : name.replace(/^paint_/, ''), to = name === 'ink' ? inks : things, q = { P: read(p.attributes.POSITION).slice(), N: read(p.attributes.NORMAL).slice(), uv: read(p.attributes.TEXCOORD_0), I: read(p.indices) }, v = new THREE.Vector3(), turn = new THREE.Matrix3().getNormalMatrix(m)
      for (let k = 0; k < q.P.length; k += 3) {
        v.fromArray(q.P, k).applyMatrix4(m).toArray(q.P, k)
        v.fromArray(q.N, k).applyMatrix3(turn).normalize().toArray(q.N, k)
      }
      if (to[id]) throw new Error(`${id} 有两块网格`)
      to[id] = q
    }
    for (const c of o.children ?? []) visit(c, m)
  }
  for (const i of j.scenes[j.scene ?? 0].nodes) visit(i, new THREE.Matrix4())
  return { things, inks }
}
const { things, inks } = readModel(path.join(SOURCE, 'scene.glb'))
const need = id => things[id] ?? (() => { throw new Error(`模型里没有 ${id}`) })()

// ---- 从正上方看的地面：哪里不能种 ----
const N = 1536
/** 把一块网格的三角形画到格子上，touch(格子, 高度)。grow：边上多画几格。 */
function raster(q, n, grow, touch, skip = () => false) {
  const at = v => (v / SIZE + 0.5) * n
  for (let f = 0; f < q.I.length; f += 3) {
    const [a, b, c] = [0, 1, 2].map(k => { const i = q.I[f + k] * 3; return [at(q.P[i]), q.P[i + 1], at(q.P[i + 2])] })
    if (skip(a[1], b[1], c[1])) continue
    const area = (b[0] - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (b[2] - a[2])
    const long = Math.max(Math.hypot(b[0] - a[0], b[2] - a[2]), Math.hypot(c[0] - b[0], c[2] - b[2]), Math.hypot(a[0] - c[0], a[2] - c[2]), 1e-6), slack = (grow + 0.5) * long / Math.max(Math.abs(area), 1e-6)
    const [x0, x1] = [Math.min(a[0], b[0], c[0]), Math.max(a[0], b[0], c[0])], [z0, z1] = [Math.min(a[2], b[2], c[2]), Math.max(a[2], b[2], c[2])]
    for (let z = Math.max(0, Math.floor(z0 - grow)); z <= Math.min(n - 1, Math.ceil(z1 + grow)); z++) for (let x = Math.max(0, Math.floor(x0 - grow)); x <= Math.min(n - 1, Math.ceil(x1 + grow)); x++) {
      const px = Math.min(Math.max(x + 0.5, x0 - grow), x1 + grow), pz = Math.min(Math.max(z + 0.5, z0 - grow), z1 + grow)
      if (Math.abs(px - x - 0.5) > 0.5 || Math.abs(pz - z - 0.5) > 0.5) continue
      let u, v
      if (Math.abs(area) < 1e-6) { u = v = 1 / 3 } else {
        u = ((px - a[0]) * (c[2] - a[2]) - (c[0] - a[0]) * (pz - a[2])) / area
        v = ((b[0] - a[0]) * (pz - a[2]) - (px - a[0]) * (b[2] - a[2])) / area
        const edge = Math.min(slack, grow ? 2 : slack)
        if (u < -edge || v < -edge || u + v > 1 + edge) continue
        u = Math.min(Math.max(u, 0), 1); v = Math.min(Math.max(v, 0), 1 - u)
      }
      touch(z * n + x, a[1] + (b[1] - a[1]) * u + (c[1] - a[1]) * v)
    }
  }
}
const grasses = S.grass.on, taken = new Uint8Array(N * N)
const cell = v => Math.min(Math.max(Math.floor((v / SIZE + 0.5) * N), 0), N - 1), spot = (x, z) => cell(z) * N + cell(x)

// 样张算好的地面光照图 soft.png（1024 见方，盖住 15 米），只要上半张：红是看得到多少天，绿是晒到多少太阳，蓝是地面多高（-3 到 3 米）。
// 石头、房子、荷叶边上的柔影都在里面，App 也直接用它（lush-ground.png）
const G = 1024, ground = pixels(path.join(SOURCE, 'soft.png'), 'rgb24', 3).subarray(0, G * G * 3)
const under = (x, z) => {
  const [i, k] = [x, z].map(v => Math.min(Math.max(Math.floor((v / SIZE + 0.5) * G), 0), G - 1)), o = (k * G + i) * 3
  return { open: ground[o] / 255, y: ground[o + 2] / 255 * 6 - 3 }
}
if (S.snug) { // 只让开贴着地面的那一圈：屋檐底下、埋在土里的那一截上面照样长草
  for (const id of S.clear) {
    const wall = new Uint8Array(N * N)
    raster(need(id), N, N / SIZE * 0.025, (i, y) => { const high = y - under((i % N + 0.5) / N * SIZE - SIZE / 2, (Math.floor(i / N) + 0.5) / N * SIZE - SIZE / 2).y; if (high > -0.02 && high < 0.6) wall[i] = 1 })
    // 从外面走得到的地方才算露着；墙围起来的里面不用种
    const out = new Uint8Array(N * N), todo = [0]
    out[0] = 1
    while (todo.length) {
      const i = todo.pop(), x = i % N
      for (const k of [x > 0 ? i - 1 : -1, x < N - 1 ? i + 1 : -1, i - N, i + N]) if (k >= 0 && k < N * N && !out[k] && !wall[k]) { out[k] = 1; todo.push(k) }
    }
    for (let i = 0; i < N * N; i++) if (!out[i]) taken[i] = 1
  }
} else for (const id of S.clear) raster(need(id), N, N / SIZE * 0.025, i => { taken[i] = 1 })

// ---- 撒 ----
/** 在一块网格上均匀撒点。 */
function scatter(q, each, keep, faces) {
  const out = [], a = new THREE.Vector3(), b = new THREE.Vector3(), c = new THREE.Vector3()
  for (let f = 0; f < q.I.length; f += 3) {
    if (faces && !faces.has(f)) continue
    const i = [q.I[f], q.I[f + 1], q.I[f + 2]]
    a.fromArray(q.P, i[0] * 3); b.fromArray(q.P, i[1] * 3); c.fromArray(q.P, i[2] * 3)
    let owed = b.clone().sub(a).cross(c.clone().sub(a)).length() / 2 * each
    for (; owed > 0; owed--) {
      if (owed < 1 && rng.next() > owed) break
      let u = rng.next(), v = rng.next()
      if (u + v > 1) { u = 1 - u; v = 1 - v }
      const w = [1 - u - v, u, v], mix = (t, k, size) => i.reduce((s, x, m) => s + t[x * size + k] * w[m], 0)
      const s = { p: [0, 1, 2].map(k => mix(q.P, k, 3)), n: new THREE.Vector3(...[0, 1, 2].map(k => mix(q.N, k, 3))).normalize().toArray(), uv: [mix(q.uv, 0, 2), mix(q.uv, 1, 2)] }
      if (keep(s)) out.push(s)
    }
  }
  return out
}
/** 每个元素分成几块、哪几块长叶子。 */
const parts = Object.fromEntries(Object.entries(things).map(([id, q]) => { const list = form.pieces(q); return [id, { list, leaves: form.leafy(id, list, S.like) }] }))
const wide = (x, z) => Math.sin(x * 1.7 + 1) * Math.cos(z * 1.3 + 2) * 0.5 + Math.sin(x * 0.7 - z * 0.9) * 0.5 // 高高低低、成片成片
const near = (s, r) => [[0, 0], [r, 0], [-r, 0], [0, r], [0, -r]].map(([x, z]) => spot(s.p[0] + x, s.p[2] + z))
const clear = s => {
  if (s.n[1] < 0.3) return false
  if (taken[spot(s.p[0], s.p[2])]) return false
  // 地面图上的高度对得上，才是露在外面的草地（石头、房子底下对不上）；桥底下、树底下只要不太暗就种
  const slope = Math.sqrt(1 - s.n[1] ** 2) / s.n[1], around = [[0, 0], [0.07, 0], [-0.07, 0], [0, 0.07], [0, -0.07]].map(([x, z]) => under(s.p[0] + x, s.p[2] + z))
  return around.every(q => Math.abs(q.y - s.p[1]) < 0.045 + slope * 0.14) && around.filter(q => q.open > 0.16).length >= 3
}

const patches = [], records = []
/** 存一批。先打乱：慢的机器只取前面几成，还是匀的。 */
function store(kind, paper, follow, list, rng = usual) {
  if (!list.length) return
  const order = list.map(s => [rng.next(), s]).sort((a, b) => a[0] - b[0]).map(o => o[1])
  patches.push({ kind, paper, ...(follow && { follow }), first: records.length, count: order.length })
  for (const s of order) records.push(s)
}
// 落叶埋在草里看不见：落叶底下和边上一圈的草矮一点，不是不长
const short = new Uint8Array(N * N)
for (const id of S.short.on) raster(need(id), N, N / SIZE * S.short.wide, i => { short[i] = 1 })
const isOpen = (x, z) => !taken[spot(x, z)], isEdge = s => form.isEdge(s, (x, z) => under(x, z).y, isOpen)
const buds = [], turf = []
for (const id of grasses) {
  for (const s of scatter(need(id), S.grass.each, s => clear(s) || ((s.hang = isEdge(s)) && rng.next() < S.grass.edge))) {
    s.size = S.grass.tall[0] + (S.grass.tall[1] - S.grass.tall[0]) * (Math.max(0, wide(s.p[0], s.p[2])) * 0.65 + rng.next() * 0.35)
    if (short[spot(s.p[0], s.p[2])]) s.size *= S.short.tall
    s.seed = rng.next()
    s.extra = s.hang ? 1 : 0
    turf.push({ id, s })
  }
  const patch = (x, z) => Math.sin(x * 2.3 + 0.7) * Math.sin(z * 2.1 + x * 0.8) + 0.35 * Math.sin(x * 6.1) * Math.cos(z * 5.3)
  buds.push(...scatter(need(id), S.bloom.each, s => clear(s) && near(s, 0.12).every(i => !taken[i]) && patch(s.p[0], s.p[2]) > 0.42 - rng.next() * 0.3))
}
{ // 小花：颜色从孩子涂的花上取，涂好了哪丛花，那种颜色的就开
  const kinds = S.bloom.like, heap = Object.fromEntries(kinds.map(k => [k, []]))
  for (const s of buds) heap[kinds[Math.floor((Math.sin(s.p[0] * 0.9 + 4) * Math.cos(s.p[2] * 0.8) * 0.5 + 0.5) * kinds.length + rng.next() * 0.9) % kinds.length]].push(s)
  for (const [id, list] of Object.entries(heap)) {
    const q = need(id), ys = q.P.filter((_, k) => k % 3 === 1), low = Math.min(...ys), top = Math.max(...ys), tops = [...ys.keys()].filter(i => ys[i] > low + (top - low) * 0.72)
    for (const s of list) { const i = tops[Math.floor(rng.next() * tops.length)]; s.uv = [q.uv[i * 2], q.uv[i * 2 + 1]]; s.size = 0.1 + rng.next() * 0.13; s.seed = rng.next() }
    store('bloom', id, null, list)
  }
}
for (const id of S.leaf.on) {
  const all = []
  for (const { piece, each, size, frond } of parts[id].leaves) {
    const list = scatter(need(id), S.leaf.each * each, () => true, new Set(piece.faces)), mid = [0, 1, 2].map(k => list.reduce((sum, s) => sum + s.p[k], 0) / list.length)
    for (const s of list) {
      s.size = (S.leaf.size[0] + (S.leaf.size[1] - S.leaf.size[0]) * rng.next()) * size
      s.seed = rng.next()
      s.extra = frond ? 1 + Math.round(form.frondTurn(s, mid) * 254) : 0
    }
    all.push(...list)
  }
  store('leaf', id, id, all)
}
{ // 三角形有上限：别的都种好了，剩下多少给草。超了就把整片草均匀变稀一点，哪里都不会秃
  const count = { grass: 15, bloom: 22, leaf: 2 }, also = S.grass.also ?? []
  const left = S.limit / count.grass - patches.reduce((n, p) => n + p.count * count[p.kind] / count.grass, 0) - also.reduce((n, a) => n + a.count, 0), keep = Math.min(1, left / turf.length), cells = new Map()
  console.log(`草 ${turf.length} 丛（岛边 ${turf.filter(t => t.s.hang).length}），留 ${(keep * 100).toFixed(1)}%`)
  for (const { id, s } of turf) {
    if (rng.next() > keep) continue
    const k = `${id},${Math.round(s.p[0] / CELL)},${Math.round(s.p[2] / CELL)}`
    if (!cells.has(k)) cells.set(k, { id, list: [] })
    cells.get(k).list.push(s)
  }
  // 一块画一次，块数有上限：最小的并到同一片草地上离它最近的那一块里
  const mid = c => [0, 2].map(k => c.list.reduce((n, t) => n + t.p[k], 0) / c.list.length), all = [...cells.values()]
  while (patches.length + all.length + also.length > S.patches) {
    all.sort((x, y) => x.list.length - y.list.length)
    const k = all.findIndex(c => all.some(d => d !== c && d.id === c.id)), one = all.splice(k, 1)[0], from = mid(one)
    const to = all.filter(c => c.id === one.id).sort((x, y) => Math.hypot(...mid(x).map((v, i) => v - from[i])) - Math.hypot(...mid(y).map((v, i) => v - from[i])))[0]
    to.list.push(...one.list)
  }
  for (const { id, list } of all) store('grass', id, null, list)
}

// 单独补几丛：盖住岸边露出来的硬边。用另一串随机数，别处的草不会跟着变
for (const { on, from, to, count, mid } of S.grass.also ?? []) { // mid：水中间在哪，往反方向挪
  const dice = new Rng(S.seed + 1), q = need(on), list = []
  for (let k = 0; k < count; k++) {
    const u = (k + 0.5) / count, x = from[0] + (to[0] - from[0]) * u + (dice.next() - 0.5) * 0.05, z = from[1] + (to[1] - from[1]) * u + (dice.next() - 0.5) * 0.05
    // 从上往下看，这一点落在哪个三角形上；落到岸壁下面去了，就往岛外挪一点再看
    let best = null
    for (let move = 0; move < 0.2 && !best; move += 0.01) {
      const away = Math.hypot(x - mid[0], z - mid[1]), X = x + (x - mid[0]) / away * move, Z = z + (z - mid[1]) / away * move
      for (let f = 0; f < q.I.length; f += 3) {
        const i = [q.I[f], q.I[f + 1], q.I[f + 2]], [a, b, c] = i.map(v => [q.P[v * 3], q.P[v * 3 + 2]]), d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if (Math.abs(d) < 1e-9) continue
        const s = ((b[1] - c[1]) * (X - c[0]) + (c[0] - b[0]) * (Z - c[1])) / d, t = ((c[1] - a[1]) * (X - c[0]) + (a[0] - c[0]) * (Z - c[1])) / d, w = [s, t, 1 - s - t]
        if (Math.min(...w) < 0) continue
        const mix = (v, m, size) => i.reduce((sum, p, n) => sum + v[p * size + m] * w[n], 0), y = mix(q.P, 1, 3)
        if (y > -0.1 && (!best || y > best.p[1])) best = { p: [X, y, Z], n: [0, 1, 0], uv: [mix(q.uv, 0, 2), mix(q.uv, 1, 2)] }
      }
    }
    if (best) list.push({ ...best, size: 0.11 + dice.next() * 0.06, seed: dice.next() })
  }
  console.log('补的草', on, list.length, '最低', Math.min(...list.map(s => s.p[1])).toFixed(2))
  store('grass', on, null, list, dice)
}

// ---- 水面离岸多远：0.5 在岸边，1 在水中间 ----
const M = 512, water = new Float32Array(M * M).fill(-99), land = new Float32Array(M * M).fill(-99)
for (const id of S.water) raster(need(id), M, 0.5, (i, y) => { water[i] = Math.max(water[i], y) }, (a, b, c) => Math.max(a, b, c) - Math.min(a, b, c) > 0.2) // 从岛边流下去的那一段不算
for (const id of S.land) if (things[id]) raster(things[id], M, 0, (i, y) => { land[i] = Math.max(land[i], y) })
const r = Math.round(S.shore / SIZE * M)
let shore = Float32Array.from(water, (y, i) => y > -90 && !(land[i] - y > 0.03 && land[i] - y < 0.3) ? 255 : 0)
for (const [step, line] of [[1, M], [M, 1], [1, M], [M, 1]]) { // 横竖各抹两遍
  const to = new Float32Array(M * M)
  for (let k = 0; k < M; k++) for (let i = r, sum = 0; i < M - r; i++) {
    if (i === r) for (let q = 0; q <= 2 * r; q++) sum += shore[k * line + q * step]
    else sum += shore[k * line + (i + r) * step] - shore[k * line + (i - r - 1) * step]
    to[k * line + i * step] = sum / (2 * r + 1)
  }
  shore = to
}

// ---- 存 ----
// lush.bin：先是 M×M 个字节的岸边图，然后每份 16 字节：x y z u v 各 2 字节（0~65535）、extra（1 字节：草 1 是长在岛边往外垂的；香蕉叶 1~255 是朝哪边长，0 是普通叶子）、seed（1 字节）、size（1 字节，÷ 255 × 0.3 米）、朝向（3 个有符号字节）
const bin = Buffer.alloc(M * M + records.length * 16), unit = v => Math.min(Math.max(Math.round(v * 65535), 0), 65535)
Buffer.from(Uint8Array.from(shore, v => Math.round(v))).copy(bin)
records.forEach((s, i) => {
  const o = M * M + i * 16
  ;[...s.p.map(v => v / 16 + 0.5), ...s.uv, s.seed].forEach((v, k) => bin.writeUInt16LE(unit(v), o + k * 2))
  bin.writeUInt8(s.extra ?? 0, o + 10) // App 只用随机数的高 8 位，低 8 位空着
  bin.writeUInt8(Math.min(255, Math.max(1, Math.round(s.size / 0.3 * 255))), o + 12)
  s.n.forEach((v, k) => bin.writeInt8(Math.round(v * 127), o + 13 + k))
})
// lush-form.bin：木纹石纹的坐标，和磨圆的日月星、软云的网格。App 按位置把坐标对回 scene.usdz 里的点（见 LushForm.swift）
// skins：每份 20 字节：x y z（各 2 字节，同上）、种类（1 字节）、空 1 字节、坐标（3 个小数）
// nets：先是点，每个 24 字节：x y z（3 个小数）、朝向（3 个有符号字节）、空 1 字节、u v（2 个小数，v 从下往上，和 scene.usdz 一样；描边是外扩多少米）；再是下标（各 4 字节），先画面再描边
const chunks = [], skins = {}, nets = {}
let size = 0
const put = b => { chunks.push(b); size += b.length }
const saveSkin = (id, map) => {
  const known = new Map()
  for (const v of map.values()) known.set(v.p.map(x => unit(x / 16 + 0.5)).join(), v)
  const b = Buffer.alloc(known.size * 20)
  ;[...known.values()].forEach((v, i) => { v.p.forEach((x, k) => b.writeUInt16LE(unit(x / 16 + 0.5), i * 20 + k * 2)); b.writeUInt8(v.kind, i * 20 + 6); v.q.forEach((x, k) => b.writeFloatLE(x, i * 20 + 8 + k * 4)) })
  skins[id] = { first: size, count: known.size }
  put(b)
}
const saveNet = (name, paint, ink) => {
  const all = ink ? [paint, ink] : [paint], points = all.reduce((n, q) => n + q.P.length / 3, 0), b = Buffer.alloc(points * 24 + all.reduce((n, q) => n + q.I.length, 0) * 4)
  let o = 0
  for (const q of all) for (let i = 0; i < q.P.length / 3; i++, o += 24) {
    for (let k = 0; k < 3; k++) { b.writeFloatLE(q.P[i * 3 + k], o + k * 4); b.writeInt8(Math.round(q.N[i * 3 + k] * 127), o + 12 + k) }
    b.writeFloatLE(q.uv[i * 2], o + 16)
    b.writeFloatLE(q === ink ? 0 : 1 - q.uv[i * 2 + 1], o + 20)
  }
  for (const q of all) for (const i of q.I) { b.writeUInt32LE(i + (q === ink ? paint.P.length / 3 : 0), o); o += 4 }
  nets[name] = { first: size, points, corners: paint.I.length, inkCorners: ink?.I.length ?? 0 }
  put(b)
}
const nearest = (q, from) => { // 描边外壳的点跟着离它最近的画面上的点一起收
  const all = [...from.values()], out = new Map()
  for (let i = 0; i < q.P.length / 3; i++) {
    const p = [q.P[i * 3], q.P[i * 3 + 1], q.P[i * 3 + 2]]
    let best = all[0], far = Infinity
    for (const v of all) { const d = (v.p[0] - p[0]) ** 2 + (v.p[1] - p[1]) ** 2 + (v.p[2] - p[2]) ** 2; if (d < far) { far = d; best = v } }
    out.set(i, { ...best, p })
  }
  return out
}
for (const [id, { list, leaves }] of Object.entries(parts)) {
  const name = id.replace(/\d+$/, ''), q = things[id]
  if (S.round.includes(name)) {
    const smooth = form.round(q, { ball: name === 'sun' }), widths = [...inks[id].uv].filter((_, k) => k % 2 === 0).map(Math.abs).filter(w => w > 1e-5).sort((a, b) => a - b)
    saveNet(id, smooth, form.shell(smooth, widths[widths.length >> 1]))
  } else if (S.soft.includes(name)) {
    const sink = form.sinks(q, list)
    saveSkin(id, new Map([...sink, ...[...nearest(inks[id], sink)].map(([i, v]) => [`ink${i}`, v])]))
    const fine = form.split(q)
    saveNet(`soft_${id}`, { ...fine, N: form.normals(fine) })
  } else if (id === S.sea) saveSkin(id, form.sinks(q, list, true))
  else { const map = form.skin(id, q, list, leaves, S); if (map.size) saveSkin(id, map) }
}
const formed = Buffer.concat(chunks)
const json = { version: 1, shorePixels: M, records: records.length, patches, ground: S.ground, water: S.water, sky: S.sky, sea: S.sea, grain: S.grain, walk: S.walk, soft: S.soft, skins, nets, demoViews: S.demoViews }

// 演示用的两套颜色：每块色块里取一个点，写明涂什么颜色。seed 和试玩版 ?seed=1&painted=1 一样
const COLORS = ['#ff3b30', '#ff9f0a', '#ffd60a', '#8fd14f', '#34c759', '#5ac8fa', '#0a84ff', '#a259e6', '#ff8fa3', '#ffd9b8', '#a2845e', '#ffb3ba', '#ffcba4', '#fff3a3', '#a8e6cf', '#c9b6f2', '#ff6fae', '#ff7f6b', '#40d0c2', '#1e7a3c', '#6b4226']
const pack = JSON.parse(fs.readFileSync(path.join(SOURCE, 'world.json'), 'utf8')), dice = new Rng(1 ^ 0x5eed), demo = { seed: {}, nice: {} }
for (const e of pack.elements) {
  if (e.blank === 'model') continue
  const W = 1600, d = pixels(path.join(SOURCE, 'paint', e.id, 'regions.png'), 'rgb24', 3), runs = new Map()
  for (let i = 0, from = 0; i < d.length / 3; i++) {
    const key = d.readUIntBE(i * 3, 3), end = (i + 1) % W === 0 || d.readUIntBE(i * 3 + 3, 3) !== key
    if (!end) continue
    if (key) { const q = runs.get(key) ?? { n: 0, long: 0 }; q.n += i - from + 1; if (i - from + 1 > q.long) { q.long = i - from + 1; q.at = [((from + i) / 2 % W + 0.5) / W, (Math.floor(i / W) + 0.5) / 1200] } runs.set(key, q) }
    from = i + 1
  }
  const list = [...runs.values()].sort((a, b) => b.n - a.n), set = S.demoColors[e.id] ?? S.demoColors[e.id.replace(/\d+$/, '')] ?? ['#ffcba4'], point = q => q.at.map(v => +v.toFixed(4))
  demo.seed[e.id] = list.map(q => ({ at: point(q), color: dice.pick(COLORS) }))
  demo.nice[e.id] = list.map((q, i) => ({ at: point(q), color: set[Math.min(i, set.length - 1)] }))
}
{
  const p = spawnSync('ffmpeg', ['-loglevel', 'error', '-y', '-f', 'rawvideo', '-pix_fmt', 'rgb24', '-s', `${G}x${G}`, '-i', '-', '-frames:v', '1', path.join(HOME, 'lush-ground.png')], { input: ground })
  if (p.status) throw new Error(`存不了地面图：${p.stderr}`)
}
for (const to of [HOME, PACK]) {
  fs.writeFileSync(path.join(to, 'lush.bin'), bin)
  fs.writeFileSync(path.join(to, 'lush-form.bin'), formed)
  fs.writeFileSync(path.join(to, 'lush.json'), JSON.stringify(json) + '\n')
  fs.writeFileSync(path.join(to, 'lush-demo.json'), JSON.stringify(demo) + '\n')
  if (to !== HOME) for (const f of ['lush-clouds.jpg', 'lush-ground.png']) fs.copyFileSync(path.join(HOME, f), path.join(to, f))
}
const total = k => patches.filter(p => p.kind === k).reduce((s, p) => s + p.count, 0)
console.log(world, `草 ${total('grass')} 丛，${patches.filter(p => p.kind === 'grass').length} 块；花 ${total('bloom')} 朵；叶子 ${total('leaf')} 片；${(bin.length / 1024).toFixed(0)} KB`)
console.log(`种下的三角形 ${total('grass') * 15 + total('bloom') * 22 + total('leaf') * 2}；磨圆和软云的三角形 ${Object.values(nets).reduce((n, q) => n + (q.corners + q.inkCorners) / 3, 0)}；lush-form.bin ${(formed.length / 1024).toFixed(0)} KB`)
