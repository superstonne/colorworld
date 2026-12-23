// 移植自 ios/ColorWorld/World/Actor.swift。函数名和顺序尽量保持一样，方便两边对照。
import * as THREE from 'three'
import { FPS, RULES } from './rules.js'
import { Flight, Geo, TripPlanner } from './nav.js'

const STATE = { idle: '待机', idle2: '待机·环顾', idle3: '待机·小动作', move: '走动', happy: '开心', sleep: '睡觉' }

export class Actor {
  /** holder：在世界里移动的壳；model：glb 场景；clip：整条时间轴；nav：{land, water} 或 null */
  constructor(element, holder, model, clip, nav, rng) {
    this.element = element
    this.entity = holder
    this.model = model
    this.rng = rng
    this.home = new THREE.Vector3(...element.home)
    this.medium = element.behavior === 'fly' ? 'air' : element.behavior === 'swim' || element.behavior === 'float' ? 'water' : 'land'
    this.speed = element.speed ?? RULES.speed[element.behavior] ?? RULES.speed.walk
    this.moveRate = element.moveRate ?? 1

    this.clips = {}
    this.mixer = new THREE.AnimationMixer(model)
    if (clip) for (const [name, [a, b]] of Object.entries(element.anims || {})) {
      const c = THREE.AnimationUtils.subclip(clip, name, a - 0.5, b + 0.5, FPS)
      c.duration = (b - a + 1) / FPS
      const action = this.mixer.clipAction(c)
      if (name === 'happy') { action.setLoop(THREE.LoopOnce, 1); action.clampWhenFinished = true }
      this.clips[name] = action
    }

    const box = this.bodyBounds(), ext = box.getSize(new THREE.Vector3())
    this.middle = (box.min.y + box.max.y) / 2 - holder.position.y
    this.height = ext.y
    this.size = Math.max(ext.x, ext.y, ext.z)
    this.wide = Math.max(ext.x, ext.z)
    // 身体在地上占的长方形（相对站的点，面朝 +X），避让按它转一圈扫到的最远处算
    const p0 = holder.position
    this.shape = { x0: box.min.x - p0.x, x1: box.max.x - p0.x, z0: box.min.z - p0.z, z1: box.max.z - p0.z }
    const S = this.shape
    this.reach = Math.hypot(Math.max(-S.x0, S.x1), Math.max(-S.z0, S.z1))
    const B = RULES.body
    let body = Math.min(Math.max(Math.max(ext.x, ext.z) * B.scale, B.min), B.max)
    const spot = [this.home.x, this.home.z]
    let grid = null, cells = []
    if (nav && this.medium !== 'air') {
      const g = this.medium === 'water' ? nav.water : nav.land
      const c = g.clearance(spot)
      if (c > 0) {
        if (c < body) body = Math.max(body * B.squeeze, c)
        cells = g.reachable(spot, body)
        if (cells.length) grid = g
      }
    }
    this.body = body
    this.moveCycle = this.seconds('move') / Math.max(this.moveRate, 0.1)
    const center = element.roam?.center ?? element.home
    this.cruise = Math.max(center[1], this.home.y)
    this.planner = new TripPlanner({ stride: this.speed * this.moveCycle, cells, grid, center: [center[0], center[2]], radius: element.roam?.radius ?? 0, body })
    this.places = new Set(cells)

    this.usualYaw = (element.heading ?? 0) * Math.PI / 180
    this.yaw = this.usualYaw
    this.path = []
    this.trips = 0
    this.rest = 2
    this.idleLeft = 0
    this.settle = null
    this.stepping = 0
    this.blocked = 0
    this.yields = 0
    this.squeeze = 0
    this.trapped = 0
    this.hover = 0
    this.salute = 0
    this.happyAtHome = null
    this.leap = null
    this.strode = false
    this.greeting = null
    this.happyLeft = 0
    this.moveClock = 0
    this.started = 0
    this.inCeremony = false
    this.twitch = rng.range(...RULES.twitch.first)
    this.hopT = -1
    this.playing = null
    this.awake = false
    /** 测试用：每次出门的记录。 */
    this.log = []
    this.journey = null
  }

  bodyBounds() {
    this.entity.updateMatrixWorld(true) // 骨骼网格只认这个，updateWorldMatrix 会留着旧朝向
    const box = new THREE.Box3()
    this.model.traverse(o => {
      if (!o.isMesh || isShadow(o)) return
      if (o.isSkinnedMesh) { o.computeBoundingBox(); box.union(o.boundingBox.clone().applyMatrix4(o.matrixWorld)) } else box.expandByObject(o)
    })
    // 量的时候要按朝向 0，和 App 一样取模型自己的长宽
    if (this.entity.rotation.y) {
      const r = this.entity.rotation.y
      this.entity.rotation.y = 0
      const again = this.bodyBounds()
      this.entity.rotation.y = r
      this.entity.updateMatrixWorld(true)
      return again
    }
    return box
  }

  get spot() { return [this.entity.position.x, this.entity.position.z] }
  get center() { return this.entity.position.clone().add(new THREE.Vector3(0, this.middle, 0)) }
  get canTravel() { return this.medium === 'air' || this.planner.canTravel }
  /** 会飞的是不是站在落脚点上。 */
  get perched() { return this.entity.position.distanceTo(this.home) < 0.03 }
  /** 给别的动物看的：站在哪、转一圈占多大、从多高到多高。 */
  get presence() {
    const y = this.entity.position.y
    return { at: this.spot, radius: this.reach, low: y, high: y + this.height, air: this.medium === 'air', actor: this }
  }
  /** 要避开的：高度上碰得着的都算，不管是在走、坐着、睡着还是发呆。radius 换算成「再加上自己的 body 就是不能靠近的距离」。 */
  crowd(others) {
    const y = this.entity.position.y, G = RULES.blocked.gap
    return others.filter(o => o.low < y + this.height && o.high > y).map(o => ({ at: o.at, radius: o.radius + this.reach + G - this.body }))
  }
  seconds(name) { const r = this.element.anims?.[name]; return r ? (r[1] - r[0] + 1) / FPS : 0 }

  /** 中文状态，调试面板用。 */
  get state() {
    if (this.inCeremony) return '唤醒仪式'
    if (!this.awake && this.happyLeft <= 0) return '睡觉（没涂色）'
    if (this.salute > 0) return '回应你'
    if (this.greeting != null) return '转向镜头'
    if (this.happyLeft > 0) return '开心'
    if (this.blocked > 0) return '被挡住，等一下'
    if (this.path.length) return this.medium === 'air' ? '飞' : '去下一个地方'
    if (this.hover > 0) return '悬停'
    if (this.stepping > 0) return '原地做动作'
    if (this.settle != null) return '转身'
    return STATE[this.playing] || this.playing || '—'
  }

  // ---- 动作
  play(name, speed = 1, blend = RULES.blend.normal) {
    const next = this.clips[name]
    if (this.playing === name || !next) return
    const old = this.current
    this.playing = name
    if (name === 'move') this.moveClock = 0
    next.reset()
    next.enabled = true
    next.setEffectiveTimeScale(speed)
    next.setEffectiveWeight(1)
    next.play()
    if (old && old !== next) { old.fadeOut(blend); next.fadeIn(blend) }
    this.current = next
  }
  playMove() { this.play('move', this.moveRate) }
  /** 走路的动物，脚步快慢跟着身体实际走的速度，脚才不打滑。share：现在是全速的几成。 */
  keepStep(share) {
    if (this.strides && this.playing === 'move') this.current.setEffectiveTimeScale(this.moveRate * share)
  }
  get strides() { return this.element.behavior === 'walk' }

  idle(dt) {
    this.idleLeft -= dt
    if (this.playing?.startsWith('idle') && this.idleLeft > 0) return
    let next = 'idle'
    const extras = ['idle2', 'idle3'].filter(n => this.clips[n])
    if (this.playing === 'idle' && extras.length) {
      const extra = this.rng.pick(extras)
      if (this.rng.next() < RULES.extraIdle) next = extra
    }
    this.idleLeft = Math.max(this.seconds(next), 0.5)
    this.play(next)
  }
  doze() { if (this.clips.sleep) this.play('sleep', 1, RULES.blend.sleep); else this.play('idle', 0.5) }

  wake(on) {
    this.standStill()
    this.awake = on
    this.playing = null
    this.greeting = null
    this.settle = null
    this.stepping = 0
    this.hover = 0
    this.happyLeft = 0
    this.salute = 0
    this.happyAtHome = null
    this.leap = null
    this.trapped = 0
    this.path = []
    this.endJourney('重新开始')
    if (!on) {
      if (this.medium === 'air') this.entity.position.copy(this.home) // 睡在落脚点上，不悬在半空
      this.doze()
      return
    }
    this.rest = this.medium === 'air' ? RULES.rest.wakeAir : this.rng.range(...RULES.rest.wake)
    if (this.medium === 'air' && this.entity.position.distanceTo(this.home) > 0.1) this.flyHome()
    else { this.idleLeft = 0; this.idle(0) }
  }

  cheer(eye) {
    if (!eye || !this.awake || this.inCeremony) { this.beHappy(); return }
    if (this.leap) { this.happyAtHome = eye; return } // 青蛙跳到一半，落地再开心
    if (this.medium === 'air' && !this.perched) { // 先在空中回应一下，飞回落脚点再开心
      this.salute = RULES.salute
      this.saluteYaw = Geo.heading(this.spot, [eye.x, eye.z])
      this.happyAtHome = eye
      this.path = []
      this.hover = 0
      this.endJourney('被点到')
      return
    }
    this.greeting = Geo.heading(this.spot, [eye.x, eye.z])
  }
  beHappy() {
    this.greeting = null
    this.happyAtHome = null
    if (!this.clips.happy) return
    if (this.medium === 'air' && !this.perched) { this.playMove(); return } // 半空中不播站着的动作
    this.playing = null
    this.play('happy', 1, RULES.blend.happy)
    this.happyLeft = this.seconds('happy')
    if (this.journey) this.journey.interrupted = true
  }
  resume() {
    this.playing = null
    this.idleLeft = 0
    if (!this.awake && !this.inCeremony) this.doze()
    else if (this.path.length || this.hover > 0) this.playMove()
    else this.idle(0)
  }

  // ---- 睡着时
  fidget(dt) {
    if (this.hopT >= 0) {
      this.hopT += dt
      const t = this.hopT, up = t < 0.16 ? 1 - (1 - t / 0.16) ** 2 : t < 0.18 ? 1 : Math.max(0, 1 - ((t - 0.18) / 0.22) ** 2)
      this.entity.position.y = this.hopRest.y + Math.min(0.05, this.size * 0.12) * up
      this.entity.rotation.y = this.yaw + this.hopRest.turn * up
      if (t > 0.42) this.standStill()
      return
    }
    this.twitch -= dt
    if (this.twitch > 0) return
    this.twitch = this.rng.range(...RULES.twitch.every)
    this.hopT = 0
    this.hopRest = { y: this.entity.position.y, turn: this.rng.range(-0.12, 0.12) }
  }
  standStill() {
    if (this.hopT < 0) return
    this.hopT = -1
    this.entity.position.y = this.hopRest.y
    this.entity.rotation.y = this.yaw
  }

  // ---- 走动
  follow(route, y) {
    this.path = route.map(p => new THREE.Vector3(p[0], y, p[1]))
    this.startJourney()
  }
  startJourney() {
    this.endJourney('换路')
    this.journey = { from: this.spot, length: Geo.length(this.spot, this.path.map(p => [p.x, p.z])), moved: 0, interrupted: false }
  }
  endJourney(reason) {
    if (!this.journey) return
    this.log.push({ ...this.journey, reason })
    this.journey = null
  }
  flyHome() {
    this.hover = 0
    this.path = [this.home.clone()]
    this.startJourney()
    this.playMove()
  }

  setOut(others) {
    const rng = this.rng
    this.trips += 1
    if (this.medium === 'air') {
      const c = this.planner.center, F = RULES.fly
      // 至少飞够一轮动作：点挑近了就多绕一个
      const home = [this.home.x, this.home.z], points = rng.int(...F.points)
      for (let k = 0; k < F.most; k++) {
        if (k >= points && Geo.length(this.spot, [...this.path.map(p => [p.x, p.z]), home]) >= this.planner.stride) break
        const a = rng.range(0, 2 * Math.PI), r = Math.sqrt(rng.range(F.ring, 1)) * this.planner.radius
        this.path.push(new THREE.Vector3(c[0] + Math.cos(a) * r, this.cruise + rng.range(...F.rise), c[1] + Math.sin(a) * r))
      }
      this.path.push(this.home.clone())
      this.startJourney()
      return
    }
    const spots = this.element.spots
    if (spots?.length > 1) { // 青蛙：挑另一片荷叶跳过去
      const free = spots.map(s => new THREE.Vector3(...s)).filter(s => Geo.distance(this.spot, [s.x, s.z]) > 0.05 && !others.some(c => Geo.distance(c.at, [s.x, s.z]) < c.radius + this.body))
      if (free.length) { this.leap = { from: this.entity.position.clone(), to: rng.pick(free), t: 0 }; return }
    }
    const y = this.entity.position.y, door = [this.home.x, this.home.z]
    if (this.trips >= RULES.homeEvery && Geo.distance(this.spot, door) > this.planner.stride) {
      const route = this.planner.route(this.spot, door, others)
      if (route) { this.trips = 0; this.follow(route, y); return }
    }
    const route = this.planner.trip(this.spot, others, rng)
    if (route) this.follow(route, y)
    else if (this.planner.canTravel) {
      this.rest = rng.range(...RULES.rest.crowded)
      this.trapped += this.rest
      this.breakOut(others)
    } else {
      this.stepping = this.moveCycle
      this.settle = this.usualYaw + rng.range(-0.6, 0.6)
    }
  }

  /** 真的被困死了（贴着别的动物，很久一步也走不了）才挤出去。 */
  breakOut(others) {
    const B = RULES.blocked
    if (this.trapped < B.trapped || !others.some(c => Geo.distance(c.at, this.spot) < c.radius + this.body + 0.05)) return
    this.trapped = 0
    this.squeeze = B.squeeze
    this.rest = 0
  }

  /** 从一片荷叶跳到另一片：先转过去，只在腾空的那一段前进。 */
  stepLeap(dt) {
    const l = this.leap, heading = Geo.heading([l.from.x, l.from.z], [l.to.x, l.to.z])
    if (l.t === 0 && Math.abs(Geo.difference(this.yaw, heading)) > 0.05) { this.idle(dt); this.turn(heading, dt, this.turnRate); return }
    this.playMove()
    l.t += dt / this.moveCycle
    const H = RULES.hop, k = Math.min(Math.max((l.t - H.from) / (H.to - H.from), 0), 1)
    this.entity.position.lerpVectors(l.from, l.to, k)
    this.entity.position.y += RULES.leap * Math.sin(Math.PI * k)
    if (l.t < 1) return
    this.entity.position.copy(l.to)
    this.leap = null
    this.arrive()
  }

  /** 会飞的从别的动物头顶上过：返回至少要飞多高。两只都在飞时，高的那只让。 */
  overOthers(others) {
    const y = this.entity.position.y, O = RULES.over
    let least = -Infinity
    for (const o of others) {
      const close = Geo.distance(o.at, this.spot) < o.radius + this.reach + O.near
      if (close && (!o.air || y > o.low || (y === o.low && this.element.id > o.actor.element.id)) && o.high > y - 2) least = Math.max(least, o.high + O.above)
    }
    return least
  }

  arrive() {
    this.endJourney('到了')
    this.trapped = 0
    if (this.happyAtHome) {
      const eye = this.happyAtHome
      this.happyAtHome = null
      this.rest = this.rng.range(...RULES.rest.arrive)
      this.cheer(eye)
      return
    }
    this.rest = this.squeeze > 0 ? 0.1 : this.rng.range(...RULES.rest.arrive) // 还挤着就马上再走
    this.idleLeft = 0
    this.blocked = 0
    this.yields = 0
    if (Geo.distance(this.spot, [this.home.x, this.home.z]) < 0.1 && !this.element.spots) this.settle = this.usualYaw
    else if (this.rng.next() < RULES.lookAround) this.settle = this.yaw + this.rng.range(-1, 1)
  }

  get hopFactor() {
    if (this.element.behavior !== 'hop') return 1
    const cycle = Math.max(this.moveCycle, 0.1), t = (this.moveClock % cycle) / cycle, H = RULES.hop
    return t > H.from && t < H.to ? 1 / (H.to - H.from) : 0
  }
  get turnRate() {
    const T = RULES.turn
    return this.medium === 'air' ? T.air : this.medium === 'land' ? T.land : this.element.behavior === 'float' ? T.float : T.water
  }
  turn(heading, dt, rate) {
    this.yaw = Geo.turn(this.yaw, heading, rate * dt)
    this.entity.rotation.y = this.yaw
  }

  advance(dt, others) {
    const goal = this.path[0], here = this.spot, there = [goal.x, goal.z], d = Geo.distance(here, there)
    const air = this.medium === 'air', last = this.path.length === 1, y = this.entity.position.y
    let climb = 0, wanted = goal.y
    if (air) {
      // 最后一段是回家降落，其余都在巡航高度
      if (last && goal.distanceTo(this.home) < 0.01) wanted = Flight.height(goal.y, this.cruise, d)
      wanted = Math.max(wanted, this.overOthers(this.near))
      climb = Flight.climb(y, wanted, this.speed, dt)
    }
    // 一直走到正好落在点上，不跳过去；会飞的还要等高度也到了
    if (last ? d < 1e-4 && (!air || Math.abs(goal.y - y) < 1e-4) : d <= 0.03) {
      this.path.shift()
      if (!this.path.length && this.hover <= 0) this.arrive()
      return
    }
    if (d < 1e-4) { // 已经在落脚点正上方，只差高度
      this.playMove()
      this.entity.position.y += climb
      return
    }
    // 最后一两厘米方向算不准，不再转身，直接走完
    const close = last && d < 0.015, heading = close ? this.yaw : Geo.heading(here, there)
    this.turn(heading, dt, this.turnRate)
    let pace = close ? 1 : Geo.pace(Geo.difference(this.yaw, heading))
    if (air) pace = Math.max(pace, RULES.fly.drift) * Flight.pace(wanted - y)
    let start = 1
    if (this.strides) {
      const G = RULES.gait
      if (last) pace *= Math.max(G.slow, Math.min(1, d / (this.speed * G.stop)))
      if (!this.strode) this.started = 0
      start = Math.min(1, (this.started + dt) / G.start)
    }
    const step = Math.min(d, this.speed * dt * pace * start * this.hopFactor)
    const next = [here[0] + (there[0] - here[0]) * step / d, here[1] + (there[1] - here[1]) * step / d]
    // 挤过去要挤到完全错开为止，不停在别人身上
    if (this.squeeze > 0) {
      const touching = this.crowd(this.near).some(c => Geo.distance(c.at, here) < c.radius + this.body)
      this.squeeze = Math.max(this.squeeze - dt, touching ? dt : 0)
    }
    if (air) { // 前面的动物还没飞过头顶：先升高，不往前
      const low = y + climb, hit = this.near.some(o => o.low < low + this.height && o.high > low && Geo.distance(o.at, next) < o.radius + this.reach && Geo.distance(o.at, next) < Geo.distance(o.at, here))
      if (hit) { this.playMove(); this.entity.position.y += climb; return }
    }
    const bump = !air && this.squeeze <= 0 && others.some(c => {
      const after = Geo.distance(c.at, next)
      return after < c.radius + this.body && after < Geo.distance(c.at, here)
    })
    if (bump) {
      const B = RULES.blocked
      this.blocked += dt
      this.trapped += dt
      if (this.blocked > B.idle) this.idle(dt)
      if (this.blocked > B.reroute) {
        this.blocked = 0
        this.yields += 1
        const end = this.path[this.path.length - 1]
        const route = (this.yields <= B.yields && this.planner.route(here, [end.x, end.z], others)) || this.planner.trip(here, others, this.rng)
        if (route) { // 换路还是同一次出门，走过的接着算
          const trip = this.journey
          this.journey = null
          this.follow(route, end.y)
          if (trip) this.journey = trip
        } else { this.path = []; this.endJourney('走不通'); this.rest = this.rng.range(...RULES.rest.gaveUp); this.breakOut(others) }
      }
      return
    }
    if (this.moveClock > 1) this.trapped = 0
    this.blocked = 0
    this.playMove()
    this.started += dt
    this.stroding = true
    this.moveClock += dt
    const share = this.strides ? Math.max(pace, RULES.gait.turning * (pace < 0.05 ? 1 : 0)) : 1
    this.keepStep(share)
    if (this.journey) this.journey.moved += dt * share
    this.entity.position.set(next[0], y + climb, next[1])
  }

  /** others：别的动物的 presence。 */
  update(dt, others) {
    this.near = others
    this.stroding = false
    this.tick(dt, this.squeeze > 0 ? [] : this.crowd(others)) // 正在挤出去时谁也不让
    this.strode = this.stroding
    this.mixer.update(dt)
  }

  tick(dt, others) {
    if (this.happyLeft > 0) {
      this.happyLeft -= dt
      if (this.happyLeft <= 0) this.resume()
      return
    }
    if (this.inCeremony) return
    if (!this.awake) { this.fidget(dt); return }
    if (this.greeting != null) {
      if (this.medium === 'air' && (this.path.length || this.hover > 0)) this.playMove(); else this.idle(dt)
      this.turn(this.greeting, dt, RULES.turn.greet)
      if (Math.abs(Geo.difference(this.yaw, this.greeting)) < 0.1) this.beHappy()
      return
    }
    if (this.salute > 0) {
      this.salute -= dt
      this.playMove()
      this.turn(this.saluteYaw, dt, RULES.turn.greet)
      if (this.salute <= 0) this.flyHome()
      return
    }
    if (this.leap) { this.stepLeap(dt); return }
    if (this.path.length) { this.advance(dt, others); return }
    if (this.hover > 0) {
      this.hover -= dt
      this.playMove()
      if (this.hover <= 0 && this.medium === 'air') this.flyHome()
      return
    }
    if (this.stepping > 0) {
      this.stepping -= dt
      this.playMove()
      this.keepStep(1)
      if (this.settle != null) this.turn(this.settle, dt, RULES.turn.stepping)
      if (this.stepping <= 0) { this.settle = null; this.rest = this.rng.range(...RULES.rest.arrive); this.idleLeft = 0 }
      return
    }
    if (this.settle != null) {
      if (this.medium === 'air') this.idle(dt); else { this.playMove(); this.keepStep(RULES.gait.turning) }
      this.turn(this.settle, dt, this.turnRate * RULES.turn.settle)
      if (Math.abs(Geo.difference(this.yaw, this.settle)) < 0.02) this.settle = null
      return
    }
    this.idle(dt)
    this.rest -= dt
    if (this.rest <= 0 && (this.playing == null || this.playing === 'idle')) this.setOut(others)
  }
}

export function isShadow(o) {
  for (let e = o; e; e = e.parent) if (e.name.startsWith('shadow_')) return true
  return false
}
