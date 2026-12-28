// 移植自 ios/ColorWorld/World/Nav.swift：能走的地图、寻路、挑目的地、转身、镜头角度。
// 纯计算，不碰 three.js。平面坐标 [x, z]。
import { RULES } from './rules.js'

export const Geo = {
  distance: (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1]),
  /** p 离线段 a–b 多远。 */
  toSegment(p, a, b) {
    const x = b[0] - a[0], z = b[1] - a[1], k = Math.min(Math.max(((p[0] - a[0]) * x + (p[1] - a[1]) * z) / Math.max(x * x + z * z, 1e-6), 0), 1)
    return Math.hypot(p[0] - a[0] - x * k, p[1] - a[1] - z * k)
  },
  length(start, path) {
    let p = start, sum = 0
    for (const q of path) { sum += Geo.distance(p, q); p = q }
    return sum
  },
  /** 从 a 看向 b 时的朝向（绕 Y，模型面朝 +X）。 */
  heading: (a, b) => Math.atan2(-(b[1] - a[1]), b[0] - a[0]),
  difference(from, to) {
    const d = (to - from) % (2 * Math.PI)
    return d > Math.PI ? d - 2 * Math.PI : d < -Math.PI ? d + 2 * Math.PI : d
  },
  turn(from, to, limit) {
    const d = Geo.difference(from, to)
    return Math.abs(d) <= limit ? to : from + (d > 0 ? limit : -limit)
  },
  pace(off) {
    const c = Math.cos(off)
    return c < RULES.paceStop ? 0 : c
  },
}

export class NavGrid {
  constructor(origin, cell, unit, rows) {
    this.origin = origin
    this.cell = cell
    this.width = rows[0].length
    this.height = rows.length
    this.clear = new Float32Array(this.width * this.height)
    rows.forEach((row, y) => { for (let x = 0; x < this.width; x++) this.clear[y * this.width + x] = (row.charCodeAt(x) - 48) * unit })
  }

  index(p) {
    const x = Math.floor((p[0] - this.origin[0]) / this.cell), y = Math.floor((p[1] - this.origin[1]) / this.cell)
    return x >= 0 && y >= 0 && x < this.width && y < this.height ? y * this.width + x : -1
  }
  center(i) { return [this.origin[0] + ((i % this.width) + 0.5) * this.cell, this.origin[1] + (Math.floor(i / this.width) + 0.5) * this.cell] }
  clearance(p) { const i = this.index(p); return i < 0 ? 0 : this.clear[i] }
  open(i, r) { return this.clear[i] > 0 && this.clear[i] + 0.0005 >= r }

  nearestOpen(p, r, allowed = () => true) {
    const i = this.index(p)
    if (i >= 0 && this.open(i, r) && allowed(i)) return i
    let best = -1, bd = Infinity
    for (let k = 0; k < this.clear.length; k++) {
      if (!this.open(k, r) || !allowed(k)) continue
      const d = Geo.distance(this.center(k), p)
      if (d < bd) { bd = d; best = k }
    }
    return best
  }

  reachable(p, r) {
    const start = this.nearestOpen(p, r)
    if (start < 0) return []
    const seen = new Uint8Array(this.clear.length), list = [start]
    seen[start] = 1
    for (let k = 0; k < list.length; k++) {
      const x = list[k] % this.width, y = Math.floor(list[k] / this.width)
      for (const [dx, dy] of [[1, 0], [-1, 0], [0, 1], [0, -1]]) {
        const nx = x + dx, ny = y + dy
        if (nx < 0 || ny < 0 || nx >= this.width || ny >= this.height) continue
        const n = ny * this.width + nx
        if (!seen[n] && this.open(n, r)) { seen[n] = 1; list.push(n) }
      }
    }
    return list
  }

  isStraight(a, b, r, crowd = []) {
    const d = Geo.distance(a, b), steps = Math.max(1, Math.ceil(d / (this.cell * 0.4)))
    for (let k = 0; k <= steps; k++) {
      const p = [a[0] + (b[0] - a[0]) * k / steps, a[1] + (b[1] - a[1]) * k / steps], i = this.index(p)
      if (i < 0 || !this.open(i, r) || blocked(p, a, r, crowd)) return false
    }
    return true
  }

  /** 从 a 到 b 的路，只剩拐点（不含起点，含终点）；走不通返回 null。 */
  path(a, b, r, crowd = []) {
    const start = this.nearestOpen(a, r), goal = this.nearestOpen(b, r)
    if (start < 0 || goal < 0) return null
    const startOpen = this.index(a) === start, goalOpen = this.index(b) === goal
    const from = startOpen ? a : this.center(start), end = goalOpen ? b : this.center(goal)
    const lead = startOpen ? [] : [from]
    if (this.isStraight(from, end, r, crowd)) return [...lead, end]
    const n = this.clear.length, W = this.width, H = this.height
    const cost = new Float64Array(n).fill(Infinity), came = new Int32Array(n).fill(-1), closed = new Uint8Array(n)
    const heap = new MinHeap()
    cost[start] = 0
    heap.push(Geo.distance(this.center(start), end), start)
    for (let i = heap.pop(); i >= 0; i = heap.pop()) {
      if (i === goal) break
      if (closed[i]) continue
      closed[i] = 1
      const x = i % W, y = Math.floor(i / W)
      for (let dy = -1; dy <= 1; dy++) for (let dx = -1; dx <= 1; dx++) {
        if (!dx && !dy) continue
        const nx = x + dx, ny = y + dy
        if (nx < 0 || ny < 0 || nx >= W || ny >= H) continue
        const m = ny * W + nx
        if (closed[m] || !this.open(m, r)) continue
        if (dx && dy && (!this.open(y * W + nx, r) || !this.open(ny * W + x, r))) continue
        const p = this.center(m)
        if (blocked(p, from, r, crowd)) continue
        const c = cost[i] + this.cell * (dx && dy ? 1.41421 : 1)
        if (c < cost[m]) { cost[m] = c; came[m] = i; heap.push(c + Geo.distance(p, end), m) }
      }
    }
    if (cost[goal] === Infinity) return null
    const cells = [end]
    for (let i = came[goal]; i >= 0 && i !== start; i = came[i]) cells.push(this.center(i))
    cells.push(from)
    cells.reverse()
    const out = lead
    let k = 0
    while (k < cells.length - 1) {
      let far = k + 1
      for (let j = k + 2; j < cells.length && this.isStraight(cells[k], cells[j], r, crowd); j++) far = j
      out.push(cells[far])
      k = far
    }
    return out
  }
}

/** 会不会撞上别的动物。已经挨在一起时，往外走不算撞。 */
function blocked(p, start, r, crowd) {
  return crowd.some(c => { const d = Geo.distance(p, c.at); return d < c.radius + r && d < Geo.distance(start, c.at) })
}

class MinHeap {
  constructor() { this.a = [] }
  push(key, value) {
    const a = this.a
    a.push([key, value])
    for (let i = a.length - 1; i > 0;) {
      const up = (i - 1) >> 1
      if (a[i][0] >= a[up][0]) break
      ;[a[i], a[up]] = [a[up], a[i]]
      i = up
    }
  }
  pop() {
    const a = this.a
    if (!a.length) return -1
    const top = a[0], last = a.pop()
    if (a.length) {
      a[0] = last
      for (let i = 0; ;) {
        const l = i * 2 + 1, r = l + 1
        let s = i
        if (l < a.length && a[l][0] < a[s][0]) s = l
        if (r < a.length && a[r][0] < a[s][0]) s = r
        if (s === i) break
        ;[a[i], a[s]] = [a[s], a[i]]
        i = s
      }
    }
    return top[1]
  }
}

/** 飞行的高度：起飞先爬到巡航高度，快到家才往下落，全程平滑。 */
export const Flight = {
  height(landing, cruise, distance) {
    const L = RULES.flight, top = Math.max(cruise, landing), run = Math.max((top - landing) * L.run, L.runMin)
    const t = Math.min(Math.max(distance / run, 0), 1)
    return landing + (top - landing) * t * t * (3 - 2 * t)
  },
  climb(from, wanted, speed, dt) {
    const L = RULES.flight, gap = wanted - from, rate = Math.min(speed * L.climb, Math.max(Math.abs(gap) * L.ease, L.slowest))
    return Math.abs(gap) <= rate * dt ? gap : Math.sign(gap) * rate * dt
  },
  pace(below) { const L = RULES.flight; return 1 - L.drag * Math.min(Math.max(below / L.low, 0), 1) },
}

export class TripPlanner {
  constructor(o) { Object.assign(this, o) } // stride, cells, grid, center, radius, body
  get canTravel() { return this.grid ? this.cells.length > 1 : this.radius * 2 >= this.stride }

  trip(p, crowd, rng) {
    if (!this.canTravel) return null
    const T = RULES.trip, wish = this.stride * rng.range(...T.wish), options = []
    for (let k = 0; k < T.tries; k++) {
      let q
      if (this.grid) q = this.grid.center(rng.pick(this.cells))
      else {
        const a = rng.range(0, 2 * Math.PI), r = Math.sqrt(rng.next()) * this.radius
        q = [this.center[0] + Math.cos(a) * r, this.center[1] + Math.sin(a) * r]
      }
      if (Geo.distance(p, q) >= this.stride && !crowd.some(c => Geo.distance(c.at, q) < c.radius + this.body)) options.push(q)
    }
    options.sort((a, b) => Math.abs(Geo.distance(p, a) - wish) - Math.abs(Geo.distance(p, b) - wish))
    for (const q of options.slice(0, T.routes)) {
      const path = this.route(p, q, crowd)
      if (path) return path
    }
    if (this.grid) return null
    const d = Geo.distance(p, this.center)
    const dir = d > 0.01 ? [(p[0] - this.center[0]) / d, (p[1] - this.center[1]) / d] : [1, 0]
    const q = [this.center[0] - dir[0] * this.radius, this.center[1] - dir[1] * this.radius]
    return Geo.distance(p, q) >= this.stride * 0.9 ? this.route(p, q, crowd) : null
  }

  route(p, q, crowd) {
    if (this.grid) return this.grid.path(p, q, this.body, crowd)
    for (let k = 0; k <= 20; k++) {
      const s = [p[0] + (q[0] - p[0]) * k / 20, p[1] + (q[1] - p[1]) * k / 20]
      if (blocked(s, p, this.body, crowd)) return null
    }
    return [q]
  }
}

/** 双指放大时镜头怎么跟着变低。 */
export class ZoomRig {
  constructor(farDistance, farPitch) {
    this.far = farDistance
    this.farPitch = farPitch
    this.near = RULES.camera.near
  }
  amount(d) {
    const t = Math.log(Math.max(d, this.near) / this.near) / Math.log(Math.max(this.far / this.near, 1.01))
    return Math.min(Math.max(t, 0), 1)
  }
  pitchAt(d) {
    const n = RULES.camera.nearPitch
    if (this.farPitch >= n) return this.farPitch
    const t = this.amount(d)
    return n + (this.farPitch - n) * t * t * (3 - 2 * t)
  }
  pitchFrom(pitch, old, now) {
    const moved = pitch + this.pitchAt(now) - this.pitchAt(old)
    return moved + (this.pitchAt(now) - moved) * Math.min(1, Math.abs(Math.log(now / old)) * 1.5)
  }
}
