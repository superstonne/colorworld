import Foundation

// 镜头的规矩和状态。只有纯计算，不碰 RealityKit，单元测试直接测。
// 浏览器试玩版 playground/src/camera.js 是同一套 CameraRules，两边保持一致。

/// 镜头想去哪：拖动、缩放、旋转、凑近一个元素。所有结果都在正常范围里。
struct CameraRules {
    /// 世界平常的视角。
    let home: CameraPose
    /// 画面大小（点）和竖直视角的一半（弧度）。
    var width: Float = 1180
    var height: Float = 820
    let halfView: Float

    /// 最近能看清 0.2 米的青蛙，最远看得到整座岛。
    static let distances: ClosedRange<Float> = 0.8...26
    /// 俯角：最平约 8 度，最陡 75 度。不会朝天看，也不会正对头顶（那时画面的上下会翻）。
    static let pitches: ClosedRange<Float> = -1.309...(-0.14)
    /// 看着的地方：不离开岛，不在地下。
    static let reach: Float = 7
    static let heights: ClosedRange<Float> = 0.05...5.5
    /// 镜头离地面至少这么高。
    static let above: Float = 0.3

    var rig: ZoomRig { ZoomRig(farDistance: home.distance, farPitch: home.pitch, nearDistance: Self.distances.lowerBound) }

    /// 把任何姿态收进正常范围。
    func tamed(_ p: CameraPose, on field: CameraField?) -> CameraPose {
        guard p.target.x.isFinite, p.target.y.isFinite, p.target.z.isFinite, p.distance.isFinite, p.pitch.isFinite, p.yaw.isFinite else { return home }
        func ground(_ x: Float, _ z: Float) -> Float { field?.ground(x: x, z: z) ?? 0 }
        var q = p
        q.distance = min(max(p.distance, Self.distances.lowerBound), Self.distances.upperBound)
        q.pitch = min(max(p.pitch, Self.pitches.lowerBound), Self.pitches.upperBound)
        q.target.x = min(max(p.target.x, -Self.reach), Self.reach)
        q.target.z = min(max(p.target.z, -Self.reach), Self.reach)
        q.target.y = min(max(p.target.y, max(ground(q.target.x, q.target.z), Self.heights.lowerBound)), Self.heights.upperBound)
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
        return p.distance >= Self.distances.lowerBound - 0.001 && p.distance <= Self.distances.upperBound + 0.001
            && p.pitch >= Self.pitches.lowerBound - 0.003 && p.pitch <= Self.pitches.upperBound + 0.003
            && abs(p.target.x) <= Self.reach + slack && abs(p.target.z) <= Self.reach + slack
            && p.target.y >= Self.heights.lowerBound - slack && p.target.y <= Self.heights.upperBound + slack
            && e.y >= (field?.ground(x: e.x, z: e.z) ?? 0) + Self.above - slack
    }

    // MARK: 手势

    /// 单指拖动：地面跟着手指走，远看近看都一样。
    func panned(_ p: CameraPose, dx: Float, dy: Float) -> CameraPose {
        let k = 2 * tan(halfView) * p.distance / max(height, 1)
        let right = SIMD3<Float>(cos(p.yaw), 0, -sin(p.yaw)), forward = SIMD3<Float>(-sin(p.yaw), 0, -cos(p.yaw))
        // 镜头越平，手指上下动一点，地面上就差得越远；太平时封顶，免得一下飞出去
        var q = p.shifted(right * (-dx * k) + forward * (dy * k / max(sin(-p.pitch), 0.35)))
        q.target.x = min(max(q.target.x, -Self.reach), Self.reach)
        q.target.z = min(max(q.target.z, -Self.reach), Self.reach)
        return q
    }

    /// 双指缩放：手指按着的地方（高度 level 米）留在手指下面，越近镜头越低。
    func zoomed(_ p: CameraPose, by factor: Float, at finger: SIMD2<Float>?, level: Float, on field: CameraField?) -> CameraPose {
        let new = min(max(p.distance / factor, Self.distances.lowerBound), Self.distances.upperBound)
        guard new != p.distance else { return p }
        let before = finger.flatMap { point(under: $0, height: level, from: p) }
        var q = p
        // 近了盯着手指按着的东西的高度，远了回到平常的高度
        let far = rig.amount(new), wanted = max(level, 0.1) * (1 - far) + home.target.y * far
        q.target.y += (wanted - p.target.y) * min(1, abs(log(new / p.distance)) * 1.2)
        q.pitch = rig.pitch(from: p.pitch, distance: p.distance, to: new)
        q.distance = new
        q = tamed(q, on: field)
        if let finger, let before, let after = point(under: finger, height: level, from: q) {
            var shift = before - after
            shift.y = 0
            // 贴着地平线时算出来的点会很远，一步不挪太多
            let most = max(p.distance, 1) * 0.5, length = (shift * shift).sum().squareRoot()
            if length > most { shift *= most / length }
            q = q.shifted(shift)
        }
        return tamed(q, on: field)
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
    private func point(under finger: SIMD2<Float>, height y: Float, from p: CameraPose) -> SIMD3<Float>? {
        let from = p.eye, dir = ray(through: finger, from: p)
        guard abs(dir.y) > 0.02 else { return nil }
        let t = (y - from.y) / dir.y
        return t > 0 && t < 40 ? from + dir * t : nil
    }

    // MARK: 凑近一个元素

    /// 天空、远山、整片草地这些：太大或者在岛外面，凑近没有意义，用平常的视角看。
    func isWide(look: SIMD3<Float>, span: Float) -> Bool {
        span > 6 || abs(look.x) > Self.reach || abs(look.z) > Self.reach || look.y < 0 || look.y > Self.heights.upperBound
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

/// 镜头现在在哪、正往哪飞、进画板前在哪。
struct CameraDriver {
    private(set) var pose: CameraPose
    var rules: CameraRules
    private var flight: (from: CameraPose, to: CameraPose, arch: Float, time: Float, duration: Float)?
    /// 进画板前的姿态，不画了就回到这里。
    private var before: CameraPose?
    var isFlying: Bool { flight != nil }
    var isPainting: Bool { before != nil }

    init(rules: CameraRules) {
        self.rules = rules
        pose = rules.home
    }

    /// 直接设姿态（演示录像绕岛转时用）。
    mutating func set(_ p: CameraPose) {
        flight = nil
        before = nil
        let numbers = [p.target.x, p.target.y, p.target.z, p.distance, p.pitch, p.yaw]
        pose = numbers.allSatisfy(\.isFinite) ? p : rules.home
    }

    mutating func pan(dx: Float, dy: Float, around: Surroundings) {
        go(to: rules.panned(pose, dx: dx, dy: dy), around)
    }

    mutating func turn(by radians: Float, around: Surroundings) {
        var p = pose
        p.yaw -= radians
        go(to: p, around)
    }

    mutating func zoom(by factor: Float, at finger: SIMD2<Float>?, level: Float, around: Surroundings) {
        guard factor > 0, factor.isFinite else { return }
        go(to: rules.zoomed(pose, by: factor, at: finger, level: level, on: around.field), around)
    }

    /// 手指动了：按碰撞走过去，不钻进东西里，也不出正常范围。
    private mutating func go(to wanted: CameraPose, _ around: Surroundings) {
        // 正在看涂色视角时手指碰到，或者不知怎么跑到了范围外面：先平滑回来，不从那里开始动
        guard rules.isNormal(pose, on: around.field) else {
            if flight == nil { fly(to: pose, duration: 0.4, slack: 100, around: around) }
            return
        }
        flight = nil
        let walked = around.travel(from: pose, to: rules.tamed(wanted, on: around.field))
        let next = rules.tamed(walked, on: around.field)
        if around.room(next.eye) >= min(0, around.room(pose.eye)) - 0.02 { pose = next }
    }

    /// 平滑地飞过去。终点在东西里面或被挡住时换个角度，路上有东西就从上面绕。slack 是目标自己有多大。
    mutating func fly(to wanted: CameraPose, duration: Float, slack: Float, around: Surroundings) {
        before = nil
        start(to: wanted, duration: duration, slack: slack, around: around)
    }

    private mutating func start(to wanted: CameraPose, duration: Float, slack: Float, around: Surroundings) {
        let rules = self.rules, field = around.field, from = pose
        var to = around.place(rules.tamed(wanted, on: field), slack: slack) { rules.tamed($0, on: field) }
        to.yaw = from.yaw + Geo.difference(from.yaw, to.yaw)
        guard duration > 0 else {
            flight = nil
            pose = to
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

    /// 每帧走一步，返回姿态有没有变。still：唤醒仪式里，不给动物让路。
    mutating func step(dt: Float, still: Bool, around: Surroundings) -> Bool {
        if var f = flight {
            f.time = min(f.time + dt, f.duration)
            // 实在绕不开时从旁边让过去
            pose = around.escape(f.from.flying(to: f.to, arch: f.arch, f.time / f.duration))
            flight = f.time < f.duration ? f : nil
            return true
        }
        if before == nil, !rules.isNormal(pose, on: around.field) {
            fly(to: pose, duration: 0.4, slack: 100, around: around)
            return false
        }
        // 动物走到镜头上时慢慢让开
        guard !still, around.field != nil else { return false }
        let eye = pose.eye, room = around.room(eye)
        guard room < -0.005 else { return false }
        pose = pose.shifted(around.outward(eye) * min(-room, 1.5 * dt))
        return true
    }
}
