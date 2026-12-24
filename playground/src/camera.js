// 镜头的规矩：移植自 ios/ColorWorld/World/CameraDriver.swift 的 CameraRules，两边保持一致。
// 这里管正常范围、屏幕和世界的换算、凑近一个元素；手势在 hand.js。
// 姿态是 { target: [x, y, z], distance, pitch, yaw }，见 field.js 的 Pose。
import { RULES } from './rules.js'
import { ZoomRig } from './nav.js'
import { Pose } from './field.js'

const C = RULES.camera, clamp = (x, a, b) => Math.min(Math.max(x, a), b)

export class CameraRules {
  /** home：世界平常的视角；view：{ w, h } 画面大小。 */
  constructor(home, view) {
    this.home = home
    this.view = view
    this.rig = new ZoomRig(home.distance, home.pitch)
  }
  get half() { return C.fov * Math.PI / 360 }

  /** 把任何姿态收进正常范围：看着的地方不离开岛、不在地下，不朝天看也不正对头顶，镜头不低于地面。 */
  tamed(p, field) {
    if (![...p.target, p.distance, p.pitch, p.yaw].every(Number.isFinite)) return this.home
    const ground = (x, z) => field ? field.ground(x, z) : 0
    const x = clamp(p.target[0], -C.reach, C.reach), z = clamp(p.target[2], -C.reach, C.reach)
    const q = {
      target: [x, clamp(p.target[1], Math.max(ground(x, z), C.heights[0]), C.heights[1]), z],
      distance: clamp(p.distance, C.near, C.far), pitch: clamp(p.pitch, ...C.pitches), yaw: p.yaw,
    }
    // 镜头贴着地面时先抬高俯角，还不够再整个抬高
    for (let i = 0; i < 4; i++) {
      const e = Pose.eye(q), need = ground(e[0], e[2]) + C.above
      if (e[1] >= need - 0.0005) break
      q.pitch = Math.max(-Math.asin(clamp((need - q.target[1]) / q.distance, 0, 0.96)), C.pitches[0])
      const f = Pose.eye(q), low = ground(f[0], f[2]) + C.above - f[1]
      if (low > 0.0005 && q.pitch <= C.pitches[0] + 0.001) q.target[1] += low
    }
    return q
  }
  /** 不正常的地方，都正常时是空的。 */
  faults(p, field) {
    const e = Pose.eye(p), slack = 0.03, bad = [], [x, y, z] = p.target, f = n => n.toFixed(2)
    if (p.distance < C.near - 0.001 || p.distance > C.far + 0.001) bad.push(`距离 ${f(p.distance)}`)
    if (p.pitch < C.pitches[0] - 0.003 || p.pitch > C.pitches[1] + 0.003) bad.push(`俯角 ${f(-p.pitch * 57.3)}°`)
    if (Math.abs(x) > C.reach + slack || Math.abs(z) > C.reach + slack) bad.push(`看着岛外 ${f(x)}, ${f(z)}`)
    if (y < C.heights[0] - slack || y > C.heights[1] + slack) bad.push(`看着的高度 ${f(y)}`)
    if (e[1] < (field ? field.ground(e[0], e[2]) : 0) + C.above - slack) bad.push(`镜头高度 ${f(e[1])}`)
    return bad
  }

  // ---- 手势

  /** 手指挪了 dx、dy 点，看着的地方要挪多少米，手指下的东西才跟得上。 */
  metres(p, dx, dy) {
    const k = 2 * Math.tan(this.half) * p.distance / Math.max(this.view.h, 1), y = dy * k / Math.max(Math.sin(-p.pitch), 0.35)
    const s = Math.sin(p.yaw), c = Math.cos(p.yaw)
    return [-c * dx * k - s * y, s * dx * k - c * y]
  }
  /** 屏幕上的一点往世界里看的方向。 */
  ray([x, y], p) {
    const { w, h } = this.view, t = Math.tan(this.half), a = (x / w * 2 - 1) * t * w / h, b = (1 - y / h * 2) * t
    const sp = Math.sin(p.pitch), cp = Math.cos(p.pitch), sy = Math.sin(p.yaw), cy = Math.cos(p.yaw)
    const d = [-cp * sy + cy * a + sp * sy * b, sp + cp * b, -cp * cy - sy * a + sp * cy * b], n = Math.hypot(...d)
    return d.map(v => v / n)
  }
  under(finger, y, p) {
    const e = Pose.eye(p), d = this.ray(finger, p)
    if (Math.abs(d[1]) <= 0.02) return null
    const t = (y - e[1]) / d[1]
    return t > 0 && t < 40 ? e.map((v, i) => v + d[i] * t) : null
  }

  /** 手指真正碰到的东西有多高：沿着手指的方向往前走，碰到表面为止；什么也没碰到（天空）时是 null。 */
  touched(finger, p, field) {
    if (!field) return null
    const e = Pose.eye(p), d = this.ray(finger, p)
    for (let t = 0.1; t < 40;) {
      const q = e.map((v, i) => v + d[i] * t), room = field.distance(...q)
      if (room < 0.04) return q[1]
      t += Math.max(room * 0.9, 0.04)
    }
    return null
  }

  // ---- 凑近一个元素

  /** 天空、远山、整片草地这些：太大或者在岛外面，用平常的视角看。 */
  isWide(look, span) {
    return span > 6 || Math.abs(look[0]) > C.reach || Math.abs(look[2]) > C.reach || look[1] < -0.6 || // 小鱼在水面下一点，不算岛外
       look[1] > C.heights[1]
  }
  /** look、from：涂色相机看的点和站的点；span：它拍到的高度；close：进画板；keepYaw：不绕着它转（动物会自己转过来）。 */
  facing(look, from, span, close, keepYaw, field) {
    const v = from.map((x, i) => x - look[i]), n = Math.hypot(...v)
    if (this.isWide(look, span) || n < 1e-4) return this.tamed(this.home, field)
    const d = v.map(x => x / n), s = Math.max(span, 0.25), down = -Math.asin(clamp(d[1], -1, 1))
    const yaw = keepYaw ?? (d[0] ** 2 + d[2] ** 2 > 1e-6 ? Math.atan2(d[0], d[2]) : 0)
    return this.tamed({
      target: look, distance: close ? s * 1.6 : Math.min(Math.max(s * 4, 1.8), this.home.distance),
      pitch: close ? down : Math.min(down, keepYaw == null ? -0.6 : -0.4), yaw,
    }, field)
  }
}
