// 画面上的调试标记：能走的地图、路线、状态、尺寸标尺。
import * as THREE from 'three'
import { isShadow } from './actor.js'

const HUES = { rabbit: '#a259e6', cat: '#0a84ff', dog: '#ff9f0a', bird: '#5ac8fa', fish: '#ff7f6b', duck: '#e0a800', frog: '#34c759', butterfly: '#ff6fae', unicorn: '#7f7bff', bird_big: '#0f6e78', bird_small: '#ff3b30' }
const line = (color, n) => {
  const g = new THREE.BufferGeometry()
  g.setAttribute('position', new THREE.BufferAttribute(new Float32Array(n * 3), 3))
  const l = new THREE.Line(g, new THREE.LineBasicMaterial({ color, depthTest: false, toneMapped: false }))
  l.frustumCulled = false
  l.renderOrder = 10
  return l
}

export class Overlay {
  constructor(world, labels) {
    this.world = world
    this.labels = labels
    this.show = { nav: false, routes: false, states: false, ruler: false }
    this.root = new THREE.Group()
    world.scene.add(this.root)
    this.nav = new THREE.Group()
    if (world.nav) for (const [k, color] of [['land', 0x34c759], ['water', 0x0a84ff]]) this.nav.add(this.sheet(world.nav[k], color))
    this.root.add(this.nav)
    this.marks = Object.entries(world.actors).map(([id, a]) => {
      const color = HUES[id] || '#ff3b30', route = line(color, 64), ring = line(color, 33), pole = line(color, 2), div = document.createElement('div')
      for (let i = 0; i <= 32; i++) ring.geometry.attributes.position.setXYZ(i, Math.cos(i * Math.PI / 16) * a.body, 0, Math.sin(i * Math.PI / 16) * a.body)
      div.style.background = color
      this.root.add(route, ring, pole)
      labels.append(div)
      return { id, a, route, ring, pole, div, name: world.element(id).name }
    })
    this.grid = new THREE.GridHelper(14, 14, 0x1c1c1e, 0x5b6472)
    this.grid.position.y = 0.05
    Object.assign(this.grid.material, { transparent: true, opacity: 0.5 })
    this.root.add(this.grid)
    this.box = new THREE.Box3Helper(new THREE.Box3(), 0xff3b30)
    this.box.visible = false
    this.root.add(this.box)
    this.boxLabel = document.createElement('div')
    labels.append(this.boxLabel)
    this.halo = document.createElement('i')
    this.halo.hidden = true
    labels.append(this.halo)
    this.pen = document.createElement('button')
    this.pen.id = 'pen'
    this.pen.hidden = true
    this.pen.textContent = '🖌️'
    labels.parentElement.append(this.pen)
    this.finger = document.createElement('span')
    this.finger.id = 'finger'
    this.finger.hidden = true
    this.finger.textContent = '👆'
    labels.append(this.finger)
  }

  /** 点到的东西外面亮一圈金光，跟着它走。 */
  ring(id) {
    this.lit = { id, until: performance.now() + 1500 }
    this.halo.hidden = false
    this.halo.style.animation = 'none'
    void this.halo.offsetWidth
    this.halo.style.animation = ''
  }
  /** 在手指点的地方冒出小画笔，4 秒后消失；at 为空时收起来。 */
  brush(at, name, act) {
    clearTimeout(this.penTimer)
    this.pen.hidden = !at
    if (!at) return
    const { w, h } = this.world.view
    this.pen.style.left = `${Math.min(Math.max(at[0], 44), w - 44)}px`
    this.pen.style.top = `${Math.min(Math.max(at[1], 44), h - 44)}px`
    this.pen.setAttribute('aria-label', `涂${name}`)
    this.pen.onclick = act
    this.penTimer = setTimeout(() => { this.pen.hidden = true }, 4000)
  }

  /** 小手指着下一个；它不在画面里时停在边上。 */
  pointAt(p) {
    const s = p && this.world.screen(p), { w, h } = this.world.view
    this.finger.hidden = !s
    if (s) Object.assign(this.finger.style, { left: `${Math.min(Math.max(s.x, 40), w - 40)}px`, top: `${Math.min(Math.max(s.y, 20), h - 90)}px` })
  }

  /** 能走的格子铺一层颜色，越靠近障碍越淡。 */
  sheet(g, color) {
    const cells = []
    for (let i = 0; i < g.clear.length; i++) if (g.clear[i] > 0) cells.push(i)
    const m = new THREE.InstancedMesh(new THREE.PlaneGeometry(g.cell * 0.9, g.cell * 0.9).rotateX(-Math.PI / 2), new THREE.MeshBasicMaterial({ transparent: true, opacity: 0.55, depthWrite: false, toneMapped: false }), Math.max(cells.length, 1))
    const M = new THREE.Matrix4(), c = new THREE.Color(), base = new THREE.Color(color), white = new THREE.Color(1, 1, 1)
    cells.forEach((i, k) => {
      const p = g.center(i)
      m.setMatrixAt(k, M.makeTranslation(p[0], 0.07, p[1]))
      m.setColorAt(k, c.lerpColors(white, base, Math.min(1, g.clear[i] / 0.45)))
    })
    m.count = cells.length
    m.frustumCulled = false
    return m
  }

  measure(id) {
    const box = new THREE.Box3()
    this.world.entities[id].updateMatrixWorld(true)
    this.world.entities[id].traverse(o => {
      if (!o.isMesh || isShadow(o) || o.userData.material === 'ink') return
      if (o.isSkinnedMesh) { o.computeBoundingBox(); box.union(o.boundingBox.clone().applyMatrix4(o.matrixWorld)) } else box.expandByObject(o, true)
    })
    return box
  }
  sizeText(id) {
    const s = this.measure(id).getSize(new THREE.Vector3())
    return `高 ${s.y.toFixed(2)} 米，宽 ${Math.max(s.x, s.z).toFixed(2)} 米`
  }
  select(id) { this.picked = id }

  put(div, p, text) {
    const s = this.world.screen(p)
    div.hidden = !s || s.x < -40 || s.y < -20 || s.x > this.world.view.w + 40 || s.y > this.world.view.h + 20
    if (div.hidden) return
    if (div.textContent !== text) div.textContent = text
    div.style.transform = `translate(${s.x.toFixed(1)}px, ${s.y.toFixed(1)}px) translate(-50%, -100%)`
  }

  update() {
    const { show } = this
    if (this.lit) {
      const c = performance.now() < this.lit.until && this.world.circle(this.lit.id)
      this.halo.hidden = !c
      if (c) Object.assign(this.halo.style, { left: `${c.x}px`, top: `${c.y}px`, width: `${c.r * 2}px`, height: `${c.r * 2}px` }); else this.lit = null
    }
    this.pointAt(this.world.relay?.hint ? this.world.middle(this.world.next) : null)
    this.nav.visible = show.nav
    this.grid.visible = show.ruler
    for (const m of this.marks) {
      const { a } = m, p = a.entity.position
      m.route.visible = m.ring.visible = show.routes
      m.pole.visible = show.ruler
      if (show.routes) {
        m.ring.position.set(p.x, p.y + 0.04, p.z)
        const at = m.route.geometry.attributes.position, pts = [p, ...a.path].slice(0, 64)
        pts.forEach((q, i) => at.setXYZ(i, q.x, q.y + 0.05, q.z))
        at.needsUpdate = true
        m.route.geometry.setDrawRange(0, pts.length > 1 ? pts.length : 0)
      }
      if (show.ruler) {
        const at = m.pole.geometry.attributes.position, side = a.body + 0.05
        at.setXYZ(0, p.x + side, p.y, p.z)
        at.setXYZ(1, p.x + side, p.y + a.height, p.z)
        at.needsUpdate = true
      }
      if (show.states || show.ruler) {
        const text = [m.name, show.states && a.state, show.ruler && `${a.height.toFixed(2)} 米`].filter(Boolean).join(' · ')
        this.put(m.div, p.clone().setY(p.y + a.height + 0.06), text)
      } else m.div.hidden = true
    }
    const id = show.ruler && this.picked
    this.box.visible = !!id
    if (id) {
      this.box.box.copy(this.measure(id))
      this.put(this.boxLabel, this.box.box.getCenter(new THREE.Vector3()).setY(this.box.box.max.y + 0.05), `${this.world.element(id).name} · ${this.sizeText(id)}`)
    } else this.boxLabel.hidden = true
  }
}
