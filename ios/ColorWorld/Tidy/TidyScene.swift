import RealityKit

/// 文具飞来飞去：从一处飞到另一处，收场时都回到原来的地方。飞去哪在 TidyPlay.swift。
@MainActor
final class TidyScene {
    @MainActor
    private final class Thing {
        let entity: Entity
        /// 原来的样子；原来底边正中在哪（世界里的米）。
        let rest: Transform, base: SIMD3<Float>
        var from: SIMD3<Float>, to: SIMD3<Float>, now: SIMD3<Float>
        var time: Float = 1, long: Float = 1, late: Float = 0
        init(_ entity: Entity, base: SIMD3<Float>) {
            self.entity = entity
            rest = entity.transform
            (self.base, from, to, now) = (base, base, base, base)
        }
    }

    private unowned let world: World3D
    private var things: [String: Thing] = [:]
    private var isGoingHome = false

    init(world: World3D) { self.world = world }

    /// 底边正中飞到 spot，过 late 秒再起飞。
    func fly(_ id: String, to spot: SIMD3<Float>, late: Float = 0) {
        guard let thing = things[id] ?? take(id) else { return }
        thing.from = thing.now
        thing.to = spot
        thing.time = 0
        thing.late = late
        thing.long = 0.7 + min(0.5, simd_distance(thing.from, spot) * 0.15)
    }

    private func take(_ id: String) -> Thing? {
        guard let entity = world.entities[id] else { return nil }
        let thing = Thing(entity, base: base(id))
        things[id] = thing
        return thing
    }

    /// 一样东西底边正中在哪。
    func base(_ id: String) -> SIMD3<Float> {
        let box = world.box(id)
        return box.center - SIMD3<Float>(0, box.extents.y / 2, 0)
    }

    /// 演完了：都飞回原来的地方。
    func goHome() {
        isGoingHome = true
        for (id, thing) in things { fly(id, to: thing.base) }
    }

    /// 马上放好，不慢慢飞：她可能正要去涂它。
    func restore() {
        for thing in things.values { thing.entity.transform = thing.rest }
        things = [:]
        isGoingHome = false
    }

    func update(dt: Float) {
        guard !things.isEmpty else { return }
        for thing in things.values where thing.time < 1 {
            if thing.late > 0 {
                thing.late -= dt
                continue
            }
            thing.time = min(1, thing.time + dt / thing.long)
            let k = thing.time, e = k * k * (3 - 2 * k)
            // 先抬高再落下，不从桌子里穿过去
            thing.now = thing.from + (thing.to - thing.from) * e + SIMD3<Float>(0, 4 * 0.9 * k * (1 - k), 0)
            let move = thing.now - thing.base
            thing.entity.position = thing.rest.translation + (thing.entity.parent?.convert(direction: move, from: nil) ?? move)
        }
        if isGoingHome, things.values.allSatisfy({ $0.time >= 1 }) { restore() }
    }
}
