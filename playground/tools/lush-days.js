// 「每天的惊喜」放进新画面的预览：照 App 的 Food.swift、Puff.swift、Toy.swift、DayThing.swift 做，改了那边这里要跟着改。
import * as THREE from 'three'
import { hush, toon } from '/src/toon.js'

const W = 1600, H = 1200, COLS = 200, ROWS = 150, LINE = 11
const canvas = (w, h) => new OffscreenCanvas(w, h).getContext('2d', { willReadFrequently: true })
const pathOf = part => {
  if (!part.startsWith('E')) return new Path2D(part)
  const [x, y, a, b] = part.slice(1).trim().split(/[ ,]+/).map(Number), p = new Path2D()
  p.ellipse(x, y, a, b, 0, 0, 7)
  return p
}

/** 每块涂一种颜色，印好的线用 ink。 */
function sheet(shape, colors, ink) {
  const g = canvas(W, H), solid = canvas(COLS, ROWS)
  g.fillStyle = '#fff'; g.fillRect(0, 0, W, H)
  g.strokeStyle = ink; g.lineWidth = LINE; g.lineJoin = 'round'
  solid.scale(COLS / W, ROWS / H); solid.lineWidth = LINE
  shape.parts.forEach((part, k) => {
    const p = pathOf(part)
    g.fillStyle = shape.own?.[k] ?? colors[k % colors.length]
    g.fill(p); g.stroke(p); solid.fill(p); solid.stroke(p)
  })
  const d = solid.getImageData(0, 0, COLS, ROWS).data
  return { image: g.canvas, mask: Float32Array.from({ length: COLS * ROWS }, (_, i) => d[i * 4 + 3] / 255) }
}

/** 和 Puff.make 一样鼓起来。 */
function puff(mask, size) {
  const pad = 2, w = COLS + pad * 2, h = ROWS + pad * 2, f = new Float32Array(w * h), u = new Float32Array(w * h)
  for (let y = 0; y < ROWS; y++) for (let x = 0; x < COLS; x++) f[(y + pad) * w + x + pad] = mask[y * COLS + x]
  let x0 = w, x1 = 0, y0 = h, y1 = 0
  f.forEach((v, i) => { if (v < 0.5) return; const x = i % w, y = Math.floor(i / w); x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y) })
  for (let n = 0; n < 160; n++) for (let y = y0; y <= y1; y++) for (let x = x0; x <= x1; x++) { const i = y * w + x; if (f[i] >= 0.5) u[i] += 1.9 * ((u[i - 1] + u[i + 1] + u[i - w] + u[i + w] + 4) / 4 - u[i]) }
  const s = size / Math.max(x1 - x0, y1 - y0, 25), P = [], uv = [], I = [], known = new Map(), skip = LINE / 8 + 0.7
  const pull = i => { const gx = (f[i + 1] - f[i - 1]) / 2, gy = (f[i + w] - f[i - w]) / 2, m = gx * gx + gy * gy; if (m <= 1e-4) return [0, 0]; const k = Math.min((0.5 - f[i]) / m, 0.8 / Math.sqrt(m)); return [gx * k, gy * k] }
  const inward = (x, y) => {
    const cx = Math.round(x), cy = Math.round(y)
    let wx = 0, wy = 0, near = Infinity
    for (let b = Math.max(cy - 3, 1); b <= Math.min(cy + 3, h - 2); b++) for (let a = Math.max(cx - 3, 1); a <= Math.min(cx + 3, w - 2); a++) {
      const i = b * w + a
      wx += (a - cx) * f[i]; wy += (b - cy) * f[i]
      if (f[i] < 0.5 && Math.hypot(f[i + 1] - f[i - 1], f[i + w] - f[i - w]) > 0.02) { const [p, q] = pull(i); near = Math.min(near, Math.hypot(a + p - x, b + q - y)) }
    }
    const long = Math.hypot(wx, wy)
    if (near >= skip || long <= 1e-3) return [x, y]
    for (let step = skip - near; step > 0.2; step *= 0.7) { const a = x + wx * step / long, b = y + wy * step / long; if (f[Math.round(b) * w + Math.round(a)] >= 0.5) return [a, b] }
    return [x, y]
  }
  const point = (i, front) => {
    const inside = f[i] >= 0.5, key = `${i}${front || !inside}`
    if (known.has(key)) return known.get(key)
    let x = i % w, y = Math.floor(i / w), z = 0
    if (inside) z = Math.sqrt(Math.max(u[i], 0)) * 0.62 * s * (front ? 1 : -1); else { const [a, b] = pull(i); x += a; y += b }
    known.set(key, P.length / 3)
    P.push((x - (x0 + x1) / 2) * s, -y * s, z)
    const [a, b] = inward(x, y)
    uv.push((a - pad + 0.5) / COLS, (b - pad + 0.5) / ROWS)       // 试玩版的 v 从上往下
    return known.get(key)
  }
  for (let y = y0 - 1; y <= y1; y++) for (let x = x0 - 1; x <= x1; x++) {
    const q = [y * w + x, y * w + x + 1, (y + 1) * w + x + 1, (y + 1) * w + x]
    if (!q.some(i => f[i] >= 0.5)) continue
    const a = q.map(i => point(i, true)), b = q.map(i => point(i, false))
    I.push(a[0], a[2], a[1], a[0], a[3], a[2], b[0], b[1], b[2], b[0], b[2], b[3])
  }
  const low = P.reduce((m, v, i) => i % 3 === 1 ? Math.min(m, v) : m, Infinity)
  for (let i = 1; i < P.length; i += 3) P[i] -= low
  const g = new THREE.BufferGeometry()
  g.setAttribute('position', new THREE.Float32BufferAttribute(P, 3)); g.setAttribute('uv', new THREE.Float32BufferAttribute(uv, 2)); g.setIndex(I)
  g.computeVertexNormals()
  return g
}

/** 和 Lush.shell 一样：往外 width 米，朝里。 */
function shell(g, width) {
  const P = g.attributes.position, N = g.attributes.normal, o = new THREE.BufferGeometry(), I = g.index.array, back = []
  for (let i = 0; i < I.length; i += 3) back.push(I[i], I[i + 2], I[i + 1])
  o.setAttribute('position', new THREE.Float32BufferAttribute(P.array.map((v, i) => v + N.array[i] * width), 3))
  o.setAttribute('normal', new THREE.Float32BufferAttribute(N.array.map(v => -v), 3))
  o.setAttribute('uv', new THREE.Float32BufferAttribute(Array.from({ length: P.count * 2 }, (_, i) => i % 2 ? 0 : width), 2))
  o.setIndex(back)
  return o
}

/** 摆一排：蛋、信、花、两位客人、两只蛋里出来的。old 是以前的样子（黑线、没有描边、影子重）。返回每样的画面和描边。 */
export function days(world, content, old) {
  const y = Object.values(world.actors).map(a => a.entity.position.y).sort((a, b) => a - b), ground = y[y.length >> 1]
  const list = [[content.egg, 0.5, ['#ffd60a', '#ff8fa3', '#5ac8fa']], [content.letter, 0.5, ['#fff3a3', '#ffcba4', '#ffb3ba', '#ff3b30']], [content.flowers[0], 0.62, ['#34c759', '#ff8fa3', '#a259e6', '#ffd60a']],
    ...content.friends.slice(0, 2).map((s, i) => [s, 0.72, i ? ['#5ac8fa', '#ffd9b8'] : ['#ff9f0a', '#fff3a3']]), ...content.hatchlings.slice(0, 2).map((s, i) => [s, 0.52, i ? ['#a259e6', '#a259e6', '#a259e6', '#c9b6f2'] : ['#ffd60a', '#ffd60a', '#ffd60a', '#ff9f0a']])]
  return list.map(([shape, size, colors], i) => {
    const { image, mask } = sheet(shape, colors, old ? '#1c1c1e' : 'rgb(92,64,59)'), g = puff(mask, size), texture = new THREE.CanvasTexture(image)
    Object.assign(texture, { flipY: false, colorSpace: THREE.NoColorSpace, anisotropy: 4 })
    const holder = new THREE.Group(), skin = new THREE.Mesh(g, toon({ name: 'paint_day', map: texture }))
    skin.userData.material = 'paint_day'
    holder.add(skin)
    let ink = null
    if (!old) { ink = new THREE.Mesh(shell(g, size * 0.012), toon({ name: 'ink' })); ink.userData.material = 'ink_day'; ink.material = ink.material.clone(); holder.add(ink) }
    const c = canvas(64, 64), f = c.createRadialGradient(32, 32, 0, 32, 32, 32)
    f.addColorStop(0, 'rgba(25,25,25,1)'); f.addColorStop(1, 'rgba(25,25,25,0)'); c.fillStyle = f; c.fillRect(0, 0, 64, 64)
    const foot = new THREE.Mesh(new THREE.PlaneGeometry(size * 0.95, size * 0.6).rotateX(-Math.PI / 2), new THREE.MeshBasicMaterial({ map: new THREE.CanvasTexture(c.canvas), transparent: true, depthWrite: false, opacity: old ? 0.42 : 0.42 * 0.6, toneMapped: false }))
    foot.position.y = 0.012; foot.userData.material = 'shadow_day'
    holder.add(foot)
    holder.position.set(-2.1 + (i % 4) * 0.85, ground, i < 4 ? 0.1 : 1.0)
    holder.rotation.y = Math.atan2(world.camera.position.x - holder.position.x, world.camera.position.z - holder.position.z)
    world.scene.add(holder)
    hush(skin, null)
    return { skin, ink }
  })
}
