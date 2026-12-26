// 减面、加浮雕以后，每一块还认成原来那种东西吗（花心别认成叶子）：node tools/check-kinds.mjs 旧世界 新世界
import fs from 'node:fs'
import * as form from './lush-form.mjs'
const load = dir => {
  const b = fs.readFileSync(`public/worlds/${dir}/scene.glb`), n = b.readUInt32LE(12), j = JSON.parse(b.subarray(20, 20 + n)), bin = b.subarray(28 + n), out = {}
  const read = i => { const a = j.accessors[i], v = j.bufferViews[a.bufferView], N = { SCALAR: 1, VEC2: 2, VEC3: 3 }[a.type], T = { 5126: Float32Array, 5125: Uint32Array, 5123: Uint16Array }[a.componentType], s = v.byteStride ?? T.BYTES_PER_ELEMENT * N, r = new T(a.count * N); for (let k = 0; k < a.count; k++) { const o = (v.byteOffset ?? 0) + (a.byteOffset ?? 0) + k * s; r.set(new T(bin.buffer.slice(bin.byteOffset + o, bin.byteOffset + o + T.BYTES_PER_ELEMENT * N)), k * N) } return r }
  for (const node of j.nodes) if (node.name?.startsWith('el_') && node.mesh !== undefined) { const p = j.meshes[node.mesh].primitives.find(p => j.materials[p.material].name.startsWith('paint')); if (!p) continue; const P = read(p.attributes.POSITION), t = node.translation ?? [0, 0, 0]; for (let i = 0; i < P.length; i++) P[i] += t[i % 3]; const q = { P, I: read(p.indices) }, id = node.name.slice(3), list = form.pieces(q), grown = new Map(form.leafy(id, list).map(l => [l.piece, 1])); out[id] = list.map(g => ({ mid: [0, 1, 2].map(k => (g.low[k] + g.high[k]) / 2), kind: form.kindOf(id, g, q, grown.has(g)), leafy: grown.has(g), n: g.faces.length })) }
  return out
}
const [a, b] = process.argv.slice(2).map(load); let bad = 0, all = 0
for (const id in a) for (const g of a[id]) { const near = [...b[id]].sort((x, y) => Math.hypot(...x.mid.map((v, k) => v - g.mid[k])) - Math.hypot(...y.mid.map((v, k) => v - g.mid[k])))[0]; all++; if (near.kind !== g.kind || near.leafy !== g.leafy) { bad++; console.log(id, '原来', g.kind, g.leafy, '现在', near.kind, near.leafy, near.n) } }
console.log('一共', all, '块，认错', bad)
