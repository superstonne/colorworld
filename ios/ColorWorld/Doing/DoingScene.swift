import RealityKit
import UIKit

/// 小动物做事时手边的东西：飞起来时牵着的气球、吃的苹果。谁去做什么在 DoingPlay.swift。
@MainActor
final class DoingScene {
    private final class Prop {
        let trip: Outing
        let root = Entity()
        var balloons: [(ball: Entity, string: ModelEntity)] = []
        init(_ trip: Outing) { self.trip = trip }
    }

    private static let ball = MeshResource.generateSphere(radius: 0.17), line = MeshResource.generateBox(size: [0.008, 1, 0.008])
    private static let apple = MeshResource.generateSphere(radius: 0.075), stem = MeshResource.generateBox(size: [0.012, 0.06, 0.012])
    private unowned let world: World3D
    private var props: [Prop] = []
    private var time: Float = 0
    /// 有别的跳进池塘：住在里面的小鱼先潜下去，不撞在一起。
    private var dived: (trip: Outing, fish: [Entity])?

    init(world: World3D) { self.world = world }

    /// 有别的要进这片水：里面的潜下去。
    func dive(for trip: Outing) {
        surface()
        guard let goal = trip.goal else { return }
        let fish = world.actors.values.filter { $0.medium == .water && $0 !== trip.actor && Geo.distance($0.spot, SIMD2(goal.x, goal.z)) < 1.6 }
        for one in fish {
            world.stories.splash(at: one.spot, big: 0.5)
            one.entity.isEnabled = false
        }
        dived = (trip: trip, fish: fish.map { $0.entity })
    }

    /// 又浮上来。
    func surface() {
        dived?.fish.forEach { $0.isEnabled = true }
        dived = nil
    }

    func clear() {
        surface()
        props.forEach { $0.root.removeFromParent() }
        props = []
    }

    /// colors：她给气球、苹果涂的颜色。
    func hand(_ trip: Outing, colors: [String]) {
        guard trip.act == .fly || trip.act == .eat, !colors.isEmpty else { return }
        func paint(_ hex: String) -> Material {
            var plain = PhysicallyBasedMaterial()
            plain.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: hex))
            return Toon.convert(plain)
        }
        let prop = Prop(trip)
        prop.root.name = "doing"
        if trip.act == .fly {
            for k in 0..<3 {
                let ball = ModelEntity(mesh: Self.ball, materials: [paint(colors[k % colors.count])]), string = ModelEntity(mesh: Self.line, materials: [paint("#8e8e93")])
                ball.scale = [1, 1.18, 1]
                prop.root.addChild(ball)
                prop.root.addChild(string)
                prop.balloons.append((ball, string))
            }
        } else {
            let apple = ModelEntity(mesh: Self.apple, materials: [paint(colors[0])]), stem = ModelEntity(mesh: Self.stem, materials: [paint("#8b5a2b")])
            stem.position.y = 0.09
            apple.addChild(stem)
            prop.root.addChild(apple)
        }
        prop.root.isEnabled = false
        world.root.addChild(prop.root)
        props.append(prop)
    }

    func update(dt: Float) {
        if dived?.trip.phase == .over { surface() }
        guard !props.isEmpty else { return }
        time += dt
        for prop in props {
            let actor = prop.trip.actor, at = actor.entity.position
            prop.root.isEnabled = true
            guard prop.trip.act == .fly else {
                // 放在它面前的地上，正好低头够得着
                let ahead = actor.upright.act(SIMD3<Float>(1, 0, 0)) * (actor.size * 0.5 + 0.12)
                prop.root.position = at + ahead + SIMD3<Float>(0, 0.075, 0)
                continue
            }
            let hand = at + SIMD3<Float>(0, actor.height * 0.7, 0)
            for (k, one) in prop.balloons.enumerated() {
                let side = Float(k) - 1, goal = at + SIMD3<Float>(side * 0.3 + sin(time * 1.6 + Float(k) * 2.1) * 0.04, actor.height + 0.5 + (k == 1 ? 0.18 : 0), -0.05 * side)
                one.ball.position = goal
                let end = goal - SIMD3<Float>(0, 0.2, 0), way = end - hand, long = max(simd_length(way), 0.01)
                one.string.position = (end + hand) / 2
                one.string.scale = [1, long, 1]
                one.string.orientation = simd_quatf(from: [0, 1, 0], to: way / long)
            }
        }
        for prop in props where prop.trip.phase == .over { prop.root.removeFromParent() }
        props.removeAll { $0.trip.phase == .over }
    }
}
