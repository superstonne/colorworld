// 试玩版入口：画面循环、鼠标和触屏、调试面板。
// 网址参数：?world=forest-v4&seed=1&painted=1；test=1 时不自动播放，由测试脚本一步一步推。
import * as THREE from 'three'
import { DT } from './rules.js'
import { World } from './world.js'
import { Board } from './board.js'
import { Overlay } from './overlay.js'
import { Panel } from './panel.js'
import { Relay } from './relay.js'
import { Stories } from './stories.js'
import { unlock } from './sound.js'
import { Light } from './light.js'
import { baked, volume } from './toon.js'

const Q = new URLSearchParams(location.search), TEST = Q.has('test')
const $view = document.getElementById('view'), $loading = document.getElementById('loading'), $tip = document.getElementById('tip')
const stage = document.getElementById('stage'), $home = document.getElementById('home'), $sky = document.getElementById('skybtn')
// 触屏上默认只看世界，不显示调试面板
if (Q.has('play') || (!TEST && !Q.has('panel') && matchMedia('(pointer: coarse)').matches)) document.body.classList.add('bare')

const renderer = new THREE.WebGLRenderer({ canvas: $view, antialias: true, preserveDrawingBuffer: TEST, powerPreference: 'high-performance' })
renderer.setPixelRatio(TEST ? 1 : Math.min(devicePixelRatio, 2))

export const app = { paused: false, rate: 1, seed: +(Q.get('seed') ?? 1), painted: Q.has('painted'), selected: null }

/** 内容包里的小故事，改完刷新就生效，不用重新转模型。 */
const PLANS = import.meta.glob('../../content/worlds/*/stories.json', { eager: true, import: 'default' })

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
  if (!TEST || Q.has('relay')) new Relay(world)
  const plan = PLANS[`../../content/worlds/${pack.world}/stories.json`]
  if (plan && (!TEST || Q.has('stories'))) new Stories(world, plan)
  app.board = new Board(id => { if (world.relay) world.relay.finish(id); else { world.awaken(id); world.focus(id) } }, () => world.leaveBoard())
  app.overlay = new Overlay(world, document.getElementById('labels'))
  app.panel = new Panel(app, { reload })
  app.light = new Light(renderer, world)
  if (Q.has('baked')) {
    const t = await new THREE.TextureLoader().loadAsync(`${base}/light.png`)
    Object.assign(t, { flipY: false, generateMipmaps: false, minFilter: THREE.LinearFilter, colorSpace: THREE.NoColorSpace })
    volume.value = t
    baked.value = 1
    app.light.plain = true
  }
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
  $home.classList.toggle('show', app.world.away && !app.world.before)
  app.light.render()
}

// ---- 鼠标和触屏

const SLOP = 12 // 手指挪动不到这么多点还算「点一下」，孩子的手指会抖

function input(world) {
  const fingers = new Map()
  let press = null, pair = null, last = 0
  const at = e => { const r = $view.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top] }
  const measure = () => {
    const [a, b] = [...fingers.values()]
    return { mid: [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2], d: Math.max(Math.hypot(a[0] - b[0], a[1] - b[1]), 1) }
  }
  const hold = () => { clearTimeout(app.opening); app.overlay.brush(null); world.relay?.steer(); return world.grab() }
  $view.addEventListener('contextmenu', e => e.preventDefault())
  $view.addEventListener('pointerdown', e => {
    unlock()
    world.relay?.touch()
    if (fingers.size >= 2) return // 第三根手指、手掌不管
    $view.setPointerCapture(e.pointerId)
    fingers.set(e.pointerId, at(e))
    if (fingers.size === 1) { press = { from: at(e), dragging: false }; pair = null }
    else { hold(); pair = measure() }
    last = e.timeStamp
    $view.classList.add('drag')
  })
  $view.addEventListener('pointermove', e => {
    const old = fingers.get(e.pointerId)
    if (!old) return
    const now = at(e), dt = Math.max(0.001, (e.timeStamp - last) / 1000)
    fingers.set(e.pointerId, now)
    if (pair) {
      if (fingers.size < 2) return // 双指先抬起一根：剩下那根不会把世界带歪
      const p = measure()
      world.pinch(p.d / pair.d, pair.mid, p.mid)
      pair = p
      return
    }
    if (!press.dragging) {
      if (Math.hypot(now[0] - press.from[0], now[1] - press.from[1]) < SLOP) return
      press.dragging = hold() // 从这里开始跟手，前面攒的 12 点不一下跳过去
      last = e.timeStamp
      return
    }
    world.drag(now[0] - old[0], now[1] - old[1], dt)
    last = e.timeStamp
  })
  const up = e => {
    if (!fingers.delete(e.pointerId) || fingers.size) return
    $view.classList.remove('drag')
    if (pair) { pair = null; world.release(true); return }
    if (press.dragging) { world.release(e.timeStamp - last > 80); return }
    if (e.type === 'pointerup') tap(world.pick(...at(e)), at(e))
  }
  $view.addEventListener('pointerup', up)
  $view.addEventListener('pointercancel', up)
  let wheel = 0
  $view.addEventListener('wheel', e => {
    e.preventDefault()
    if (!world.hand.held) hold()
    world.pinch(Math.exp(-clampWheel(e) * 0.0014), at(e))
    clearTimeout(wheel)
    wheel = setTimeout(() => { if (!fingers.size) world.release(true) }, 160)
  }, { passive: false })
  $home.onclick = () => { clearTimeout(app.opening); app.overlay.brush(null); world.relay?.steer(); world.wholeWorld() }
  const sky = world.pack.elements.find(e => /^sky/.test(e.id))
  $sky.hidden = !sky
  $sky.onclick = () => paint(sky.id)
  document.getElementById('more').onclick = () => document.body.classList.toggle('bare')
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
  // 没涂的主角直接进画板；别的背景、树、房子先冒小画笔，不会误开
  if (!w.awake.has(e.id) && !w.isHero(e.id) && w.next !== e.id) { $tip.hidden = true; app.overlay.brush(at, e.name, () => paint(e.id)); return }
  w.pop(e.id)
  app.overlay.ring(e.id)
  if (e.kind === 'actor' && !w.awake.has(e.id)) w.greet(e.id)
  if (!w.awake.has(e.id)) { $tip.hidden = true; w.focus(e.id); app.opening = setTimeout(() => paint(e.id), 800); return }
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
  app.world.relay?.pause()
  app.world.focus(id, true)
  await app.board.open(app.world.papers[id], `${e.name}${e.word ? ` · ${e.word}` : ''}`)
}
Object.assign(app, { tap, paint, render, renderer })

// 测试脚本用
window.app = app
app.step = (n = 1) => { for (let i = 0; i < n; i++) app.world.update(DT) }
start().catch(e => { console.error(e); $loading.textContent = `出错了：${e.message}` })
