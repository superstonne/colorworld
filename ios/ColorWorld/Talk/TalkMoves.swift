import RealityKit
import simd

/// 听到口令以后怎么动。借小故事的办法一步步做（Role.swift），不改 Actor。
extension Command.Move {
    @MainActor
    func steps(for actor: Actor, in world: World3D, to goal: String? = nil) -> [Step] {
        switch self {
        case .hop: return [.hop(aloud: true)]
        // 坐下没有小动物会
        case .sit: return Command.Move.jump.steps(for: actor, in: world)
        case .go:
            guard let there = goal.flatMap({ Self.way(to: $0, for: actor, in: world) }) else { return Command.Move.jump.steps(for: actor, in: world) }
            return [.go(there), .face(nil), .hop(aloud: true)]
        case .jump: return [.bounce(3, high: max(0.35, actor.height * 0.55)), .hop(aloud: true)]
        case .spin: return [.whirl(2, seconds: 1.8), .hop(aloud: true)]
        case .dance: return [.sway(2.7), .whirl(1, seconds: 0.8), .hop(aloud: true)]
        case .swim:
            // 整个世界都是水的（dive），游一圈回来，不溅水花
            if actor.medium == .air { return Command.Move.fly.steps(for: actor, in: world) }
            return [.run { $0.stories.splash(at: $0.actor.spot, big: 0.8) }, .whirl(2, seconds: 3),
                    .run { $0.stories.splash(at: $0.actor.spot, big: 1) }, .hop(aloud: true)]
        case .sleep: return [.sleep { $0.memo.time > 4 }, .hop(aloud: true)]
        case .come:
            // 往孩子这边跑；飞着的、水里的做自己的那一下
            if actor.medium == .air { return Command.Move.fly.steps(for: actor, in: world) }
            let child = SIMD2(world.eye.x, world.eye.z), away = Geo.distance(actor.spot, child)
            let spots: [SIMD2<Float>] = actor.medium == .land ? actor.landings(right: world.right).map { SIMD2($0.x, $0.z) } : []
            guard let near = spots.min(by: { Geo.distance($0, child) < Geo.distance($1, child) }), Geo.distance(near, child) < away - 0.2 else { return Command.Move.jump.steps(for: actor, in: world) }
            return [.go(near), .face(nil), .hop(aloud: true)]
        case .run:
            // 跑过去再跑回来，一蹿一蹿的
            let here = actor.entity.position, back = SIMD2(here.x, here.z)
            guard let far = actor.landings(right: world.right).first else { return Command.Move.jump.steps(for: actor, in: world) }
            return [.run { $0.haste = Self.dash; $0.isRunning = true }, .go(SIMD2(far.x, far.z)), .go(back), .run { $0.isRunning = false }, .face(nil), .hop(aloud: true)]
        case .walk:
            // 慢慢走过去就停下，脚一直在地上
            guard let far = actor.landings(right: world.right).first else { return Command.Move.jump.steps(for: actor, in: world) }
            return [.run { $0.haste = Self.stroll }, .go(SIMD2(far.x, far.z)), .face(nil), .hop(aloud: true)]
        case .fly:
            // 从落脚的地方起飞，在旁边绕一个小圈，回到原处
            let (from, up, over) = Self.loop(actor, right: world.right)
            return [.fly { _ in up }, .fly { _ in over }, .fly { _ in from }, .run { $0.isAway = false }, .face(nil), .hop(aloud: true)]
        }
    }

    /// 走到世界里的一样东西旁边，站在哪。隔着河过不去、它不会走路就是 nil。
    @MainActor
    static func way(to id: String, for actor: Actor, in world: World3D) -> SIMD2<Float>? {
        guard world.entities[id] != nil else { return nil }
        let box = world.box(id)
        return actor.footing(near: SIMD2(box.center.x, box.center.z), half: SIMD2(box.extents.x, box.extents.z) / 2,
                             eye: SIMD2(world.eye.x, world.eye.z), within: 0.6)
    }

    /// 跑和走各快几倍。课上就是要分清 run 和 walk，差得少了看不出来。
    static let dash: Float = 2.8, stroll: Float = 1

    @MainActor
    private static func loop(_ actor: Actor, right: SIMD3<Float>) -> (from: SIMD3<Float>, up: SIMD3<Float>, over: SIMD3<Float>) {
        let from = actor.entity.position, side = right * 0.7
        return (from, from + side + SIMD3<Float>(0, 0.6, 0), from - side + SIMD3<Float>(0, 0.8, 0))
    }

    /// 做的时候会到哪几处，镜头要都收进画面。原地做的是空的。和 steps 在同一刻问，答案才一样。
    @MainActor
    func places(for actor: Actor, in world: World3D, to goal: String? = nil) -> [SIMD3<Float>] {
        switch self {
        case .go:
            let here = actor.entity.position
            return goal.flatMap { Self.way(to: $0, for: actor, in: world) }.map { [here, SIMD3($0.x, here.y, $0.y)] } ?? []
        case .run, .walk: return actor.landings(right: world.right).first.map { [actor.entity.position, $0] } ?? []
        case .fly:
            let (from, up, over) = Self.loop(actor, right: world.right)
            return [from, up, over]
        default: return []
        }
    }
}

extension Step {
    /// 等一个信号，一直等。
    static func cue(_ cue: TalkCue) -> Step { .until(always: true) { _ in cue.isGiven } }

    /// 原地跳几下，跳得高高的。
    static func bounce(_ times: Int, high: Float) -> Step {
        Step { role, dt, _ in
            let actor = role.actor, from = role.memo.from ?? actor.entity.position, k = role.memo.time / 0.6
            role.memo.from = from
            // 半路收场：落完这一下再走，不在半空中断掉
            if role.isMissing || role.memo.isCut, role.memo.index == 0 { role.memo.index = max(1, Int(k.rounded(.up))) }
            role.isLeaping = k < Float(role.memo.index > 0 ? min(role.memo.index, times) : times)
            actor.stand(dt: dt)
            let share = k - k.rounded(.down)
            actor.entity.position = from + SIMD3<Float>(0, role.isLeaping ? 4 * high * share * (1 - share) : 0, 0)
            return !role.isLeaping
        }
    }

    /// 原地转圈，两头慢中间快。
    static func whirl(_ turns: Float, seconds: Float) -> Step {
        Step { role, _, _ in
            let k = min(1, role.memo.time / seconds), share = Ease.smooth(k)
            role.isLeaping = k < 1
            role.actor.paddle()
            role.actor.entity.orientation = simd_quatf(angle: k < 1 ? share * turns * 2 * .pi : 0, axis: [0, 1, 0]) * role.actor.upright
            return k >= 1
        }
    }

    /// 左右摇着跳舞。身体朝 +X，所以绕 X 轴是左右摆。0.45 秒摆一下，seconds 要是它的整数倍，正好停在站直的时候。
    static func sway(_ seconds: Float) -> Step {
        Step { role, dt, _ in
            let actor = role.actor, t = role.memo.time, from = role.memo.from ?? actor.entity.position
            role.memo.from = from
            if role.isMissing || role.memo.isCut, role.memo.index == 0 { role.memo.index = max(1, Int((t / 0.45).rounded(.up))) }
            role.isLeaping = t < (role.memo.index > 0 ? min(Float(role.memo.index) * 0.45, seconds) : seconds)
            actor.stand(dt: dt)
            let beat = sin(t * 2 * .pi / 0.9)
            actor.entity.orientation = actor.upright * simd_quatf(angle: role.isLeaping ? beat * 0.24 : 0, axis: [1, 0, 0])
            actor.entity.position = from + SIMD3<Float>(0, role.isLeaping ? abs(beat) * actor.height * 0.12 : 0, 0)
            return !role.isLeaping
        }
    }
}

/// 「可以动了」的信号。
@MainActor
final class TalkCue { var isGiven = false }

extension Role {
    /// 放它走。跳在半空、转到一半的，做完这一下自己散场，不会突然跳回地上。
    func dismiss() {
        guard !isOver else { return }
        if isLeaping { giveUp() } else { leave() }
    }
}
