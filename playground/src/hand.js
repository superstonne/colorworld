// 手里拿着的是一整个小世界：手势只改「怎么拿着它」，镜头由它算出来。
//   单指：看全景时转世界，凑近后变成挪着看，中间平滑过渡；手指下的东西总是跟着手指走。
//   双指：只放大缩小。越往外缩，世界越回到画面中间，缩到头一定是完整的一座岛。
//   松手：转动慢慢停下，俯角自己摆正，拉过头的弹回来。
//   树和房子挡住镜头时，镜头自己抬高，不卡住手指。
// 只有纯计算，不碰 three.js；手感满意后照着搬到 Swift。
import { RULES } from './rules.js'
import { Pose } from './field.js'

const H = RULES.hand, C = RULES.camera
const clamp = (x, a, b) => Math.min(Math.max(x, a), b)
const smooth = (x, a, b) => { const t = clamp((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t) }

export class Hand {
  constructor(rules) {
    this.rules = rules
    this.take(rules.home)
  }
  get home() { return this.rules.home }

  /** 从一个镜头姿态接手（飞行结束、手指打断飞行时），画面不跳。 */
  take(p) {
    this.focus = [p.target[0], p.target[1], p.target[2]]
    this.distance = p.distance
    this.yaw = p.yaw
    this.tilt = p.pitch - this.rules.rig.pitchAt(p.distance)
    this.lift = 0
    this.back = 1
    this.push = [0, 0, 0]
    this.spin = 0
    this.slide = [0, 0]
    this.held = false
    this.resting = true
  }

  /** 看着全景的程度：1 是全景（拖动 = 转），0 是凑近了（拖动 = 挪）。 */
  get whole() { return smooth(this.distance / this.home.distance, ...H.whole) }
  /** 看着的地方能离岛中心多远：缩到全景时是 0。 */
  get reach() { return H.reach * (1 - smooth(this.distance / this.home.distance, ...H.centre)) }

  /** 不管障碍物时镜头该在哪。 */
  get wish() {
    const pitch = clamp(this.rules.rig.pitchAt(this.distance) + this.tilt, ...C.pitches)
    return { target: [...this.focus], distance: this.distance, pitch, yaw: this.yaw }
  }

  // ---- 手势

  grab() {
    this.held = true
    this.resting = false
    this.spin = 0
    this.slide = [0, 0]
  }
  /** 单指拖了 dx、dy 点，用了 dt 秒。 */
  drag(dx, dy, dt) {
    const w = this.whole, turn = -dx * w * H.turn / Math.max(this.rules.view.w, 1)
    this.yaw += turn
    // 往下拉像把世界朝自己这边翻：从更高处看
    // 已经偏得更多时（刚从正上方的画板出来）不猛拉回来，只是不让它更偏
    const most = Math.max(H.tiltMost, Math.abs(this.tilt))
    this.tilt = clamp(this.tilt - dy * w * H.tilt / Math.max(this.rules.view.h, 1), -most, most)
    const step = this.along(dx * (1 - w), dy * (1 - w))
    this.move(step)
    const k = Math.min(1, dt / H.memory), t = Math.max(dt, 1 / 240)
    this.spin += (turn / t - this.spin) * k
    this.slide = this.slide.map((v, i) => v + (step[i] / t - v) * k)
  }
  /** 屏幕上挪 dx、dy 点，地面上是多少米。 */
  along(dx, dy) {
    const p = this.wish, q = this.rules.metres(p, dx, dy)
    return [q[0], q[1]]
  }
  move([x, z]) {
    const c = this.home.target
    let a = this.focus[0] - c[0], b = this.focus[2] - c[2]
    // 已经在圈外（刚从画板出来、正在往外缩）时不猛拉回来，只是不让它更远；step 里慢慢回到圈里
    const r = Math.max(this.reach, Math.hypot(a, b))
    a += x
    b += z
    const n = Math.hypot(a, b)
    if (n > r) { const k = r / n; a *= k; b *= k }
    this.focus[0] = c[0] + a
    this.focus[2] = c[2] + b
  }
  /** 双指：放大 factor 倍；手指中点从 from 挪到 to；按着的东西高 level 米。 */
  pinch(factor, from, to, level) {
    if (!(factor > 0) || !isFinite(factor)) return
    const before = from && this.rules.under(from, level, this.wish), far = this.home.distance
    let d = this.distance / factor
    if (d > far) d = Math.min(d, far * (1 + H.over)) > this.distance ? this.distance + (d - this.distance) * 0.35 : d
    this.distance = clamp(d, C.near, far * (1 + H.over))
    const t = 1 - smooth(this.distance / far, ...H.centre)
    // 近了看着按住的东西那么高，远了看着整座岛的中间
    this.focus[1] += ((this.home.target[1] * (1 - t) + clamp(level, 0.1, 5) * t) - this.focus[1]) * Math.min(1, Math.abs(Math.log(factor)) * 1.2)
    const after = before && this.rules.under(to, level, this.wish)
    const s = after ? [before[0] - after[0], before[2] - after[2]] : [0, 0], n = Math.hypot(...s), most = this.distance * 0.35
    this.move(n > most ? s.map(v => v * most / n) : s)
  }
  /** 松手。still：停了一会儿才松，不再滑。 */
  release(still = false) {
    this.held = false
    if (still) { this.spin = 0; this.slide = [0, 0] }
    this.spin = clamp(this.spin, -H.spinMost, H.spinMost)
    const n = Math.hypot(...this.slide), most = this.distance * H.slideMost
    if (n > most) this.slide = this.slide.map(v => v * most / n)
  }

  // ---- 每帧

  /** 走一步，返回镜头姿态。 */
  step(dt, around) {
    if (!this.resting) this.gather(dt)
    if (!this.held && !this.resting) {
      this.yaw += this.spin * dt
      this.move(this.slide.map(v => v * dt))
      const fade = Math.exp(-dt * H.friction)
      this.spin *= fade
      this.slide = this.slide.map(v => v * fade)
      this.tilt *= Math.exp(-dt * H.upright)
      const far = this.home.distance
      if (this.distance > far) this.distance = far + (this.distance - far) * Math.exp(-dt * H.spring)
      if (Math.abs(this.spin) < 0.004 && Math.hypot(...this.slide) < 0.004 && Math.abs(this.tilt) < 0.002 && this.distance < far * 1.0005 && Math.hypot(this.focus[0] - this.home.target[0], this.focus[2] - this.home.target[2]) < this.reach + 0.005) this.resting = true
    }
    return this.clear(dt, around)
  }

  /** 看着的地方超出范围时，慢慢回到圈里：缩到全景时就是回到正中。 */
  gather(dt) {
    const c = this.home.target, a = this.focus[0] - c[0], b = this.focus[2] - c[2], n = Math.hypot(a, b), r = this.reach
    if (n > r) {
      const k = (r + (n - r) * Math.exp(-dt * H.gather)) / n
      this.focus[0] = c[0] + a * k
      this.focus[2] = c[2] + b * k
    }
    const y = this.home.target[1]
    this.focus[1] += (y - this.focus[1]) * this.whole * (1 - Math.exp(-dt * H.gather))
  }

  /** 树、房子、动物挡着时，从上面看过去；让开以后慢慢落回来。提前看一小会儿后会到哪，不等撞上才抬。 */
  clear(dt, around) {
    const now = this.wish
    const put = (p, lift, back) => this.rules.tamed({ ...p, distance: p.distance * back, pitch: Math.max(p.pitch - lift, C.pitches[0]) }, around.field)
    let lift = 0, back = 1
    for (const t of H.ahead) {
      const [l, b] = this.over(around, t ? this.after(t) : now, put)
      lift = Math.max(lift, l)
      back = Math.max(back, b)
    }
    const rate = (x, to) => x + clamp((to - x) * (1 - Math.exp(-dt * (to > x ? H.rise : H.fall))), -H.quick * dt, H.quick * dt)
    this.lift = rate(this.lift, lift)
    this.back = rate(this.back, back)
    // 还是贴得太近时往旁边让，让的过程也是平滑的
    const p = put(now, this.lift, this.back), q = around.escape(p), k = 1 - Math.exp(-dt * H.push)
    this.push = this.push.map((v, i) => v + (q.target[i] - p.target[i] - v) * k)
    const floor = () => { this.push[1] = Math.max(this.push[1], C.heights[0] - p.target[1]) } // 看着的地方不到地下
    floor()
    // 离表面只剩一点点了：不等平滑，直接顶住，绝不钻进去
    let r = Pose.shift(p, this.push)
    for (let i = 0; i < 40; i++) {
      const e = Pose.eye(r), room = around.room(e)
      if (room >= -H.touch) break
      let out = around.outward(e)
      // 已经贴着地面、再往下没地方了：改成往旁边让
      if (out[1] < 0 && p.target[1] + this.push[1] <= C.heights[0] + 0.001) { const n = Math.hypot(out[0], out[2]); out = n > 0.05 ? [out[0] / n, 0, out[2] / n] : [Math.sin(p.yaw), 0, Math.cos(p.yaw)] }
      const by = out.map(v => v * Math.min(0.1, -H.touch - room + 0.002))
      this.push = this.push.map((v, j) => v + by[j])
      floor()
      r = Pose.shift(p, this.push)
    }
    return r
  }
  /** 照现在的速度，t 秒后手里的姿态。 */
  after(t) {
    const keep = this.focus
    this.focus = [...keep]
    this.move(this.slide.map(v => v * t))
    const p = this.wish
    this.focus = keep
    p.yaw += this.spin * t
    return p
  }
  /** 从这个姿态最少抬高多少、退后多少倍，镜头才在空处又看得见。 */
  over(around, wish, put) {
    // 看全景时不用避让：转到背面有房子挡着中间很正常，抬来抬去反而晃
    const inside = this.whole > 0.3 || (around.field && around.field.distance(...wish.target) < 0.05)
    const free = p => around.room(Pose.eye(p)) >= 0
    const good = p => free(p) && (inside || around.sees(Pose.eye(p), p.target, H.slack))
    for (const ok of inside ? [free] : [good, free]) for (const back of H.backs) for (let lift = 0; lift <= 1.2; lift += 0.08) if (ok(put(wish, lift, back))) return [lift, back]
    return [1.2, H.backs.at(-1)]
  }
}
