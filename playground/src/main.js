// 试玩版入口：画面循环、鼠标和触屏、调试面板。
// 网址参数：?world=forest-v4&seed=1&painted=1；test=1 时不自动播放，由测试脚本一步一步推。
import * as THREE from 'three'
import { DT } from './rules.js'
import { World, isBackdrop } from './world.js'
import { Board } from './board.js'
import { Overlay } from './overlay.js'
import { Panel } from './panel.js'

const Q = new URLSearchParams(location.search), TEST = Q.has('test')
const $view = document.getElementById('view'), $loading = document.getElementById('loading'), $tip = document.getElementById('tip')
const stage = document.getElementById('stage')

const renderer = new THREE.WebGLRenderer({ canvas: $view, antialias: true, preserveDrawingBuffer: TEST, powerPreference: 'high-performance' })
renderer.setPixelRatio(TEST ? 1 : Math.min(devicePixelRatio, 2))

export const app = { paused: false, rate: 1, seed: +(Q.get('seed') ?? 1), painted: Q.has('painted'), selected: null }

async function start() {
  const index = await fetch('/worlds/index.json').then(r => r.ok && r.headers.get('content-type')?.includes('json') ? r.json() : null).catch(() => null)
  if (!index?.length) { $loading.innerHTML = '<p>还没有转换过的世界。<br>在 playground 文件夹运行 <b>npm run convert</b>，再刷新。</p>'; return }
  app.index = index
  const dir = Q.get('world') || index[0].dir, base = `/worlds/${dir}`
  const pack = await fetch(`${base}/world.json`).then(r => r.json())
  const world = app.world = new World(base, pack, app.seed)
  app.dir = dir
  await world.load(t => { $loading.textContent = `${t}…` })
  if (app.painted) { $loading.textContent = '正在涂好…'; await world.paintAll() }
  app.board = new Board(id => { world.awaken(id); world.focus(id) }, () => world.leaveBoard())
  app.overlay = new Overlay(world, document.getElementById('labels'))
  app.panel = new Panel(app, { reload })
  resize()
  new ResizeObserver(resize).observe(stage)
  input(world)
  $loading.hidden = true
  if (!TEST) requestAnimationFrame(loop)
  render()
  app.ready = true
}

/** 换参数重新打开。 */
function reload(changes) {
  for (const [k, v] of Object.entries(changes)) if (v == null) Q.delete(k); else Q.set(k, v)
  location.search = Q
}

function resize() {
  const w = stage.clientWidth, h = stage.clientHeight
  renderer.setSize(w, h, false)
  app.world.resize(w, h)
  if (TEST) render()
}

let last = 0, owed = 0, frames = 0, since = 0
function loop(now) {
  requestAnimationFrame(loop)
  const dt = Math.min((now - last) / 1000, 0.1)
  last = now
  const w = app.world
  if (!app.paused) {
    // 按固定步长推进，倍速时一帧多走几步；同一个种子结果一样
    owed += dt * app.rate
    for (let n = 0; owed >= DT && n < 40; n++) { w.update(DT); owed -= DT }
    if (owed > DT) owed = 0
  }
  w.stepCamera(dt)
  render()
  frames++
  if (now - since > 500) { app.fps = Math.round(frames * 1000 / (now - since)); frames = 0; since = now; app.panel.refresh() }
}
function render() {
  app.overlay.update()
  renderer.render(app.world.scene, app.world.camera)
}

// ---- 鼠标和触屏

function input(world) {
  const fingers = new Map()
  let moved = 0, press = null, gesture = null
  const at = e => { const r = $view.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
  const pair = () => {
    const [a, b] = [...fingers.values()]
    return { x: (a[0] + b[0]) / 2, y: (a[1] + b[1]) / 2, d: Math.hypot(a[0] - b[0], a[1] - b[1]), r: Math.atan2(b[1] - a[1], b[0] - a[0]) }
  }
  $view.addEventListener('contextmenu', e => e.preventDefault())
  $view.addEventListener('pointerdown', e => {
    $view.setPointerCapture(e.pointerId)
    fingers.set(e.pointerId, at(e))
    if (fingers.size === 1) { moved = 0; press = { button: e.button, t: performance.now() } }
    if (fingers.size === 2) { gesture = pair(); gesture.x0 = gesture.x; gesture.y0 = gesture.y; press = null }
    $view.classList.add('drag')
  })
  $view.addEventListener('pointermove', e => {
    const old = fingers.get(e.pointerId)
    if (!old) return
    const now = at(e), dx = now[0] - old[0], dy = now[1] - old[1]
    fingers.set(e.pointerId, now)
    if (fingers.size === 2) {
      const g = pair()
      if (gesture.d > 0) world.zoom(g.d / gesture.d, gesture.x0, gesture.y0)
      world.turnBy(Math.atan2(Math.sin(g.r - gesture.r), Math.cos(g.r - gesture.r)))
      gesture = { ...g, x0: gesture.x0, y0: gesture.y0 }
      return
    }
    moved += Math.hypot(dx, dy)
    if (moved < 6) return
    if (press?.button === 2 || press?.button === 1) world.turnBy(dx * 0.006)
    else world.pan(dx, dy)
  })
  const up = e => {
    const p = fingers.get(e.pointerId)
    fingers.delete(e.pointerId)
    if (!fingers.size) $view.classList.remove('drag')
    if (gesture) { if (!fingers.size) gesture = null; world.endPinch(); return }
    if (e.type === 'pointerup' && press?.button === 0 && moved < 6 && p) tap(world.pick(...p), p)
  }
  $view.addEventListener('pointerup', up)
  $view.addEventListener('pointercancel', up)
  let wheel = 0
  $view.addEventListener('wheel', e => {
    e.preventDefault()
    world.zoom(Math.exp(-clampWheel(e) * 0.0014), ...at(e))
    clearTimeout(wheel)
    wheel = setTimeout(() => world.endPinch(), 250)
  }, { passive: false })
}
const clampWheel = e => Math.max(-240, Math.min(240, e.deltaY * (e.deltaMode ? 30 : 1)))

/** 点到一个元素：马上亮金色光圈、弹一下。大块背景只冒出小画笔；没涂过的停一下打开画板；涂过的动物转过来开心一下。 */
function tap(e, at) {
  app.selected = e?.id ?? null
  app.overlay.select(app.selected)
  clearTimeout(app.opening)
  app.overlay.brush(null)
  if (!e) { $tip.hidden = true; return }
  const w = app.world
  if (isBackdrop(e)) { $tip.hidden = true; app.overlay.brush(at, e.name, () => paint(e.id)); return }
  w.pop(e.id)
  app.overlay.ring(e.id)
  if (!w.awake.has(e.id)) { $tip.hidden = true; w.focus(e.id); app.opening = setTimeout(() => paint(e.id), 900); return }
  if (e.kind === 'actor') w.greet(e.id)
  $tip.innerHTML = `<b>${e.name}</b><span>${e.word ?? ''}</span><span>${app.overlay.sizeText(e.id)}</span>`
  const b = document.createElement('button')
  b.textContent = '重新涂'
  b.onclick = () => paint(e.id)
  $tip.append(b)
  $tip.hidden = false
}
async function paint(id) {
  const e = app.world.element(id)
  $tip.hidden = true
  clearTimeout(app.opening)
  app.overlay.brush(null)
  app.world.focus(id, true)
  await app.board.open(app.world.papers[id], `${e.name}${e.word ? ` · ${e.word}` : ''}`)
}
Object.assign(app, { tap, paint, render, renderer })

// 测试脚本用
window.app = app
app.step = (n = 1) => { for (let i = 0; i < n; i++) app.world.update(DT) }
start().catch(e => { console.error(e); $loading.textContent = `出错了：${e.message}` })
