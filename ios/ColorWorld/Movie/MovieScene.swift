import RealityKit
import UIKit

/// 台上的三样：她的画鼓成立体的，冒出来、跳、飞、戴帽子、躲到上面下面。什么时候做什么在 MoviePlay.swift。
@MainActor
final class MovieScene {
    @MainActor
    private final class Item {
        let holder = Entity(), toy: Entity
        let height: Float
        var from = SIMD3<Float>.zero, to = SIMD3<Float>.zero, big: Float = 1
        /// 正在变大、正在挪、正在演，各过了几秒。
        var age: Float = 0, moved: Float = 1
        var act: Movie.Act?, acted: Float = 0
        init(_ toy: Entity, height: Float) {
            self.toy = toy
            self.height = height
            holder.addChild(toy)
        }
    }

    /// 主角最长的一边多大（米），别的多大；演一次几秒。
    private static let lead: Float = 1.25, other: Float = 0.7, long: Float = 1.8
    private unowned let world: World3D
    private let root = Entity()
    private var items: [Int: Item] = [:]

    init(world: World3D, at: SIMD3<Float>) {
        self.world = world
        root.name = "movie"
        root.position = at
        world.root.addChild(root)
    }

    func clear() {
        items.values.forEach { $0.holder.removeFromParent() }
        items = [:]
    }

    func leave() {
        clear()
        root.removeFromParent()
    }

    /// 第 k 样先准备好，不上台。picture 是她的画，sheet 是那张画纸。
    func prepare(_ k: Int, sheet: Sheet, picture: CGImage) -> Bool {
        let size = k == 0 ? Self.lead : Self.other, engine = PaperEngine(artID: "movie-\(k)", sheet: sheet, fills: [:])
        guard let toy = Toy.make(engine, size: size, wearing: picture, isLush: world.lush != nil) else { return false }
        items[k] = Item(toy, height: toy.visualBounds(relativeTo: nil).extents.y)
        return true
    }

    func run(_ move: Movie.Move) {
        switch move {
        case .enter(let k): show(k, in: root, at: k == 0 ? SIMD3(-0.35, 0, 0) : .zero)
        case .hold(let k): show(k, in: root, at: SIMD3(0.8, 0, 0.1))
        case .act(let k, let act):
            items[k]?.act = act
            items[k]?.acted = 0
        case .wear(let k):
            guard let hero = items[0], let one = items[k] else { return }
            // 帽子在头顶，衣服在身前
            show(k, in: hero.holder, at: SIMD3(0, max(hero.height - one.height * 0.35, 0), 0.02))
        case .look: break
        case .place(let k, let host, let isUnder):
            guard let base = items[host], let one = items[k] else { return }
            if isUnder { lift(base, by: one.height + 0.04) }
            // 主角戴着帽子的话，放在帽子上面
            var top = base.height
            if host == 0, let hat = items[1], hat.holder.parent === base.holder { top = max(top, hat.to.y + hat.height) }
            show(k, in: base.holder, at: SIMD3(0, isUnder ? -one.height - 0.02 : top - 0.03, 0))
        }
    }

    /// 衣服不是戴的：挪到身前，小一点。
    func wearInFront(_ k: Int) {
        guard let hero = items[0], let one = items[k] else { return }
        show(k, in: hero.holder, at: SIMD3(0, hero.height * 0.2, 0.22))
        one.big = min(1, hero.height * 0.42 / max(one.height, 0.01))
    }

    private func show(_ k: Int, in parent: Entity, at spot: SIMD3<Float>) {
        guard let one = items[k] else { return }
        one.from = spot
        one.to = spot
        one.age = 0
        one.holder.position = spot
        one.holder.scale = SIMD3(repeating: 0.001)
        parent.addChild(one.holder)
    }

    private func lift(_ one: Item, by high: Float) {
        one.from = one.holder.position
        one.to = one.from + SIMD3<Float>(0, high, 0)
        one.moved = 0
    }

    func update(dt: Float) {
        guard !items.isEmpty else { return }
        // 一直正对着她
        let eye = world.eye - root.position
        root.orientation = simd_quatf(angle: atan2(eye.x, eye.z), axis: [0, 1, 0])
        for one in items.values where one.holder.parent != nil {
            one.age += dt
            one.moved = min(1, one.moved + dt / 0.6)
            let k = min(1, one.age / 0.45), grow = k * k * (3 - 2 * k), m = one.moved * one.moved * (3 - 2 * one.moved)
            var spot = one.from + (one.to - one.from) * m, turn = simd_quatf(angle: 0, axis: [0, 1, 0])
            if let act = one.act {
                one.acted += dt
                let share = min(1, one.acted / Self.long)
                let pose = Self.pose(act, share)
                spot += pose.move
                turn = pose.turn
                if share >= 1 { one.act = nil }
            }
            one.holder.position = spot
            one.holder.orientation = turn
            one.holder.scale = SIMD3(repeating: max(0.001, grow * one.big))
        }
    }

    /// 演到几成时挪多少、转多少；开头和结尾都在原处。
    static func pose(_ act: Movie.Act, _ k: Float) -> (move: SIMD3<Float>, turn: simd_quatf) {
        let still = simd_quatf(angle: 0, axis: [0, 1, 0]), whole = 2 * Float.pi, soft = sin(k * .pi)
        switch act {
        case .jump: return (SIMD3(0, abs(sin(k * 3 * .pi)) * 0.45, 0), still)
        case .fly: return (SIMD3(sin(k * whole) * 0.4, soft * 0.7, 0), simd_quatf(angle: -sin(k * whole) * 0.25, axis: [0, 0, 1]))
        case .swim: return (SIMD3(sin(k * whole) * 0.35, soft * 0.15, 0), simd_quatf(angle: sin(k * 3 * whole) * 0.14 * soft, axis: [0, 0, 1]))
        case .run: return (SIMD3(sin(k * whole) * 0.5, abs(sin(k * 6 * .pi)) * 0.12, 0), still)
        case .dance: return (SIMD3(0, abs(sin(k * 4 * .pi)) * 0.08, 0), simd_quatf(angle: sin(k * 2 * whole) * 0.24, axis: [0, 0, 1]))
        case .spin: return (.zero, simd_quatf(angle: k >= 1 ? 0 : k * k * (3 - 2 * k) * 2 * whole, axis: [0, 1, 0]))
        }
    }
}
