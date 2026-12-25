// 第一个场景的分块、种类、岛边、磨圆、过渡：node --test test/lush-form.test.mjs，不用浏览器，也不用模型。
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { test } from 'node:test'
import { fileURLToPath } from 'node:url'
import { KIND, axes, frondTurn, isEdge, kindOf, leafy, normals, pieces, round, shell, sinks, skin, split } from '../tools/lush-form.mjs'

/** 一个盒子，中心在 mid，三边长 size。 */
function box([x, y, z], [w, h, d]) {
  const P = [], I = []
  for (const i of [-1, 1]) for (const j of [-1, 1]) for (const k of [-1, 1]) P.push(x + i * w / 2, y + j * h / 2, z + k * d / 2)
  for (const f of [[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]]) I.push(f[0], f[1], f[2], f[0], f[2], f[3])
  return { P, I }
}
function join(...all) {
  const P = [], I = []
  for (const q of all) { I.push(...q.I.map(i => i + P.length / 3)); P.push(...q.P) }
  const q = { P: Float32Array.from(P), I: Uint32Array.from(I), uv: new Float32Array(P.length / 3 * 2) }
  return { ...q, N: normals(q) }
}

test('不相连的算两块，面积和外框都对', () => {
  const list = pieces(join(box([0, 0, 0], [1, 1, 1]), box([5, 1, 0], [2, 1, 1])))
  assert.equal(list.length, 2)
  assert.ok(Math.abs(list[0].area - 6) < 1e-4 && Math.abs(list[1].area - 10) < 1e-4)
  assert.ok(Math.abs(list[1].y - 1) < 1e-4)
})

test('树冠长叶子，树干是木头', () => {
  const q = join(box([0, 1.5, 0], [1.6, 1.4, 1.6]), box([0, 0.4, 0], [0.3, 0.8, 0.3])), list = pieces(q), leaves = leafy('tree2', list)
  assert.deepEqual(leaves.map(l => l.piece), [list[0]])
  assert.equal(kindOf('tree2', list[0], q, true), KIND.none)
  assert.equal(kindOf('tree2', list[1], q, false), KIND.wood)
})

test('木纹顺着最长的方向', () => {
  const q = join(box([0, 0, 0], [0.1, 0.1, 2])), a = axes([...pieces(q)[0].corners].map(i => [0, 1, 2].map(k => q.P[i * 3 + k])))
  assert.ok(Math.abs(Math.abs(a.long[2]) - 1) < 1e-3)
  const marks = skin('fence', q, pieces(q), [])
  assert.equal(marks.size, 8)
  for (const m of marks.values()) assert.ok(m.kind === KIND.wood && Math.abs(m.q[0]) <= 8)
})

test('只有岛边朝外的地方才垂草，路和水上没有', () => {
  const heightAt = (x, z) => Math.hypot(x, z) < 5 ? 0 : -3, s = { p: [4.9, 0, 0], n: [0.8, 0.6, 0] }
  assert.equal(isEdge(s, heightAt, () => true), true)
  assert.equal(isEdge(s, heightAt, () => false), false)
  assert.equal(isEdge({ p: [2, 0, 0], n: [0.8, 0.6, 0] }, heightAt, () => true), false)
  assert.equal(isEdge({ p: [4.9, 0, 0], n: [0, 1, 0] }, heightAt, () => true), false)
})

test('香蕉叶朝外长：转多少都在 0 到 1', () => {
  const seen = new Set()
  for (let i = 0; i < 16; i++) {
    const a = i / 16 * 2 * Math.PI, turn = frondTurn({ p: [Math.cos(a), 0, Math.sin(a)], n: [0, 1, 0] }, [0, 0, 0])
    assert.ok(turn >= 0 && turn <= 1)
    seen.add(turn.toFixed(2))
  }
  assert.ok(seen.size >= 15)
})

test('磨圆：没有破洞，大小差不多，朝向都朝外', () => {
  // 真的模型面很密，先把盒子分细再磨
  const old = split(split(join(box([0, 0, 0], [1, 1, 1])))), net = round(old), list = pieces(net), g = list[0], edges = new Map()
  assert.equal(net.I.length, old.I.length * 4)
  assert.equal(list.length, 1)
  assert.ok(g.wide > 0.6 && g.wide < 1.1, `${g.wide}`)
  for (let i = 0; i < net.N.length; i += 3) assert.ok(net.N[i] * net.P[i] + net.N[i + 1] * net.P[i + 1] + net.N[i + 2] * net.P[i + 2] > 0)
  for (let f = 0; f < net.I.length; f += 3) for (const [a, b] of [[0, 1], [1, 2], [2, 0]]) { const k = [net.I[f + a], net.I[f + b]].sort((x, y) => x - y).join(); edges.set(k, (edges.get(k) ?? 0) + 1) }
  for (const n of edges.values()) assert.equal(n, 2)
  const ball = round(old, { ball: true })
  for (let i = 0; i < ball.P.length; i += 3) assert.ok(Math.abs(Math.hypot(...ball.P.subarray(i, i + 3)) - pieces(ball)[0].wide / 2) < 0.02, '太阳是圆的')
  const ink = shell(net, 0.02)
  for (let i = 0; i < ink.N.length; i += 3) assert.ok(ink.N[i] * ink.P[i] + ink.N[i + 1] * ink.P[i + 1] + ink.N[i + 2] * ink.P[i + 2] < 0, '外壳朝里')
})

test('硬云收到自己里面', () => {
  const q = join(box([0, 2, 0], [1, 1, 1])), list = pieces(q)
  for (const m of sinks(q, list).values()) assert.deepEqual(m.q.map(v => +v.toFixed(4)), [0, 2, 0])
  for (const m of sinks(q, list, true).values()) assert.equal(+m.q[1].toFixed(4), 1.5)
})

// ---- 过渡：直接跑 LushMath.h 里的式子 ----
const math = fs.readFileSync(fileURLToPath(new URL('../../ios/ColorWorld/World/LushMath.h', import.meta.url)), 'utf8')
const smoothstep = (a, b, x) => { const t = Math.min(Math.max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
/** 取一个只有一行、只收一个数的式子。 */
function formula(name) {
  const m = math.match(new RegExp(`static float ${name}\\(float (\\w+)\\)\\s*\\{\\s*return ([^;]+);`))
  assert.ok(m, name)
  const run = new Function(m[1], 'smoothstep', 'abs', `return ${m[2]}`)
  return x => run(x, smoothstep, Math.abs)
}

test('硬云往里收、瀑布这两个式子处处连着', () => {
  const sink = formula('lushSink'), fall = formula('lushFall')
  assert.equal(sink(0.5), 0)
  assert.equal(sink(1), 1)
  assert.equal(fall(1), 0)
  assert.equal(fall(0), 1)
  // 一秒 60 帧、1.8 秒长完：每帧最多变多少
  let last = 0
  for (let i = 1; i <= 108; i++) {
    const now = sink(smoothstep(0, 1, i / 108))
    assert.ok(now >= last && now - last < 0.05, `第 ${i} 帧跳了 ${now - last}`)
    last = now
  }
  for (let i = 0; i < 1000; i++) assert.ok(Math.abs(fall(i / 1000) - fall((i + 1) / 1000)) < 0.005)
})

// ---- 晕开：直接跑 RippleMath.h 里的式子 ----
test('颜色晕开：开头全旧、走完全新，中间和一步画一圈的老办法一样', () => {
  const code = fs.readFileSync(fileURLToPath(new URL('../../ios/ColorWorld/World/RippleMath.h', import.meta.url)), 'utf8')
    .replace(/^#.*$/gm, '').replace(/static float (rippleReach|rippleLeft)\(float (\w+)(?:, float (\w+))?\)/g, (_, name, a, b) => `function ${name}(${[a, b].filter(Boolean)})`)
    .replace(/\/\/\/ at 是纸上[\s\S]*$/, '').replace(/\b(float|int) (?=\w+ =)/g, 'let ').replace(/float\(k\)/g, 'k')
  const { rippleLeft, rippleReach } = new Function('smoothstep', 'step', `${code}; return { rippleLeft, rippleReach }`)(smoothstep, (a, x) => x < a ? 0 : 1)
  for (let d = 0; d <= 1; d += 0.0137) {
    assert.equal(rippleLeft(d, 0), 1)
    assert.equal(rippleLeft(d, 10), 0)
    let left = 1
    for (let n = 1; n < 10; n++) {
      if (d < rippleReach(n) * 1.1) left *= 0.55
      if (d < rippleReach(n)) left = 0
      const isEdge = [...Array(n).keys()].some(k => [1, 1.1].some(w => Math.abs(rippleReach(k + 1) * w - d) < 0.002))
      if (!isEdge) assert.ok(Math.abs(rippleLeft(d, n) - left) < 1e-9, `d ${d} 第 ${n} 步`)
      assert.ok(rippleLeft(d, n + 1) <= rippleLeft(d, n) + 1e-9)
    }
  }
})
