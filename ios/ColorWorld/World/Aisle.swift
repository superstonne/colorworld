import Foundation
import simd

/// 台上正演着时让出来的一条道：镜头和要看的几处之间不站别的动物。
/// 挡着镜头的、占着别人要站的地方的，自己走到旁边去，别的站在原地看；上台的那几只听故事的，不归这里管。
@MainActor
final class Aisle {
    /// 隔几秒看一次有没有谁挡着。
    private static let every: Float = 0.4

    private unowned let world: World3D
    private var spots: [SIMD3<Float>] = []
    private var left: Float = 0
    var isOpen: Bool { !spots.isEmpty }

    init(world: World3D) { self.world = world }

    func open(_ spots: [SIMD3<Float>]) {
        guard !spots.isEmpty else { return }
        self.spots = spots
        left = 0
        world.isHushed = true
    }

    func close() {
        guard isOpen else { return }
        spots = []
        world.isHushed = false
    }

    func update(dt: Float) {
        guard isOpen else { return }
        left -= dt
        guard left <= 0 else { return }
        left = Self.every
        let eye = world.destination.eye, kept = spots
        let claims = world.actors.values.compactMap(\.claim)
        for actor in world.actors.values where actor.medium == .land && actor.claim == nil {
            let reach = actor.presence.reach, floor = actor.entity.position.y, top = floor + actor.height
            func isClear(_ at: SIMD2<Float>) -> Bool {
                !claims.contains { Geo.distance($0.at, at) < $0.reach + reach + Presence.gap } && !Self.blocks(at, reach: reach, top: top, eye: eye, spots: kept)
            }
            if !isClear(actor.spot) { actor.stepAside(where: isClear) }
        }
    }

    /// 这只现在挡不挡着这几处。
    func isBlocked(_ spots: [SIMD3<Float>], by actor: Actor) -> Bool {
        Self.blocks(actor.spot, reach: actor.presence.reach, top: actor.entity.position.y + actor.height, eye: world.destination.eye, spots: spots)
    }

    /// 要看的常常只给了四边几个角，中间也不能站人：补上正中间，和每个角到正中间的一半。
    nonisolated static func filled(_ spots: [SIMD3<Float>]) -> [SIMD3<Float>] {
        guard spots.count > 1 else { return spots }
        let middle = spots.reduce(SIMD3<Float>.zero, +) / Float(spots.count)
        return spots + [middle] + spots.map { ($0 + middle) / 2 }
    }

    /// 站在 at 的那只（转一圈扫到 reach，头顶高 top），挡不挡着从 eye 看过去的哪一处，或者就站在那一处上。
    nonisolated static func blocks(_ at: SIMD2<Float>, reach: Float, top: Float, eye: SIMD3<Float>, spots: [SIMD3<Float>]) -> Bool {
        spots.contains { spot in
            let from = SIMD2<Float>(spot.x, spot.z), way = SIMD2<Float>(eye.x, eye.z) - from
            let k = min(max(simd_dot(at - from, way) / max(simd_length_squared(way), 0.0001), 0), 1)
            guard simd_distance(at, from + way * k) < reach * 0.8 + 0.1 else { return false }
            return spot.y + (eye.y - spot.y) * k < top + 0.1
        }
    }
}

/// 等的时候说的。
@MainActor
enum Coming {
    static let me = Wish.Line(en: "I'm coming!", zh: "我来啦！", retold: "{}说：我来啦！", key: "say:coming")
    /// 谁来还是个秘密。
    static let secret = Wish.Line(en: "Let's see!", zh: "我们来看看！", retold: "我们来看看！", key: "say:see")
}

extension World3D {
    /// 她点了要玩的，这只能不能来：自己在演小故事、正听她招呼走过来、正在招手、正在开心的也请得动；在桥上、半空的不行。
    func canCome(_ id: String, flying: Bool = false) -> Bool {
        guard let actor = actors[id], actor.canDrop(flying: flying) else { return false }
        guard let script = actor.script else { return true }
        return !script.isAway && !script.isLeaping && (called === script || stories.roles.contains { $0 === script })
    }

    /// 这几只各要走几秒到 spot。过不去的、不在地上走的不在里面。
    func walks(_ ids: [String], to spot: SIMD2<Float>) -> [String: Float] {
        var all: [String: Float] = [:]
        for id in ids { all[id] = actors[id]?.seconds(to: spot) }
        return all
    }
}
