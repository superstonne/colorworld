import RealityKit
import UIKit

/// 气球摊和小动物牵着的气球。发给谁、什么时候放飞在 ParadePlay.swift。
@MainActor
final class ParadeScene {
    private final class Balloon {
        let holder = Entity()
        let string: ModelEntity
        let owner: Actor
        /// 它的第几个，决定往哪边飘。
        let place: Int
        let phase: Float
        var age: Float = 0
        /// 放飞了多久。
        var free: Float?
        init(owner: Actor, place: Int, string: ModelEntity) {
            self.owner = owner
            self.place = place
            self.string = string
            phase = Float(place) * 2.1
        }
    }

    private static let ball = MeshResource.generateSphere(radius: 0.15), knot = MeshResource.generateSphere(radius: 0.025), line = MeshResource.generateBox(size: [0.008, 1, 0.008])
    /// 从摊子飘到手里几秒；放飞以后几秒看不见。
    private static let reach: Float = 0.9, away: Float = 5

    private unowned let world: World3D
    let parade: Parade
    private let stall: Thing
    private weak var lush: Lush?
    private var balloons: [Balloon] = []
    private var time: Float = 0, nextHop: Float = 5

    init?(world: World3D, parade: Parade) {
        guard let toy = GardenScene.toy(parade.prop, id: "stall", size: parade.size, isLush: world.lush != nil) else { return nil }
        self.world = world
        self.parade = parade
        lush = world.lush
        let ground = world.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        let y = ground.isEmpty ? 0 : ground[ground.count / 2]
        stall = Thing(id: "stall", toy: toy, size: parade.size, at: SIMD3(parade.at[0], y, parade.at[1]), scale: 1)
        world.root.addChild(stall.holder)
        stall.dress(in: world.lush)
    }

    func clear() {
        stall.holder.removeFromParent()
        balloons.forEach(drop)
        balloons = []
    }

    func hop() { stall.hop() }
    var center: SIMD3<Float> { stall.center }
    var presence: Presence { stall.presence }

    /// 手指点中了摊子。actor 是同时点到的动物：它离手指更近就算它的。
    func isTouched(at point: CGPoint, over actor: Actor?) -> Bool { stall.isTouched(at: point, over: actor, in: world) }

    /// 飘过去一个，系在它身上。
    func give(_ hex: String, to actor: Actor) {
        func paint(_ hex: String) -> Material {
            var plain = PhysicallyBasedMaterial()
            plain.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: hex))
            return Toon.convert(plain)
        }
        let color = paint(hex), string = ModelEntity(mesh: Self.line, materials: [paint("#8e8e93")])
        let balloon = Balloon(owner: actor, place: balloons.filter { $0.owner === actor && $0.free == nil }.count, string: string)
        let ball = ModelEntity(mesh: Self.ball, materials: [color]), knot = ModelEntity(mesh: Self.knot, materials: [color])
        ball.scale = [1, 1.18, 1]
        knot.position.y = -0.18
        balloon.holder.addChild(ball)
        balloon.holder.addChild(knot)
        balloon.holder.position = stall.center + SIMD3<Float>(0, stall.size * 0.3, 0)
        string.scale = SIMD3(repeating: 0.001)
        world.root.addChild(balloon.holder)
        world.root.addChild(string)
        balloons.append(balloon)
        stall.hop()
    }

    /// 都松手，飘上天。
    func release() { for balloon in balloons where balloon.free == nil { balloon.free = 0 } }

    private func drop(_ balloon: Balloon) {
        balloon.holder.removeFromParent()
        balloon.string.removeFromParent()
    }

    func update(dt: Float) {
        time += dt
        if world.lush !== lush {
            lush = world.lush
            stall.dress(in: lush)
        }
        stall.shade(world.lush?.footShade ?? 1)
        stall.update(dt: dt, time: time, eye: world.eye)
        if time > nextHop, !world.isHushed {
            nextHop = time + .random(in: 7...12)
            stall.hop()
        }
        for balloon in balloons {
            balloon.age += dt
            if let free = balloon.free {
                balloon.free = free + dt
                balloon.string.scale = SIMD3(repeating: 0.001)
                balloon.holder.position += SIMD3<Float>(sin(time * 1.3 + balloon.phase) * 0.15, min(0.4 + free * 0.5, 1.6), 0) * dt
                balloon.holder.scale = SIMD3(repeating: max(0.001, min(1, (Self.away - free) / 1.2)))
                continue
            }
            let actor = balloon.owner, hand = actor.entity.position + SIMD3<Float>(0, actor.height * 0.6, 0)
            let side = Float(balloon.place) - 1, sway = sin(time * 1.6 + balloon.phase) * 0.04
            let goal = actor.entity.position + SIMD3<Float>(side * 0.27 + sway, actor.height + 0.42 + (balloon.place == 1 ? 0.14 : 0), -0.05 * side)
            // 慢半拍跟着它，走起来往后飘；刚拿到时从摊子那边飘过来
            balloon.holder.position += (goal - balloon.holder.position) * min(1, dt * (balloon.age < Self.reach ? 3.5 : 5))
            let end = balloon.holder.position + SIMD3<Float>(0, -0.19, 0), way = end - hand, long = simd_length(way)
            // 飘到了才系上线
            guard balloon.age > Self.reach, long > 0.05 else { continue }
            balloon.string.position = (end + hand) / 2
            balloon.string.scale = [1, long, 1]
            balloon.string.orientation = simd_quatf(from: [0, 1, 0], to: way / long)
        }
        for balloon in balloons where (balloon.free ?? 0) > Self.away { drop(balloon) }
        balloons.removeAll { ($0.free ?? 0) > Self.away }
    }
}
