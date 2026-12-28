import RealityKit
import simd

/// 去一处做一件事：跳上去（或者跳进水里），一直做，叫它回来就回到出发的地方。
/// 是一整步，中途散场也会先回到地上，不会把它留在水里、半空。
@MainActor
final class Outing {
    enum Phase { case out, doing, back, over }

    let act: Doing.Act
    /// 不抓住它：演到一半换世界，它的步骤里有这一段，互相抓着旧世界就放不掉了。
    unowned let actor: Actor
    private(set) var phase = Phase.out
    /// 叫它回来。
    var isCalled = false
    /// 刚开始时叫一次：把手上的东西给它。
    var onStart: () -> Void = {}
    /// 正在做了，可以问了。
    var isDoing: Bool { phase == .doing }

    /// 小鱼在自己的水里游：不用跳进去。
    private let isOwn: Bool
    /// 在哪里做；就在原地的是空的。
    let goal: SIMD3<Float>?
    private let loop: [Float]?
    private var base = SIMD3<Float>.zero, from = SIMD3<Float>.zero
    private var hasBase = false
    private var time: Float = 0
    private var ring: [SIMD3<Float>] = []
    private var puff: Float = 1
    /// 飞得多高、升多久。
    private static let high: Float = 1.15, rise: Float = 1.8

    init(_ spot: Doing.Spot, actor: Actor) {
        act = spot.act
        self.actor = actor
        let isOwn = spot.act == .swim && actor.medium == .water
        self.isOwn = isOwn
        let isUp = spot.act != .eat && spot.holds(actor.body)
        goal = isUp ? spot.at.map { at in
            // 游泳时身子一半在水里
            SIMD3(at[0], isOwn ? actor.home.y : at[1] - (spot.act == .swim ? actor.height * 0.4 : 0), at[2])
        } : nil
        loop = spot.loop
    }

    var step: Step { Step { [self] role, dt, _ in advance(role, dt) } }

    private func advance(_ role: Role, _ dt: Float) -> Bool {
        if !hasBase {
            hasBase = true
            base = actor.entity.position
            from = base
            onStart()
        }
        // 从头到尾都算「在外面」：这时散场会先走完这一步
        role.isLeaping = true
        role.isAway = true
        if isCalled || role.isMissing, phase == .out || phase == .doing { turnBack(role) }
        time += dt
        switch phase {
        case .out: goOut(role, dt)
        case .doing: carryOn(role, dt)
        case .back: goBack(role, dt)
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

    /// 从 from 跳到 to，到了返回 true。
    private func hop(to: SIMD3<Float>, dt: Float) -> Bool {
        let far = simd_distance(SIMD2(from.x, from.z), SIMD2(to.x, to.z)), lasts = max(0.35, 0.45 + far * 0.3), k = min(1, time / lasts)
        let flat = SIMD2<Float>(to.x, to.z)
        if far > 0.2, k < 0.8 { _ = actor.aim(at: flat, dt: dt) } else { actor.paddle() }
        var p = from + (to - from) * k
        if far > 0.2 || abs(to.y - from.y) > 0.3 { p.y += 4 * 0.45 * k * (1 - k) }
        actor.entity.position = p
        return k >= 1
    }

    private func goOut(_ role: Role, _ dt: Float) {
        if act == .fly {
            let k = min(1, time / Self.rise)
            float(share: k * k * (3 - 2 * k))
            if k >= 1 { enter(.doing) }
            return
        }
        guard let goal else { return enter(.doing) }
        guard isOwn || hop(to: goal, dt: dt) else { return }
        if act == .swim {
            role.stories.splash(at: actor.spot, big: isOwn ? 0.6 : 1.1)
            ring = Doing.ring(goal, loop ?? [0.3, 0.3], body: actor.body, start: actor.spot)
            role.memo.index = 0
        }
        enter(.doing)
    }

    private func carryOn(_ role: Role, _ dt: Float) {
        switch act {
        case .swim:
            if ring.isEmpty || actor.tread(ring, behind: nil, memo: &role.memo, dt: dt, among: []) { role.memo.index = 0 }
            puff -= dt
            if puff <= 0 {
                puff = 1.3
                role.stories.splash(at: actor.spot, big: 0.45)
            }
        case .sleep:
            actor.doze()
            puff -= dt
            if puff <= 0 {
                puff = 1.7
                role.stories.bubble(over: actor)
            }
        case .eat:
            actor.stand(dt: dt)
            actor.munch(0.5 + 0.5 * sin(time * 5), bite: 0.45, dt: dt)
        case .jump:
            actor.stand(dt: dt)
            // 跳两下歇一下
            let k = time / 0.6, beat = k.truncatingRemainder(dividingBy: 3), share = beat - beat.rounded(.down)
            actor.entity.position = base + SIMD3<Float>(0, beat < 2 ? 4 * max(0.35, actor.height * 0.45) * share * (1 - share) : 0, 0)
        case .fly:
            float(share: 1)
        case .run, .walk:
            actor.stand(dt: dt)
        }
    }

    private func float(share: Float) {
        actor.paddle()
        let t = phase == .doing ? time : 0
        actor.entity.position = base + SIMD3<Float>(sin(t * 0.8) * 0.22, Self.high * share + sin(t * 1.7) * 0.07, 0)
    }

    private func turnBack(_ role: Role) {
        if act == .eat { actor.letGo() }
        if act == .swim { role.stories.splash(at: actor.spot, big: 0.9) }
        enter(.back)
    }

    private func goBack(_ role: Role, _ dt: Float) {
        if act == .fly {
            let k = min(1, time / 1.4), e = k * k * (3 - 2 * k)
            actor.paddle()
            actor.entity.position = from + (base - from) * e
            if k >= 1 { enter(.over) }
            return
        }
        if hop(to: base, dt: dt) { enter(.over) }
    }
}
