import RealityKit
import simd

/// 坐上她画的东西绕一圈：跳上去，一颠一颠地走，走完跳下来。
/// 是一整步，中途散场也会先跳回地上，不会把它留在半空。
@MainActor
final class Riding {
    private enum Phase { case up, going, down, over }

    let toy: DrawnToy
    /// 坐着走完一圈、站回地上了。
    let isBack = TalkCue()
    /// 不抓住它，理由同 Outing。
    private unowned let actor: Actor
    private let eye: SIMD2<Float>
    private var phase = Phase.up
    private var time: Float = 0
    private var from: SIMD3<Float>?, base = SIMD3<Float>.zero, land = SIMD3<Float>.zero

    /// eye：镜头在哪，下来时站在看得见的这一边。
    init(_ toy: DrawnToy, actor: Actor, eye: SIMD2<Float>) {
        self.toy = toy
        self.actor = actor
        self.eye = eye
    }

    var step: Step { Step { [self] role, dt, _ in advance(role, dt) } }
    var isGoing: Bool { phase == .going }

    private func advance(_ role: Role, _ dt: Float) -> Bool {
        if from == nil {
            base = actor.entity.position
            from = base
        }
        // 从头到尾都算「在外面」：这时散场会先走完这一步
        role.isLeaping = true
        role.isAway = true
        if role.isMissing, phase == .up || phase == .going { comeDown() }
        time += dt
        switch phase {
        case .up:
            if hop(to: toy.saddle, heading: toy.yaw, dt) {
                phase = .going
                time = 0
            }
        case .going:
            let isOver = toy.roll(dt)
            actor.sit(on: toy.saddle, heading: toy.yaw, lean: toy.lean, dt: dt)
            if isOver { comeDown() }
        case .down:
            if hop(to: land, heading: Geo.heading(from: SIMD2(land.x, land.z), to: eye), dt) { phase = .over }
        case .over: break
        }
        guard phase == .over else { return false }
        role.isLeaping = false
        role.isAway = false
        isBack.isGiven = true
        return true
    }

    /// 下来站在哪：旁边走得到、朝着镜头的一处；找不到就回出发的地方。
    private func comeDown() {
        let here = toy.spot, away = eye - here, side = here + away / max(simd_length(away), 0.01) * (0.35 + actor.wide / 2)
        let foot = actor.footing(near: side, within: 0.8) ?? actor.footing(near: here, within: 2)
        land = foot.map { SIMD3($0.x, base.y, $0.y) } ?? base
        from = actor.entity.position
        toy.still()
        phase = .down
        time = 0
    }

    private func hop(to there: SIMD3<Float>, heading: Float, _ dt: Float) -> Bool {
        guard let from else { return true }
        let lasts: Float = 0.5, k = min(1, time / lasts), e = k * k * (3 - 2 * k)
        var p = from + (there - from) * e
        if k < 1 { p.y += sin(k * .pi) * 0.3 }
        actor.sit(on: p, heading: heading, lean: 0, dt: dt)
        return k >= 1
    }
}

/// 正在吃的一只：凑过去咬，嚼一嚼。
@MainActor
final class Eater {
    /// 站在哪；它在画面的左边（-1）还是右边（1）；从中间到嘴边多远；嘴有多高。
    let spot: SIMD2<Float>
    let side: Float, reach: Float, mouth: Float
    let id: String
    let isThere = TalkCue()
    /// 正凑过去；还要嚼几秒。
    var isBiting = false
    var chewing: Float = 0

    init(id: String, actor: Actor, spot: SIMD2<Float>, side: Float, from middle: SIMD2<Float>) {
        self.id = id
        self.spot = spot
        self.side = side
        reach = max(Geo.distance(spot, middle) - actor.reach * 0.85, 0.05)
        mouth = min(max(actor.height * 0.48, 0.25), 1)
    }

    var step: Step {
        Step { [self] role, dt, _ in
            role.actor.stand(dt: dt)
            chewing = max(0, chewing - dt)
            role.actor.munch(isBiting ? 1 : chewing > 0 ? 0.25 : 0, bite: chewing > 0 ? 0.3 : nil, dt: dt)
            return false
        }
    }
}

/// 站在一边看：眼睛跟着它走，从身边过时高兴地跳一下。
@MainActor
final class Watcher {
    private let toy: DrawnToy
    private var isTurning = true, hasCheered = false
    private var rest: Float = 0

    init(_ toy: DrawnToy) { self.toy = toy }

    var step: Step {
        Step { [self] role, dt, _ in
            if (toy.share ?? 0) > 0.05, !hasCheered, Geo.distance(role.actor.spot, toy.spot) < role.actor.reach + 1.1 {
                hasCheered = true
                role.actor.hopForJoy()
                return false
            }
            if isTurning {
                guard role.actor.faceSlowly(toy.spot, dt: dt) else { return false }
                isTurning = false
                rest = 0.8
            } else {
                role.actor.stand(dt: dt)
                rest -= dt
                if rest <= 0, (toy.share ?? 0) > 0 { isTurning = true }
            }
            return false
        }
    }
}
