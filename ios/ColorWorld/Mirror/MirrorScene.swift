import RealityKit
import UIKit

/// 立在世界里的那面镜子。点到它、小动物绕开它都在这里；照镜子怎么玩在 MirrorPlay.swift。
@MainActor
final class MirrorScene {
    private unowned let world: World3D
    private let thing: Thing
    private weak var lush: Lush?
    private var time: Float = 0, nextHop: Float = 6
    let mirror: Mirror

    init?(world: World3D, mirror: Mirror) {
        guard let toy = GardenScene.toy(mirror.prop, id: "mirror", size: mirror.size, isLush: world.lush != nil) else { return nil }
        self.world = world
        self.mirror = mirror
        lush = world.lush
        let ground = world.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        let y = ground.isEmpty ? 0 : ground[ground.count / 2]
        thing = Thing(id: "mirror", toy: toy, size: mirror.size, at: SIMD3(mirror.at[0], y, mirror.at[1]), scale: 1)
        world.root.addChild(thing.holder)
        thing.dress(in: world.lush)
    }

    func clear() { thing.holder.removeFromParent() }
    func hop() { thing.hop() }

    var center: SIMD3<Float> { thing.center }
    var presence: Presence { thing.presence }

    /// 手指点中了镜子。actor 是同时点到的动物：它离手指更近就算它的。
    func isTouched(at point: CGPoint, over actor: Actor?) -> Bool {
        guard let p = world.screenPoint(thing.center, in: world.viewSize),
              let top = world.screenPoint(thing.center + SIMD3<Float>(0, thing.size * 0.5, 0), in: world.viewSize) else { return false }
        let far = hypot(p.x - point.x, p.y - point.y)
        guard far < max(hypot(top.x - p.x, top.y - p.y), 40) else { return false }
        guard let actor, let q = world.screenPoint(actor.center, in: world.viewSize) else { return true }
        return far <= hypot(q.x - point.x, q.y - point.y)
    }

    func update(dt: Float) {
        time += dt
        if world.lush !== lush {
            lush = world.lush
            thing.dress(in: lush)
        }
        thing.shade(world.lush?.footShade ?? 1)
        thing.update(dt: dt, time: time, eye: world.eye)
        if time > nextHop, !world.isHushed {
            nextHop = time + .random(in: 7...12)
            thing.hop()
        }
    }
}
