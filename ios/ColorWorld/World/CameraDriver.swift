import Foundation

// 镜头的规矩和状态。只有纯计算，不碰 RealityKit，单元测试直接测。
// 浏览器试玩版 playground/src/camera.js 是同一套 CameraRules，两边保持一致。

/// 这里管正常范围、屏幕和世界的换算、凑近一个元素；手势在 Hand.swift。
struct CameraRules {
    /// 世界平常的视角。
    let home: CameraPose
    /// 画面大小（点）和竖直视角的一半（弧度）。
    var width: Float = 1180
    var height: Float = 820
    let halfView: Float
    /// 能走多远、看多远。平常的世界都用默认的；我的小岛大得多，另外给。
    struct Scope {
        var farthest = CameraRules.distances.upperBound
        var reach = CameraRules.reach
        var top = CameraRules.heights.upperBound
        /// 凑近时最远能看到离中心几米的地方。
        var roam = Hand.farthest
        /// 缩到头时看着地面以下几米，整座岛就往画面上面挪，不被底下的托盘挡住；凑近了是 0。
        var sink: Float = 0
    }
    var scope = Scope()

    /// 最近能看清 0.2 米的青蛙，最远看得到整座岛。
    static let distances: ClosedRange<Float> = 1.2...26
    /// 俯角：最平约 8 度，最陡 75 度。不会朝天看，也不会正对头顶（那时画面的上下会翻）。
    static let pitches: ClosedRange<Float> = -1.309...(-0.14)
    /// 看着的地方：不离开岛，不在地下。
    static let reach: Float = 7
    static let heights: ClosedRange<Float> = 0.05...5.5
    /// 镜头离地面至少这么高。
    static let above: Float = 0.3

    /// 看着的地方最低到哪。
    var bottom: Float { scope.sink > 0 ? -scope.sink : Self.heights.lowerBound }

    /// 离这么远时要往下看几米。
    func sink(at distance: Float) -> Float {
        guard scope.sink > 0 else { return 0 }
        let t = min(max((distance / home.distance - 0.4) / 0.6, 0), 1)
        return scope.sink * t * t * (3 - 2 * t)
    }

    var rig: ZoomRig { ZoomRig(farDistance: home.distance, farPitch: home.pitch, nearDistance: Self.distances.lowerBound) }

    /// 把任何姿态收进正常范围。
    func tamed(_ p: CameraPose, on field: CameraField?) -> CameraPose {
        guard p.target.x.isFinite, p.target.y.isFinite, p.target.z.isFinite, p.distance.isFinite, p.pitch.isFinite, p.yaw.isFinite else { return home }
        func ground(_ x: Float, _ z: Float) -> Float { field?.ground(x: x, z: z) ?? 0 }
        var q = p
        q.distance = min(max(p.distance, Self.distances.lowerBound), scope.farthest)
        q.pitch = min(max(p.pitch, Self.pitches.lowerBound), Self.pitches.upperBound)
        q.target.x = min(max(p.target.x, -scope.reach), scope.reach)
        q.target.z = min(max(p.target.z, -scope.reach), scope.reach)
        let low = scope.sink > 0 ? bottom : max(ground(q.target.x, q.target.z), Self.heights.lowerBound)
        q.target.y = min(max(p.target.y, low), scope.top)
        // 镜头贴着地面时先抬高俯角，还不够再整个抬高
        for _ in 0..<4 {
            let e = q.eye, need = ground(e.x, e.z) + Self.above
            guard e.y < need - 0.0005 else { break }
            q.pitch = max(-asin(min(max((need - q.target.y) / q.distance, 0), 0.96)), Self.pitches.lowerBound)
            let low = ground(q.eye.x, q.eye.z) + Self.above - q.eye.y
            if low > 0.0005, q.pitch <= Self.pitches.lowerBound + 0.001 { q.target.y += low }
        }
        return q
    }

    func isNormal(_ p: CameraPose, on field: CameraField?) -> Bool {
        let e = p.eye, slack: Float = 0.03
        return p.distance >= Self.distances.lowerBound - 0.001 && p.distance <= scope.farthest + 0.001
            && p.pitch >= Self.pitches.lowerBound - 0.003 && p.pitch <= Self.pitches.upperBound + 0.003
            && abs(p.target.x) <= scope.reach + slack && abs(p.target.z) <= scope.reach + slack
            && p.target.y >= bottom - slack && p.target.y <= scope.top + slack
            && e.y >= (field?.ground(x: e.x, z: e.z) ?? 0) + Self.above - slack
    }

    // MARK: 屏幕和世界

    /// 手指挪了 dx、dy 点，看着的地方要在地面上挪多少米（x、z），手指下的东西才跟得上。
    func metres(_ p: CameraPose, dx: Float, dy: Float) -> SIMD2<Float> {
        let k = 2 * tan(halfView) * p.distance / max(height, 1)
        // 镜头越平，手指上下动一点，地面上就差得越远；太平时封顶，免得一下飞出去
        let y = dy * k / max(sin(-p.pitch), 0.35), x = dx * k
        let s = sin(p.yaw), c = cos(p.yaw)
        return SIMD2<Float>(-c * x - s * y, s * x - c * y)
    }

    /// 屏幕上的一点往世界里看的方向。
    func ray(through point: SIMD2<Float>, from p: CameraPose) -> SIMD3<Float> {
        let w = max(width, 1), h = max(height, 1), t = tan(halfView)
        let x = (point.x / w * 2 - 1) * t * w / h, y = (1 - point.y / h * 2) * t
        let forward = SIMD3<Float>(-cos(p.pitch) * sin(p.yaw), sin(p.pitch), -cos(p.pitch) * cos(p.yaw))
        let right = SIMD3<Float>(cos(p.yaw), 0, -sin(p.yaw))
        let up = SIMD3<Float>(sin(p.pitch) * sin(p.yaw), cos(p.pitch), sin(p.pitch) * cos(p.yaw))
        let d = forward + right * x + up * y
        return d / (d * d).sum().squareRoot()
    }

    /// 手指指着的、高度为 y 的水平面上的点；指着天空或太远时返回 nil。
    func point(under finger: SIMD2<Float>, height y: Float, from p: CameraPose) -> SIMD3<Float>? {
        let from = p.eye, dir = ray(through: finger, from: p)
        guard abs(dir.y) > 0.02 else { return nil }
        let t = (y - from.y) / dir.y
        return t > 0 && t < max(40, scope.farthest * 2) ? from + dir * t : nil
    }

    /// 手指真正碰到的东西有多高：沿着手指的方向往前走，碰到表面为止；什么也没碰到（天空）时是 nil。
    func touched(under finger: SIMD2<Float>, from p: CameraPose, on field: CameraField?) -> Float? {
        guard let field else { return nil }
        let from = p.eye, dir = ray(through: finger, from: p)
        var t: Float = 0.1
        while t < 40 {
            let at = from + dir * t, room = field.distance(at)
            if room < 0.04 { return at.y }
            t += max(room * 0.9, 0.04)
        }
        return nil
    }

    // MARK: 凑近一个元素

    /// 天空、远山、整片草地这些：太大或者在岛外面，凑近没有意义，用平常的视角看。
    func isWide(look: SIMD3<Float>, span: Float) -> Bool {
        span > 6 || abs(look.x) > Self.reach || abs(look.z) > Self.reach || look.y < -0.6 /* 小鱼在水面下一点，不算岛外 */ || look.y > Self.heights.upperBound
    }

    /// 从涂色相机的方向看一个元素。look、from 是涂色相机看的点和站的点（世界坐标），span 是它拍到的高度。
    /// close：进画板，对准涂色视角；keepYaw：不绕着它转（动物会自己转过来）。
    func facing(look: SIMD3<Float>, from: SIMD3<Float>, span: Float, close: Bool, keepYaw: Float?, on field: CameraField?) -> CameraPose {
        let v = from - look, n = (v * v).sum().squareRoot()
        guard !isWide(look: look, span: span), n > 1e-4 else { return tamed(home, on: field) }
        let d = v / n, s = max(span, 0.25), down = -asin(max(-1, min(1, d.y)))
        // 正上方拍的（荷叶、小路）没有水平方向，保持画板上的上下
        let yaw = keepYaw ?? ((d.x * d.x + d.z * d.z) > 1e-6 ? atan2(d.x, d.z) : 0)
        return tamed(CameraPose(target: look, distance: close ? s * 1.6 : min(max(s * 4, 1.8), home.distance),
                                pitch: close ? down : min(down, keepYaw == nil ? -0.6 : -0.4), yaw: yaw), on: field)
    }
}

/// 镜头现在在哪、正往哪飞、进画板前在哪。不飞的时候由手里的姿态（Hand）决定。
struct CameraDriver {
    private(set) var pose: CameraPose
    /// 手指怎么拿着世界。
    private(set) var hand: Hand
    private var flight: (from: CameraPose, to: CameraPose, arch: Float, time: Float, duration: Float)?
    /// 进画板前的姿态，不画了就回到这里。
    private var before: CameraPose?
    /// 演示录像直接摆的镜头：在手指碰到或者飞走之前不动它。
    private var isPosed = false
    var isFlying: Bool { flight != nil }
    /// 飞完停在哪；没在飞就是现在。
    var destination: CameraPose { flight?.to ?? pose }
    var isPainting: Bool { before != nil }

    var rules: CameraRules {
        get { hand.rules }
        set { hand.rules = newValue }
    }

    /// 现在是不是离全景正面很远，要不要亮出「回家」按钮。
    var isAway: Bool {
        let home = rules.home
        let x = pose.target.x - home.target.x, z = pose.target.z - home.target.z
        return pose.distance < home.distance * 0.9 || abs(Geo.difference(home.yaw, pose.yaw)) > 0.35 || (x * x + z * z).squareRoot() > 0.6
    }

    init(rules: CameraRules) {
        hand = Hand(rules: rules)
        pose = rules.home
    }

    /// 直接设姿态（演示录像绕岛转时用）。
    mutating func set(_ p: CameraPose) {
        flight = nil
        before = nil
        let numbers = [p.target.x, p.target.y, p.target.z, p.distance, p.pitch, p.yaw]
        pose = numbers.allSatisfy(\.isFinite) ? p : rules.home
        hand.take(pose)
        isPosed = true
    }

    // MARK: 手势（规矩在 Hand.swift）

    /// 手指按下：正在飞就停下来，从现在的画面接着动。正在涂色时不动镜头，返回 false。
    @discardableResult
    mutating func grab(around: Surroundings) -> Bool {
        guard before == nil else { return false }
        if flight != nil || isPosed {
            let now = rules.tamed(pose, on: around.field)
            flight = nil
            isPosed = false
            hand.take(now)
        }
        hand.grab()
        return true
    }

    mutating func drag(dx: Float, dy: Float, dt: Float) {
        if hand.isHeld { hand.drag(dx: dx, dy: dy, dt: dt) }
    }

    /// 双指：放大 factor 倍，手指中点从 from 挪到 to，按着的东西高 level 米。
    mutating func pinch(by factor: Float, from: SIMD2<Float>?, to: SIMD2<Float>?, level: Float) {
        if hand.isHeld { hand.pinch(by: factor, from: from, to: to, level: level) }
    }

    /// 直接转一个角度：小岛上两根手指拧着转，还有演示录像。
    mutating func turn(by radians: Float) {
        if hand.isHeld { hand.turn(by: radians) }
    }

    /// still：停了一会儿才松手，不再滑。
    mutating func release(still: Bool = false) {
        if hand.isHeld { hand.release(still: still) }
    }

    // MARK: 飞过去

    /// 平滑地飞过去。终点在东西里面或被挡住时换个角度，路上有东西就从上面绕。slack 是目标自己有多大。
    mutating func fly(to wanted: CameraPose, duration: Float, slack: Float, around: Surroundings) {
        before = nil
        start(to: wanted, duration: duration, slack: slack, around: around)
    }

    private mutating func start(to wanted: CameraPose, duration: Float, slack: Float, around: Surroundings) {
        let rules = self.rules, field = around.field, from = pose
        var to = around.place(rules.tamed(wanted, on: field), slack: slack) { rules.tamed($0, on: field) }
        to.yaw = from.yaw + Geo.difference(from.yaw, to.yaw)
        isPosed = false
        guard duration > 0 else {
            flight = nil
            pose = to
            hand.take(to)
            return
        }
        flight = (from, to, around.arch(from: from, to: to), 0, duration)
    }

    /// 进画板：记住现在的镜头，再对准涂色视角。
    mutating func startPainting(_ view: CameraPose, duration: Float, slack: Float, around: Surroundings) {
        let now = before ?? flight?.to ?? pose
        start(to: view, duration: duration, slack: slack, around: around)
        before = now
    }

    /// 不画了：平滑回到进画板前的镜头。
    mutating func stopPainting(duration: Float, around: Surroundings) {
        guard let back = before else { return }
        fly(to: back, duration: duration, slack: 100, around: around)
    }

    // MARK: 每帧

    /// 每帧走一步，返回姿态有没有变。飞行中按路线走，否则由手里的姿态决定。
    /// still：正在唤醒仪式里，镜头对着它不动；但手指拿着时听手指的。
    mutating func step(dt: Float, still: Bool, around: Surroundings) -> Bool {
        if var f = flight {
            f.time = min(f.time + dt, f.duration)
            // 实在绕不开时从旁边让过去
            pose = around.escape(f.from.flying(to: f.to, arch: f.arch, f.time / f.duration))
            if f.time < f.duration {
                flight = f
            } else {
                flight = nil
                hand.take(pose)
            }
            return true
        }
        // 正在涂色、演示录像摆好的镜头、正在醒来：不动
        if before != nil || isPosed || (still && !hand.isHeld) { return false }
        let next = hand.step(dt: dt, around: around)
        guard next != pose else { return false }
        pose = next
        return true
    }
}
