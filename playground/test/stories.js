// 在页面里跑：小故事（src/stories.js）的规则。固定种子，一步一步推。网址要带 stories=1。
import { DT, RULES } from '/src/rules.js'
import { pierce } from '/test/behave.js'

const LIMITS = {
  overlap: 0.03, // 两只身体插进去多少米算撞上（排队时靠得近，比平时宽一点）
  step: 1.05, // 走一步最多是全速的几倍
  long: 150, // 一个故事最多演几秒
  close: 30, // 早点散场最多要几秒
  tap: 0.97, // 演的时候，看得见的动物直接点它身子中间，至少这么多次点得中
}
const f = (x, n = 2) => x.toFixed(n)

export async function stories(world, seeds = [1, 2, 3, 4, 5, 6, 7, 8]) {
  const s = world.stories, checks = [], name = id => world.element(id).name, actors = Object.entries(world.actors)
  const add = (title, bad, note) => checks.push({ name: title, ok: !bad.length, note: bad.length ? [...new Set(bad)].slice(0, 6).join('；') : note })
  const crash = [], jump = [], lost = [], late = [], absent = [], awake = [], miss = {}, taps = { all: 0, hit: 0 }, times = {}
  await world.paintAll(7)
  s.off = true
  const begin = (seed, kind) => {
    world.restart(seed)
    for (let n = 0; n < 300; n++) world.update(DT)
    for (let n = 0; n < 60 / DT; n++) { if (s.start(kind)) return true; world.update(DT) }
    return false
  }
  for (const seed of seeds) for (const kind of s.kinds) {
    if (!begin(seed, kind)) { absent.push(`${kind} 种子 ${seed} 等了一分钟也没开始`); continue }
    let t = 0
    const cast = s.roles.map(r => r.a.element.id), napping = new Set(), plays = actors.map(([id, a]) => { const play = a.play; a.play = function (clip, ...rest) { if (clip === 'sleep') napping.add(id); return play.call(this, clip, ...rest) }; return () => { delete a.play } })
    const old = Object.fromEntries(actors.map(([id, a]) => [id, a.entity.position.clone()]))
    for (; s.now && t < LIMITS.long + 20; t += DT) {
      world.update(DT)
      for (const [id, a] of actors) {
        const p = a.entity.position, d = Math.hypot(p.x - old[id].x, p.z - old[id].z)
        if (!a.script?.leaping && !a.leap && d > Math.max(0.016, a.swift * DT * LIMITS.step)) jump.push(`${kind} 里${name(id)}一步走了 ${f(d)} 米`)
        old[id].copy(p)
        if (a.planner.grid && !a.script?.away && a.planner.grid.clearance(a.spot) <= 0) lost.push(`${kind} 里${name(id)}在不能走的地方，第 ${f(t, 0)} 秒`)
      }
      for (let i = 0; i < actors.length; i++) for (let j = i + 1; j < actors.length; j++) {
        const [ia, a] = actors[i], [ib, b] = actors[j]
        if ((!a.script && a.squeeze > 0) || (!b.script && b.squeeze > 0) || a.script?.leaping || b.script?.leaping || a.medium === 'air' || b.medium === 'air') continue // 蝴蝶就是要停在头上的
        const high = Math.min(a.entity.position.y + a.height - b.entity.position.y, b.entity.position.y + b.height - a.entity.position.y)
        const over = high > 0.02 ? pierce(a, b) : 0
        if (over > LIMITS.overlap) crash.push(`${kind} 种子 ${seed} ${name(ia)}和${name(ib)}插进去 ${f(over)} 米，第 ${f(t, 0)} 秒`)
      }
      // 每 2 秒在全景里点一遍正在演的动物
      if (Math.round(t / DT) % 120 === 0) for (const r of s.roles) if (!r.left) {
        const a = r.a, q = world.screen(a.center)
        if (!q) continue
        const front = world.strike(q.x, q.y) // 被别的动物、树、房子整个挡在后面，孩子也看不见它
        if (front && front.id !== a.element.id && (front.kind === 'actor' || front.id !== 'bridge')) continue
        taps.all++
        const got = world.pick(q.x, q.y)?.id
        if (got === a.element.id) taps.hit++; else (miss[`${kind}：点${name(a.element.id)}成了${got ? name(got) : '空'}`] ??= []).push(seed)
      }
    }
    plays.forEach(undo => undo())
    if (kind === 'nap') for (const id of Object.keys(s.plan.nap.spots)) if (cast.includes(id) && !napping.has(id)) awake.push(`种子 ${seed} ${name(id)}没躺下`)
    if (t >= LIMITS.long + 1) late.push(`${kind} 种子 ${seed} 演了 ${f(t, 0)} 秒`)
    ;(times[kind] ??= []).push(Math.round(t))
  }
  add('每个故事都演得起来', absent, Object.entries(times).map(([k, l]) => `${k} ${l.join('/')} 秒`).join('，'))
  add('故事会结束', late, `都在 ${LIMITS.long} 秒内`)
  add('打盹时该睡的都睡下', awake, '每次开局都躺下了')
  add('演的时候不重叠', crash, `插进去不超过 ${LIMITS.overlap} 米`)
  add('演的时候不瞬移', jump, '每步都不超过速度上限')
  add('不下水、不进障碍（桥上除外）', lost, '按能走的地图逐步查')
  add('演的时候点得中', taps.hit / taps.all < LIMITS.tap ? [`只有 ${taps.hit}/${taps.all} 次点中`, ...Object.entries(miss).map(([k, l]) => `${k} ${l.length} 次`)] : [], `${taps.hit}/${taps.all} 次点中`)

  // 演到一半时孩子点它、重新涂它、全部清掉
  const deaf = [], broken = []
  for (const kind of s.kinds) for (const at of [4, 14, 26, 40]) {
    if (!begin(5, kind)) continue
    for (let t = 0; t < at && s.now; t += DT) world.update(DT)
    const live = s.roles.filter(r => !r.left)
    if (!live.length) continue
    for (const r of live) {
      const a = r.a
      while (a.happyLeft > 0) world.update(DT)
      world.greet(a.element.id)
      let ok = false
      for (let t = 0; t < 6 && !ok; t += DT) { world.update(DT); ok = a.happyLeft > 0 && a.greeting == null || (a.medium === 'air' && a.happyAtHome) }
      if (!ok) deaf.push(`${kind} 第 ${at} 秒点${name(a.element.id)}没反应`)
    }
    const again = s.roles.find(r => !r.left)
    if (again) {
      world.awaken(again.a.element.id)
      for (let t = 0; t < 4; t += DT) world.update(DT)
      if (again.a.inCeremony || !again.a.awake) broken.push(`${kind} 第 ${at} 秒重新涂${name(again.a.element.id)}没醒来`)
    }
    for (let t = 0; s.now && t < 170; t += DT) world.update(DT)
    if (s.now) broken.push(`${kind} 第 ${at} 秒被打断后没有演完`)
    for (const [id, a] of actors) {
      if (a.medium !== 'air' && !a.leap && Math.abs(a.entity.position.y - a.home.y) > 0.02 && !a.element.spots) broken.push(`${kind} 演完${name(id)}没站在地上`)
      if (a.entity.rotation.z || a.script) broken.push(`${kind} 演完${name(id)}没恢复`)
    }
  }
  // 早点散场（App 里有愿望等着时）：桥上的就地掉头
  const stay = []
  let slowest = 0
  for (const seed of [1, 2]) for (const kind of s.kinds) for (let at = 5; at < 62; at += 7) {
    if (!begin(seed, kind)) continue
    for (let t = 0; t < at && s.now; t += DT) world.update(DT)
    if (!s.now) break
    s.close()
    let t = 0
    for (; s.now && t < 120; t += DT) {
      world.update(DT)
      const live = s.roles.filter(r => !r.left && !r.leaping && r.a.medium === 'land').map(r => r.a)
      live.forEach((a, i) => { for (const b of live.slice(i + 1)) if (pierce(a, b) > LIMITS.overlap) stay.push(`${kind} 第 ${at} 秒散场时${name(a.element.id)}和${name(b.element.id)}撞上了`) })
    }
    slowest = Math.max(slowest, t)
    if (t > LIMITS.close) stay.push(`${kind} 种子 ${seed} 第 ${at} 秒散场用了 ${f(t, 0)} 秒`)
    for (const [id, a] of actors) if (a.medium !== 'air' && !a.leap && Math.abs(a.entity.position.y - a.home.y) > 0.02 && !a.element.spots) stay.push(`${kind} 散场后${name(id)}没站在地上`)
  }
  add('随时能早点散场', stay, `最慢 ${f(slowest, 0)} 秒`)
  begin(6, s.kinds[0])
  for (let n = 0; n < 1500; n++) world.update(DT)
  world.clearAll()
  world.update(DT)
  if (s.now || actors.some(([, a]) => a.script || a.entity.position.distanceTo(a.home) > 0.1)) broken.push('全部变回黑白后还在演')
  add('演到一半点它，它会看过来开心一下', deaf, '四个故事各在 4 个时刻点了每一只')
  add('重新涂、清空都不会卡住', broken, '打断以后都能演完，大家都回到地上')
  s.off = false
  // 不管它，自己一个接一个演
  for (const [id] of actors) world.awaken(id, false)
  world.restart(7)
  const seen = []
  let quiet = 0, longest = 0, before = null
  for (let t = 0; t < 420; t += DT) {
    world.update(DT)
    if (s.now && s.now !== before) seen.push(s.now)
    before = s.now
    quiet = s.now ? 0 : quiet + DT
    longest = Math.max(longest, quiet)
  }
  const never = s.kinds.filter(k => !seen.includes(k))
  add('自己一个接一个演，轮着来', [...never.map(k => `7 分钟里没演 ${k}`), ...(longest > 40 ? [`最长 ${f(longest, 0)} 秒没有故事`] : []), ...(seen.some((k, i) => k === seen[i - 1]) ? ['连着演了同一个'] : [])], `7 分钟演了 ${seen.length} 个：${seen.join('、')}；最长歇 ${f(longest, 0)} 秒`)
  world.restart(1)
  return checks
}
