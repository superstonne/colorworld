import RealityKit
import UIKit

/// 世界里的一件小东西：门口的惊喜、她种的花、她画出来的新朋友、地里长出来的菜。
/// 位置、大小都不直接改，只说要去哪、要变多大，每帧自己慢慢过去，所以不会突然冒出来或者不见。
@MainActor
class Thing {
    /// 从一处跳到另一处。
    private struct Leap {
        let from: SIMD3<Float>
        var to: SIMD3<Float>
        let high: Float, seconds: Float
        var time: Float = 0
    }

    private static let growTime: Float = 0.7, meltTime: Float = 0.45, hopTime: Float = 0.5, hopHigh: Float = 0.16
    /// 影子：脚下一小团淡淡的暗。
    private static let shade = Mood.light(UIColor(white: 0.1, alpha: 0.42))

    let id: String
    let holder = Entity()
    /// 只给说话时的动作用（Talk.swift），这里不碰它。
    let bob = Entity()
    /// 跳、晃、呼吸都在这一层。
    private let body = Entity()
    private(set) var toy: Entity
    /// 脚下的影子，和现在几成浓。
    private var foot: Entity?
    private var pale: Float = 1
    /// 做的时候还没有新画面，描边是后来补上的。
    private var isBare = false
    /// 刚换了样子，旧的颜色正在化成新的：过了几秒。
    private var melting: Float?
    /// 画出来最长的一边多长（米）。
    let size: Float
    private(set) var at: SIMD3<Float>

    /// 现在多大、从多大、要变多大。
    private var scale: Float, from: Float, wanted: Float
    private var grown: Float = 0
    private var leap: Leap?
    private var hops = 0
    private var hop: Float = 0
    /// 还要晃几秒；晃得多厉害。
    private var shaking: Float = 0, shook: Float = 0
    private var yaw: Float?
    /// 睡着几成。
    private var sleep: Float = 0
    var isAsleep = false
    private let phase: Float
    private(set) var isLeaving = false

    /// scale：一开始多大；0 是等会儿再长出来。
    init(id: String, toy: Entity, size: Float, at: SIMD3<Float>, scale: Float) {
        self.id = id
        self.toy = toy
        self.size = size
        self.at = at
        self.scale = scale
        from = scale
        wanted = scale
        grown = Self.growTime
        phase = Actor.trait(.tempo, of: id) * 40
        holder.name = "thing"
        body.addChild(toy)
        bob.addChild(body)
        holder.addChild(bob)
        if let shade = Self.shade {
            let e = ModelEntity(mesh: .generatePlane(width: size * 0.95, depth: size * 0.6), materials: [shade])
            e.name = "shadow_thing"
            e.position.y = 0.012
            holder.addChild(e)
            foot = e
        }
        holder.position = at
        holder.scale = SIMD3(repeating: max(scale, 0.001))
    }

    var center: SIMD3<Float> { holder.position + SIMD3<Float>(0, size * scale * 0.5, 0) }
    var isBusy: Bool { leap != nil || hops > 0 || shaking > 0 || grown < Self.growTime }
    var presence: Presence {
        Presence(id: id, at: SIMD2(at.x, at.z), reach: size * max(wanted, 0.3) * 0.38, low: at.y, high: at.y + size, isAir: false)
    }

    /// 手指点中了它。actor 是同时点到的动物：动物离手指更近就算动物的。
    func isTouched(at point: CGPoint, over actor: Actor?, in world: World3D) -> Bool {
        guard let p = world.screenPoint(center, in: world.viewSize),
              let top = world.screenPoint(center + SIMD3<Float>(0, size * 0.5, 0), in: world.viewSize) else { return false }
        let far = hypot(p.x - point.x, p.y - point.y)
        guard far < max(hypot(top.x - p.x, top.y - p.y), 40) else { return false }
        guard let actor, let q = world.screenPoint(actor.center, in: world.viewSize) else { return true }
        return far <= hypot(q.x - point.x, q.y - point.y)
    }

    // MARK: 要做什么

    func grow(to scale: Float) {
        guard wanted != scale else { return }
        from = self.scale
        wanted = scale
        grown = 0
    }

    func leave() {
        isLeaving = true
        grow(to: 0)
    }

    var isGone: Bool { isLeaving && grown >= Self.growTime }

    func hop(times: Int = 1) {
        guard !UIAccessibility.isReduceMotionEnabled, leap == nil else { return }
        hops = max(hops, times)
    }

    /// 晃一晃：里面有东西。
    func shake(_ seconds: Float) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        shaking = seconds
        shook = 0
    }

    /// 跳过去。远的跳得高、跳得久。
    func jump(to there: SIMD3<Float>) {
        let far = simd_distance(at, there)
        leap = Leap(from: holder.position, to: there, high: 0.5 + far * 0.18, seconds: 0.55 + far * 0.13)
        at = there
    }

    /// 放在会转的东西上，跟着它走。正往那儿跳的，落点也跟着改。
    func follow(_ there: SIMD3<Float>) {
        at = there
        if leap == nil { holder.position = there } else { leap?.to = there }
    }

    /// 正朝着哪边。
    var facing: Float { yaw ?? 0 }

    /// 换成她画好的样子。形状一样，只有颜色慢慢从旧的化成新的。
    func wear(_ new: Entity, in lush: Lush?) {
        let old = Lush.paper(of: toy)
        toy.removeFromParent()
        toy = new
        isBare = false
        body.addChild(new)
        dress(in: lush)
        guard lush != nil else { return }
        Lush.keepOld(new, paper: old)
        melting = 0
    }

    /// 用花园里小动物那样的画法和描边。新画面后来才打开的，描边现在补上，从没有慢慢长出来。
    func dress(in lush: Lush?) {
        guard let lush else { return }
        if toy.children.isEmpty {
            isBare = true
            Lush.outline(toy, width: size * 0.012)
        }
        lush.adoptFriend(toy, isBare: isBare)
    }

    /// 影子和小动物脚下的一样浓。
    func shade(_ much: Float) {
        guard much != pale else { return }
        pale = much
        foot?.components.set(OpacityComponent(opacity: much))
    }

    // MARK: 每帧

    func update(dt: Float, time: Float, eye: SIMD3<Float>) {
        let isGentle = UIAccessibility.isReduceMotionEnabled
        if grown < Self.growTime {
            grown = min(grown + dt, Self.growTime)
            let k = grown / Self.growTime
            scale = from + (wanted - from) * Ease.smooth(k)
            holder.scale = SIMD3(repeating: max(scale, 0.001))
        }
        if let was = melting {
            let time = was + dt, old = LushMix.old(time, of: Self.meltTime)
            melting = old > 0 ? time : nil
            Lush.blend(toy, old: old)
        }
        if var now = leap {
            now.time += dt
            let t = min(1, now.time / now.seconds), k = Ease.smooth(t)
            holder.position = now.from + (now.to - now.from) * k + SIMD3<Float>(0, isGentle ? 0 : 4 * now.high * k * (1 - k), 0)
            leap = t < 1 ? now : nil
            if t >= 1 { hop() }
        }
        let away = eye - holder.position, heading = atan2(away.x, away.z)
        // 一直把画好的那面给她看，转过来是慢慢的
        let old = yaw ?? heading, turned = old + Geo.difference(old, heading) * (isAsleep ? 0 : min(1, dt * 3))
        yaw = turned
        holder.orientation = simd_quatf(angle: turned, axis: [0, 1, 0])

        sleep += ((isAsleep ? 1 : 0) - sleep) * min(1, dt * 1.2)
        var up: Float = 0, press: Float = 0, lean: Float = 0
        if hops > 0 {
            hop += dt / Self.hopTime
            up = sin(min(hop, 1) * .pi) * Self.hopHigh * (0.6 + size * 0.5)
            press = hop > 0.8 ? sin((min(hop, 1) - 0.8) / 0.2 * .pi) * 0.08 : 0
            if hop >= 1 {
                hop = 0
                hops -= 1
            }
        }
        if shaking > 0 {
            shaking -= dt
            shook += dt
            lean = sin(shook * 17) * 0.16 * min(1, shook * 4) * min(1, max(shaking, 0) * 4)
        }
        if !isGentle {
            // 醒着轻轻地呼吸，睡着了慢而深，身子歪一点
            press += sin(time * (1.9 - 0.9 * sleep) + phase) * (0.012 + 0.018 * sleep)
            lean += sleep * 0.14
        }
        body.position.y = up
        body.scale = [1 + press * 0.6, 1 - press, 1 + press * 0.6]
        body.orientation = simd_quatf(angle: lean, axis: [0, 0, 1])
    }
}
