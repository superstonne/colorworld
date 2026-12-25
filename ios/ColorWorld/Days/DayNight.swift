import RealityKit
import UIKit

/// 夜里才有的：一闪一闪的星星、月亮周围的柔光、草地上的萤火虫。天越黑越亮，跟着天色淡进淡出，不会突然冒出来。
@MainActor
final class DayNight {
    private struct Firefly {
        let entity: Entity
        let home: SIMD3<Float>
        let turn: Float
    }

    private static let far: Float = 50, most = 16, least = 5
    private let holder = Entity()
    private var stars: [Entity] = []
    private var moon: Entity?
    private var halo: Entity?
    private weak var body: Entity?
    private var flies: [Firefly] = []
    private var time: Float = 0

    /// 世界自己有月亮就给它添一圈光；没有的，spot 是夜里在哪亮一轮。
    init(world: World3D, spot: [Float]?) {
        holder.name = "shadow_night"      // 点不到
        world.root.addChild(holder)
        for k in 0..<3 {
            guard let mesh = Self.field(seed: k), let material = Mood.light(UIColor(hex: "#fff8e0")) else { continue }
            let e = ModelEntity(mesh: mesh, materials: [material])
            stars.append(e)
        }
        let own = world.pack.elements.first { $0.id.hasPrefix("moon") }.flatMap { world.entities[$0.id] }
        body = own
        let at = own.map { world.box(of: $0).center } ?? spot.flatMap { $0.count == 3 ? $0.vec3 : nil }
        if let at, let material = Mood.light(UIColor(hex: "#ffefb8")) {
            let size = own.map { world.box(of: $0).extents.max() * 2.6 } ?? 5
            let e = ModelEntity(mesh: .generatePlane(width: size, height: size), materials: [material])
            e.components.set(BillboardComponent())
            // 退到月亮后面一点，光从它身后透出来
            e.position = at + simd_normalize(at) * (own == nil ? 0 : 1)
            halo = e
            if own == nil {
                let disc = ModelEntity(mesh: .generateSphere(radius: 0.95), materials: [UnlitMaterial(color: UIColor(hex: "#fff4cf"))])
                disc.position = at
                moon = disc
            }
        }
        if !UIAccessibility.isReduceMotionEnabled, let material = Mood.light(UIColor(hex: "#f6ff9a")) {
            for k in 0..<Self.most {
                let e = ModelEntity(mesh: .generatePlane(width: 0.13, height: 0.13), materials: [material])
                e.components.set(BillboardComponent())
                let a = Float(k) * 2.39996, r = 1.2 + 3.6 * (Float(k) + 0.5) / Float(Self.most)
                flies.append(Firefly(entity: e, home: [cos(a) * r, 0.45 + Float(k % 4) * 0.22, sin(a) * r], turn: Float(k) * 1.7))
            }
        }
        for e in stars + [halo, moon].compactMap({ $0 }) + flies.map(\.entity) {
            e.name = "shadow_night"
            e.components.set(OpacityComponent(opacity: 0))
            holder.addChild(e)
        }
        holder.isEnabled = false
    }

    /// night 夜里几成；created 这个世界活过来几成，越多萤火虫越多。
    func update(dt: Float, night: Float, created: Float) {
        time += dt
        let dark = Ease.smooth((night - 0.35) / 0.65)
        if holder.isEnabled != (dark > 0) { holder.isEnabled = dark > 0 }
        guard dark > 0 else { return }
        let isGentle = UIAccessibility.isReduceMotionEnabled
        for (k, e) in stars.enumerated() {
            let wave = isGentle ? 0.85 : 0.75 + 0.25 * sin(time * (0.7 + Float(k) * 0.23) + Float(k) * 2.1)
            show(e, dark * wave)
        }
        if let moon { show(moon, dark) }
        if let halo { show(halo, dark * (body == nil ? 0.5 : 0.6)) }
        let count = Float(Self.least) + Float(Self.most - Self.least) * created
        for (k, fly) in flies.enumerated() {
            let t = time * 0.35 + fly.turn, on = min(max(count - Float(k), 0), 1)
            fly.entity.position = fly.home + SIMD3<Float>(sin(t) * 0.7 + sin(t * 2.3) * 0.2, sin(t * 1.7) * 0.18, cos(t * 0.8) * 0.7)
            show(fly.entity, dark * on * (0.35 + 0.65 * max(0, sin(time * 1.3 + fly.turn * 2))))
        }
    }

    private func show(_ e: Entity, _ opacity: Float) { e.components.set(OpacityComponent(opacity: opacity)) }

    /// 天上的一把星星，合成一个网格。朝着世界正中间，每次打开都在同样的地方。
    private static func field(seed: Int) -> MeshResource? {
        var positions: [SIMD3<Float>] = [], uvs: [SIMD2<Float>] = [], indices: [UInt32] = []
        for i in 0..<26 {
            let n = Float(i * 3 + seed)
            func roll(_ k: Float) -> Float { let x = sin(n * k + 4.1) * 43758.547; return x - x.rounded(.down) }
            let a = roll(12.9898) * 2 * .pi, high = -0.5 + 1.45 * roll(78.233), size = 0.35 + 0.55 * roll(39.425)
            let out = SIMD3<Float>(cos(a) * cos(high), sin(high), sin(a) * cos(high)), middle = out * far
            let right = simd_normalize(simd_cross(out, [0, 1, 0])), up = simd_cross(right, out)
            let first = UInt32(positions.count)
            for (x, y) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                positions.append(middle + (right * x + up * y) * size / 2)
                uvs.append([(x + 1) / 2, (y + 1) / 2])
            }
            // 两面都看得见，不用管朝向
            indices += [0, 1, 2, 0, 2, 3, 0, 2, 1, 0, 3, 2].map { first + $0 }
        }
        var shape = MeshDescriptor(name: "stars")
        shape.positions = MeshBuffer(positions)
        shape.textureCoordinates = MeshBuffer(uvs)
        shape.primitives = .triangles(indices)
        return try? MeshResource.generate(from: [shape])
    }
}
