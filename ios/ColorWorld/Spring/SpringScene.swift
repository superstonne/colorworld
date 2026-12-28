import RealityKit
import UIKit

/// 喷泉的水：一种颜色一道，每道是几滴连着的水珠。只管画，喷什么颜色在 SpringPlay.swift。
@MainActor
final class SpringScene {
    private final class Jet {
        let color: String
        let drops: [ModelEntity]
        /// 喷出来几成；正在喷还是正在收；刚被点到，冲高一下。
        var share: Float = 0
        var isOver = false
        var burst: Float = 0
        init(color: String, drops: [ModelEntity]) {
            self.color = color
            self.drops = drops
        }
    }

    private static let mesh = MeshResource.generateSphere(radius: 0.055)
    private let spring: Spring
    private unowned let world: World3D
    private let root = Entity()
    private var jets: [Jet] = []
    private var time: Float = 0

    init(world: World3D, spring: Spring) {
        self.world = world
        self.spring = spring
        root.name = "spring"
        world.root.addChild(root)
    }

    /// 喷出这种颜色。已经有了的，那一道冲高一下。
    func spray(_ hex: String) {
        if let old = jets.first(where: { $0.color == hex && !$0.isOver }) {
            old.burst = 1
            return
        }
        let on = jets.filter { !$0.isOver }
        if on.count >= Spring.most { on.first?.isOver = true }
        var paint = PhysicallyBasedMaterial()
        paint.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: hex))
        let material = Toon.convert(paint)
        let drops = (0..<Spring.drops).map { _ -> ModelEntity in
            let drop = ModelEntity(mesh: Self.mesh, materials: [material])
            drop.scale = SIMD3(repeating: 0.001)
            root.addChild(drop)
            return drop
        }
        let jet = Jet(color: hex, drops: drops)
        jet.burst = 1
        jets.append(jet)
    }

    /// 最后一起冲高。
    func cheer() { jets.forEach { $0.burst = 1.6 } }

    /// 慢慢停下来。
    func rest() { jets.forEach { $0.isOver = true } }

    func clear() {
        root.removeFromParent()
        jets = []
    }

    func update(dt: Float) {
        guard !jets.isEmpty else { return }
        time += dt
        for (n, jet) in jets.enumerated() {
            jet.share = min(1, max(0, jet.share + (jet.isOver ? -dt / 1.2 : dt / 0.5)))
            jet.burst = max(0, jet.burst - dt / 1.5)
            for (k, drop) in jet.drops.enumerated() {
                var (at, size) = spring.drop(k, jet: n, of: jets.count, time: time)
                at.y += max(0, at.y - spring.top[1]) * jet.burst * 0.8
                drop.position = at
                drop.scale = SIMD3(repeating: max(0.001, size * jet.share * (1 + jet.burst * 0.3)))
            }
        }
        for jet in jets where jet.isOver && jet.share <= 0 { jet.drops.forEach { $0.removeFromParent() } }
        jets.removeAll { $0.isOver && $0.share <= 0 }
    }
}
