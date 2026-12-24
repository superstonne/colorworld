// 镜头不进东西里：移植自 ios/ColorWorld/World/CameraField.swift，两边保持一致。
// 把整座岛切成 0.1 米的小方块，记着每一处离最近的表面多远（物体里面是负数）。
// 镜头每动一下都按这张图走：碰到表面就停住或者贴着滑过去。
import { RULES } from './rules.js'

const F = RULES.field

export class CameraField {
  /** pieces：[{ tris: 世界坐标的三角形顶点（每 9 个数一个三角形）, ground: 是不是草地沙地这种地面 }] */
  constructor(pieces) {
    const [nx, ny, nz] = this.n = F.size.map(s => Math.round(s / F.cell)), N = nx * ny * nz
    const solid = new Uint8Array(N)
    /** 每一列地面有多高，没有地面是 -Infinity。 */
    this.top = new Float32Array(nx * nz).fill(-Infinity)
    const at = (i, j, k) => (k * ny + j) * nx + i
    for (const { tris: t, ground } of pieces) {
      for (let q = 0; q < t.length; q += 9) {
        const ux = t[q + 3] - t[q], uy = t[q + 4] - t[q + 1], uz = t[q + 5] - t[q + 2]
        const vx = t[q + 6] - t[q], vy = t[q + 7] - t[q + 1], vz = t[q + 8] - t[q + 2]
        const long = Math.sqrt(Math.max(ux * ux + uy * uy + uz * uz, vx * vx + vy * vy + vz * vz, (ux - vx) ** 2 + (uy - vy) ** 2 + (uz - vz) ** 2))
        const m = Math.min(400, Math.max(1, Math.ceil(long / (F.cell * 0.6))))
        for (let a = 0; a <= m; a++) for (let b = 0; a + b <= m; b++) {
          const x = t[q] + (ux * a + vx * b) / m, y = t[q + 1] + (uy * a + vy * b) / m, z = t[q + 2] + (uz * a + vz * b) / m
          const i = Math.floor((x - F.origin[0]) / F.cell), j = Math.floor((y - F.origin[1]) / F.cell), k = Math.floor((z - F.origin[2]) / F.cell)
          if (i < 0 || k < 0 || i >= nx || k >= nz) continue
          if (ground) this.top[k * nx + i] = Math.max(this.top[k * nx + i], y)
          if (j >= 0 && j < ny) solid[at(i, j, k)] = 1
        }
      }
    }
    // 地面以下都算实心
    for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) {
      const j = Math.floor((this.top[k * nx + i] - F.origin[1]) / F.cell)
      for (let y = Math.min(j, ny - 1); y >= 0; y--) solid[at(i, y, k)] = 1
    }
    // 从最高一层往里灌：灌不到的空腔（树冠、屋子里面）也算实心
    const open = new Uint8Array(N), stack = new Int32Array(N)
    let s = 0
    const visit = c => { if (!open[c] && !solid[c]) { open[c] = 1; stack[s++] = c } }
    for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) visit(at(i, ny - 1, k))
    while (s) {
      const c = stack[--s], i = c % nx, j = Math.floor(c / nx) % ny, k = Math.floor(c / (nx * ny))
      if (i > 0) visit(c - 1)
      if (i < nx - 1) visit(c + 1)
      if (j > 0) visit(c - nx)
      if (j < ny - 1) visit(c + nx)
      if (k > 0) visit(c - nx * ny)
      if (k < nz - 1) visit(c + nx * ny)
    }
    const out = this.spread(open, 0), inside = this.spread(open, 1)
    this.d = new Float32Array(N)
    for (let c = 0; c < N; c++) this.d[c] = (open[c] ? Math.sqrt(out[c]) - 0.5 : 0.5 - Math.sqrt(inside[c])) * F.cell
  }

  /** 到最近的「值等于 target 的格子」的距离平方（格）。三个方向各扫一遍。 */
  spread(cells, target) {
    const [nx, ny, nz] = this.n, g = new Float32Array(cells.length), far = 1e6
    for (let c = 0; c < g.length; c++) g[c] = cells[c] === target ? 0 : far
    const most = Math.max(nx, ny, nz), f = new Float64Array(most), v = new Int32Array(most), z = new Float64Array(most + 1)
    const line = (start, step, n) => {
      for (let q = 0; q < n; q++) f[q] = g[start + q * step]
      let k = 0
      v[0] = 0
      z[0] = -Infinity
      z[1] = Infinity
      for (let q = 1; q < n; q++) {
        let x = (f[q] + q * q - f[v[k]] - v[k] * v[k]) / (2 * q - 2 * v[k])
        while (x <= z[k]) { k--; x = (f[q] + q * q - f[v[k]] - v[k] * v[k]) / (2 * q - 2 * v[k]) }
        v[++k] = q
        z[k] = x
        z[k + 1] = Infinity
      }
      k = 0
      for (let q = 0; q < n; q++) {
        while (z[k + 1] < q) k++
        g[start + q * step] = (q - v[k]) ** 2 + f[v[k]]
      }
    }
    for (let k = 0; k < nz; k++) for (let j = 0; j < ny; j++) line((k * ny + j) * nx, 1, nx)
    for (let k = 0; k < nz; k++) for (let i = 0; i < nx; i++) line(k * ny * nx + i, nx, ny)
    for (let j = 0; j < ny; j++) for (let i = 0; i < nx; i++) line(j * nx + i, nx * ny, nz)
    return g
  }

  /** 离最近的表面多远，物体里面是负数。图外面按最近的边上算再加出去的距离。 */
  distance(x, y, z) {
    const [nx, ny, nz] = this.n, p = [x, y, z], g = [0, 0, 0], w = [0, 0, 0]
    let beyond = 0
    for (let a = 0; a < 3; a++) {
      const q = (p[a] - F.origin[a]) / F.cell - 0.5, c = Math.min(Math.max(q, 0), this.n[a] - 1.001)
      beyond += (q - c) ** 2
      g[a] = Math.floor(c)
      w[a] = c - g[a]
    }
    const c = (g[2] * ny + g[1]) * nx + g[0], d = this.d, X = 1, Y = nx, Z = nx * ny, mix = (a, b, t) => a + (b - a) * t
    const low = mix(mix(d[c], d[c + X], w[0]), mix(d[c + Y], d[c + X + Y], w[0]), w[1])
    const high = mix(mix(d[c + Z], d[c + X + Z], w[0]), mix(d[c + Y + Z], d[c + X + Y + Z], w[0]), w[1])
    return mix(low, high, w[2]) + Math.sqrt(beyond) * F.cell
  }

  /** 这一处地面多高，没有地面当成 0。 */
  ground(x, z) {
    const [nx, , nz] = this.n, i = Math.floor((x - F.origin[0]) / F.cell), k = Math.floor((z - F.origin[2]) / F.cell)
    const y = i >= 0 && k >= 0 && i < nx && k < nz ? this.top[k * nx + i] : -Infinity
    return Math.min(Math.max(y, 0), 0.8)
  }
}

// ---- 镜头姿态：{ target: [x, y, z], distance, pitch, yaw }

export const Pose = {
  eye({ target: t, distance: d, pitch: p, yaw: w }) {
    return [t[0] + Math.cos(p) * Math.sin(w) * d, t[1] - Math.sin(p) * d, t[2] + Math.cos(p) * Math.cos(w) * d]
  },
  mix(a, b, t) {
    const m = (x, y) => x + (y - x) * t
    return { target: a.target.map((x, i) => m(x, b.target[i])), distance: m(a.distance, b.distance), pitch: m(a.pitch, b.pitch), yaw: m(a.yaw, b.yaw) }
  },
  shift(p, by) { return { ...p, target: p.target.map((x, i) => x + by[i]) } },
}
const length = v => Math.hypot(v[0], v[1], v[2]), minus = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]]

/** 镜头周围有什么：岛上的东西（field）加上会动的动物（竖着的胶囊 [{ x, y0, y1, z, r }]）。 */
export class Surroundings {
  constructor(field, bodies = []) { this.field = field; this.bodies = bodies }

  /** 镜头还能靠近多少：0 正好贴着该停的地方，负数是太近或者已经在里面。 */
  room(p) {
    let d = this.field ? this.field.distance(...p) - F.margin : 9
    for (const b of this.bodies) d = Math.min(d, Math.hypot(p[0] - b.x, p[1] - Math.min(Math.max(p[1], b.y0), b.y1), p[2] - b.z) - b.r - F.bodyMargin)
    return d
  }
  /** 往哪边走离开得最快。 */
  outward(p) {
    const h = 0.06, g = [0, 1, 2].map(a => { const q = [...p], r = [...p]; q[a] += h; r[a] -= h; return this.room(q) - this.room(r) }), n = length(g)
    return n > 1e-5 ? g.map(x => x / n) : [0, 1, 0]
  }

  /** 从姿态 a 走到 b：碰到东西就贴着滑，正对着撞上就停。每一小步都不跳。 */
  travel(a, b) {
    const way = length(minus(Pose.eye(b), Pose.eye(a))) + Math.abs(b.yaw - a.yaw) * a.distance * 0.5
    const n = Math.min(400, Math.max(1, Math.ceil(way / F.step)))
    let last = a, eye = Pose.eye(a), carry = [0, 0, 0], hold = Math.min(0, this.room(eye))
    for (let k = 1; k <= n; k++) {
      let pose = Pose.shift(Pose.mix(a, b, k / n), carry), e = Pose.eye(pose), r = this.room(e)
      if (r < hold) {
        const start = e, step = length(minus(e, eye))
        for (let i = 0; i < 4 && r < hold; i++) {
          const g = this.outward(e)
          e = e.map((x, j) => x + g[j] * (hold - r + 0.002))
          r = this.room(e)
        }
        const push = minus(e, start)
        if (r < hold - 0.01 || length(push) > step * F.slide) return last
        carry = carry.map((x, j) => x + push[j])
        pose = Pose.shift(pose, push)
      }
      last = pose
      eye = e
      hold = Math.max(hold, Math.min(0, r))
    }
    return last
  }

  /** 从镜头看得到 look 吗。离 look 不到 slack 的地方是它自己，不算挡住。 */
  sees(eye, look, slack) {
    if (!this.field) return true
    const d = minus(look, eye), n = length(d)
    for (let s = 0; s < n - slack; s += 0.1) if (this.field.distance(eye[0] + d[0] * s / n, eye[1] + d[1] * s / n, eye[2] + d[2] * s / n) < 0) return false
    return true
  }

  /** 想把镜头放到 pose：那里在东西里面或者被挡住时，换个角度、换个远近；都不行就停在最近的空处。 */
  place(pose, slack, tidy = p => p) {
    const good = p => { const e = Pose.eye(p); return this.room(e) >= 0 && this.sees(e, p.target, slack) }
    for (const lift of [0, -0.25, -0.5, -0.8, -1.1]) for (const turn of [0, 0.35, -0.35, 0.8, -0.8, 1.4, -1.4, 2.2, -2.2, Math.PI]) for (const near of [1, 0.75, 1.3]) {
      const p = tidy({ target: pose.target, distance: pose.distance * near, pitch: Math.max(pose.pitch + lift, -1.4), yaw: pose.yaw + turn })
      if (good(p)) return p
    }
    return tidy(this.escape(pose))
  }
  /** 在东西里面时，沿着离开得最快的方向挪出来。 */
  escape(pose) {
    let e = Pose.eye(pose)
    const from = e
    for (let i = 0; i < 80; i++) {
      const r = this.room(e)
      if (r >= 0) break
      const g = this.outward(e)
      e = e.map((x, j) => x + g[j] * Math.min(0.15, 0.01 - r))
    }
    return Pose.shift(pose, minus(e, from))
  }

  /** 从 a 飞到 b 要抬多高才不穿过东西。 */
  arch(a, b) {
    // 近处飞一小段别抬太高，不然半路上只看得到天空；都绕不开就挑碰得最少的，剩下的从旁边让过去（见 escape）
    const A = Pose.eye(a), B = Pose.eye(b), most = Math.max(0.8, Math.hypot(A[0] - B[0], A[1] - B[1], A[2] - B[2]) * 0.6)
    const floor = Math.min(0, this.room(A), this.room(B)) - 0.001
    let best = 0, clear = -Infinity
    for (const h of F.arches) {
      if (h > most) break
      let least = Infinity
      for (let k = 1; k < 40; k++) least = Math.min(least, this.room(Pose.eye(flight(a, b, h, k / 40))))
      if (least >= floor) return h
      if (least > clear) { clear = least; best = h }
    }
    return best
  }
}

/** 飞行途中的姿态：两头缓、中间抬起来。t 0–1。 */
export function flight(a, b, arch, t) {
  const k = t * t * (3 - 2 * t), p = Pose.mix(a, b, k)
  p.target[1] += arch * Math.sin(Math.PI * k)
  return p
}
