// 移植自 ios/ColorWorld/World/Actor.swift。函数名和顺序尽量保持一样，方便两边对照。
import * as THREE from 'three'
import { FPS, RULES } from './rules.js'
import { Flight, Geo, TripPlanner } from './nav.js'

/** 每只动物的脾气：从 id 算出 0–1 之间固定的数，Swift 算出来一样。 */
export function trait(kind, id) {
  let h = 2166136261
  for (const b of new TextEncoder().encode(kind + id)) h = Math.imul(h ^ b, 16777619) >>> 0
  h = Math.imul(h ^ (h >>> 15), 0x2c1b3c6d) >>> 0
  h = (h ^ (h >>> 13)) >>> 0
  const [a, b] = RULES.trait[kind]
  return a + (b - a) * (h / 4294967296)
}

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
    const Z = RULES.mood.zip
    this.zip = element.behavior === 'fly' ? 1 : Math.min(Z.most, Math.max(1, Z.brisk / this.speed))
    this.tempo = trait('tempo', element.id)
    this.patience = trait('patience', element.id)
    this.curious = trait('curious', element.id)
    this.sleepy = trait('sleepy', element.id)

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
    this.ceremony = false
    /** 仪式刚做完：马上开始过日子，不用排队。 */
    this.celebrated = false
    /** 刚打开世界，还没排好谁先动；lot 是抽到的签。 */
    this.opening = false
    this.lot = 0
    /** 还要过多久想招呼孩子；上次招呼完过了多久。 */
    this.twitch = rng.range(...RULES.twitch.first)
    this.quiet = 99
    /** 转过去以后要做个动作给谁看：'child' 是孩子，'pal' 是伙伴。show 是哪个动作。 */
    this.hail = null
    this.show = 'happy'
    /** 正在打盹，还睡多久；这次过日子过了多久。 */
    this.nap = 0
    this.age = 0
    /** 和谁碰面：{ pal, going: 是不是走过去的那只, left: 还等多久 }；social 秒后才想再碰面。 */
    this.date = null
    this.social = 0
    /** 涂好的走着走着，还要过多久开心一跳。 */
    this.joy = 0
    /** 镜头在哪，world 每帧告诉它；没告诉时当成在岛的正前方。 */
    this.eye = null
    this.near = []
    this.playing = null
    this.awake = false
    /** 正在带孩子去看下一个：{ spot 看哪, haste 快几倍 }。 */
    this.guide = null
    /** 轮到涂它了：在原地等孩子，不走开。 */
    this.invited = false
    /** 正在演的小故事里的角色（stories.js），没有就是 null。 */
    this.script = null
    this.birthplace = { home: this.home.clone(), center: this.planner.center, cruise: this.cruise }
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
  get mood() { return this.awake ? RULES.mood.happy : RULES.mood.calm }
  /** 现在的快慢：走的速度和动作的快慢一起乘这个数，脚才不打滑。 */
  get vigor() { return this.mood.pace * this.tempo * this.zip * (this.guide?.haste ?? 1) }
  /** 现在全速每秒走多少米。 */
  get swift() { return this.speed * this.vigor }
  get mates() { return this.near.map(o => o.actor).filter(Boolean) }
  get napping() { return this.nap > 0 }
  /** 没有要紧事（闲着，或者只是在地上闲逛），可以和伙伴碰面。 */
  get free() {
    return this.awake && !this.script && !this.ceremony && this.medium !== 'air' && !this.leap && !this.hail && !this.date && !this.guide && this.greeting == null &&
      this.happyLeft <= 0 && this.stepping <= 0 && this.squeeze <= 0 && this.social <= 0
  }
  /** 唤醒仪式中，位置由仪式控制。仪式一开始就放下手里的事站好；青蛙跳到一半的，仪式完了接着跳完。 */
  get inCeremony() { return this.ceremony }
  set inCeremony(on) {
    if (on === this.ceremony) return
    this.ceremony = on
    if (!on) return
    this.celebrated = true
    this.dropAll()
    this.path = []
    this.playing = null
    if (this.medium === 'air' && !this.perched) this.playMove(); else this.play('idle')
  }
  get canTravel() { return this.medium === 'air' || this.planner.canTravel }
  /** 会飞的是不是站在落脚点上。 */
  get perched() { return this.entity.position.distanceTo(this.home) < 0.03 }
  /** 给别的动物看的：站在哪、转一圈占多大、从多高到多高。 */
  get presence() {
    const y = this.entity.position.y
    return { at: this.spot, radius: this.reach, low: y, high: y + this.height, air: this.medium === 'air', actor: this }
  }
  /** 正跳在半空时，落点那里先当成有它在，别的动物就不会游进来。 */
  get landing() {
    const at = this.script?.landing, y = this.home.y
    return at ? { at, radius: this.reach, low: y, high: y + this.height, air: false, actor: null } : null
  }
  /** 落在 to 不会碰到谁。 */
  canLand(to) { return !this.crowd(this.near).some(c => Geo.distance(c.at, to) < c.radius + this.body) }
  /** 请停在落点上、没在演的让开。 */
  clearLanding(to) {
    for (const o of this.mates) {
      const room = this.reach + o.reach + RULES.blocked.gap
      if (!o.script && o.medium === this.medium && Geo.distance(o.spot, to) < room) o.stepAside(q => Geo.distance(q, to) > room + 0.05, true)
    }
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
    if (this.salute > 0) return '回应你'
    if (this.script) return this.script.label
    if (this.guide) return '带你去看下一个'
    if (this.greeting != null) return '转向镜头'
    if (this.hail) return this.hail === 'child' ? '招呼你来涂色' : '和伙伴打招呼'
    if (this.napping) return '打盹'
    if (this.happyLeft > 0) return '开心'
    if (this.blocked > 0) return '被挡住，等一下'
    if (this.date) return this.date.going ? '去找伙伴' : '等伙伴'
    if (this.path.length) return this.medium === 'air' ? '飞' : '去下一个地方'
    if (this.hover > 0) return '悬停'
    if (this.stepping > 0) return '原地做动作'
    if (this.settle != null) return '转身'
    return STATE[this.playing] || this.playing || '—'
  }

  // ---- 动作
  /** phase：从这一段的几成处开始播。 */
  play(name, speed = this.tempo, blend = RULES.blend.normal, phase = 0) {
    const next = this.clips[name]
    if (this.playing === name || !next) return
    const old = this.current
    this.playing = name
    if (name === 'move') this.moveClock = 0
    next.reset()
    next.time = phase * next.getClip().duration
    next.enabled = true
    next.setEffectiveTimeScale(speed)
    next.setEffectiveWeight(1)
    next.play()
    if (old && old !== next) { old.fadeOut(blend); next.fadeIn(blend) }
    this.current = next
  }
  playMove(phase = 0) { this.play('move', this.moveRate * this.vigor, RULES.blend.normal, phase) }
  /** 走路的动物，脚步快慢跟着身体实际走的速度，脚才不打滑。share：现在是全速的几成。 */
  keepStep(share) {
    if (this.strides && this.playing === 'move') this.current.setEffectiveTimeScale(this.moveRate * this.vigor * share)
  }
  get strides() { return this.element.behavior === 'walk' }

  /** 一段动作按自己的快慢播完要几秒。 */
  lasts(name) { return Math.max(this.seconds(name) / this.tempo, 0.5) }

  /** 待机：几种小动作换着来，歇的时间不够播完时就不换，免得耽误出门。 */
  idle(dt) {
    this.idleLeft -= dt
    if (this.playing?.startsWith('idle') && this.idleLeft > 0) return
    const extras = ['idle2', 'idle3'].filter(n => this.clips[n] && n !== this.playing && this.rest >= this.lasts(n) * 0.7)
    const next = extras.length && this.rng.next() < this.mood.extra ? this.rng.pick(extras) : 'idle'
    this.idleLeft = this.lasts(next)
    this.play(next)
  }

  /** 放下正在做的事（不管走到哪）。 */
  dropAll() {
    this.part()
    this.guide = null
    this.greeting = null
    this.settle = null
    this.hail = null
    this.stepping = 0
    this.hover = 0
    this.happyLeft = 0
    this.salute = 0
    this.happyAtHome = null
    this.nap = 0
  }

  /** 开始过日子。on：涂好了；没涂色的也是活的，只是安静一点。 */
  wake(on) {
    this.dropAll()
    this.awake = on
    this.playing = null
    this.trapped = 0
    this.path = []
    this.age = 0
    this.social = this.rng.range(0, RULES.meet.every[0])
    this.joy = this.rng.range(...RULES.mood.happy.joy)
    this.endJourney('重新开始')
    this.opening = !this.celebrated
    this.lot = this.rng.next()
    this.celebrated = false
    this.rest = this.medium === 'air' ? RULES.rest.wakeAir : this.rng.range(...RULES.rest.wake)
    // 仪式开始时正跳到一半：接着跳完，不停在水面上
    const l = this.leap
    if (l && l.t > RULES.hop.from && this.entity.position.distanceTo(l.from) > 0.01 && this.entity.position.distanceTo(this.leapAt(l)) < 0.01) { this.playMove(Math.min(l.t, 0.99)); return }
    this.leap = null
    if (this.medium === 'air' && this.entity.position.distanceTo(this.home) > 0.1) { this.opening = false; this.flyHome(); return }
    // 每只从不同的地方开始播，不会一起点头
    const phase = this.rng.next()
    this.idleLeft = this.lasts('idle') * (1 - phase)
    this.play('idle', this.tempo, RULES.blend.normal, phase)
  }
  /** 刚打开世界：按抽的签一只接一只动起来，最前面的一开始就在走。 */
  awaitTurn() {
    this.opening = false
    const O = RULES.opening, mates = this.mates, rank = mates.filter(m => m.lot < this.lot).length
    this.rest = Math.max(0, (rank + this.rng.next()) / (mates.length + 1) * O.spread - O.head)
  }

  cheer(eye) {
    if (!eye || this.inCeremony) { this.beHappy(); return }
    if (this.hail) this.happyLeft = 0 // 正在和别人打招呼：马上转过来看孩子
    this.part()
    this.guide = null
    this.hail = null
    this.settle = null
    this.stepping = 0
    this.nap = 0
    if (!this.awake && !this.leap && (this.medium !== 'air' || this.perched)) { this.path = []; this.endJourney('被点到') }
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
    this.play('happy', this.tempo, RULES.blend.happy)
    this.happyLeft = this.lasts('happy')
    if (this.journey) this.journey.interrupted = true
  }
  /** 开心完（或者招呼完）接着过日子。 */
  resume() {
    const hail = this.hail
    this.hail = null
    this.playing = null
    this.idleLeft = 0
    if (this.inCeremony) { this.idle(0); return }
    if (hail === 'next' && this.eye) { this.rest = 4; this.greeting = Geo.heading(this.spot, [this.eye.x, this.eye.z]); return } // 看完那边，回头看看孩子
    if (hail === 'child') { this.quiet = 0; this.pause() }
    else if (hail === 'pal') { this.date = null; this.social = this.rng.range(...RULES.meet.every); this.rest = this.rng.range(...RULES.rest.met) }
    else if (!this.awake && !this.path.length) this.rest = RULES.stay
    if (this.path.length || this.hover > 0) this.playMove()
    else if (!this.napping) this.idle(0)
  }

  // ---- 歇着时
  /** 停下来歇一会儿；没涂色的有时打个盹。 */
  pause() {
    this.rest = this.rng.range(...this.mood.rest) * this.patience
    this.idleLeft = 0
    const N = RULES.nap
    if (this.awake || !this.clips.sleep || this.age < N.after || (this.medium === 'air' && !this.perched)) return
    if (this.mates.filter(m => m.napping).length >= N.most || this.rng.next() >= N.chance * this.sleepy) return
    this.nap = this.rng.range(...N.last)
    this.play('sleep', this.tempo, RULES.blend.sleep)
  }

  /** 没涂色的隔一阵转过来看看孩子，做个小动作：「给我涂颜色吧」。一次只有一只。 */
  beckon() {
    const T = RULES.twitch
    if (this.awake || this.twitch > 0 || (this.medium === 'air' && !this.perched)) return false
    if (this.mates.some(m => m.hail === 'child' || m.quiet < T.gap)) return false
    this.twitch = this.rng.range(...T.every) / this.curious
    const extras = ['idle2', 'idle3'].filter(n => this.clips[n]), eye = this.eye ?? { x: 0, z: 18 }
    this.face([eye.x, eye.z], 'child', this.rng.next() < T.hop || !extras.length ? 'happy' : this.rng.pick(extras))
    return true
  }
  /** 转过去，然后做个动作给它看。 */
  face(spot, hail, show) {
    this.settle = Geo.heading(this.spot, spot)
    this.hail = hail
    this.show = show
  }
  showOff() {
    if (this.show === 'happy' || !this.clips[this.show]) { this.beHappy(); if (this.happyLeft <= 0) this.resume(); return }
    this.playing = null
    this.play(this.show)
    this.happyLeft = this.lasts(this.show)
  }

  /** 孩子点它了：没涂色的停在原地别走开。 */
  standStill() {
    if (this.awake || this.inCeremony || this.leap || this.medium === 'air') return
    this.dropAll()
    if (this.path.length) { this.path = []; this.endJourney('被点到') }
    if (!this.playing?.startsWith('idle')) { this.idleLeft = 0; this.idle(0) }
    this.rest = Math.max(this.rest, RULES.stay)
  }

  // ---- 接力（relay.js）
  /** 带孩子去看 spot 那边：快步过去，朝着它开心一下，再回头看孩子。size：那边那个东西的半径；top：它有多高。 */
  lead(spot, size, top) {
    if (this.inCeremony || this.leap) return false
    this.dropAll()
    this.path = []
    this.endJourney('带路')
    this.opening = false
    const L = RULES.relay, here = this.spot, to = [spot.x, spot.z], haste = far => Math.min(L.haste, Math.max(1, far / (this.speed * this.vigor * L.trek)))
    if (this.medium === 'air') {
      const d = Math.max(Geo.distance(here, to), 0.01), k = Math.max(0, d - size - 0.35) / d
      this.path = [new THREE.Vector3(here[0] + (to[0] - here[0]) * k, top + 0.25, here[1] + (to[1] - here[1]) * k)]
      this.hover = 2.5
      this.guide = { spot: to, haste: haste(d * k) }
      this.startJourney()
      this.playMove()
      return true
    }
    const P = this.planner, crowd = this.crowd(this.near), room = size + this.reach + 0.12, far = Geo.distance(here, to)
    // 站近一点、少绕路，别站到孩子和那个东西中间挡着
    const eye = this.eye ?? { x: 0, z: 18 }, view = Math.max(Geo.distance([eye.x, eye.z], to), 0.01)
    const pull = q => Geo.distance(q, to) + Geo.distance(q, here) * 0.15 + 2 * Math.max(0, ((q[0] - to[0]) * (eye.x - to[0]) + (q[1] - to[1]) * (eye.z - to[1])) / view / Geo.distance(q, to) - 0.25)
    const spots = P.grid && !(this.element.spots?.length > 1) ? P.cells.map(i => P.grid.center(i)).filter(q => Geo.distance(q, to) > room && Geo.distance(q, to) < far - 0.2 && !crowd.some(c => Geo.distance(c.at, q) < c.radius + this.body)) : []
    spots.sort((a, b) => pull(a) - pull(b))
    for (const q of spots.slice(0, 4)) {
      const route = P.route(here, q, crowd)
      if (!route) continue
      this.guide = { spot: to, haste: haste(Geo.length(here, route)) }
      this.follow(route, this.entity.position.y)
      return true
    }
    this.point(to) // 过不去：原地转过去看
    return true
  }
  /** 朝着下一个开心一下。 */
  point(spot) {
    this.guide = null
    this.face(spot, 'next', 'happy')
  }
  /** 会飞的搬到新的落脚点，以后就住在那边。from：从哪飞进画面。 */
  moveIn(spot, from) {
    this.dropAll()
    this.path = []
    if (from) this.entity.position.copy(from)
    this.opening = false
    this.home.copy(spot)
    this.cruise = Math.max(this.birthplace.cruise, spot.y + 0.3)
    this.planner.center = [spot.x, spot.z]
    const L = RULES.relay
    this.guide = { spot: [spot.x, spot.z], haste: Math.min(L.haste * 1.6, Math.max(1, Geo.distance(this.spot, [spot.x, spot.z]) / (this.swift * L.trek * 0.4))) }
    this.flyHome()
  }
  moveBack() {
    this.home.copy(this.birthplace.home)
    this.cruise = this.birthplace.cruise
    this.planner.center = this.birthplace.center
  }
  /** 轮到它了：在原地等孩子。 */
  stayFor(seconds) {
    this.standStill()
    if (this.medium === 'air' && !this.perched && !this.inCeremony) { // 正在外面飞：快点回来
      this.dropAll()
      this.path = []
      this.guide = { spot: [this.home.x, this.home.z], haste: 2.5 }
      this.flyHome()
    }
    this.rest = Math.max(this.rest, seconds)
  }
  /** 招呼一下孩子：看着她跳一跳。 */
  wave() {
    if (this.path.length || this.hover > 0 || this.leap || this.hail || this.greeting != null || this.happyLeft > 0 || this.inCeremony || (this.medium === 'air' && !this.perched)) return
    this.nap = 0
    this.stepping = 0
    const eye = this.eye ?? { x: 0, z: 18 }
    this.face([eye.x, eye.z], 'child', 'happy')
  }

  // ---- 找伙伴
  /** 走到一个闲着的伙伴跟前。只在同一张地图上找（陆地找陆地，水里找水里）。 */
  meet(others) {
    const M = RULES.meet, P = this.planner
    if (!this.free || !P.grid || this.element.spots?.length > 1 || this.rng.next() >= M.chance) return false
    const mates = this.mates.filter(m => m.free && m.planner.grid === P.grid && !(m.element.spots?.length > 1) && Geo.distance(m.spot, this.spot) < M.far)
    mates.sort((a, b) => Geo.distance(a.spot, this.spot) - Geo.distance(b.spot, this.spot))
    for (const m of mates.slice(0, 2)) {
      const d = this.reach + m.reach + RULES.blocked.gap + M.room, toMe = Geo.heading(m.spot, this.spot)
      let left = 3
      for (let k = 0; k < 12 && left; k++) {
        // 从靠自己这边开始，左右轮流往后找一个站得下的地方
        const a = toMe + (k % 2 ? 1 : -1) * Math.ceil(k / 2) * Math.PI / 6, q = [m.spot[0] + Math.cos(a) * d, m.spot[1] - Math.sin(a) * d]
        if (!this.places.has(P.grid.index(q)) || Geo.distance(this.spot, q) < P.stride || others.some(c => Geo.distance(c.at, q) < c.radius + this.body)) continue
        left -= 1
        const route = P.route(this.spot, q, others)
        if (!route || Geo.length(this.spot, route) > this.swift * M.wait * 0.8) continue
        // 伙伴正在闲逛的话，看见它来了就停下来等
        if (m.path.length) { m.path = []; m.endJourney('等伙伴'); m.idleLeft = 0 }
        m.settle = null
        m.rest = M.wait
        this.date = { pal: m, going: true, left: M.wait }
        m.date = { pal: this, going: false, left: M.wait }
        this.follow(route, this.entity.position.y)
        return true
      }
    }
    return false
  }
  /** 不碰面了，两边都放下。 */
  part() {
    const pal = this.date?.pal
    if (!pal) return
    this.date = null
    this.social = this.rng.range(...RULES.meet.every)
    if (pal.date?.pal !== this || pal.hail === 'pal') return
    pal.date = null
    pal.rest = Math.min(pal.rest, 1)
  }
  /** 走到伙伴跟前了：两只转过来面对面，都开心一下。走到别处去了就算了。 */
  greetPal() {
    const pal = this.date.pal, near = this.reach + pal.reach + RULES.blocked.gap + RULES.meet.room + 0.1
    if (pal.date?.pal !== this || Geo.distance(this.spot, pal.spot) > near) { this.part(); return false }
    this.face(pal.spot, 'pal', 'happy')
    pal.face(this.spot, 'pal', 'happy')
    return true
  }
  /** 等着伙伴走过来，近了就转过去看它。 */
  expect(dt) {
    const d = this.date, at = d.pal.spot
    d.left -= dt
    if (d.left <= 0 || d.pal.date?.pal !== this) { this.part(); this.rest = 1; return }
    this.idle(dt)
    const heading = Geo.heading(this.spot, at)
    if (Geo.distance(this.spot, at) < RULES.meet.look && Math.abs(Geo.difference(this.yaw, heading)) > 0.5) this.settle = heading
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
      const home = [this.home.x, this.home.z], points = rng.int(...this.mood.points)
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
    if (this.meet(others)) return
    const route = this.wander(others)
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

  /** 挑个地方逛：远近看心情，没涂色的不走远。 */
  wander(others) {
    const P = this.planner, M = this.mood, W = RULES.wander, here = this.spot, home = [this.home.x, this.home.z]
    if (!P.grid || P.cells.length < 2) return P.trip(here, others, this.rng)
    const wish = Math.max(P.stride, Math.min(this.rng.range(...M.trip), this.swift * M.longest)), options = []
    for (let k = 0; k < W.tries; k++) {
      const q = P.grid.center(this.rng.pick(P.cells)), d = Geo.distance(here, q)
      if (d < P.stride || others.some(c => Geo.distance(c.at, q) < c.radius + this.body)) continue
      options.push({ q, score: Math.abs(d - wish) + Math.max(0, Geo.distance(home, q) - M.range) * W.far })
    }
    options.sort((a, b) => a.score - b.score)
    for (const { q } of options.slice(0, W.routes)) {
      const route = P.route(here, q, others)
      if (route) return route
    }
    return null
  }

  /** 挡着别人的路了：走到旁边最近的一处。clear：站在那里就不挡了。swimming：在水里的也让。 */
  stepAside(clear, swimming = false) {
    const P = this.planner
    if (!(this.medium === 'land' || swimming && this.medium === 'water') || this.script || this.inCeremony || this.leap || this.guide || this.greeting != null || this.happyLeft > 0 || this.salute > 0 || this.element.spots || !P.grid) return
    const end = this.path[this.path.length - 1], here = this.spot, crowd = this.crowd(this.near)
    if (end && clear([end.x, end.z])) return // 已经在让了
    const open = P.cells.map(c => P.grid.center(c)).filter(q => clear(q) && !crowd.some(c => Geo.distance(c.at, q) < c.radius + this.body)).sort((a, b) => Geo.distance(a, here) - Geo.distance(b, here))
    for (const q of open.slice(0, 4)) {
      const route = P.route(here, q, crowd)
      if (!route) continue
      this.part()
      this.path = []
      this.settle = null
      this.stepping = 0
      this.hail = this.happyAtHome = null
      this.nap = 0
      this.opening = false
      this.follow(route, this.entity.position.y)
      return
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

  /** 跳到这个时候该在哪。 */
  leapAt(l) {
    const H = RULES.hop, k = Math.min(Math.max((l.t - H.from) / (H.to - H.from), 0), 1), p = l.from.clone().lerp(l.to, k)
    p.y += RULES.leap * Math.sin(Math.PI * k)
    return p
  }
  /** 从一片荷叶跳到另一片：先转过去，只在腾空的那一段前进。 */
  stepLeap(dt) {
    const l = this.leap, heading = Geo.heading([l.from.x, l.from.z], [l.to.x, l.to.z])
    if (l.t === 0 && Math.abs(Geo.difference(this.yaw, heading)) > 0.05) { this.idle(dt); this.turn(heading, dt, this.turnRate); return }
    this.playMove()
    l.t += dt * this.vigor / this.moveCycle
    this.entity.position.copy(this.leapAt(l))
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
      const close = Geo.distance(o.at, this.spot) < o.radius + this.reach + (this.guide ? 0.2 : O.near) // 被请来时大家都在旁边，快碰到了才从头顶过；是 0 会卡在别人跟前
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
      this.rest = this.rng.range(...this.mood.rest)
      this.cheer(eye)
      return
    }
    this.blocked = 0
    this.yields = 0
    if (this.guide && this.medium !== 'air') { this.point(this.guide.spot); return }
    this.guide = null
    if (this.date?.going && this.greetPal()) return
    if (this.squeeze > 0) { this.rest = 0.1; this.idleLeft = 0 } // 还挤着就马上再走
    else this.pause()
    if (this.napping) return
    if (this.squeeze <= 0 && this.rng.next() < this.mood.hop) { this.beHappy(); return }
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
    return (this.medium === 'air' ? T.air : this.medium === 'land' ? T.land : this.element.behavior === 'float' ? T.float : T.water) * this.vigor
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
      climb = Flight.climb(y, wanted, this.swift, dt * (this.guide ? 1.7 : 1)) // 被请来的落得干脆一点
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
      if (last) pace *= Math.max(G.slow, Math.min(1, d / (this.swift * G.stop)))
      if (!this.strode) this.started = 0
      start = Math.min(1, (this.started + dt) / G.start)
    }
    const step = Math.min(d, this.swift * dt * pace * start * this.hopFactor)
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
        if (this.yields > B.yields) this.part()
        const end = this.path[this.path.length - 1]
        const route = (this.yields <= B.yields && this.planner.route(here, [end.x, end.z], others)) || this.wander(others)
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
    this.moveClock += dt * this.vigor
    const share = this.strides ? Math.max(pace, RULES.gait.turning * (pace < 0.05 ? 1 : 0)) : 1
    this.keepStep(share)
    if (this.journey) this.journey.moved += dt * share * this.vigor
    this.entity.position.set(next[0], y + climb, next[1])
  }

  /** others：别的动物的 presence。 */
  update(dt, others) {
    this.near = others
    this.stroding = false
    this.age += dt
    this.quiet += dt
    this.social -= dt
    this.twitch -= dt
    this.tick(dt, this.squeeze > 0 ? [] : this.crowd(others)) // 正在挤出去时谁也不让
    this.strode = this.stroding
    this.mixer.update(dt)
  }

  tick(dt, others) {
    if (this.script?.run(dt, others)) return
    if (this.happyLeft > 0) {
      this.happyLeft -= dt
      if (this.happyLeft <= 0) this.resume()
      return
    }
    if (this.inCeremony) return
    if (this.opening) this.awaitTurn()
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
    if (this.path.length) {
      if (this.date && (this.date.left -= dt) <= 0) this.part()
      if (this.awake && this.medium !== 'air' && !this.date && !this.guide && this.squeeze <= 0) { // 走着走着高兴得跳一下
        this.joy -= dt
        if (this.joy <= 0) { this.joy = this.rng.range(...this.mood.joy); this.beHappy(); return }
      }
      this.advance(dt, others)
      return
    }
    if (this.hover > 0) {
      this.hover -= dt
      this.playMove()
      if (this.guide) this.turn(Geo.heading(this.spot, this.guide.spot), dt, RULES.turn.greet)
      if (this.hover <= 0 && this.medium === 'air') { this.guide = null; this.flyHome() }
      return
    }
    if (this.stepping > 0) {
      this.stepping -= dt
      this.playMove()
      this.keepStep(1)
      if (this.settle != null) this.turn(this.settle, dt, RULES.turn.stepping)
      if (this.stepping <= 0) { this.settle = null; this.pause() }
      return
    }
    if (this.settle != null) {
      if (this.medium === 'air') this.idle(dt); else { this.playMove(); this.keepStep(RULES.gait.turning) }
      this.turn(this.settle, dt, this.turnRate * RULES.turn.settle)
      if (Math.abs(Geo.difference(this.yaw, this.settle)) < 0.02) {
        this.settle = null
        if (this.hail) this.showOff()
      }
      return
    }
    if (this.nap > 0) {
      this.nap -= dt
      if (this.nap <= 0) { this.nap = 0; this.rest = this.rng.range(...RULES.rest.napped); this.idleLeft = 0; this.idle(0) }
      return
    }
    if (this.date) { this.expect(dt); return }
    if (this.beckon()) return
    this.idle(dt)
    this.rest -= dt
    if (this.rest <= 0 && !this.invited && (this.playing == null || this.playing === 'idle')) this.setOut(others)
  }
}

export function isShadow(o) {
  for (let e = o; e; e = e.parent) if (e.name.startsWith('shadow_')) return true
  return false
}
