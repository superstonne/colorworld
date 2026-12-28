// 一个世界：加载模型、贴图、镜头、点选、每帧更新。对应 App 的 World3D.swift。
import * as THREE from 'three'
import { GLTFLoader } from 'three/addons/loaders/GLTFLoader.js'
import { RULES, Rng } from './rules.js'
import { NavGrid } from './nav.js'
import { CameraRules } from './camera.js'
import { Hand } from './hand.js'
import { Actor, isShadow } from './actor.js'
import { Paper } from './paper.js'
import { clear, glow, hush, setMap, toon } from './toon.js'
import { CameraField, Surroundings, flight } from './field.js'

const C = RULES.camera, clamp = (x, a, b) => Math.min(Math.max(x, a), b)
const GROUND = /^(grass|sand|cloud_base|path)/

/** 大块背景：点一下只冒出小画笔，不移动镜头、不自动进画板。对应 Swift 的 WorldPack.Element.isBackdrop。 */
export const isBackdrop = e => e.kind === 'scenery' && (e.backdrop ?? /^(sky|grass|sand|cloud_base|river|pond|sea|hill)\d*$/.test(e.id))

/** 点到时弹一下：先鼓起来再弹回去，t 是过了多少秒，返回放大几倍。 */
export const bounce = t => t < 0 || t > 0.6 ? 1 : 1 + 0.16 * Math.sin(Math.min(t / 0.6, 1) * Math.PI * 3) * (1 - t / 0.6) ** 1.5

export class World {
  constructor(base, pack, seed) {
    this.base = base
    this.pack = pack
    this.scene = new THREE.Scene()
    this.scene.background = new THREE.Color(0x9fd3ff)
    this.camera = new THREE.PerspectiveCamera(C.fov, 4 / 3, 0.05, 400)
    this.view = { w: 1180, h: 820 }
    this.entities = {}
    this.actors = {}
    this.papers = {}
    this.awake = new Set()
    this.motions = []
    this.pops = []
    this.time = 0
    this.seed = seed
    this.rng = new Rng(seed)
    this.ray = new THREE.Raycaster()
    this.resetCamera()
  }

  isHero(id) { return this.pack.heroes?.includes(id) ?? this.element(id).kind === 'actor' }
  /** 没涂的背景安静，主角和涂好的醒目。 */
  mood(id) {
    const T = RULES.tones, base = id.replace(/\d+$/, ''), loud = this.awake.has(id) || this.isHero(id) || this.next === id
    hush(this.entities[id], loud ? null : T[base] ?? T[base.split('_')[0]] ?? T.other, base === 'sky' ? RULES.skyQuiet : 1)
    if (this.glows[id]) this.glows[id].visible = !this.awake.has(id)
  }
  /** 主角身后的柔光：跟着它走，很远很小时也看得见。 */
  stepGlow() {
    const G = RULES.glow, eye = this.camera.position, v = new THREE.Vector3()
    let i = 0
    for (const [id, s] of Object.entries(this.glows)) {
      i++
      if (!s.visible) continue
      const a = this.actors[id], c = this.middle(id), far = c.distanceTo(eye), dim = !this.next || this.next === id ? 1 : G.others
      const least = G.least / this.view.h * 2 * far * Math.tan(this.half), size = Math.max((a?.size ?? this.sizeOf(id).length()) * G.scale, least)
      if (!a) s.position.set(c.x, c.y - this.sizeOf(id).y / 2 + G.lift, c.z)
      else if (a.medium === 'air') s.position.copy(c).add(v.copy(c).sub(eye).normalize().multiplyScalar(a.size * 0.5))
      else s.position.copy(a.entity.position).setY(a.entity.position.y + G.lift)
      s.scale.setScalar(size)
      s.material.opacity = G.alpha * dim * (0.72 + 0.28 * Math.sin(this.time / G.pulse * 2 * Math.PI + i * 1.7))
    }
  }

  /** 东西的正中间，布景量一次就记住。 */
  middle(id) {
    if (this.actors[id]) return this.actors[id].center
    this.middles ||= {}
    return (this.middles[id] ||= new THREE.Box3().setFromObject(this.entities[id]).getCenter(new THREE.Vector3())).clone()
  }
  /** 花草、石头这种小布景。 */
  isSmall(e) {
    if (e.kind !== 'scenery' || isBackdrop(e) || !this.entities[e.id] || /^(star|sun|moon|cloud|mountain|leaves)/.test(e.id)) return false
    const s = this.sizeOf(e.id)
    return Math.max(s.x, s.y, s.z) < RULES.pick.smallThing
  }
  /** 请孩子来涂这一个：它变白发光，别的主角暗一点。null 是谁也不请。 */
  invite(id) {
    const old = this.next
    this.next = id
    for (const a of Object.values(this.actors)) a.invited = a.element.id === id
    if (old && !this.isHero(old) && this.glows[old]) { this.scene.remove(this.glows[old]); delete this.glows[old] }
    if (id && !this.glows[id] && !this.awake.has(id) && !isBackdrop(this.element(id))) this.scene.add(this.glows[id] = glow(this.actors[id]?.medium !== 'air'))
    for (const i of [old, id]) if (i) this.mood(i)
  }
  /** 从现在的方向往两边找，挑一个没有动物、树、房子挡在前面的角度。spots：要看见的几处。 */
  clearYaw(spots, target, pitch, distance) {
    const Y = this.yaw, eye = new THREE.Vector3(), near = new THREE.Vector3(), line = new THREE.Line3()
    const free = k => {
      eye.set(Math.cos(pitch) * Math.sin(Y + k), -Math.sin(pitch), Math.cos(pitch) * Math.cos(Y + k)).multiplyScalar(distance).add(target)
      return spots.every(s => {
        const dir = eye.clone().sub(s), far = dir.length()
        if (this.covered(s, Math.atan2(dir.x, dir.z), -Math.asin(dir.y / far), far)) return false
        line.set(s, eye)
        return Object.values(this.actors).every(a => a.center.distanceTo(s) < a.size * 0.5 || line.closestPointToPoint(a.center, true, near).distanceTo(a.center) > a.size * 0.5 + 0.1)
      })
    }
    return Y + ([0, 0.35, -0.35, 0.7, -0.7, 1.05, -1.05, 1.4, -1.4, 1.9, -1.9, 2.5, -2.5].find(free) ?? 0)
  }
  /** 把两处一起收进画面，方向不变。同一处就是凑近看它。room：里面有大个子时再退几米。 */
  frame(a, b, seconds, room = 0) {
    const d = clamp(a.distanceTo(b) * 1.75 + 3.2 + room, 3.2, this.rules.home.distance)
    // 高处的气球、风筝凑不近，看完整的世界
    if ([a, b].some(p => this.rules.isWide(p.toArray(), 0))) { this.wholeWorld(seconds); return }
    const target = a.clone().lerp(b, 0.5), pitch = this.rules.rig.pitchAt(d) - 0.12
    this.flyTo({ target, distance: d, pitch, yaw: this.clearYaw([a, b], target, pitch, d) }, seconds, 0.8)
  }

  element(id) { return this.pack.elements.find(e => e.id === id) }

  async load(progress = () => {}) {
    const loader = new GLTFLoader(), p = this.pack
    const glb = f => loader.loadAsync(`${this.base}/${f}`)
    if (p.nav) {
      const { origin, cell, unit } = p.nav
      this.nav = Object.fromEntries(['land', 'water'].map(k => [k, new NavGrid(origin, cell, unit, p.nav[k]?.length ? p.nav[k] : ['0'])]))
    }
    progress('读取岛')
    const island = (await glb('scene.glb')).scene
    this.scene.add(island)
    this.dress(island)
    for (const g of p.gems || []) { const o = island.getObjectByName(g.entity); if (o) o.visible = false }
    for (const e of p.elements) {
      let entity
      if (e.kind === 'actor') {
        progress(`读取${e.name}`)
        const gltf = await glb(e.file), holder = new THREE.Group()
        holder.name = `actor_${e.id}`
        this.dress(gltf.scene)
        if (e.scale && e.scale !== 1) gltf.scene.scale.multiplyScalar(e.scale)
        holder.add(gltf.scene)
        holder.position.set(...e.home)
        holder.rotation.y = (e.heading ?? 0) * Math.PI / 180
        this.scene.add(holder)
        entity = holder
        this.actors[e.id] = new Actor(e, holder, gltf.scene, gltf.animations[0], this.nav, this.rng)
      } else {
        entity = island.getObjectByName(e.entity)
        if (!entity) { console.warn('场景里没有', e.entity); continue }
        if (e.motion && e.motion !== 'none') this.motions.push({ entity, motion: e.motion, rest: { p: entity.position.clone(), q: entity.quaternion.clone(), s: entity.scale.clone() } })
      }
      entity.userData.element = e
      this.entities[e.id] = entity
    }
    if (p.hasDoor && p.door) {
      this.door = (await glb('door.glb')).scene
      this.dress(this.door)
      this.door.position.set(...p.door)
      this.door.visible = false
      this.scene.add(this.door)
    }
    progress('铺白纸')
    await Promise.all(p.elements.map(async e => {
      this.papers[e.id] = await new Paper(this.base, e.id).loadLines()
      if (e.blank !== 'model') { this.papers[e.id].commit(); this.wear(e.id) }
    }))
    for (const a of Object.values(this.actors)) a.wake(false)
    this.glows = {}
    for (const id of Object.keys(this.actors)) if (this.isHero(id)) this.scene.add(this.glows[id] = glow(this.actors[id].medium !== 'air'))
    for (const id of Object.keys(this.entities)) { this.mood(id); if (/^(sky|sun|moon|star|cloud\d)/.test(id)) clear(this.entities[id]) }
    // 岛底下的云、泥土这些不能涂的布景也压暗一点，不比主角亮
    island.traverse(o => {
      if (!o.isMesh || !o.material.uniforms || o.userData.material.startsWith('shadow_')) return
      let e = o
      while (e && !e.userData.element && !/^gem/i.test(e.name)) e = e.parent
      if (!e) hush(o, RULES.tones.rest)
    })
    progress('量镜头能去的地方')
    this.measure()
    return this
  }

  /** 换成卡通材质。 */
  dress(root) {
    const blank = new Set(this.pack.elements.filter(e => e.blank === 'model').map(e => `paint_${e.id}`))
    root.traverse(o => {
      if (!o.isMesh) return
      const name = o.material.name.replace(/\.\d+$/, '')
      o.material = toon(o.material, blank.has(name))
      o.userData.material = name
      if (o.isSkinnedMesh) o.frustumCulled = false
      if (name.startsWith('shadow_')) o.renderOrder = 1
    })
  }

  /** 把这张纸贴到模型上。 */
  wear(id) {
    this.entities[id]?.traverse(o => { if (o.isMesh && o.userData.material === `paint_${id}`) setMap(o.material, this.papers[id].texture) })
  }

  // ---- 涂色和醒来

  /** 涂好了：贴上画，活过来。ceremony 为真时浮起、开心、落地（简化版唤醒仪式）。 */
  awaken(id, ceremony = true) {
    this.papers[id].commit()
    this.wear(id)
    this.awake.add(id)
    this.mood(id)
    const a = this.actors[id]
    if (!a) { this.pop(id); return }
    if (!ceremony) { a.wake(true); return }
    a.standStill()
    a.awake = false
    a.inCeremony = true
    this.ceremony = { id, t: 0, y: a.entity.position.y, cheered: false }
  }

  async paintAll(seed = this.seed) {
    const rng = new Rng(seed ^ 0x5eed)
    for (const e of this.pack.elements) {
      if (e.blank === 'model') continue
      await this.papers[e.id].auto(rng)
      this.awaken(e.id, false)
    }
  }

  clearAll() {
    this.ceremony = null
    this.awake.clear()
    for (const e of this.pack.elements) {
      if (e.blank !== 'model') { this.papers[e.id].clear(); this.papers[e.id].commit() }
      this.mood(e.id)
      const a = this.actors[e.id]
      if (a) { a.inCeremony = false; a.entity.scale.setScalar(1); this.goHome(a); a.wake(false) }
    }
    this.relay?.begin()
  }
  goHome(a) {
    a.script = null
    a.moveBack()
    a.standStill()
    a.entity.position.copy(a.home)
    a.yaw = a.usualYaw
    a.entity.rotation.y = a.yaw
  }

  /** 固定种子重来：动物回家，随机数从头开始。 */
  restart(seed) {
    this.seed = seed
    this.rng.s = seed >>> 0
    this.time = 0
    this.ceremony = null
    for (const a of Object.values(this.actors)) {
      a.inCeremony = false
      a.entity.scale.setScalar(1)
      this.goHome(a)
      a.mixer.stopAllAction()
      a.current = null
      a.trips = 0
      a.blocked = a.yields = a.squeeze = a.trapped = 0
      a.journey = null
      a.log = []
      a.twitch = this.rng.range(...RULES.twitch.first)
      a.wake(this.awake.has(a.element.id))
    }
  }

  /** 量出镜头能去的地方：岛上所有不动的东西，天上的和远山除外。 */
  measure() {
    this.scene.updateMatrixWorld(true)
    const pieces = [], v = new THREE.Vector3()
    for (const [id, e] of Object.entries(this.entities)) {
      if (e.userData.element.kind !== 'scenery' || e.userData.element.motion === 'drift' || /^(sky|sun|moon|star|cloud(?!_base)|mountain)/.test(id)) continue
      e.traverse(o => {
        if (!o.isMesh || isShadow(o)) return
        const p = o.geometry.attributes.position, index = o.geometry.index, n = index ? index.count : p.count, tris = new Float32Array(n * 3)
        for (let i = 0; i < n; i++) v.fromBufferAttribute(p, index ? index.getX(i) : i).applyMatrix4(o.matrixWorld).toArray(tris, i * 3)
        pieces.push({ tris, ground: GROUND.test(id) })
      })
    }
    this.field = new CameraField(pieces)
  }
  /** 镜头周围的东西，动物按现在的位置算。 */
  get around() {
    const bodies = Object.values(this.actors).map(a => {
      const { x, y, z } = a.entity.position, r = a.wide / 2
      return { x, z, r, y0: y + Math.min(r, a.height / 2), y1: y + Math.max(a.height - r, a.height / 2) }
    })
    if (this.door?.visible) { const p = this.door.position; bodies.push({ x: p.x, z: p.z, r: 0.5, y0: p.y + 0.4, y1: p.y + 1 }) }
    return new Surroundings(this.field, bodies)
  }

  greet(id) { this.actors[id]?.cheer(this.camera.position) }
  /** 点到了：轻轻弹一下。草地、天空这种大块背景不弹。 */
  pop(id) {
    const old = this.pops.find(p => p.id === id)
    if (old) { old.t = 0; return }
    if (!isBackdrop(this.element(id)) && this.ceremony?.id !== id) { this.actors[id]?.standStill(); this.pops.push({ id, t: 0 }) }
  }
  /** 金色光圈画在哪：东西的中心和半径（屏幕上的点），至少 34 点大。 */
  circle(id) {
    const a = this.actors[id], e = this.entities[id]
    if (!e) return null
    const box = a ? null : new THREE.Box3().setFromObject(e), c = a ? a.center : box.getCenter(new THREE.Vector3()), p = this.screen(c)
    if (!p) return null
    const size = a ? a.size : box.getSize(new THREE.Vector3()).length() * 0.7, far = c.distanceTo(this.camera.position)
    return { ...p, r: clamp(size / 2 / (far * Math.tan(this.half)) * this.view.h / 2 * 1.15, 34, this.view.h * 0.42) }
  }

  // ---- 每帧

  update(dt) {
    this.time += dt
    const t = this.time
    for (const { entity, motion, rest } of this.motions) {
      entity.position.copy(rest.p)
      entity.quaternion.copy(rest.q)
      entity.scale.copy(rest.s)
      if (motion === 'sway') entity.quaternion.multiply(new THREE.Quaternion().setFromAxisAngle(new THREE.Vector3(0, 0, 1), Math.sin(t * 1.6) * 0.035))
      else if (motion === 'drift') entity.position.x += Math.sin(t * 0.25) * 0.6
      else if (motion === 'bloom') entity.scale.multiplyScalar(1 + Math.sin(t * 1.3 + rest.p.z) * 0.035)
      else if (motion === 'glow') entity.scale.multiplyScalar(1 + Math.sin(t * 2.2) * 0.03)
      else if (motion === 'twinkle') entity.scale.multiplyScalar(1 + Math.max(0, Math.sin(t * 3 + rest.p.x)) * 0.08)
      else if (motion === 'flow') entity.position.y += Math.sin(t * 1.4) * 0.008
    }
    for (const p of this.pops) {
      p.t += dt
      const e = this.entities[p.id]
      p.rest ||= this.motions.some(m => m.entity === e) ? null : e.scale.clone()
      if (p.rest) e.scale.copy(p.rest)
      e.scale.multiplyScalar(bounce(p.t))
    }
    this.pops = this.pops.filter(p => { if (p.t < 0.6) return true; if (p.rest) this.entities[p.id].scale.copy(p.rest); return false })
    if (this.ceremony) this.stepCeremony(dt)
    this.stepGlow()
    const all = Object.values(this.actors)
    for (const a of all) a.eye = this.camera.position
    for (const a of all) { const mates = all.filter(b => b !== a); a.update(dt, [...mates.map(b => b.presence), ...mates.map(b => b.landing).filter(Boolean)]) }
    this.relay?.update(dt)
    this.stories?.update(dt)
  }

  stepCeremony(dt) {
    const c = this.ceremony, a = this.actors[c.id]
    c.t += dt
    const ease = x => x < 0.5 ? 2 * x * x : 1 - (2 - 2 * x) ** 2 / 2
    const up = c.t < 0.6 ? 1 - (1 - c.t / 0.6) ** 2 : c.t < 1.3 ? 1 : 1 - ease(Math.min(1, (c.t - 1.3) / 0.4))
    a.turn(Math.atan2(-(this.camera.position.z - a.entity.position.z), this.camera.position.x - a.entity.position.x), dt, RULES.turn.greet) // 活过来的那一刻，脸朝着孩子
    a.entity.position.y = c.y + 0.3 * up
    a.entity.scale.setScalar(1 + 0.15 * up)
    if (c.t >= 0.6 && !c.cheered) { c.cheered = true; a.beHappy() }
    if (c.t >= 2) {
      this.ceremony = null
      a.entity.position.y = c.y
      a.entity.scale.setScalar(1)
      a.inCeremony = false
      a.wake(true)
    }
  }

  // ---- 镜头

  resetCamera() {
    const c = this.pack.camera
    this.target = new THREE.Vector3(...c.target)
    this.distance = c.distance
    this.pitch = c.pitch * Math.PI / 180
    this.yaw = c.yaw * Math.PI / 180
    this.rules = new CameraRules(this.pose, this.view)
    this.rig = this.rules.rig
    this.hand = new Hand(this.rules)
    this.level = null
    this.fly = null
    this.before = null
    this.place()
  }
  resize(w, h) {
    this.view = this.rules.view = { w, h }
    this.camera.aspect = w / h
    this.camera.updateProjectionMatrix()
  }
  get half() { return C.fov * Math.PI / 360 }
  offset() { return new THREE.Vector3(Math.cos(this.pitch) * Math.sin(this.yaw), -Math.sin(this.pitch), Math.cos(this.pitch) * Math.cos(this.yaw)).multiplyScalar(this.distance) }
  place() {
    this.camera.position.copy(this.target).add(this.offset())
    this.camera.lookAt(this.target)
    this.camera.updateMatrixWorld()
  }
  get pose() { return { target: this.target.toArray(), distance: this.distance, pitch: this.pitch, yaw: this.yaw } }
  set pose(p) { this.target.set(...p.target); this.distance = p.distance; this.pitch = p.pitch; this.yaw = p.yaw }
  /** 平滑飞过去。终点在东西里面或被挡住时换个角度，路上有东西就从上面绕。slack：目标自己有多大。 */
  flyTo(to, seconds = 0.55, slack = 0.6) {
    this.before = null
    const target = to.target ? (to.target.toArray?.() ?? to.target) : this.pose.target
    this.startFlight({ ...this.pose, ...to, target }, seconds, slack)
  }
  startFlight(wanted, seconds, slack) {
    const from = this.pose, around = this.around, tidy = p => this.rules.tamed(p, this.field)
    const to = around.place(tidy(wanted), slack, tidy)
    to.yaw = from.yaw + Math.atan2(Math.sin(to.yaw - from.yaw), Math.cos(to.yaw - from.yaw))
    this.fly = { from, to, t: 0, seconds, arch: around.arch(from, to) }
  }
  /** 每帧：飞行中按路线走，否则由手里的姿态决定。 */
  stepCamera(dt) {
    const f = this.fly
    if (f) {
      f.t = Math.min(1, f.t + dt / f.seconds)
      this.pose = this.around.escape(flight(f.from, f.to, f.arch, f.t)) // 实在绕不开时从旁边让过去
      if (f.t >= 1) { this.fly = null; this.hand.take(this.pose) }
    } else if (this.before || (this.ceremony && !this.hand.held)) return // 正在涂色、正在醒来：镜头对着它不动
    else this.pose = this.hand.step(dt, this.around)
    this.place()
  }

  // ---- 手势（规矩在 hand.js）

  /** 手指按下：正在飞就停下来，从现在的画面接着动。 */
  grab() {
    if (this.before) return false
    if (this.fly) { this.fly = null; this.hand.take(this.rules.tamed(this.pose, this.field)) }
    this.hand.grab()
    return true
  }
  drag(dx, dy, dt = 1 / 60) { if (this.hand.held) this.hand.drag(dx, dy, dt) }
  /** 双指或滚轮：放大 factor 倍，手指中点从 from 挪到 to。 */
  pinch(factor, from, to = from) {
    if (!this.hand.held) return
    if (this.level == null && from) this.level = this.actorNear(...from, 60)?.center.y ?? this.rules.touched(from, this.pose, this.field) ?? 0.05
    this.hand.pinch(factor, from, to, this.level ?? 0.05)
  }
  /** still：停了一会儿才松手，不再滑。 */
  release(still = false) { this.level = null; if (this.hand.held) this.hand.release(still) }
  /** 回到完整的世界，正面朝前。 */
  wholeWorld(seconds = 0.8) { this.flyTo(this.rules.home, seconds, 100) }
  /** 现在是不是离全景正面很远，要不要亮出「回家」按钮。 */
  get away() {
    const h = this.rules.home, turn = Math.abs(Math.atan2(Math.sin(this.yaw - h.yaw), Math.cos(this.yaw - h.yaw)))
    const off = Math.hypot(this.target.x - h.target[0], this.target.z - h.target[2])
    return this.distance < h.distance * 0.9 || turn > 0.35 || off > 0.6
  }
  rayDir(x, y) { return new THREE.Vector3(...this.rules.ray([x, y], this.pose)) }

  /** 把现在的姿态收进正常范围。 */
  lift() { this.pose = this.rules.tamed(this.pose, this.field) }

  /** 镜头凑到一个元素跟前。close：进画板，记住现在的镜头，再对准涂色视角。 */
  focus(id, close = false) {
    const e = this.element(id), a = this.actors[id], cam = e.paintCamera
    const look = new THREE.Vector3(...cam.lookAt), from = new THREE.Vector3(...cam.position)
    if (a) { // 角色的涂色相机是相对它自己、朝向 0 给的
      const q = a.entity.quaternion
      look.applyQuaternion(q).add(a.entity.position)
      from.applyQuaternion(q).add(a.entity.position)
    }
    const view = this.rules.facing(look.toArray(), from.toArray(), cam.orthoHeight, close, close || !a ? null : this.yaw, this.field)
    const slack = a ? a.size * 0.6 : this.sizeOf(id).length() * 0.5
    if (!close) { if (this.relay) view.yaw = this.clearYaw([look], look, view.pitch, view.distance); this.flyTo(view, 0.55, slack); return }
    const now = this.before ?? this.fly?.to ?? this.pose
    this.startFlight(view, 0.55, slack)
    this.before = now
  }
  /** 不画了：平滑回到进画板前的镜头。 */
  leaveBoard() { if (this.before) this.flyTo(this.before, C.back, 100) }

  /** 蹲到一只动物面前，平视。 */
  visit(id, instant = false) {
    const a = this.actors[id], to = { target: a.center, distance: clamp(a.size * 3.4, C.near, 6), pitch: -0.2, yaw: 0 }
    // 从斜前方开始找，挑一个中间没有东西挡着、镜头也不在树里的角度
    const turns = [0.45, -0.45, 0, 0.9, -0.9, 1.4, -1.4, 2, -2, 2.6, -2.6, Math.PI]
    const front = a.yaw + Math.PI / 2, free = turns.find(k => !this.covered(to.target, front + k, to.pitch, to.distance))
    to.yaw = front + (free ?? 0.45)
    if (free === undefined) to.pitch = -0.9
    if (instant) { this.fly = null; Object.assign(this, to); this.place() } else this.flyTo(to, 0.7)
  }

  /** 从 target 往镜头方向看，中间（含镜头身后一点）有没有东西。 */
  covered(target, yaw, pitch, distance) {
    const dir = new THREE.Vector3(Math.cos(pitch) * Math.sin(yaw), -Math.sin(pitch), Math.cos(pitch) * Math.cos(yaw))
    this.solids ||= Object.entries(this.entities).filter(([id, e]) => e.userData.element.kind === 'scenery' && !GROUND.test(id) && !/^(sky|sun|moon|star|cloud|river|pond)/.test(id)).map(([, e]) => e)
    this.ray.set(target, dir)
    this.ray.far = distance + 0.35
    const hit = this.ray.intersectObjects(this.solids, true).some(h => h.object.userData.material !== 'ink')
    this.ray.far = Infinity
    return hit
  }

  // ---- 点选

  screen(p) {
    const q = p.clone().project(this.camera)
    return q.z > 1 ? null : { x: (q.x + 1) / 2 * this.view.w, y: (1 - q.y) / 2 * this.view.h }
  }
  /** strict：只看离中心多远，不按个头放宽。 */
  actorNear(x, y, reach, strict = false) {
    let best = null
    for (const a of Object.values(this.actors)) {
      const p = this.screen(a.center)
      if (!p) continue
      const far = a.center.distanceTo(this.camera.position), r = a.size / 2 / (far * Math.tan(this.half)) * this.view.h / 2, d = Math.hypot(p.x - x, p.y - y)
      if (d > (strict ? reach : Math.max(reach, r * 0.8)) || d >= (best?.d ?? Infinity) || this.isHidden(a)) continue
      best = { d, a }
    }
    return best?.a ?? null
  }
  sizeOf(id) {
    this.sizes ||= {}
    return this.sizes[id] ||= new THREE.Box3().setFromObject(this.entities[id]).getSize(new THREE.Vector3())
  }
  isHidden(a) {
    const from = this.camera.position, to = a.center.sub(from), len = to.length()
    if (len < 0.1) return false
    this.ray.set(from, to.normalize())
    this.ray.far = len
    const list = Object.entries(this.entities).filter(([id, e]) => { if (e.userData.element.kind === 'actor') return false; const s = this.sizeOf(id); return s.y > 1.2 && Math.max(s.x, s.z) < 5 }).map(([, e]) => e)
    const hit = this.ray.intersectObjects(list, true).some(h => h.object.userData.material !== 'ink')
    this.ray.far = Infinity
    return hit
  }
  /** 点到了哪个元素。手指偏了就算最近的那个；天空不会被点到，要用单独的按钮涂。 */
  pick(x, y) {
    let e = this.pickPlain(x, y)
    if (this.stories) e = this.stories.through(x, y, e)
    const n = this.next
    if (!n || e?.id === n || (e && !this.awake.has(e.id))) return e
    // 请来的下一个被涂好的挡住了一点：离它近就算点它
    const c = this.circle(n)
    return c && !isBackdrop(this.element(n)) && Math.hypot(c.x - x, c.y - y) < Math.min(c.r, 90) ? this.element(n) : e
  }
  /** 屏幕上这一点正好指着的东西，按真实外形算，天空和影子不算。 */
  strike(x, y) {
    this.ray.set(this.camera.position, this.rayDir(x, y))
    const list = Object.entries(this.entities).filter(([id]) => !/^sky/.test(id)).map(([, e]) => e)
    list.forEach(e => e.traverse(o => { if (o.isSkinnedMesh) o.computeBoundingSphere() }))
    for (const h of this.ray.intersectObjects(list, true)) {
      if (isShadow(h.object)) continue
      let o = h.object
      while (o && !o.userData.element) o = o.parent
      if (o) return o.userData.element
    }
    return null
  }
  pickPlain(x, y) {
    const hit = this.strike(x, y), P = RULES.pick
    if (hit?.kind === 'actor') return hit
    const solid = hit && !isBackdrop(hit)
    // 正好点在别的东西身上：动物要近得多才算，大个子（独角兽）身边的空处也不算
    const animal = this.actorNear(x, y, solid ? P.nearSolid : P.near, solid)?.element
    if (animal || solid) return animal ?? hit
    return this.thingNear(x, y, hit ? P.ground : P.sky, !!hit) ?? this.brushed(x, y, hit ? P.ringsOnGround : P.ringsInSky) ?? hit
  }
  /** 手指有粗细：正好点在栅栏缝、树干旁边时，看一圈一圈外面碰不碰得到真实的外形。 */
  brushed(x, y, rings) {
    for (const r of rings) for (let k = 0; k < 8; k++) {
      const e = this.strike(x + Math.cos(k * Math.PI / 4) * r, y + Math.sin(k * Math.PI / 4) * r)
      if (e && e.kind !== 'actor' && !isBackdrop(e)) return e
    }
    return null
  }
  /** 屏幕上离手指最近的东西，按它在画面里的方框算。onlySmall：点在草地上时大房子大树不抢。
      点在天空上时，画面里很大的（彩虹、大树）方框里大半是空的，不按方框算，交给 brushed。 */
  thingNear(x, y, reach, onlySmall) {
    let best = null
    const box = new THREE.Box3(), v = new THREE.Vector3()
    for (const [id, e] of Object.entries(this.entities)) {
      const el = e.userData.element
      if (el.kind === 'actor' || isBackdrop(el)) continue
      const s = this.sizeOf(id)
      if (onlySmall && Math.max(s.x, s.y, s.z) >= RULES.pick.smallThing) continue
      box.setFromObject(e)
      let l = Infinity, r = -Infinity, t = Infinity, b = -Infinity, seen = true
      for (let i = 0; i < 8 && seen; i++) {
        const p = this.screen(v.set(i & 1 ? box.max.x : box.min.x, i & 2 ? box.max.y : box.min.y, i & 4 ? box.max.z : box.min.z))
        if (!p) { seen = false; break }
        l = Math.min(l, p.x); r = Math.max(r, p.x); t = Math.min(t, p.y); b = Math.max(b, p.y)
      }
      const d = Math.hypot(Math.max(l - x, 0, x - r), Math.max(t - y, 0, y - b))
      if (!seen || d > reach || (!onlySmall && Math.max(r - l, b - t) > RULES.pick.boxMost)) continue
      const score = d + Math.hypot((l + r) / 2 - x, (t + b) / 2 - y) * 0.3 // 一样近时挑中心近的
      if (!best || score < best.score) best = { score, el }
    }
    return best?.el ?? null
  }
}
