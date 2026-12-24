// 在页面里跑：看得见的东西，点它身上，点中的是不是它。shape：'mesh' 按真实外形，'box' 模拟 App 以前用的方盒子外形。
import * as THREE from 'three'
import { isBackdrop } from '/src/world.js'

/** 用方盒子代替真实外形（RealityKit 的 generateCollisionShapes 就是给每个模型一个方盒子）。 */
function boxStrike(w) {
  const ray = new THREE.Ray(), inverse = new THREE.Matrix4(), at = new THREE.Vector3()
  return (x, y) => {
    let best = null
    for (const [id, e] of Object.entries(w.entities)) {
      if (/^sky/.test(id)) continue
      e.traverse(o => {
        if (!o.isMesh || /^shadow_/.test(o.name) || o.userData.material === 'ink') return
        if (!o.geometry.boundingBox) o.geometry.computeBoundingBox()
        ray.set(w.camera.position, w.rayDir(x, y)).applyMatrix4(inverse.copy(o.matrixWorld).invert())
        if (!ray.intersectBox(o.geometry.boundingBox, at)) return
        const d = at.applyMatrix4(o.matrixWorld).distanceTo(w.camera.position)
        if (d > 0.05 && (!best || d < best.d)) best = { d, el: w.element(id) }
      })
    }
    return best?.el ?? null
  }
}

export function views(w) {
  const list = [['全景', () => w.resetCamera()]]
  for (const [name, yaw] of [['转左', 0.7], ['转右', -0.7]]) list.push([name, () => { w.resetCamera(); w.hand.take({ ...w.rules.home, yaw }) }])
  for (const [name, x, z] of [['近左', -2.5, 0.5], ['近中', 0, 0.8], ['近右', 2.5, 0.5], ['近后', 0, -2]]) list.push([name, () => { w.resetCamera(); w.hand.take({ target: [x, 0.5, z], distance: 6.5, pitch: -0.45, yaw: 0 }) }])
  return list
}

/** 每样东西：看得见的点有多少、点中自己的几成、被谁抢走。 */
export function reach(w, shape = 'mesh', step = 26) {
  const truth = (x, y) => w.strike(x, y), box = boxStrike(w), out = []
  for (const [view, go] of views(w)) {
    go()
    for (let i = 0; i < 30; i++) w.stepCamera(1 / 60)
    w.scene.updateMatrixWorld(true)
    const seen = {}
    for (let y = step / 2; y < w.view.h; y += step) for (let x = step / 2; x < w.view.w; x += step) {
      const real = truth(x, y)
      if (!real) continue
      const row = seen[real.id] ||= { n: 0, own: 0, by: {} }
      row.n++
      const keep = w.strike
      if (shape === 'box') w.strike = box
      const got = w.pick(x, y)
      w.strike = keep
      if (got?.id === real.id) row.own++
      else row.by[got?.id ?? '无'] = (row.by[got?.id ?? '无'] ?? 0) + 1
    }
    out.push({ view, seen })
  }
  w.resetCamera()
  return out
}

/** 自动测试用：看得见的东西点它身上，大多数时候要点中它自己；小东西偏 14 点也要点中。 */
export function reachable(w) {
  const rows = [], add = (name, bad, ok) => rows.push({ name, ok: !bad.length, note: bad.join('；') || ok })
  const all = {}, blocked = []
  for (const { seen } of reach(w, 'mesh', 30)) for (const [id, r] of Object.entries(seen)) { const a = all[id] ||= { n: 0, own: 0, by: {} }; a.n += r.n; a.own += r.own; for (const k in r.by) a.by[k] = (a.by[k] ?? 0) + r.by[k] }
  let worst = 1
  for (const [id, a] of Object.entries(all)) {
    const e = w.element(id)
    if (a.n < 6 || isBackdrop(e)) continue // 草地、河上的小东西和动物本来就优先
    worst = Math.min(worst, a.own / a.n)
    if (a.own / a.n < 0.7) blocked.push(`点${e.name}（${id}）只有 ${Math.round(a.own / a.n * 100)}% 点中，被 ${Object.keys(a.by).join('、')} 抢走`)
  }
  add('没有东西的点选范围盖住别的东西', blocked, `最差的也有 ${Math.round(worst * 100)}% 点中自己`)
  // 小东西：从它看得见的地方往外偏，落在草地或天空上时还要算它
  w.resetCamera()
  w.scene.updateMatrixWorld(true)
  const missed = []
  let tried = 0, ok = 0
  for (const e of w.pack.elements.filter(e => w.isSmall(e))) {
    const c = w.screen(w.middle(e.id))
    if (!c || w.strike(c.x, c.y)?.id !== e.id) continue
    let mine = 0, open = 0
    for (let k = 0; k < 8; k++) {
      const x = c.x + Math.cos(k * Math.PI / 4) * 14, y = c.y + Math.sin(k * Math.PI / 4) * 14, under = w.strike(x, y)
      if (under && !isBackdrop(under)) continue
      const got = w.pick(x, y)
      if (got?.kind === 'actor') continue // 旁边正好有动物，动物优先
      open++
      if (got?.id === e.id) mine++
    }
    tried += open; ok += mine
    if (open >= 3 && mine < open / 2) missed.push(`${e.name}（${e.id}）偏 14 点只点中 ${mine}/${open}`)
  }
  add('小东西点偏一点也算', missed, `偏 14 点：${ok}/${tried} 次点中`)
  return rows
}
