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

  // 没涂色的在走、在跳、在飞、在打盹时被点到：转过来看孩子，然后在原地等着，好让画板对准它
  const all = Object.entries(w.actors), eye = w.camera.position, off = a => Math.abs(Math.atan2(Math.sin(a.yaw - Math.atan2(-(eye.z - a.entity.position.z), eye.x - a.entity.position.x)), Math.cos(a.yaw - Math.atan2(-(eye.z - a.entity.position.z), eye.x - a.entity.position.x))))
  const calm = () => { w.awake.clear(); w.restart(3) }
  const busy = { 走动: a => a.path.length && a.playing === 'move', 跳到一半: a => a.leap?.t > 0.4, 打盹: a => a.napping }
  const until = (a, test) => { for (let i = 0; i < 60 * 90; i++) { if (test(a)) return true; w.update(DT) } return false }
  const deaf = [], woke = []
  let tried = 0, looks = 0
  for (const [id, a] of all) for (const [what, test] of Object.entries(busy)) {
    calm()
    if (!until(a, test)) continue
    tried++
    const name = `${w.element(id).name}${what}时`
    w.pop(id)
    w.greet(id)
    let t = 0
    while (t < 25 && a.playing !== 'happy') { w.update(DT); t += DT }
    if (a.playing !== 'happy') { deaf.push(`${name}被点到，25 秒没有回应`); continue }
    if (off(a) > 0.15) deaf.push(`${name}被点到，没有转过来`)
    if (a.medium !== 'air' && what !== '跳到一半') looks = Math.max(looks, t)
    const p = a.entity.position.clone()
    for (let i = 0; i < 5 / DT; i++) w.update(DT)
    if (a.entity.position.distanceTo(p) > 0.01) deaf.push(`${name}被点到，没等孩子就走开了`)
  }
  add('没涂色的被点到：看着孩子，等在原地', deaf, `试了 ${tried} 种情形，地上的最慢 ${looks.toFixed(1)} 秒转过来`)

  // 不管正在做什么，都能做唤醒仪式：原地浮起落下，之后正常过日子
  for (const [id, a] of all) for (const [what, test] of Object.entries(busy)) {
    calm()
    if (!until(a, test)) continue
    const name = `${w.element(id).name}${what}时`, p = a.entity.position.clone()
    w.awaken(id)
    for (let i = 0; i < 150 && w.ceremony; i++) { w.update(DT); if (w.ceremony && Math.hypot(a.entity.position.x - p.x, a.entity.position.z - p.z) > 0.001) { woke.push(`${name}仪式中挪了位置`); break } }
    if (!a.awake || a.inCeremony) { woke.push(`${name}仪式后没有醒`); continue }
    if (Math.abs(a.entity.position.y - p.y) > 0.05) woke.push(`${name}仪式后高度不对`)
    let last = a.entity.position.clone(), far = 0
    for (let i = 0; i < 30 / DT; i++) {
      w.update(DT)
      const y = a.entity.position.y, o = a.element.spots
      far += a.entity.position.distanceTo(last)
      if (!a.leap && o && !o.some(s => a.entity.position.distanceTo({ x: s[0], y: s[1], z: s[2] }) < 0.02)) { woke.push(`${name}仪式后停在半空或水上`); break }
      if (a.medium === 'land' && !o && Math.abs(y - a.home.y) > 0.01) { woke.push(`${name}仪式后没有落地`); break }
      if (a.medium === 'air' && !a.perched && a.playing !== 'move') { woke.push(`${name}仪式后在半空站着`); break }
      last = a.entity.position.clone()
    }
    if (far < 0.1) woke.push(`${name}仪式后 30 秒没走动`)
  }
  add('正忙着的动物也能做唤醒仪式', [...new Set(woke)], `试了 ${tried} 种情形`)
  for (const id of Object.keys(w.actors)) w.awake.add(id)
  w.restart(1)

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
