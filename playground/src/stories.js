// 小故事：涂好的动物自己排队过桥、去水边看小鱼跳、在树下打盹、一只接一只问好，演完接着过日子。
// 谁演、走到哪写在内容包 content/worlds/<世界>/stories.json，这里只管怎么演；没有这个文件的世界就没有小故事。
// 和别处只有这几处相连：Actor.script（正在演的角色）、World.stories（每帧推一下）、World.goHome（重来时放下角色）。
// 点到正在演的动物，它照样停下来看孩子、开心一下，再接着演；别的动物会等它。
import * as THREE from 'three'
import { RULES } from './rules.js'
import { Geo } from './nav.js'
import { chime, play } from './sound.js'

// first、every：打开后、两个故事之间歇几秒；brisk：过桥时脚步快几倍；dart：小鱼赶过来时快几倍；gap：排队时两只之间多留几米；
// tries：走不过去时试几秒；patience：等一个信号最多几秒；leap：小鱼跳多高、几秒，落点上有别的动物时最多等几秒；slim：旁边站着等的队友，离它几成远就能过；still：在草地上绕过站好的队友，要留几成远；jam、tight、push：几秒没走近就请闲客让开、贴着还在走的队友过、挤过去；stray：被挡住让开时，走偏几秒就回头；nap：大家睡几秒；limit：一个故事最多几秒
const R = {
  jam: 0.8, tight: 2, push: 7, first: [5, 8], every: [7, 14], brisk: 1.45, dart: 2.2, gap: 0.08, tries: 26, patience: 30, leap: { high: 0.62, last: 1.05, wait: 6 }, slim: 0.8, still: 0.92, stray: 1, nap: [7, 10], limit: 150, bits: 60, hearts: 24, rings: 6, voice: 0.22 }
const UP = new THREE.Vector3(0, 1, 0), flat = p => p.length > 2 ? [p[0], p[2]] : p

/** 一颗小爱心，正面朝 +Z。 */
function heart() {
  const s = new THREE.Shape()
  s.moveTo(0, -1)
  s.bezierCurveTo(-1.5, 0, -1, 1.1, -0.45, 0.95)
  s.quadraticCurveTo(-0.1, 0.85, 0, 0.45)
  s.quadraticCurveTo(0.1, 0.85, 0.45, 0.95)
  s.bezierCurveTo(1, 1.1, 1.5, 0, 0, -1)
  return new THREE.ShapeGeometry(s, 6)
}

/** 水花、水圈、睡觉时冒的泡泡、问好时的爱心。开始时就建好，之后不再新建东西，平时一样都不画。 */
class Bits {
  constructor(scene) {
    this.mesh = new THREE.InstancedMesh(new THREE.SphereGeometry(1, 8, 6), new THREE.MeshBasicMaterial({ color: new THREE.Color().setRGB(0.6, 0.84, 1, THREE.LinearSRGBColorSpace), transparent: true, opacity: 0.85, depthWrite: false, toneMapped: false }), R.bits)
    this.mesh.frustumCulled = false
    this.mesh.renderOrder = 5
    this.mesh.count = 0
    this.love = new THREE.InstancedMesh(heart(), new THREE.MeshBasicMaterial({ color: new THREE.Color().setRGB(1, 0.42, 0.58, THREE.LinearSRGBColorSpace), side: THREE.DoubleSide, depthWrite: false, transparent: true, toneMapped: false }), R.hearts)
    this.love.frustumCulled = false
    this.love.renderOrder = 6
    this.love.visible = false
    this.hearts = Array.from({ length: R.hearts }, () => ({ p: new THREE.Vector3(), t: 9, size: 0, side: 0 }))
    this.s = new THREE.Vector3()
    this.p = new THREE.Vector3()
    scene.add(this.love)
    this.pool = Array.from({ length: R.bits }, () => ({ p: new THREE.Vector3(), v: new THREE.Vector3(), life: 0, last: 1, size: 0, pull: 0 }))
    this.at = 0
    this.m = new THREE.Matrix4()
    this.rings = Array.from({ length: R.rings }, () => {
      const o = new THREE.Mesh(new THREE.RingGeometry(0.86, 1, 28).rotateX(-Math.PI / 2), new THREE.MeshBasicMaterial({ color: new THREE.Color().setRGB(0.8, 0.93, 1, THREE.LinearSRGBColorSpace), transparent: true, depthWrite: false, toneMapped: false }))
      o.visible = false
      o.renderOrder = 4
      o.userData.t = 9
      scene.add(o)
      return o
    })
    scene.add(this.mesh)
  }
  add(p, v, size, last, pull) { const o = this.pool[this.at++ % R.bits]; o.p.copy(p); o.v.copy(v); Object.assign(o, { size, life: last, last, pull }) }
  splash(x, y, z, big = 1) {
    const p = new THREE.Vector3(x, y, z), v = new THREE.Vector3()
    for (let k = 0; k < 14; k++) {
      const a = k * 2.39996, out = 0.35 + (k % 4) * 0.12
      this.add(p, v.set(Math.cos(a) * out, 1.1 + (k * 7 % 5) * 0.22, Math.sin(a) * out).multiplyScalar(big), 0.024 + (k % 3) * 0.009, 0.75, 4.2)
    }
    for (let k = 0; k < 2; k++) {
      const o = this.rings.reduce((a, b) => b.userData.t > a.userData.t ? b : a)
      o.position.set(x, y + 0.01, z)
      Object.assign(o.userData, { t: -k * 0.22, big })
    }
  }
  bubble(p, size) { this.add(p, new THREE.Vector3(0.05, 0.2, 0), size, 2.2, 0) }
  /** 头顶冒几颗爱心。eye 是镜头：远处看也不能太小。 */
  cheer(p, size, eye) {
    const big = Math.max(size * 0.13, p.distanceTo(eye) * 0.0105)
    for (let k = 0; k < 3; k++) {
      const o = this.hearts.reduce((a, b) => b.t > a.t ? b : a)
      o.p.copy(p)
      Object.assign(o, { t: -k * 0.16, size: big * (1 - k * 0.2), side: (k - 1) * big * 1.4 })
    }
  }
  clear() { for (const h of this.hearts) h.t = 9; this.love.visible = false; for (const o of this.pool) o.life = 0; for (const r of this.rings) { r.userData.t = 9; r.visible = false } this.mesh.count = 0 }
  update(dt, camera) {
    let n = 0
    for (const h of this.hearts) {
      if (h.t > 1.5) continue
      h.t += dt
      if (h.t < 0 || h.t > 1.5) continue
      const s = h.size * Math.min(1, h.t * 6) * Math.min(1, (1.5 - h.t) * 3)
      this.p.set(h.side + Math.sin(h.t * 5) * h.size * 0.4, 0, 0).applyQuaternion(camera.quaternion).add(h.p)
      this.p.y += h.t * h.size * 3.2
      this.love.setMatrixAt(n++, this.m.compose(this.p, camera.quaternion, this.s.setScalar(s)))
    }
    this.love.visible = n > 0
    if (n) { this.love.count = n; this.love.instanceMatrix.needsUpdate = true }
    n = 0
    for (const o of this.pool) {
      if (o.life <= 0) continue
      o.life -= dt
      o.v.y -= o.pull * dt
      o.p.addScaledVector(o.v, dt)
      const k = Math.max(o.life / o.last, 0), s = o.size * (o.pull ? Math.min(1, k * 2.5) : Math.min(1, (1 - k) * 4) * Math.min(1, k * 6))
      this.mesh.setMatrixAt(n++, this.m.makeScale(s, s, s).setPosition(o.p))
    }
    if (n || this.mesh.count) { this.mesh.count = n; this.mesh.instanceMatrix.needsUpdate = true }
    this.mesh.visible = n > 0
    for (const o of this.rings) {
      const u = o.userData
      if (u.t > 1.3) { o.visible = false; continue }
      u.t += dt
      o.visible = u.t > 0 && u.t < 1.3
      o.scale.setScalar(Math.max(0.01, 0.08 + u.t * 0.36 * u.big))
      o.material.opacity = 0.75 * Math.max(0, 1 - u.t / 1.3)
    }
  }
}

/** 一只动物在故事里的角色：一串步骤，一步做完做下一步。步骤是函数，每帧调用，返回 true 就是做完了。 */
class Role {
  constructor(story, actor, label) {
    this.story = story
    this.a = actor
    this.label = label
    this.steps = []
    this.t = 0
    this.zip = actor.zip
    /** 站在桥上、跳在半空、飞在外面：不能随便放它走。 */
    this.away = false
    this.leaping = false
    this.left = false
  }
  then(...steps) { this.steps.push(...steps); return this }
  /** Actor.tick 每帧先问这里；返回 false 是「让它自己来」：正在开心、正在回应孩子、正在醒来。 */
  run(dt, others) {
    const a = this.a
    if (a.inCeremony) return false
    if (!this.leaping && (a.happyLeft > 0 || a.greeting != null || a.salute > 0)) { this.touched ||= a.greeting != null || a.salute > 0; return false }
    if (!this.steps.length) { this.leave(); return false }
    this.t += dt
    if (this.steps[0](dt, others)) { this.steps.shift(); this.t = 0; this.n = 0; this.gone = null }
    return true
  }
  /** 演完了，接着过日子。 */
  leave() {
    const a = this.a
    if (this.left) return
    this.left = true
    a.script = null
    a.zip = this.zip
    a.entity.rotation.z = 0
    a.settle = null
    a.playing = a.playing === 'sleep' ? null : a.playing
    a.idleLeft = 0
    a.rest = a.rng.range(...RULES.rest.met)
    a.social = a.rng.range(...RULES.meet.every)
    if (a.medium === 'air' && !a.perched) a.flyHome()
  }

  // ---- 步骤
  /** 等几秒，或者等到一件事发生；太久没等到就不等了。 */
  wait(until) { return dt => { this.a.rest = 3; this.a.idle(dt); return typeof until === 'number' ? this.t >= until : until() || this.t > R.patience } }
  do(act) { return () => { act(); return true } }
  greet() {
    const a = this.a, p = a.center
    play(a.element.id, R.voice)
    this.story.bits.cheer(p.setY(a.entity.position.y + a.height + 0.06), a.size, this.story.world.camera.position)
  }
  hop(voice = false) { return this.do(() => { this.a.beHappy(); if (voice) this.greet() }) }
  face(spot) {
    return dt => {
      const a = this.a, to = typeof spot === 'function' ? spot() : spot, h = to ? Geo.heading(a.spot, flat(to)) : a.yaw
      if (a.strides) { a.playMove(); a.keepStep(RULES.gait.turning) } else a.idle(dt)
      a.turn(h, dt, a.turnRate * RULES.turn.settle)
      if (Math.abs(Geo.difference(a.yaw, h)) > 0.04 && this.t < 4) return false
      a.idleLeft = 0
      return true
    }
  }
  /** 在能走的地方自己找路过去，和平时出门一样会让路、绕路。去不了就退出这个故事。 */
  go(spot) {
    return dt => {
      const a = this.a, to = flat(typeof spot === 'function' ? spot() : spot)
      // 队友已经在自己的位置站好了：身子不碰着就能过，不然桥头那么窄，后来的过不去
      const late = this.t > dt && this.jam > R.tight
      const crowd = a.near.flatMap(o => a.crowd([o]).map(c => { const r = o.actor?.script, k = r && (late || r.still) ? R.still : 1; return { ...c, radius: (c.radius + a.body) * k - a.body } }))
      this.still = false
      if (this.t > R.tries && Geo.distance(a.spot, to) > 0.06) { a.path = []; a.endJourney('去不了'); return this.story.drop(this) }
      // 被挡住时 Actor.advance 会随便挑个地方散步，能一直走到岛的另一头：让开一小会儿就回来，重新找路
      const end = a.path[a.path.length - 1]
      this.astray = end && Geo.distance([end.x, end.z], to) > 0.06 ? (this.astray || 0) + dt : 0
      if (this.astray > R.stray) { this.astray = 0; this.gone = null; a.path = [] }
      // 离要去的地方一直没更近：挡在路上的闲客让一让；还不行，贴着还在走的队友过；再不行就挤过去
      const far = Geo.distance(a.spot, to)
      if (this.t <= dt || far < this.best - 0.05) { this.best = far; this.jam = 0 }
      this.jam += dt
      if (this.jam > R.jam) {
        if ((this.call = (this.call ?? 0) - dt) <= 0) { this.call = 0.5; this.makeWay(to) }
        if (this.jam > R.push && a.squeeze <= 0) { this.jam = R.jam; a.squeeze = 1 }
      }
      if (a.path.length) {
        // 绕着走的路紧贴着别人，差一两厘米就过不去：稍微挤一下
        if (this.round && a.trapped > 1.5) { a.trapped = 0; a.squeeze = 1 }
        a.advance(dt, crowd)
        return false
      }
      if (Geo.distance(a.spot, to) < 0.06) return this.still = true
      a.idle(dt)
      if (this.t < (this.gone ?? 0)) return false
      this.gone = this.t + 0.6
      this.n = (this.n || 0) + 1
      // 几次都被别的动物堵着：先朝那边走，碰上了 Actor.advance 会让路、换路，大家就散开了
      const round = a.planner.route(a.spot, to, crowd), route = round || (this.n > 3 && a.planner.route(a.spot, to, []))
      this.round = !!round
      if (route) a.follow(route, a.entity.position.y)
      return false
    }
  }
  /** 请站在路上的闲客走到路外面去。 */
  makeWay(to) {
    const a = this.a, way = [a.spot, ...(a.planner.route(a.spot, to, []) || [to])]
    for (const o of a.near) {
      const b = o.actor
      if (!b || b.script || b.medium !== a.medium) continue
      const clear = q => way.slice(1).every((p, i) => Geo.toSegment(q, way[i], p) > a.reach + b.reach + 0.05)
      if (!clear(b.spot)) b.stepAside(clear)
    }
  }
  /** 沿着写好的路走（桥上没有能走的地图）。front：排在谁后面。 */
  along(way, front = () => null) {
    let k = 0, held = 0
    return (dt, others) => {
      const a = this.a, here = a.spot, p = a.entity.position, goal = way[k], there = [goal[0], goal[2]], d = Geo.distance(here, there), last = k === way.length - 1
      if (d < (last ? 0.004 : 0.02)) { if (!last) { k++; return false } p.set(...goal); this.parked = true; return true }
      this.parked = this.still = false
      const f = front(), room = f ? a.reach + f.reach + R.gap : 0, far = f ? Geo.distance(here, f.spot) : 9
      const h = d < 0.02 ? a.yaw : Geo.heading(here, there)
      // 前面的还没走开，或者路上有别的动物：等一等
      const next = [here[0] + (there[0] - here[0]) / d * 0.05, here[1] + (there[1] - here[1]) / d * 0.05]
      // 队友停好了、或者正站着让我：身子不碰着就能过。按转一圈那么大的圆躲，桥头太窄，会互相等
      const calm = c => { const s = a.near.find(o => o.at[0] === c.at[0] && o.at[1] === c.at[1])?.actor?.script; return s && (s.parked || s.halted) }
      const bump = others.some(c => { const x = Geo.distance(c.at, next); return x < (c.radius + a.body) * (calm(c) ? R.slim : 1) && x < Geo.distance(c.at, here) })
      const queue = f && far < room + (this.halted ? 0.12 : 0) && Geo.distance(next, f.spot) < far
      if (queue || (bump && held < 25)) {
        this.halted = true
        if (!queue && (held += dt) > 1) for (const o of a.near) if (o.actor && !o.actor.script && Geo.distance(o.at, here) < o.radius + a.reach + 0.2) o.actor.rest = 0 // 请挡路的闲客挪一挪
        a.rest = 0
        a.idle(dt)
        return false
      }
      this.halted = false
      if (!bump) held = 0
      a.turn(h, dt, a.turnRate)
      a.playMove()
      if (!a.strode) a.started = 0
      a.started += dt
      a.stroding = true
      a.moveClock += dt * a.vigor
      const G = RULES.gait, share = Geo.pace(Geo.difference(a.yaw, h)) * Math.min(1, a.started / G.start) * (last ? Math.max(G.slow, Math.min(1, d / (a.swift * G.stop))) : 1)
      a.keepStep(Math.max(share, G.turning * (share < 0.05 ? 1 : 0)))
      const step = Math.min(d, a.swift * dt * share)
      p.set(here[0] + (there[0] - here[0]) * step / d, p.y + (goal[1] - p.y) * step / d, here[1] + (there[1] - here[1]) * step / d)
      return false
    }
  }
  /** 小鱼从一处跳出水面，落到另一处。落点上有别的动物就请它让开、等一等；一直不空就不跳了，照样算跳过，故事接着演。 */
  leap(to, landed) {
    let from = null, call = 0
    return dt => {
      const a = this.a, L = R.leap, p = a.entity.position, h = Geo.heading(a.spot, to)
      if (!from) {
        if (Geo.distance(a.spot, to) < 0.06) { landed?.(); return true } // 上次没跳成，本来就在这儿
        if (!a.canLand(to)) {
          if (this.t > L.wait) { landed?.(); return true }
          a.rest = 3
          a.idle(dt)
          if ((call -= dt) <= 0) { call = 0.5; a.clearLanding(to) }
          return false
        }
        if (Math.abs(Geo.difference(a.yaw, h)) > 0.05) { a.playMove(); a.turn(h, dt, a.turnRate); return false }
        from = p.clone()
        this.t = 0
        this.leaping = this.away = true
        this.landing = to
        this.story.bits.splash(p.x, -0.02, p.z, 0.8)
      }
      a.playMove()
      const k = Math.min(1, this.t / L.last), dist = Geo.distance([from.x, from.z], to)
      p.set(from.x + (to[0] - from.x) * k, from.y + 4 * L.high * k * (1 - k), from.z + (to[1] - from.z) * k)
      a.entity.rotation.z = Math.atan2(4 * L.high * (1 - 2 * k), dist) * 0.8
      if (k < 1) return false
      p.y = from.y
      a.entity.rotation.z = 0
      this.leaping = this.away = false
      this.landing = null
      this.story.bits.splash(p.x, -0.02, p.z, 1.15)
      chime(5, 0, 0.05)
      landed?.()
      return true
    }
  }
  /** 小鸭子头朝下、尾巴朝天，在水里找东西吃。 */
  dabble(seconds) {
    return dt => {
      const a = this.a, k = Math.min(1, this.t / 0.5, Math.max(0, seconds - this.t) / 0.5), e = k * k * (3 - 2 * k)
      a.playMove()
      a.entity.rotation.z = -1.15 * e + Math.sin(this.t * 9) * 0.05 * e
      if (this.t < seconds) return false
      a.entity.rotation.z = 0
      this.story.bits.splash(a.spot[0], -0.02, a.spot[1], 0.5)
      return true
    }
  }
  /** 睡到被叫醒，一会儿冒一个泡泡。 */
  sleep(until) {
    let puff = 1 + this.a.rng.next(), lying = false
    return dt => {
      const a = this.a
      if (!lying) { lying = true; this.touched = false }
      if (this.touched) { this.steps.length = 1; return true } // 孩子叫醒的：起来过日子，不再躺回去
      a.play('sleep', a.tempo, RULES.blend.sleep)
      if ((puff -= dt) <= 0) { puff = 1.7; const c = a.center; this.story.bits.bubble(c.setY(a.entity.position.y + a.height * 0.7), 0.03 + a.height * 0.022) }
      if (!until() && this.t < R.patience) return false
      a.idleLeft = 0
      return true
    }
  }
  /** 会飞的飞到一处停下。spot 每帧重新问，那里的东西在动也停得准。 */
  fly(spot) {
    return dt => {
      const a = this.a, p = a.entity.position, to = spot(), over = Math.hypot(to.x - p.x, to.z - p.z), high = to.y + Math.min(0.5, over * 0.45)
      this.away = true
      a.playMove()
      const climb = high - p.y, up = a.swift * 0.8 * dt
      p.y += Math.max(-up, Math.min(up, climb))
      if (over > 0.02) {
        a.turn(Geo.heading(a.spot, [to.x, to.z]), dt, a.turnRate)
        const step = Math.min(over, a.swift * dt * Math.min(1, 0.25 + over))
        p.x += (to.x - p.x) / over * step
        p.z += (to.z - p.z) / over * step
      }
      return p.distanceTo(to) < 0.03
    }
  }
  /** 停在那儿不走。 */
  ride(spot, until) { return dt => { this.a.rest = 0; this.a.idle(dt); this.a.entity.position.lerp(spot(), Math.min(1, dt * 8)); return until() || this.t > R.patience } }
}

export class Stories {
  /** plan 是内容包里的 stories.json。 */
  constructor(world, plan) {
    this.world = world
    this.plan = plan
    this.bits = new Bits(world.scene)
    this.off = false
    world.stories = this
    this.reset()
  }
  reset() {
    for (const r of this.roles || []) if (!r.left) { if (r.a.script === r) r.a.script = null; r.a.zip = r.zip; r.a.entity.rotation.z = 0 }
    this.now = null
    this.closing = false
    this.roles = []
    this.bits.clear()
    this.gap = this.world.rng.range(...R.first)
    this.bag = []
    this.last = null
    this.wish = null
    this.known = new Set(this.world.awake)
  }
  get kinds() { return Object.keys(this.plan) }

  /** 手上没有要紧事，可以来演。 */
  ready(a, flying = false) {
    return a && a.awake && !a.script && !a.inCeremony && !a.opening && !a.leap && !a.hail && !a.guide && !a.happyAtHome && a.greeting == null && a.happyLeft <= 0 && a.salute <= 0 && a.squeeze <= 0 && (a.medium !== 'air' || a.perched || flying)
  }
  some(ids) { return ids.map(id => this.world.actors[id]).filter(a => this.ready(a)) }
  /** 涂好了两只以上就等凑够两只再演，只涂了一只就它自己演。 */
  enough(P) { return Math.max(1, Math.min(2, Object.keys(P.spots).filter(id => this.world.awake.has(id)).length)) }
  cast(a, label) {
    a.part()
    a.path = []
    a.endJourney('小故事')
    a.settle = null
    a.stepping = 0
    a.rest = 3
    const r = new Role(this, a, label)
    a.script = r
    this.roles.push(r)
    return r
  }
  /** 早点散场：地上的马上接着过日子，桥上的就地掉头走回来，不用先走到对岸。 */
  close() {
    if (!this.now || this.closing) return
    this.closing = true
    for (const r of this.roles) if (!r.left && r.away) r.turnBack?.()
  }
  /** 有一只来不了：别的照演。 */
  drop(role) { role.steps.length = 1; role.missing = role.quit = true; return true }

  /** 现在演这个；人不够就返回 false。 */
  start(kind) {
    if (this.now || !this.plan[kind] || !this[kind](this.plan[kind])) return false
    this.now = this.last = kind
    this.age = 0
    return true
  }

  update(dt) {
    const w = this.world
    this.bits.update(dt, w.camera)
    if (this.now) {
      this.age += dt
      if (this.roles.some(r => !r.left && r.a.script !== r)) { this.reset(); return }
      // 会飞的被孩子点到就自己飞回家，不拉着它演
      for (const r of this.roles) if (r.a.medium === 'air' && r.touched) r.leave()
      if (this.age > R.limit) this.close()
      if (this.closing) for (const r of this.roles) if (r.a.medium === 'air' || !r.away) r.leave()
      if (this.roles.every(r => r.left)) { this.now = null; this.closing = false; this.roles = []; this.gap = w.rng.range(...R.every) }
      return
    }
    // 刚涂好桥、河、树：下一个就演在那里的故事
    for (const id of w.awake) if (!this.known.has(id)) { this.known.add(id); const k = this.kinds.find(k => this.plan[k].spark?.includes(id)); if (k) { this.wish = k; this.gap = Math.min(this.gap, 4) } }
    if (this.off || w.before || w.ceremony || w.relay?.flying || w.relay?.leader) return
    if ((this.gap -= dt) > 0) return
    this.gap = 1
    if (this.wish) { const k = this.wish; if (this.start(k)) { this.wish = null; return } }
    if (!this.bag.length) { // 一轮里每个故事演一次，顺序每轮不同，也不连着演同一个
      const all = [...this.kinds]
      while (all.length) this.bag.push(...all.splice(Math.floor(w.rng.next() * all.length), 1))
      if (this.bag[0] === this.last) this.bag.push(this.bag.shift())
    }
    for (let i = 0; i < this.bag.length; i++) if (this.start(this.bag[i])) { this.bag.splice(i, 1); return }
  }

  /** 桥栏杆是镂空的，后面的动物看得见，就该点得中。e 是本来点到的东西。 */
  through(x, y, e) {
    const w = this.world, near = RULES.pick.nearSolid
    if (!e || e.id !== this.plan.bridge?.rail) return e
    let best = null
    for (const a of Object.values(w.actors)) {
      const q = a.awake && w.screen(a.center), d = q ? Math.hypot(q.x - x, q.y - y) : Infinity
      if (d < near && d < (best?.d ?? Infinity)) best = { d, e: a.element }
    }
    return best?.e ?? e
  }

  // ---- 四个故事

  /** 排队过桥：一只跟着一只，在桥上停下来看小鱼跳，走到对岸高兴一下，再排队回来。 */
  bridge(P) {
    const team = this.some(P.cast), n = team.length
    if (n < 2) return false
    const S = { here: 0, top: 0, seen: false, over: 0 }, roles = team.map(a => this.cast(a, '排队过桥')), way = P.way, y = way[0][1]
    const [fish] = this.some(['fish']), still = r => r.missing || r.left, all = key => () => S[key] >= roles.filter(r => !still(r)).length
    let bored = null
    const seen = () => S.seen || (!show && all('top')() && this.age > (bored ??= this.age + 2.5)) // 没有小鱼（还没涂、正忙）：看看水就走
    // 桥上每只站在哪：从领头的往回数，前后不碰
    const cut = [way.findIndex(p => p[0] > P.deck)]
    const back = (from, len) => { let k = from.k, p = from.p; for (;;) { const q = way[k - 1], d = Math.hypot(p[0] - q[0], p[2] - q[2]); if (d >= len || k === 1) { const t = Math.min(1, len / d); return { k, p: p.map((v, i) => v + (q[i] - v) * t) } } len -= d; p = q; k-- } }
    let at = back({ k: cut[0], p: way[cut[0]] }, 0.001)
    const stops = team.map((a, i) => i ? (at = back(at, a.reach + team[i - 1].reach + R.gap + 0.06)) : at)
    const before = i => () => { for (let j = i - 1; j >= 0; j--) if (!still(roles[j])) return roles[j].parked ? null : team[j]; return null } // 已经站定的不用排队等它
    const after = i => () => { for (let j = i + 1; j < n; j++) if (!still(roles[j])) return roles[j].parked ? null : team[j]; return null }
    roles.forEach((r, i) => {
      const park = P.parks[r.a.element.id].map(([x, z]) => [x, y, z]), stop = stops[i]
      r.a.zip = r.zip * R.brisk
      r.then(
        r.go(P.gate[i]), r.face(way[0]), r.do(() => S.here++), r.wait(all('here')), r.wait(i * 0.35),
        r.do(() => { r.away = true }),
        r.along([...way.slice(0, stop.k), stop.p], before(i)), r.face(P.look), r.do(() => S.top++),
        r.wait(seen), r.wait(i * 0.18), r.hop(), r.wait(0.4 + i * 0.3),
        r.along([...way.slice(stop.k), ...park], before(i)), r.face(() => { const e = this.world.camera.position; return [e.x, e.z] }), r.do(() => S.over++),
        r.wait(all('over')), r.wait(i * 0.22), r.hop(i === 0), r.wait(0.6 + (n - 1 - i) * 1.6),
        r.along([...park.slice(0, -1).reverse(), ...[...way].reverse()], after(i)),
        r.do(() => { r.away = r.parked = false }), r.go(() => [r.a.home.x, r.a.home.z]),
      )
    })
    // 散场时就地掉头：从现在站的地方沿原路倒着走，后面的变成带头的。还没走到桥头的本来就在草地上，直接散
    roles.forEach((r, i) => {
      const track = [...way, ...P.parks[r.a.element.id].map(([x, z]) => [x, y, z])]
      r.turnBack = () => {
        const [x, z] = r.a.spot
        let best = { d: Infinity }
        for (let k = 0; k + 1 < track.length; k++) {
          const [ax, , az] = track[k], [bx, , bz] = track[k + 1], dx = bx - ax, dz = bz - az
          const s = Math.max(0, Math.min(1, ((x - ax) * dx + (z - az) * dz) / (dx * dx + dz * dz))), d = Math.hypot(ax + dx * s - x, az + dz * s - z)
          if (d < best.d - 1e-4) best = { d, k, s }
        }
        r.steps = []
        r.t = 0
        r.parked = false // 马上要走了：后面的要排队等它
        if (best.k > 0 || best.s > 0) r.then(r.along(track.slice(0, best.k + 1).reverse(), after(i)))
        r.then(r.do(() => { r.away = r.parked = false }))
      }
    })
    const show = fish && this.cast(fish, '跳给大家看')
    if (show) fish.zip *= R.dart
    if (show) show.then(show.go(P.leap[0]), show.wait(all('top')), show.wait(0.5), show.leap(P.leap[1], () => { S.seen = true }), show.wait(1.2), show.leap(P.leap[0]))
    return true
  }

  /** 玩水：大家到水边，小鱼轮流跳到每一只跟前，溅起水花，它就高兴得跳起来；小鸭子在旁边扎猛子。 */
  water(P) {
    const [fish] = this.some(['fish']), [duck] = this.some(['duck']), team = this.some(Object.keys(P.spots))
    if (!fish || team.length < this.enough(P)) return false
    const S = { here: 0, wet: new Set(), done: false }, f = this.cast(fish, '跳水花')
    fish.zip *= R.dart
    const order = [...team].sort((a, b) => P.leaps[a.element.id][0][1] - P.leaps[b.element.id][0][1])
    if (fish.rng.next() < 0.5) order.reverse()
    const over = () => S.done || f.left || f.missing
    const roles = team.map(a => {
      const r = this.cast(a, '玩水'), id = a.element.id, leap = P.leaps[id]
      return r.then(
        r.go(P.spots[id]), r.face(leap[1]), r.do(() => S.here++), r.wait(() => S.wet.has(id) || over()), r.hop(id === order[0].element.id),
        r.wait(over), r.wait(team.indexOf(a) * 0.2), r.hop(), r.wait(0.5),
      )
    })
    const gone = () => roles.filter(r => r.missing || r.left).length
    f.then(f.go(P.leaps[order[0].element.id][0]), f.wait(() => S.here >= roles.length - gone()))
    for (const a of order) { const id = a.element.id, [from, to] = P.leaps[id]; f.then(f.go(from), f.leap(to, () => S.wet.add(id)), f.wait(1)) }
    f.then(f.do(() => { S.done = true }))
    if (duck) { const r = this.cast(duck, '扎猛子'); r.then(r.go(P.duck), r.dabble(2.6), r.wait(1.5), r.dabble(3), r.wait(0.5), r.hop()) }
    return true
  }

  /** 打盹：一只只走到树下躺下；蝴蝶飞来停在最高的那只头上，大家醒了，伸个懒腰。 */
  nap(P) {
    const team = this.some(Object.keys(P.spots)).sort((a, b) => b.height - a.height)
    if (team.length < this.enough(P)) return false
    let tired = null, g = null
    const S = { down: 0, up: false }, long = team[0].rng.range(...R.nap), big = team[0], guest = P.crown?.[big.element.id] && this.ready(this.world.actors[P.guest], true) && this.world.actors[P.guest] // 没写头顶在哪就不来，和 App 一样
    // 蝴蝶没来，或者半路被孩子叫走了：睡够了自己醒
    const up = () => S.up || ((!g || g.left) && asleep() && this.age > (tired ??= this.age + long))
    const roles = team.map((a, i) => {
      const r = this.cast(a, '树下打盹')
      return r.then(r.go(P.spots[a.element.id]), r.face(() => { const e = this.world.camera.position; return [e.x, e.z] }), r.do(() => S.down++), r.wait(0.5 + i * 0.5), r.sleep(up), r.wait(i * 0.5), r.hop(), r.wait(1))
    })
    const asleep = () => S.down >= roles.filter(r => !r.missing && !r.left).length
    if (guest) {
      let head = null
      big.model.traverse(o => { if (o.isBone && o.name === 'head') head = o })
      const v = new THREE.Vector3(), top = () => { if (head) head.getWorldPosition(v); else v.copy(big.entity.position).setY(big.entity.position.y + big.height * 0.6); return v.addScaledVector(UP, big.height * (head ? 0.31 : 0.1)) }
      g = this.cast(guest, '停在头上')
      g.then(g.fly(() => guest.home), g.do(() => { g.away = false }), g.wait(asleep), g.wait(long * 0.5), g.fly(top), g.ride(top, () => g.t > 3), g.do(() => { S.up = true }))
    }
    return true
  }

  /** 问好：一只朝最近的那只跳一下、叫一声，那只再传给下一只，最后一起朝孩子跳一下。 */
  hello(P) {
    let left = this.some(P.cast)
    if (left.length < 2) return false
    const S = { turn: 0 }, line = [left.splice(Math.floor(this.world.rng.next() * left.length), 1)[0]]
    while (left.length && line.length < 6) {
      const me = line[line.length - 1]
      left.sort((a, b) => Geo.distance(a.spot, me.spot) - Geo.distance(b.spot, me.spot))
      line.push(left.shift())
    }
    const n = line.length
    line.forEach((a, i) => {
      const r = this.cast(a, '一个接一个问好'), look = b => () => b.spot
      if (i) r.then(r.wait(() => S.turn >= i), r.face(look(line[i - 1])))
      if (i < n - 1) r.then(r.face(look(line[i + 1])))
      r.then(r.hop(true), r.do(() => { S.turn = Math.max(S.turn, i + 1) }), r.wait(() => S.turn >= n), r.face(() => { const e = this.world.camera.position; return [e.x, e.z] }), r.wait(i * 0.15), r.hop(), r.wait(0.4))
    })
    return true
  }
}
