// 在页面里跑：点飞着的鸟、哪些算大块背景、点到后的反馈。
import { DT } from '/src/rules.js'
import { bounce, isBackdrop } from '/src/world.js'

export function taps(world) {
  const w = world, rows = [], add = (name, bad, ok) => rows.push({ name, ok: !bad.length, note: bad.join('；') || ok })
  for (const id of Object.keys(w.actors)) w.awake.add(id)

  // 飞着时点它：路上一直扇翅膀，先转向镜头，落到落脚点才开心
  const bad = [], times = []
  for (const [id, a] of Object.entries(w.actors)) {
    if (a.medium !== 'air') continue
    const name = w.element(id).name
    for (let round = 0; round < 6; round++) {
      w.restart(round + 1)
      let n = 0
      while ((a.perched || a.path.length < 1) && n++ < 3000) w.update(DT)
      for (let i = 0; i < round * 25; i++) w.update(DT)
      if (a.perched) continue
      w.greet(id)
      let t = 0, faced = false, happy = false
      while (t < 25 && !happy) {
        w.update(DT)
        t += DT
        if (a.salute > 0 && Math.abs(Math.atan2(Math.sin(a.yaw - a.saluteYaw), Math.cos(a.yaw - a.saluteYaw))) < 0.2) faced = true
        if (!a.perched && a.playing !== 'move') { bad.push(`${name}在半空播 ${a.playing}`); break }
        happy = a.playing === 'happy'
      }
      if (!faced) bad.push(`${name}没有先转向镜头`)
      if (!happy) bad.push(`${name} 25 秒内没有落下来开心`); else times.push(t)
    }
  }
  add('点飞着的鸟：先回应，落下来才开心', [...new Set(bad)], `落下来开心平均要 ${(times.reduce((s, x) => s + x, 0) / (times.length || 1)).toFixed(1)} 秒`)

  // 大块背景
  const want = new Set({ forest: 'sky sand grass1 grass2 grass3 river pond', rainbow: 'sky cloud_base grass1 grass2 grass3' }[w.pack.id]?.split(' '))
  const got = w.pack.elements.filter(isBackdrop).map(e => e.id)
  add('大块背景认得对', [...got.filter(i => !want.has(i)).map(i => `多了 ${i}`), ...[...want].filter(i => !got.includes(i)).map(i => `少了 ${i}`)], got.map(i => w.element(i).name + `（${i}）`).join('、'))

  // 点到后弹一下，弹完复原
  const wrong = []
  for (const e of w.pack.elements) {
    const o = w.entities[e.id], before = o.scale.clone()
    w.pop(e.id)
    let most = 0
    for (let i = 0; i < 12; i++) { w.update(DT); most = Math.max(most, o.scale.x / before.x) }
    for (let i = 0; i < 60; i++) w.update(DT)
    if (isBackdrop(e) ? most > 1.06 : most < 1.05) wrong.push(`${e.name}（${e.id}）放大到 ${most.toFixed(2)}`)
    if (Math.abs(o.scale.x / before.x - 1) > 0.09) wrong.push(`${e.name}（${e.id}）没有复原`)
  }
  add('点到的东西会弹一下再复原', wrong, `最大放大到 ${Math.max(...Array.from({ length: 60 }, (_, i) => bounce(i / 100))).toFixed(2)} 倍；大块背景不弹`)
  return rows
}
