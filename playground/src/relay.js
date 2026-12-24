// 涂色接力：涂好一个，它的颜色在世界里散开，再把孩子的目光带到下一个。
// 散开的颜色全部取自孩子自己的画，不替她选颜色。谁带到谁写在内容包的 leads 里，没写的就近找。
import * as THREE from 'three'
import { RULES } from './rules.js'
import { isBackdrop } from './world.js'
import { COLORS, canvas } from './paper.js'
import { FIELD, field } from './toon.js'
import { chime, play } from './sound.js'

const R = RULES.relay, clamp = (x, a, b) => Math.min(Math.max(x, a), b)
const rgb = hex => [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))

/** 这张画里用得最多的几种颜色，最多 3 种；全白的画用暖黄色。 */
export function colorsOf(paper) {
  const c = canvas(64, 48), g = c.getContext('2d', { willReadFrequently: true })
  g.drawImage(paper.target, 0, 0, 64, 48)
  const d = g.getImageData(0, 0, 64, 48).data, table = COLORS.map(rgb), count = new Map()
  for (let i = 0; i < d.length; i += 4) {
    const p = [d[i], d[i + 1], d[i + 2]], hi = Math.max(...p), lo = Math.min(...p)
    if (hi - lo < 40) continue // 白纸、墨线、灰色不算
    let best = 0, far = Infinity
    table.forEach((t, k) => { const e = Math.hypot(t[0] - p[0], t[1] - p[1], t[2] - p[2]); if (e < far) { far = e; best = k } })
    count.set(best, (count.get(best) || 0) + 1)
  }
  const list = [...count].sort((a, b) => b[1] - a[1]), all = list.reduce((s, x) => s + x[1], 0)
  const out = list.filter(x => x[1] > all * 0.08).slice(0, 3).map(x => COLORS[x[0]])
  return out.length ? out : ['#ffd60a']
}

/** 地上晕开的颜色：一张从正上方看的小图，没涂的东西照着它染一点淡淡的颜色。自己算每一格，画布的渐变会叠出格纹。 */
class Wash {
  constructor() {
    const n = this.n = FIELD.pixels
    this.ink = new Float32Array(n * n * 4) // 预乘的颜色，0–1
    this.bytes = new Uint8Array(n * n * 4)
    this.drops = []
    field.value = this.texture = new THREE.DataTexture(this.bytes, n, n)
    Object.assign(this.texture, { colorSpace: THREE.NoColorSpace, minFilter: THREE.LinearFilter, magFilter: THREE.LinearFilter })
    this.texture.needsUpdate = true
  }
  clear() { this.drops = []; this.ink.fill(0); this.bytes.fill(0); this.texture.needsUpdate = true }
  /** 滴一滴：wait 秒后开始，慢慢晕到 r 米大。 */
  drop(x, z, r, color, wait = 0) { this.drops.push({ x, z, r, color: rgb(color).map(v => v / 255), t: -wait }) }
  /** 从中心一圈一圈往外滴，像水波散开。 */
  spread(x, z, reach, colors) {
    for (let k = 0; k < R.drops; k++) {
      const far = Math.sqrt(k / R.drops) * reach, a = k * 2.39996
      const c = k % 3 === 2 ? 2 : k % 5 === 1 ? 1 : 0
      this.drop(x + Math.cos(a) * far, z + Math.sin(a) * far, reach * 0.5, colors[c % colors.length], far / R.speed)
    }
  }
  update(dt) {
    if (!this.drops.length) return
    const n = this.n, k = n / FIELD.size, { ink, bytes } = this
    let wet = false
    for (const d of this.drops) {
      d.t += dt
      if (d.t <= 0) continue
      wet = true
      const r = d.r * k * Math.min(1, 0.35 + d.t / R.soak), x = (d.x + FIELD.size / 2) * k - 0.5, y = (d.z + FIELD.size / 2) * k - 0.5, a = Math.min(1, dt * 2.2), [cr, cg, cb] = d.color
      for (let v = Math.max(0, Math.ceil(y - r)); v <= Math.min(n - 1, y + r); v++) for (let u = Math.max(0, Math.ceil(x - r)); u <= Math.min(n - 1, x + r); u++) {
        const far = ((u - x) ** 2 + (v - y) ** 2) / (r * r)
        if (far >= 1) continue
        const w = a * (1 - far) ** 2, i = (v * n + u) * 4
        ink[i] += (cr - ink[i]) * w
        ink[i + 1] += (cg - ink[i + 1]) * w
        ink[i + 2] += (cb - ink[i + 2]) * w
        ink[i + 3] += (1 - ink[i + 3]) * w
      }
    }
    if (wet) { for (let i = 0; i < ink.length; i++) bytes[i] = ink[i] * 255 + 0.5; this.texture.needsUpdate = true }
    this.drops = this.drops.filter(d => d.t < R.soak)
  }
}

/** 会飘会淡出的小光点。 */
class Sparks {
  constructor(scene) {
    const c = canvas(64, 64), g = c.getContext('2d'), f = g.createRadialGradient(32, 32, 0, 32, 32, 32)
    for (const [t, a] of [[0, 1], [0.35, 0.95], [0.5, 0.45], [1, 0]]) f.addColorStop(t, `rgba(255,255,255,${a})`)
    g.fillStyle = f
    g.fillRect(0, 0, 64, 64)
    this.map = new THREE.CanvasTexture(c)
    this.pool = Array.from({ length: R.sparks }, () => ({ s: this.make(scene), v: new THREE.Vector3(), life: 0, last: 1, size: 0 }))
    this.at = 0
  }
  make(scene) {
    const s = new THREE.Sprite(new THREE.SpriteMaterial({ map: this.map, transparent: true, depthWrite: false, toneMapped: false }))
    s.visible = false
    s.renderOrder = 6
    scene.add(s)
    return s
  }
  add(p, v, size, last, color) {
    const o = this.pool[this.at++ % this.pool.length]
    o.s.position.copy(p)
    o.v.copy(v)
    o.s.material.color.set(color)
    Object.assign(o, { life: last, last, size })
    o.s.visible = true
  }
  burst(p, size, colors) {
    for (let k = 0; k < 26; k++) {
      const a = k * 2.39996, up = 0.5 + (k * 7 % 10) / 10
      this.add(p, new THREE.Vector3(Math.cos(a) * up, 0.7 + up, Math.sin(a) * up).multiplyScalar(0.55 + size * 0.6), 0.07 + size * 0.09, 0.9 + (k % 5) * 0.12, colors[k % colors.length])
    }
  }
  update(dt) {
    for (const o of this.pool) {
      if (o.life <= 0) continue
      o.life -= dt
      o.v.y -= 2.4 * dt
      o.s.position.addScaledVector(o.v, dt)
      const k = clamp(o.life / o.last, 0, 1)
      o.s.scale.setScalar(o.size * (0.4 + 0.6 * k))
      o.s.material.opacity = Math.min(1, k * 2)
      o.s.visible = o.life > 0
    }
  }
}

export class Relay {
  constructor(world) {
    this.world = world
    this.wash = new Wash()
    this.sparks = new Sparks(world.scene)
    this.orb = this.sparks.make(world.scene)
    world.relay = this
    this.begin()
  }
  /** 重新开始：先请第一个。 */
  begin() {
    this.waits = []
    this.ripples = []
    this.flying = this.leader = null
    this.orb.visible = false
    this.partied = false
    /** 这次打开以后新涂好了几个。 */
    this.count = 0
    this.last = null
    this.idle = 0
    /** 孩子自己动了镜头，这一棒就不再替她转镜头。 */
    this.hands = false
    this.wash.clear()
    const first = this.world.pack.first ?? this.world.pack.heroes?.[0]
    this.call(first && !this.world.awake.has(first) ? first : null)
  }
  later(t, act) { this.waits.push({ t, act }) }

  /** 孩子碰了屏幕。 */
  touch() { this.idle = 0 }
  /** 孩子自己在转世界、放大。 */
  steer() { this.idle = 0; this.hands = true }
  /** 孩子去涂别的了：这一棒停下，不催。 */
  pause() { this.waits = []; this.flying = null; this.orb.visible = false; this.idle = 0 }

  where(id) { return this.world.middle(id) }
  /** 它待会儿会在哪：正在天上飞的会回落脚点。 */
  spot(id) { const a = this.world.actors[id]; return a?.medium === 'air' ? a.home.clone().setY(a.home.y + a.middle) : this.where(id) }
  sizeOf(id) { return this.world.actors[id]?.size ?? Math.max(...this.world.sizeOf(id).toArray()) }

  /** 一次只请一个：它发光，别的先暗一点。 */
  call(id) {
    this.world.invite(id)
    this.idle = 0
    this.nudge = R.nudge
  }

  /** 接下来请谁：内容包里写好的 → 最近的没涂的主角 → 最近的小东西 → 树和房子 → 草地、水这些大块的 → 没有了。 */
  choose(id) {
    const w = this.world, lead = w.pack.leads?.[id]
    if (lead && !w.awake.has(lead) && w.entities[lead]) return lead
    const from = this.where(id)
    const near = list => list.filter(e => e.id !== id && !w.awake.has(e.id) && w.entities[e.id])
      .map(e => ({ id: e.id, d: this.where(e.id).distanceTo(from) })).sort((a, b) => a.d - b.d)[0]?.id
    const all = w.pack.elements, far = /^(sky|star|sun|moon|cloud\d|mountain)/ // 天上的和远山不催，她自己想涂再涂
    return near(all.filter(e => w.isHero(e.id))) ?? near(all.filter(e => w.isSmall(e))) ??
      near(all.filter(e => !isBackdrop(e) && !far.test(e.id))) ?? near(all.filter(e => !far.test(e.id))) ?? null
  }

  /** 画好了一个。 */
  finish(id) {
    const w = this.world, actor = w.actors[id], first = !w.awake.has(id)
    this.pause()
    this.hands = false
    this.last = id
    w.awaken(id)
    w.focus(id)
    const colors = colorsOf(w.papers[id])
    this.later(actor ? 0.6 : 0.45, () => {
      const p = this.where(id)
      this.sparks.burst(p, clamp(this.sizeOf(id), 0.2, 1.6), colors)
      this.ripple(p, colors, R.reach * clamp(0.55 + this.sizeOf(id) * 0.45, 0.6, 1))
      if (!play('awaken', 0.7)) [0, 2, 4, 5].forEach((n, k) => chime(n, k * 0.09))
      play('spread', 0.5, 0.25)
      play(id, 0.6, 0.9) // 会叫的动物叫一声
    })
    if (!first) return // 重新涂的，只庆祝，不再往下带
    w.invite(null)
    this.count++
    this.later(actor ? 2.05 : 1.15, () => this.pass(id, colors))
  }

  /** 颜色散开，波到哪，哪里的小东西弹一下。 */
  ripple(p, colors, reach) {
    this.wash.spread(p.x, p.z, reach, colors)
    for (const e of this.world.pack.elements) {
      if (!this.world.isSmall(e)) continue
      const q = this.where(e.id), d = Math.hypot(q.x - p.x, q.z - p.z)
      if (d > 0.1 && d < reach) this.ripples.push({ id: e.id, t: d / R.speed })
    }
  }

  /** 交棒：光点飞过去；会动的跟着跑过去，不会动的就把下一个请过来。 */
  pass(id, colors) {
    const w = this.world, next = this.choose(id), heroes = w.pack.heroes ?? Object.keys(w.actors)
    if (!this.partied && heroes.every(h => w.awake.has(h))) { this.party(next); return }
    if (!next) { this.look(); return }
    if (this.count % R.chapter === 0) { this.breathe(id, next); return }
    const from = this.where(id), to = this.spot(next), runner = w.actors[id], guest = w.actors[next], gap = from.distanceTo(to)
    this.orb.material.color.set(colors[0])
    this.leader = null
    let meet = to, guided = false
    if (runner) {
      guest?.stayFor(R.wait)
      const s = w.sizeOf(next), size = guest ? guest.reach : Math.max(s.x, s.z) / 2, top = guest ? guest.entity.position.y + guest.height : to.y + s.y / 2
      if (runner.lead(to, size, top)) this.leader = { actor: runner, colors, last: from.clone(), air: runner.medium === 'air' }
    } else if (guest) {
      const s = w.sizeOf(id), size = Math.max(s.x, s.z)
      if (guest.medium === 'air' && size < 1.5) { const perch = new THREE.Vector3(from.x, from.y + s.y / 2 + 0.02, from.z); guest.moveIn(perch, this.entrance(guest, perch)); guided = true }
      else if (guest.medium !== 'air' && gap < R.visit && guest.lead(from, size / 2, from.y)) guided = true
    }
    if (guided) meet = from
    if (guided && next === 'butterfly') play('butterfly', 0.5)
    // 自己会过来的：光点升到花上面等它；别的：光点飞过去
    this.flying = { from, id: next, t: 0, seconds: guided ? 0.7 : clamp(gap / R.orb, 0.8, 1.7), colors, guest: guided ? guest : null, wait: R.late, over: from.clone().setY(from.y + w.sizeOf(id).y / 2 + 0.35) }
    // 涂完一个就退远，看看世界变成什么样了，下一个在远处发光，由她自己走过去。
    // 内容包里写好的（兔子带你找花）是个小故事，先近看，看完再退远
    this.meet = { at: meet, runner, room: runner ? runner.size * 1.3 : 0.4 }
    this.story = w.pack.leads?.[id] === next
    if (!this.story) this.look()
    else if (!this.hands) w.frame(from, meet, 0.9, this.meet.room)
  }

  /** 退到能看见整个世界的地方。孩子自己在动镜头时不抢。 */
  look() { if (!this.hands) this.world.wholeWorld(1.3) }

  /** 涂好几个就歇一口气：退远看看自己的世界，大家朝她高兴一下，过一会儿才请下一个。 */
  breathe(id, next) {
    const w = this.world
    this.look()
    Object.keys(w.actors).filter(i => w.awake.has(i)).forEach((i, k) => this.later(1.5 + k * 0.35, () => { w.greet(i); chime(k) }))
    this.later(R.breath, () => this.call(w.awake.has(next) ? this.choose(id) : next))
  }

  /** 请来的动物在画面外很远时，从画面边上飞进来，孩子不用干等。 */
  entrance(guest, to) {
    const w = this.world, now = guest.entity.position, far = now.distanceTo(to), seen = p => { const s = w.screen(p); return s && s.x > -30 && s.y > -30 && s.x < w.view.w + 30 && s.y < w.view.h + 30 }
    if (far <= R.enter || seen(guest.center)) return null
    for (let d = R.enter; d < far; d += 0.5) { const p = to.clone().lerp(now, d / far).setY(to.y + 0.6); if (!seen(p)) return p }
    return null
  }

  /** 光点到了：请下一个。 */
  arrive(next, colors) {
    const w = this.world
    this.sparks.burst(this.where(next), clamp(this.sizeOf(next), 0.2, 1) * 0.6, colors)
    this.call(next)
    if (w.actors[next]) w.actors[next].wave(); else w.pop(next)
    chime(5)
    chime(7, 0.12)
    if (!this.story) return
    this.later(R.linger, () => { if (w.next === next) this.look() })
    this.later(0.7, () => {
      if (this.hands || w.next !== next) return
      const m = this.meet, to = this.spot(next)
      // 带路的在旁边就两个都拍，过不去、离得远的就只看下一个
      const now = m.runner ? to.lerp(m.runner.center, Math.min(0.4, 0.9 / Math.max(to.distanceTo(m.runner.center), 0.1))) : m.at
      w.frame(now, now, 1, m.room)
    })
  }

  /** 主角全都活过来了：回到完整的世界，大家一起高兴。 */
  party(next) {
    const w = this.world
    this.partied = true
    if (!this.hands) w.wholeWorld(1.2)
    const all = Object.keys(w.actors).filter(i => w.awake.has(i))
    all.forEach((i, k) => this.later(0.9 + k * 0.22, () => {
      w.greet(i)
      const p = this.where(i), colors = colorsOf(w.papers[i])
      this.sparks.burst(p, 1.6, colors)
      this.ripple(p, colors, R.reach * 1.5)
      chime(k)
    }))
    this.later(all.length * 0.22 + 4, () => this.call(next))
  }

  update(dt) {
    const w = this.world, due = []
    for (const x of this.waits) if ((x.t -= dt) <= 0) due.push(x)
    if (due.length) { this.waits = this.waits.filter(x => x.t > 0); due.forEach(x => x.act()) }
    for (const r of this.ripples) if ((r.t -= dt) <= 0) w.pop(r.id)
    this.ripples = this.ripples.filter(r => r.t > 0)
    this.wash.update(dt)
    this.sparks.update(dt)
    this.stepOrb(dt)
    const L = this.leader
    if (L) { // 带路的走过的地方，留下它的颜色
      const p = L.actor.entity.position
      if (!L.actor.guide) this.leader = null
      else if (Math.hypot(p.x - L.last.x, p.z - L.last.z) > 0.2) { this.wash.drop(p.x, p.z, L.air ? 0.75 : 0.4, L.colors[0]); L.last.copy(p) }
    }
    if (w.before || w.ceremony) { this.idle = 0; return }
    // 交棒时被打断了（孩子去点了别的）：重新请一个，不能断
    if (!w.next && !this.waits.length && !this.flying && this.last) { const next = this.choose(this.last); if (next) this.call(next); else this.last = null }
    this.idle += dt
    this.nudge -= dt
    if (w.next && this.nudge <= 0) {
      this.nudge = R.nudge
      if (w.actors[w.next]) w.actors[w.next].wave(); else w.pop(w.next)
    }
  }
  stepOrb(dt) {
    const f = this.flying
    this.orb.visible = !!f
    if (!f) return
    f.t = Math.min(1, f.t + dt / f.seconds)
    const k = f.t * f.t * (3 - 2 * f.t), to = f.guest ? f.over : this.where(f.id), p = f.from.clone().lerp(to, k)
    if (!f.guest) p.y += Math.sin(k * Math.PI) * clamp(f.from.distanceTo(to) * 0.3, 0.3, 1.4)
    else if (f.t >= 1) { f.wait -= dt; p.y += Math.sin(f.wait * 5) * 0.05 }
    this.orb.position.copy(p)
    this.orb.scale.setScalar(0.3)
    if (Math.floor(this.world.time * 60) % 3 === 0 || !f.guest) this.sparks.add(p, new THREE.Vector3(0, 0.15, 0), 0.16, 0.7, f.colors[Math.floor(this.world.time * 20) % f.colors.length])
    if (f.t >= 1 && (!f.guest || !f.guest.guide || f.guest.center.distanceTo(f.over) < 0.6 || f.wait <= 0)) { this.flying = null; this.orb.visible = false; this.arrive(f.id, f.colors) }
  }
  /** 孩子停了一会儿没动：该伸出小手指给她看吗。 */
  get hint() { const w = this.world; return !!w.next && !w.before && !w.ceremony && !this.flying && !this.waits.length && this.idle > R.hint }
}
