import Foundation

// 手里拿着的是一整个小世界：手势只改「怎么拿着它」，镜头由它算出来。
//   单指：看全景时转世界，凑近后变成挪着看，中间平滑过渡；手指下的东西总是跟着手指走。
//   双指：只放大缩小。越往外缩，世界越回到画面中间，缩到头一定是完整的一座岛。
//   松手：转动慢慢停下，俯角自己摆正，拉过头的弹回来。
//   树和房子挡住镜头时，镜头自己抬高，不卡住手指。
// 只有纯计算，不碰 RealityKit。浏览器试玩版 playground/src/hand.js 是同一套，数字在 rules.js 的 hand，两边保持一致。

struct Hand {
    // 距离都用「现在的距离 ÷ 全景的距离」来说
    /// 比 0.8 远：拖动是转；比 0.45 近：拖动是挪；中间慢慢过渡。
    static let wholeRange: ClosedRange<Float> = 0.45...0.8
    /// 从 0.5 往外缩，世界慢慢回到画面正中。
    static let centreRange: ClosedRange<Float> = 0.5...1
    /// 凑近时最远能看到离岛中心几米的地方。
    static let farthest: Float = 6
    /// 手指划过整个屏幕宽，世界转多少弧度。
    static let turnRate: Float = 3
    /// 手指划过整个屏幕高，俯角变多少；最多偏多少。
    static let tiltRate: Float = 1.1
    static let tiltMost: Float = 0.45
    /// 松手后滑多久、最快多快。
    static let memory: Float = 0.06
    static let friction: Float = 3.4
    static let spinMost: Float = 3.5
    static let slideMost: Float = 1.6
    /// 俯角摆正、缩过头弹回来有多快。
    static let upright: Float = 4
    static let spring: Float = 9
    /// 往外缩时，世界回到正中有多快。
    static let gatherRate: Float = 5
    /// 最多缩过头多少。
    static let overshoot: Float = 0.12
    /// 被挡住时抬高、退后，抬得快、落得慢；每秒最多抬多少；提前看几秒。
    static let slack: Float = 0.6
    static let backs: [Float] = [1, 1.35, 1.8, 2.4]
    static let rise: Float = 12
    static let fall: Float = 2.2
    static let pushRate: Float = 16
    static let touch: Float = 0.1
    static let quick: Float = 2.2
    static let ahead: [Float] = [0, 0.15, 0.3, 0.45]

    var rules: CameraRules
    /// 看着哪里、多远、水平角；俯角比这个距离平常的俯角偏了多少。
    private(set) var focus: SIMD3<Float>
    private(set) var distance: Float
    private(set) var yaw: Float
    private(set) var tilt: Float
    /// 为了不被挡住，现在抬高了多少、退后了多少倍、往旁边让了多少。
    private(set) var lift: Float = 0
    private(set) var back: Float = 1
    private(set) var push = SIMD3<Float>.zero
    /// 松手后还在转、还在滑的速度（每秒）。slide 是地面上的 x、z。
    private(set) var spin: Float = 0
    private(set) var slide = SIMD2<Float>.zero
    /// 手指正拿着。
    private(set) var isHeld = false
    /// 已经停稳了。
    private(set) var isResting = true

    private var home: CameraPose { rules.home }

    init(rules: CameraRules) {
        let p = rules.home
        self.rules = rules
        focus = p.target
        distance = p.distance
        yaw = p.yaw
        tilt = 0
        take(p)
    }

    /// 从一个镜头姿态接手（飞行结束、手指打断飞行时），画面不跳。
    mutating func take(_ p: CameraPose) {
        focus = p.target
        focus.y += rules.sink(at: p.distance)
        distance = p.distance
        yaw = p.yaw
        tilt = p.pitch - rules.rig.pitch(at: p.distance)
        lift = 0
        back = 1
        push = .zero
        spin = 0
        slide = .zero
        isHeld = false
        isResting = true
    }

    /// 看着全景的程度：1 是全景（拖动 = 转），0 是凑近了（拖动 = 挪）。
    var whole: Float { Self.smooth(distance / home.distance, Self.wholeRange) }
    /// 看着的地方能离岛中心多远：缩到全景时是 0。
    var reach: Float { rules.scope.roam * (1 - Self.smooth(distance / home.distance, Self.centreRange)) }

    /// 不管障碍物时镜头该在哪。
    var wish: CameraPose {
        let pitch = Self.clamp(rules.rig.pitch(at: distance) + tilt, CameraRules.pitches.lowerBound, CameraRules.pitches.upperBound)
        return CameraPose(target: focus - SIMD3<Float>(0, rules.sink(at: distance), 0), distance: distance, pitch: pitch, yaw: yaw)
    }

    // MARK: 手势

    mutating func grab() {
        isHeld = true
        isResting = false
        spin = 0
        slide = .zero
    }

    /// 单指拖了 dx、dy 点，用了 dt 秒。
    mutating func drag(dx: Float, dy: Float, dt: Float) {
        guard dx.isFinite, dy.isFinite, dt.isFinite else { return }
        let w = whole
        let turn: Float = -dx * w * Self.turnRate / max(rules.width, 1)
        yaw += turn
        // 往下拉像把世界朝自己这边翻：从更高处看
        // 已经偏得更多时（刚从正上方的画板出来）不猛拉回来，只是不让它更偏
        let most = max(Self.tiltMost, abs(tilt))
        let lean: Float = dy * w * Self.tiltRate / max(rules.height, 1)
        tilt = Self.clamp(tilt - lean, -most, most)
        let step = rules.metres(wish, dx: dx * (1 - w), dy: dy * (1 - w))
        move(step)
        let k = min(1, dt / Self.memory), t: Float = max(dt, 1.0 / 240)
        spin += (turn / t - spin) * k
        slide += (step / t - slide) * k
    }

    /// 直接转一个角度：小岛上两根手指拧着转，还有演示录像。
    mutating func turn(by radians: Float) {
        guard radians.isFinite else { return }
        yaw += radians
    }

    /// 看着的地方在地面上挪 x、z 米。
    private mutating func move(_ by: SIMD2<Float>) {
        let c = SIMD2<Float>(home.target.x, home.target.z)
        var a = SIMD2<Float>(focus.x, focus.z) - c
        // 已经在圈外（刚从画板出来、正在往外缩）时不猛拉回来，只是不让它更远；step 里慢慢回到圈里
        let r = max(reach, Self.length(a))
        a += by
        let n = Self.length(a)
        if n > r { a *= r / n }
        focus.x = c.x + a.x
        focus.z = c.y + a.y
    }

    /// 双指：放大 factor 倍；手指中点从 from 挪到 to；按着的东西高 level 米。不给手指的位置就对着画面中间。
    mutating func pinch(by factor: Float, from: SIMD2<Float>?, to: SIMD2<Float>?, level: Float) {
        guard factor > 0, factor.isFinite else { return }
        let old = wish, far = home.distance, limit = far * (1 + Self.overshoot)
        var before: SIMD3<Float>?
        if let from { before = rules.point(under: from, height: level, from: old) }
        var d = distance / factor
        // 缩过头以后越拉越紧
        if d > far, min(d, limit) > distance { d = distance + (d - distance) * 0.35 }
        distance = Self.clamp(d, CameraRules.distances.lowerBound, limit)
        // 近了看着按住的东西那么高，远了看着整座岛的中间
        let t = 1 - Self.smooth(distance / far, Self.centreRange)
        let height: Float = home.target.y * (1 - t) + Self.clamp(level, 0.1, 5) * t
        focus.y += (height - focus.y) * min(1, abs(log(factor)) * 1.2)
        var step = SIMD2<Float>.zero
        if let before, let to, let after = rules.point(under: to, height: level, from: wish) {
            step = SIMD2<Float>(before.x - after.x, before.z - after.z)
        }
        let n = Self.length(step), most = distance * 0.35
        if n > most { step *= most / n }
        move(step)
    }

    /// 松手。still：停了一会儿才松，不再滑。
    mutating func release(still: Bool = false) {
        isHeld = false
        if still {
            spin = 0
            slide = .zero
        }
        spin = Self.clamp(spin, -Self.spinMost, Self.spinMost)
        let n = Self.length(slide), most = distance * Self.slideMost
        if n > most { slide *= most / n }
    }

    // MARK: 每帧

    /// 走一步，返回镜头姿态。
    mutating func step(dt: Float, around: Surroundings) -> CameraPose {
        if !isResting { gather(dt) }
        if !isHeld, !isResting {
            yaw += spin * dt
            move(slide * dt)
            let fade = exp(-dt * Self.friction)
            spin *= fade
            slide *= fade
            tilt *= exp(-dt * Self.upright)
            let far = home.distance
            if distance > far { distance = far + (distance - far) * exp(-dt * Self.spring) }
            let stopped = abs(spin) < 0.004 && Self.length(slide) < 0.004
            let settled = abs(tilt) < 0.002 && distance < far * 1.0005
            if stopped, settled, offCentre < reach + 0.005 { isResting = true }
        }
        return clear(dt, around)
    }

    /// 看着的地方离岛中心多远（只算水平）。
    private var offCentre: Float { Self.length(SIMD2<Float>(focus.x - home.target.x, focus.z - home.target.z)) }

    /// 看着的地方超出范围时，慢慢回到圈里：缩到全景时就是回到正中。
    private mutating func gather(_ dt: Float) {
        let c = home.target, n = offCentre, r = reach, ease = exp(-dt * Self.gatherRate)
        if n > r {
            let k = (r + (n - r) * ease) / n
            focus.x = c.x + (focus.x - c.x) * k
            focus.z = c.z + (focus.z - c.z) * k
        }
        focus.y += (c.y - focus.y) * whole * (1 - ease)
    }

    /// 树、房子、动物挡着时，从上面看过去；让开以后慢慢落回来。提前看一小会儿后会到哪，不等撞上才抬。
    private mutating func clear(_ dt: Float, _ around: Surroundings) -> CameraPose {
        let now = wish
        var wantedLift: Float = 0, wantedBack: Float = 1
        for t in Self.ahead {
            let need = over(around, t > 0 ? after(t) : now)
            wantedLift = max(wantedLift, need.lift)
            wantedBack = max(wantedBack, need.back)
        }
        lift = Self.eased(lift, to: wantedLift, dt)
        back = Self.eased(back, to: wantedBack, dt)
        // 还是贴得太近时往旁边让，让的过程也是平滑的
        let p = put(now, lift: lift, back: back, around)
        let aside: SIMD3<Float> = around.escape(p).target - p.target
        push += (aside - push) * (1 - exp(-dt * Self.pushRate))
        // 看着的地方不到地下
        let lowest = rules.bottom - p.target.y
        push.y = max(push.y, lowest)
        // 离表面只剩一点点了：不等平滑，直接顶住，绝不钻进去
        var r = p.shifted(push)
        for _ in 0..<40 {
            let e = r.eye, room = around.room(e)
            if room >= -Self.touch { break }
            var out = around.outward(e)
            // 已经贴着地面、再往下没地方了：改成往旁边让
            if out.y < 0, push.y <= lowest + 0.001 {
                let n = (out.x * out.x + out.z * out.z).squareRoot()
                out = n > 0.05 ? SIMD3<Float>(out.x / n, 0, out.z / n) : SIMD3<Float>(sin(p.yaw), 0, cos(p.yaw))
            }
            push += out * min(0.1, 0.002 - Self.touch - room)
            push.y = max(push.y, lowest)
            r = p.shifted(push)
        }
        return r
    }

    /// 抬高俯角、退后以后的姿态，收进正常范围。
    private func put(_ p: CameraPose, lift: Float, back: Float, _ around: Surroundings) -> CameraPose {
        var q = p
        q.distance = p.distance * back
        q.pitch = max(p.pitch - lift, CameraRules.pitches.lowerBound)
        return rules.tamed(q, on: around.field)
    }

    /// 照现在的速度，t 秒后手里的姿态。
    private func after(_ t: Float) -> CameraPose {
        var later = self
        later.move(slide * t)
        later.yaw += spin * t
        return later.wish
    }

    /// 从这个姿态最少抬高多少、退后多少倍，镜头才在空处又看得见。
    private func over(_ around: Surroundings, _ wish: CameraPose) -> (lift: Float, back: Float) {
        // 看全景时不用避让：转到背面有房子挡着中间很正常，抬来抬去反而晃
        var inside = whole > 0.3
        if !inside, let field = around.field { inside = field.distance(wish.target) < 0.05 }
        // 先找又空又看得见的；没有就只要在空处
        let demands: [Bool] = inside ? [false] : [true, false]
        for mustSee in demands {
            for back in Self.backs {
                for i in 0...15 {
                    let lift = Float(i) * 0.08
                    let p = put(wish, lift: lift, back: back, around), e = p.eye
                    guard around.room(e) >= 0 else { continue }
                    if !mustSee || around.sees(from: e, p.target, slack: Self.slack) { return (lift, back) }
                }
            }
        }
        return (1.2, Self.backs[Self.backs.count - 1])
    }

    // MARK: 小算式

    /// 抬得快、落得慢，每秒不超过 quick。
    private static func eased(_ x: Float, to: Float, _ dt: Float) -> Float {
        let step = (to - x) * (1 - exp(-dt * (to > x ? rise : fall)))
        return x + clamp(step, -quick * dt, quick * dt)
    }

    private static func clamp(_ x: Float, _ low: Float, _ high: Float) -> Float { min(max(x, low), high) }

    private static func smooth(_ x: Float, _ range: ClosedRange<Float>) -> Float {
        let t = clamp((x - range.lowerBound) / (range.upperBound - range.lowerBound), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private static func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }
}

/// 屏幕上有几根手指、在做什么：点一下、按住 1 秒、单指拖、双指放大缩小。
/// 只管把手指的位置变成动作，不碰 UIKit；对应 playground/src/main.js 的 input()。
struct Fingers {
    enum Action: Equatable {
        /// 拿起世界：正在滑、正在飞的都停下。
        case grab
        case drag(dx: Float, dy: Float, dt: Float)
        case pinch(factor: Float, from: SIMD2<Float>, to: SIMD2<Float>)
        /// 两根手指拧了多少弧度，顺时针是正的。twists 开着才有。
        case twist(Float)
        case release(still: Bool)
        case tap(SIMD2<Float>)
        case longPress(SIMD2<Float>)
        // 下面四种只有 builds 开着才有（我的小岛）
        /// 第一根手指刚按下。
        case press(SIMD2<Float>)
        /// 单指挪到了这里，跟在 grab、drag 后面。
        case slide(SIMD2<Float>)
        /// 单指挪过以后抬起来了。
        case drop
        /// 来了第二根手指，或者被系统收走了：刚才按着的不算。
        case cancel
    }

    /// 一根手指：id 认出是哪一根，at 是在画面上的位置（点）。
    struct Finger {
        let id: AnyHashable
        var at: SIMD2<Float>
    }

    private enum Phase {
        case idle
        /// 按下了，还不知道是点、是按住还是拖。
        case pressed(from: SIMD2<Float>)
        case dragging
        /// 双指；先抬起一根时也停在这里，剩下那根不会把世界带歪。
        case pinching
        /// 长按已经算过了，等手指抬起来。
        case done
    }

    /// 手指挪动不到这么多点还算「点一下」，孩子的手指会抖。
    static let slop: Float = 12
    /// 按住多少秒算长按。
    static let holdSeconds: Double = 1
    /// 小岛上按住多久算把东西拿起来。
    static let liftSeconds: Double = 0.4
    /// 停了这么多秒才松手，就不再滑。
    static let pause: Double = 0.08

    /// 两根手指能不能拧着转。平常的世界双指只放大缩小。
    var twists = false
    /// 单指是在搭东西：按下、挪动、抬起都要知道。长按以后还能接着挪。
    var builds = false
    private var phase = Phase.idle
    /// 按着的手指，按先后排，最多两根。
    private var down: [Finger] = []
    private var pair: (mid: SIMD2<Float>, apart: Float, angle: Float)?
    private var last: Double = 0

    init() {}

    /// 还在等是不是长按。
    var isPressed: Bool {
        if case .pressed = phase { return true }
        return false
    }

    mutating func begin(_ finger: Finger, time: Double) -> [Action] {
        // 第三根手指、手掌不管
        guard down.count < 2, !down.contains(where: { $0.id == finger.id }) else { return [] }
        down.append(finger)
        last = time
        if down.count == 1 {
            phase = .pressed(from: finger.at)
            pair = nil
            return builds ? [.press(finger.at)] : []
        }
        if case .done = phase { return [] }
        phase = .pinching
        pair = measure()
        return builds ? [.cancel, .grab] : [.grab]
    }

    /// 一次可以有两根手指一起动。
    mutating func move(_ moved: [Finger], time: Double) -> [Action] {
        guard let old = down.first?.at else { return [] }
        var changed = false
        for finger in moved {
            guard let i = down.firstIndex(where: { $0.id == finger.id }) else { continue }
            down[i].at = finger.at
            changed = true
        }
        guard changed else { return [] }
        let now = down[0].at
        switch phase {
        case .idle, .done:
            return []
        case .pinching:
            guard let before = pair, let after = measure() else { return [] }
            pair = after
            let pinch = Action.pinch(factor: after.apart / before.apart, from: before.mid, to: after.mid)
            // 两根手指贴得很近时角度乱跳，不算
            guard twists, min(before.apart, after.apart) > 40 else { return [pinch] }
            return [pinch, .twist(Geo.difference(before.angle, after.angle))]
        case .pressed(let from):
            guard Self.length(now - from) >= Self.slop else { return [] }
            // 从这里开始跟手，前面攒的 12 点不一下跳过去
            phase = .dragging
            last = time
            return builds ? [.grab, .slide(now)] : [.grab]
        case .dragging:
            let step = now - old, seconds = Float(max(0.001, time - last))
            last = time
            let drag = Action.drag(dx: step.x, dy: step.y, dt: seconds)
            return builds ? [drag, .slide(now)] : [drag]
        }
    }

    /// cancelled：系统把手指收走了（来电、手掌误触），不算点一下。
    mutating func end(_ finger: Finger, time: Double, cancelled: Bool = false) -> [Action] {
        guard let i = down.firstIndex(where: { $0.id == finger.id }) else { return [] }
        down.remove(at: i)
        guard down.isEmpty else { return [] }
        let was = phase
        phase = .idle
        pair = nil
        switch was {
        case .pressed:
            return cancelled ? (builds ? [.cancel] : []) : [.tap(finger.at)]
        case .dragging:
            let release = Action.release(still: time - last > Self.pause)
            return builds ? [release, cancelled ? .cancel : .drop] : [release]
        case .pinching:
            return [.release(still: true)]
        case .idle, .done:
            return []
        }
    }

    /// 按满 1 秒了：还没挪开、也没有第二根手指才算。
    mutating func hold() -> [Action] {
        guard case .pressed = phase, let at = down.first?.at else { return [] }
        if !builds { phase = .done }
        return [.longPress(at)]
    }

    /// 画面没了：手指全部放开。
    mutating func drop() -> [Action] {
        let was = phase
        phase = .idle
        pair = nil
        down = []
        switch was {
        case .dragging, .pinching: return builds ? [.release(still: true), .cancel] : [.release(still: true)]
        case .pressed: return builds ? [.cancel] : []
        case .idle, .done: return []
        }
    }

    /// 两根手指的中点和距离；只剩一根时是 nil。
    private func measure() -> (mid: SIMD2<Float>, apart: Float, angle: Float)? {
        guard down.count == 2 else { return nil }
        let a = down[0].at, b = down[1].at
        return ((a + b) / 2, max(Self.length(a - b), 1), atan2(b.y - a.y, b.x - a.x))
    }

    private static func length(_ v: SIMD2<Float>) -> Float { (v * v).sum().squareRoot() }
}
