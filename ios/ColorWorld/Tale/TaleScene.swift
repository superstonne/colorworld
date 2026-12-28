import RealityKit
import SwiftUI

/// 小故事台上的那样东西：飘着的气球、飞上天的火箭、拿在手上的苹果。什么时候做什么在 PlotShow.swift。
@MainActor
final class TaleScene {
    private unowned let world: World3D
    private let holder = Entity()
    private var hidden: [Entity] = []
    private var from = SIMD3<Float>.zero, to = SIMD3<Float>.zero
    private var time: Float = 0, long: Float = 1, arc: Float = 0, clock: Float = 0
    /// 多高，点它时按这个算。
    private var tall: Float = 0.5, wide: Float = 0.5
    /// 飞到远处的行星上时画大几倍，她才认得出来；swell 是现在几倍。
    private var growth: Float = 1, swell: Float = 1
    /// 正拿着的是谁；她点对之前浮着晃，好认。
    private weak var owner: Actor?
    private(set) var isOut = false
    var isWaiting = false

    init(world: World3D) {
        self.world = world
        holder.name = "tale"
        holder.isEnabled = false
        world.root.addChild(holder)
    }

    /// 换一样东西上来。scale：放大多少；tall、wide：放大以后多高、多宽。
    func bring(_ toy: Entity, scale: Float, tall: Float, wide: Float, from start: SIMD3<Float>, hiding id: String?) {
        rest()
        if let id, let entity = world.entities[id], entity.isEnabled {
            entity.isEnabled = false
            hidden.append(entity)
        }
        toy.scale *= SIMD3(repeating: scale)
        toy.position *= scale
        holder.addChild(toy)
        holder.position = start
        holder.isEnabled = true
        self.tall = tall
        self.wide = wide
        growth = 1
        swell = 1
        from = start
        to = start
        time = long
        isOut = true
    }

    /// 飞到一处。
    func move(to spot: SIMD3<Float>) {
        owner = nil
        growth = 1
        leave(for: spot)
    }

    /// 飞到它手上，它走到哪跟到哪。
    func move(to actor: Actor) {
        growth = 1
        leave(for: hand(actor))
        owner = actor
    }

    private func leave(for spot: SIMD3<Float>) {
        from = holder.position
        to = spot
        time = 0
        let far = simd_distance(from, to)
        long = min(3.2, max(0.7, far / 2.6))
        arc = min(0.6, far * 0.2)
    }

    /// 收走，藏起来的摆回来。
    func rest() {
        for child in Array(holder.children) { child.removeFromParent() }
        holder.isEnabled = false
        hidden.forEach { $0.isEnabled = true }
        hidden = []
        owner = nil
        isOut = false
        isWaiting = false
    }

    func clear() {
        rest()
        holder.removeFromParent()
    }

    var center: SIMD3<Float> { holder.position + SIMD3<Float>(0, tall * swell / 2, 0) }

    /// 它飞到以后在哪、多大，按 Framing 查看不看得清。
    var thing: Framing.Thing? {
        guard isOut else { return nil }
        let at = owner.map { hand($0) } ?? to
        return Framing.Thing(id: Plot.prop, center: at + SIMD3<Float>(0, tall / 2, 0), wide: wide, tall: tall, least: Framing.goal, owner: owner?.element.id)
    }

    func grow(to growth: Float) { self.growth = growth }

    /// 手指点中了它。
    func isTouched(at point: CGPoint) -> Bool {
        guard isOut, let p = world.screenPoint(center, in: world.viewSize), let top = world.screenPoint(center + SIMD3<Float>(0, tall * swell / 2, 0), in: world.viewSize) else { return false }
        return hypot(p.x - point.x, p.y - point.y) < max(hypot(top.x - p.x, top.y - p.y) * 1.2, 50)
    }

    private func hand(_ actor: Actor) -> SIMD3<Float> {
        actor.entity.position + actor.upright.act(SIMD3<Float>(1, 0, 0)) * actor.size * 0.5 + SIMD3<Float>(0, actor.height * 0.3, 0)
    }

    func update(dt: Float) {
        guard isOut else { return }
        clock += dt
        if let owner { to = hand(owner) }
        time = min(long, time + dt)
        let k = time / long, e = k * k * (3 - 2 * k), bob: Float = owner == nil && k >= 1 ? sin(clock * 2.4) * (isWaiting ? 0.07 : 0.02) : 0
        holder.position = from + (to - from) * e + SIMD3<Float>(0, 4 * arc * e * (1 - e) + bob, 0)
        swell += (growth - swell) * min(1, dt * 3)
        // 等她点它的时候一鼓一鼓的
        holder.scale = SIMD3<Float>(repeating: isWaiting ? swell * (1 + 0.06 * sin(clock * 4)) : swell)
    }
}
