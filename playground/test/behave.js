// 在页面里跑：固定种子、固定步长推 N 秒，逐步记录每只动物，检查规则。
// 每条检查的范围写在 LIMITS 里。返回可以直接写进报告的结果。
import * as THREE from 'three'
import { DT, RULES } from '/src/rules.js'
import { Geo } from '/src/nav.js'

const LIMITS = {
  overlap: 0.01, // 两只身体的轮廓（长宽高按模型量）互相插进去超过这么多米算撞上，挤过去的也算
  step: 1.02, // 一步最多走 速度 × 步长 × 这个倍数
  snap: 0.016, // 到站时直接落到终点，App 允许 1.5 厘米
  turn: 1.02,
  perch: 0.03, // 小鸟播站立、睡觉动作时离枝头最多多远
  cycle: 0.95, // 一次出门走路动作至少播几轮
  skate: 0.35, // 着地的脚在地上滑的速度 ÷ 走路速度：全速直走时的中位数
  skateAll: 0.5, // 同上，走动的全过程（起步、停步、边走边转）
  stuck: 40, // 醒着却超过这么多秒没动过
}

/** 两只身体在地面上的轮廓插进去多深，没碰到是负数。 */
function pierce(a, b) {
  const corners = q => { const { x0, x1, z0, z1 } = q.shape, c = Math.cos(q.yaw), s = Math.sin(q.yaw), [x, z] = q.spot; return [[x0, z0], [x1, z0], [x1, z1], [x0, z1]].map(([u, v]) => [x + u * c + v * s, z - u * s + v * c]) }
  const A = corners(a), B = corners(b)
  let depth = Infinity
  for (const yaw of [a.yaw, a.yaw + Math.PI / 2, b.yaw, b.yaw + Math.PI / 2]) {
    const n = [Math.cos(yaw), -Math.sin(yaw)], on = l => l.map(p => p[0] * n[0] + p[1] * n[1]), pa = on(A), pb = on(B)
    depth = Math.min(depth, Math.max(...pa) - Math.min(...pb), Math.max(...pb) - Math.min(...pa))
  }
  return depth
}

/** 找每只脚的脚底：绑在 leg/arm/foot 骨头上、走路姿势里最低的一圈顶点。
 *  腿可能分两节（legL 是大腿，legL2 才是蹄子），离地高的那节是膝盖，不算。 */
function soles(actor) {
  if (actor.element.behavior !== 'walk') return []
  const out = []
  actor.model.traverse(o => {
    if (!o.isSkinnedMesh || o.userData.material === 'ink' || out.length) return
    const { position, skinIndex, skinWeight } = o.geometry.attributes, low = {}
    for (let i = 0; i < position.count; i++) {
      let k = 0
      for (let j = 1; j < 4; j++) if (skinWeight.getComponent(i, j) > skinWeight.getComponent(i, k)) k = j
      const name = o.skeleton.bones[skinIndex.getComponent(i, k)].name
      if (/^(leg|arm|foot)[LR]\d?$/.test(name)) (low[name] ||= []).push(i)
    }
    const v = new THREE.Vector3(), y = i => o.localToWorld(o.applyBoneTransform(i, v.fromBufferAttribute(position, i))).y
    const feet = []
    for (const [name, list] of Object.entries(low)) {
      const ys = list.map(i => [y(i), i]).sort((a, b) => a[0] - b[0])
      const sole = ys.filter(q => q[0] < ys[0][0] + 0.03 * actor.height), gap = Math.max(1, Math.floor(sole.length / 24))
      feet.push({ name, o, list: sole.filter((_, n) => n % gap === 0).map(q => q[1]), h: ys[0][0] })
    }
    const ground = Math.min(...feet.map(f => f.h))
    out.push(...feet.filter(f => f.h < ground + 0.12 * actor.height)) // 兔子的手不算脚
  })
  return out
}
const solesAt = feet => feet.flatMap(f => f.list.map(i => f.o.localToWorld(f.o.applyBoneTransform(i, new THREE.Vector3().fromBufferAttribute(f.o.geometry.attributes.position, i)))))

export async function behave(world, seconds) {
  for (const id of Object.keys(world.actors)) world.awake.add(id)
  world.restart(world.seed)
  const actors = Object.entries(world.actors), rec = {}
  const feet = {}
  for (const [id, a] of actors) {
    // 量脚要在走路姿势里量
    a.mixer.stopAllAction(); a.clips.move?.reset().play(); a.mixer.update(0); a.entity.updateMatrixWorld(true)
    feet[id] = soles(a)
    a.mixer.stopAllAction(); a.current = null
    rec[id] = { path: 0, moving: 0, far: 0, wet: 0, minClear: Infinity, jump: 0, turn: 0, perch: 0, still: 0, stuck: 0, skate: [], skateAll: [], plays: {}, worst: {} }
  }
  world.restart(world.seed)
  const pairs = {}, steps = Math.round(seconds / DT)
  const old = {}
  for (const [id, a] of actors) old[id] = { p: a.entity.position.clone(), yaw: a.yaw, feet: null }
  const note = (r, k, v, t) => { if (v > (r.worst[k]?.v ?? -Infinity)) r.worst[k] = { v, t: +t.toFixed(1) } }
  for (let n = 0; n < steps; n++) {
    world.update(DT)
    const t = n * DT
    for (const [id, a] of actors) {
      const r = rec[id], o = old[id], p = a.entity.position, d = Math.hypot(p.x - o.p.x, p.z - o.p.z)
      r.plays[a.playing] = (r.plays[a.playing] || 0) + DT
      r.path += d
      r.far = Math.max(r.far, Geo.distance(a.spot, [a.home.x, a.home.z]))
      // 进障碍或水
      const g = a.planner.grid
      if (g) { const c = g.clearance(a.spot); r.minClear = Math.min(r.minClear, c); if (c <= 0) { r.wet += DT; note(r, 'wet', 1, t) } }
      // 瞬移
      const hop = a.element.behavior === 'hop' ? 1 / (RULES.hop.to - RULES.hop.from) : 1
      const moved = Math.max(d, a.medium === 'air' ? Math.abs(p.y - o.p.y) : 0)
      note(r, 'jump', moved <= LIMITS.snap || a.leap ? 0 : moved / (a.speed * DT * hop), t)
      // 转身
      const rate = a.greeting != null ? RULES.turn.greet : a.turnRate
      note(r, 'turn', Math.abs(Geo.difference(o.yaw, a.yaw)) / (rate * DT), t)
      // 会飞的只在枝头站着
      if (a.medium === 'air' && /^(idle|sleep|happy)/.test(a.playing)) note(r, 'perch', p.distanceTo(a.home), t)
      // 一直不动
      r.still = d > 1e-5 || a.playing === 'move' ? 0 : r.still + DT
      note(r, 'stuck', r.still, t)
      // 脚底滑步：每一刻只看离地最低的那一点，它就是踩着地的地方，应该不动
      if (feet[id].length) {
        a.entity.updateMatrixWorld(true)
        const now = solesAt(feet[id])
        const steady = a.playing === 'move' && d > a.speed * DT * 0.98 && a.moveClock > 0.35 && Math.abs(Geo.difference(o.yaw, a.yaw)) < 1e-6
        if (a.playing === 'move' && d > a.speed * DT * 0.05 && o.feet) {
          const k = now.reduce((m, q, i) => q.y < now[m].y ? i : m, 0)
          const slip = Math.hypot(now[k].x - o.feet[k].x, now[k].z - o.feet[k].z) / DT / a.speed
          r.skateAll.push(slip)
          if (steady) r.skate.push(slip)
        }
        o.feet = now
      }
      o.p.copy(p)
      o.yaw = a.yaw
    }
    // 重叠：两个会转的长方形，高度上也碰得着才算
    for (let i = 0; i < actors.length; i++) for (let j = i + 1; j < actors.length; j++) {
      const [ia, a] = actors[i], [ib, b] = actors[j], ya = a.entity.position.y, yb = b.entity.position.y
      const over = Math.min(ya + a.height - yb, yb + b.height - ya) > 0.02 ? pierce(a, b) : -Infinity
      const q = pairs[`${ia}–${ib}`] ||= { over: -Infinity, t: 0, squeeze: 0, time: 0 }
      if (a.squeeze > 0 || b.squeeze > 0) q.squeeze += DT
      if (over > LIMITS.overlap) q.time += DT
      if (over > q.over) { q.over = over; q.t = t }
    }
  }
  const name = id => world.element(id).name, median = l => l.length ? [...l].sort((a, b) => a - b)[l.length >> 1] : 0, f = (x, n = 2) => Number.isFinite(x) ? x.toFixed(n) : '—'
  const checks = [], table = []
  const add = (title, bad, note) => checks.push({ name: title, ok: !bad.length, note: bad.length ? bad.join('；') : note })
  const w = (id, k) => rec[id].worst[k] ?? { v: 0, t: 0 }
  add('不进障碍、不下水或上岸', actors.filter(([id]) => rec[id].wet > 0).map(([id]) => `${name(id)} 在不能走的地方待了 ${f(rec[id].wet, 1)} 秒，第 ${w(id, 'wet').t} 秒`), world.nav ? '按能走的地图逐步查' : '这个版本没有能走的地图，没查')
  const bump = Object.entries(pairs).filter(([, q]) => q.time > 0)
  add('动物不互相重叠', bump.map(([k, q]) => `${k.split('–').map(name).join('和')}重叠 ${f(q.over)} 米，共 ${f(q.time, 1)} 秒，第 ${f(q.t, 0)} 秒最重`), `挤过去的时间共 ${f(Object.values(pairs).reduce((s, q) => s + q.squeeze, 0), 1)} 秒`)
  add('不瞬移', actors.filter(([id]) => w(id, 'jump').v > LIMITS.step).map(([id]) => `${name(id)} 一步走了正常的 ${f(w(id, 'jump').v, 1)} 倍，第 ${w(id, 'jump').t} 秒`), '每步都不超过速度上限（到站时最多直接落位 1.5 厘米）')
  add('转身不超速', actors.filter(([id]) => w(id, 'turn').v > LIMITS.turn).map(([id]) => `${name(id)} 转身是上限的 ${f(w(id, 'turn').v, 1)} 倍，第 ${w(id, 'turn').t} 秒`), '每步都不超过转速上限')
  add('会飞的只在落脚点播站立动作', actors.filter(([id]) => w(id, 'perch').v > LIMITS.perch).map(([id]) => `${name(id)} 离落脚点 ${f(w(id, 'perch').v)} 米时在站着，第 ${w(id, 'perch').t} 秒`), '没有在半空站着')
  const trips = {}
  for (const [id, a] of actors) {
    const done = a.log.filter(j => j.reason === '到了' && !j.interrupted), cyc = done.map(j => j.moved / a.moveCycle)
    trips[id] = { n: done.length, short: a.canTravel ? cyc.filter(c => c < LIMITS.cycle).length : 0, min: cyc.length ? Math.min(...cyc) : NaN, avg: cyc.reduce((s, c) => s + c, 0) / (cyc.length || 1), broken: a.log.filter(j => j.reason === '走不通').length }
  }
  add('每次出门走满一轮动作', actors.filter(([id]) => trips[id].short).map(([id]) => `${name(id)} 有 ${trips[id].short}/${trips[id].n} 次不到一轮，最少 ${f(trips[id].min)} 轮`), '走得开的动物每次都走满')
  add('醒着的都在活动', actors.filter(([id]) => w(id, 'stuck').v > LIMITS.stuck).map(([id]) => `${name(id)} 连续 ${f(w(id, 'stuck').v, 0)} 秒没动`), `最长 ${f(Math.max(...actors.map(([id]) => w(id, 'stuck').v)), 0)} 秒没挪窝`)
  const slide = id => `${name(id)} 直走 ${f(median(rec[id].skate) * 100, 0)}%、全程 ${f(median(rec[id].skateAll) * 100, 0)}%`
  add('脚底不打滑', actors.filter(([id]) => median(rec[id].skate) > LIMITS.skate || median(rec[id].skateAll) > LIMITS.skateAll).map(([id]) => `着地的脚滑动速度 ÷ 走路速度：${slide(id)}`), `容许直走 ${LIMITS.skate * 100}%、全程 ${LIMITS.skateAll * 100}%：${actors.filter(([id]) => rec[id].skateAll.length).map(([id]) => slide(id)).join('；')}`)
  for (const [id, a] of actors) {
    const r = rec[id], T = Object.values(r.plays).reduce((s, x) => s + x, 0)
    table.push({ 动物: name(id), 高: f(a.height), 身体半径: f(a.body), 走了多少米: f(r.path, 1), 离家最远: f(r.far, 1), 出门次数: trips[id].n, 平均几轮动作: a.canTravel ? f(trips[id].avg, 1) : '原地', 走动时间占比: f((r.plays.move || 0) / T * 100, 0) + '%', 中途放弃: trips[id].broken })
  }
  return { checks, table }
}
