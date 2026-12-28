import RealityKit
import UIKit

/// 潜水艇开过去、灯照着谁。什么时候照谁在 PatrolPlay.swift。
@MainActor
final class PatrolScene {
    private static let speed: Float = 1.1, glow: Float = 0.24
    private unowned let world: World3D
    private let boat: Entity
    /// 船身正中原来在哪。
    let home: SIMD3<Float>
    private var offset = SIMD3<Float>.zero, goal = SIMD3<Float>.zero, velocity: Float = 0
    private let beam: ModelEntity
    private weak var lit: Actor?
    /// 灯开到几成。
    private var power: Float = 0, age: Float = 0

    init?(world: World3D, by id: String) {
        guard let boat = world.entities[id], let cone = Self.cone() else { return nil }
        self.world = world
        self.boat = boat
        home = world.box(id).center
        beam = ModelEntity(mesh: cone, materials: [Self.paint(0)])
        beam.name = "beam"
        beam.isEnabled = false
        world.root.addChild(beam)
    }

    /// 开到 spot（船身正中），灯照着它。
    func shine(on actor: Actor, from spot: SIMD3<Float>) {
        if lit !== actor { power = 0 }
        lit = actor
        goal = spot - home
    }

    func dim() { lit = nil }

    /// 关灯，开回原处。
    func rest() {
        lit = nil
        goal = .zero
    }

    /// 换世界了：马上收好。
    func clear() {
        beam.removeFromParent()
        world.cruise = nil
    }

    func update(dt: Float) {
        age += dt
        let way = goal - offset, far = simd_length(way)
        if far > 0.004 {
            // 慢慢起步，快到了慢下来
            velocity = min(velocity + dt * 0.9, Self.speed, max(0.12, far * 1.4))
            offset += way / far * min(far, velocity * dt)
        } else {
            offset = goal
            velocity = 0
        }
        world.cruise = offset == .zero ? nil : (boat, offset)

        power = lit == nil ? max(0, power - dt * 3) : min(1, power + dt * 2)
        beam.isEnabled = power > 0.01
        guard let lit, beam.isEnabled else { return }
        let from = home + offset, to = lit.center, line = to - from, long = max(simd_length(line), 0.01), wide = max(lit.size, lit.height) * 0.62
        beam.position = from
        beam.orientation = simd_quatf(from: [0, 1, 0], to: line / long)
        beam.scale = [wide, long + wide * 0.4, wide]
        beam.model?.materials = [Self.paint(power * (Self.glow + sin(age * 2.4) * 0.03))]
    }

    private static func paint(_ alpha: Float) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: UIColor(hex: "#fff2a8"))
        material.blending = .transparent(opacity: .init(scale: alpha, texture: nil))
        return material
    }

    /// 光柱：尖在原点，朝 +Y 开口，长 1、口上半径 1。不封口。
    private static func cone() -> MeshResource? {
        let n = 32
        var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], faces: [UInt32] = []
        for i in 0...n {
            let a = Float(i) / Float(n) * 2 * .pi, out = SIMD3<Float>(cos(a), 0, sin(a))
            points += [out * 0.06, out + SIMD3<Float>(0, 1, 0)]
            normals += [out, out]
        }
        for i in 0..<UInt32(n) {
            let k = i * 2
            faces += [k, k + 1, k + 3, k, k + 3, k + 2]
        }
        var shape = MeshDescriptor(name: "beam")
        shape.positions = MeshBuffer(points)
        shape.normals = MeshBuffer(normals)
        shape.primitives = .triangles(faces)
        return try? MeshResource.generate(from: [shape])
    }
}
