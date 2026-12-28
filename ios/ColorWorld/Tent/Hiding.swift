import RealityKit
import simd

/// 钻进帐篷、从门帘里露出一点、再跳出来。是一整步，中途散场也会先跳出来，不会把它留在帐篷里。
@MainActor
final class Hiding {
    enum Phase { case into, inside, out, over }

    /// 不抓住它：演到一半换世界，它的步骤里有这一段，互相抓着旧世界就放不掉了。
    unowned let actor: Actor
    private(set) var phase = Phase.into
    /// 露出几成，慢慢探出来。
    var share: Float = 0
    /// 叫它出来。
    var isCalled = false
    private let tent: Tent
    /// 跳出来落在哪：几只一起出来时错开一点。
    private let landing: SIMD2<Float>
    private let small: Float
    /// 身子偏的那一边，脸朝外时要往哪挪，才正对着门。
    private let shift: SIMD3<Float>
    /// 身子偏得多的（小蛇），先在门口对正、缩小，再进去；用几秒。别的边走边缩。
    private let ready: Float
    private var base = SIMD3<Float>.zero, from = SIMD3<Float>.zero, rest = SIMD3<Float>.one
    private var hasBase = false
    private var now: Float = 0, time: Float = 0

    init(_ tent: Tent, actor: Actor, place: Int) {
        self.tent = tent
        self.actor = actor
        small = tent.shrink(tall: actor.height, wide: actor.wide * 0.6)
        let out = tent.out
        shift = simd_cross(out, SIMD3<Float>(0, 1, 0)) * -actor.aside * small
        ready = abs(actor.aside) > 0.05 ? 0.35 : 0
        let sides: [Float] = [0, 0.35, -0.35]
        landing = SIMD2<Float>(tent.front[0], tent.front[1]) + SIMD2<Float>(out.z, -out.x) * sides[place % 3]
    }

    var step: Step { Step { [self] role, dt, _ in advance(role, dt) } }

    private func advance(_ role: Role, _ dt: Float) -> Bool {
        if !hasBase {
            hasBase = true
            base = actor.entity.position
            from = base
            rest = actor.entity.scale
        }
        role.isLeaping = true
        role.isAway = true
        if isCalled || role.isMissing, phase == .into || phase == .inside {
            enter(.out)
            role.stories.greet(actor)
        }
        time += dt
        switch phase {
        case .into:
            let k = min(1, max(0, time - ready) / 0.8), set = ready > 0 ? min(1, time / ready) : k, goal = tent.spot(share: 0, long: actor.size * small)
            actor.paddle()
            move(to: goal, k: k, high: 0.18)
            // 脸朝里，左右和朝外时是反的；到门口以前就对正
            actor.entity.position -= shift * min(1, set * 2.5)
            // 走到门口再变小，看起来是钻进去的
            actor.entity.scale = rest * (1 + (small - 1) * Ease.smooth(set))
            if k >= 1 {
                // 在里面转过身来，脸朝外
                actor.turnNow(to: actor.entity.position + tent.out)
                enter(.inside)
            }
        case .inside:
            actor.stand(dt: dt)
            now += (share - now) * min(1, dt * 3)
            // 露着的时候轻轻晃，看得出是活的
            let sway = now > 0.02 ? sin(time * 2.4) * 0.025 : 0
            actor.entity.position = tent.spot(share: now < 0.005 ? 0 : now + sway, long: actor.size * small) + shift
        case .out:
            let k = min(1, time / 0.7)
            actor.paddle()
            move(to: SIMD3(landing.x, base.y, landing.y), k: k, high: 0.4)
            actor.entity.scale = rest * (small + (1 - small) * Ease.smooth(ready > 0 ? max(0, k - 0.6) / 0.4 : min(1, k * 1.4)))
            if k >= 1 {
                actor.entity.scale = rest
                phase = .over
            }
        case .over: break
        }
        guard phase == .over else { return false }
        role.isLeaping = false
        role.isAway = false
        return true
    }

    private func enter(_ next: Phase) {
        phase = next
        time = 0
        from = actor.entity.position
    }

    private func move(to: SIMD3<Float>, k: Float, high: Float) {
        var p = from + (to - from) * k
        p.y += 4 * high * k * (1 - k)
        actor.entity.position = p
    }
}
