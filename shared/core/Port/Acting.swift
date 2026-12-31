import Foundation
import RealityKit

/// 口令动作（Talk/TalkMoves.swift）要问 3D 世界的几样。安卓没有 iPad 的 World3D，由 Life 装好交给它。
@MainActor
final class World3D {
    fileprivate(set) var eye = SIMD3<Float>.zero, right = SIMD3<Float>(1, 0, 0)
    let entities: [String: Entity]
    init(_ entities: [String: Entity]) { self.entities = entities }
    func box(_ id: String) -> BoundingBox { entities[id]?.ownBounds ?? .empty }
}

/// 小动物上台：看谁在做动作时一只一直做、别的站好；平时点到了做一下给她看。照着 iPad 的 World/PlayScene.swift。
@MainActor
final class Acting {
    private let actors: [String: Actor]
    private let world: World3D
    private let stories = Stories()
    private var roles: [Role] = []

    init(_ actors: [String: Actor]) {
        self.actors = actors
        world = World3D(actors.mapValues(\.entity))
    }

    /// 每帧告诉它孩子从哪边看。
    func look(from eye: SIMD3<Float>, at target: SIMD3<Float>) {
        world.eye = eye
        let way = SIMD3<Float>(target.x - eye.x, 0, target.z - eye.z)
        if simd_length(way) > 0.001 { world.right = simd_normalize(SIMD3(-way.z, 0, way.x)) }
        stories.child = SIMD2(eye.x, eye.z)
    }

    /// 手上没事、能来演的：元素 id → 怎么走动。
    var free: [String: String] { actors.filter { $0.value.canPlay() }.mapValues { $0.element.behavior ?? "walk" } }

    /// who 一直做 command，别的站好。有谁在地上忙着、请不来，它可能也在蹦，就先不演，返回 false。
    func begin(_ command: Command, by who: String, awake: Set<String>) -> Bool {
        let free = Set(self.free.keys)
        guard free.contains(who), actors.allSatisfy({ !awake.contains($0.key) || free.contains($0.key) || $0.value.medium == .air }) else { return false }
        for id in free.sorted() {
            let role = enter(actors[id]!, haste: 1)
            role.then(.face(nil))
            if id == who { for step in over(command.move, for: role.actor) { role.then(step) } } else { role.then(.until(always: true) { _ in false }) }
            roles.append(role)
        }
        return true
    }

    /// 请上台的。会飞会游、正在半空的没请。
    var cast: [String] { roles.map(\.actor.element.id) }

    /// 演完了，各自接着过日子。
    func end() {
        roles.forEach { $0.dismiss() }
        roles = []
    }

    /// 做一个动作给她看，做完自己走开。正忙着就返回 false。
    func show(_ command: Command, by id: String) -> Bool {
        guard let actor = actors[id], actor.canPlay() else { return false }
        let role = enter(actor, haste: 1.6)
        role.then(.face(nil))
        for step in command.move.steps(for: actor, in: world, to: command.to) { role.then(step) }
        shown = role
        return true
    }
    /// 角色不抓着动物，动物抓着角色；这里留一份好问它演完没有。
    private var shown: Role?

    private func enter(_ actor: Actor, haste: Float) -> Role {
        let role = Role(actor: actor, stories: stories, haste: haste)
        actor.enterStage(role)
        return role
    }

    /// 站在原地一遍遍地做，够她慢慢找。
    private func over(_ move: Command.Move, for actor: Actor) -> [Step] {
        let once: [Step]
        switch move {
        case .sleep: once = [.sleep { _ in false }]
        case .spin: once = [.whirl(2, seconds: 1.8), .wait(0.5, always: true)]
        case .dance: once = [.sway(2.7), .wait(0.4, always: true)]
        default: once = [.bounce(2, high: max(0.35, actor.height * 0.55)), .wait(0.6, always: true)]
        }
        return Array(repeating: once, count: 60).flatMap { $0 }
    }
}
