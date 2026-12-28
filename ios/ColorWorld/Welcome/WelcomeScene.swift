import RealityKit
import UIKit

/// 送给客人的花和王冠：从她涂的那个变小飘过来，跟着客人走。谁送给谁在 WelcomePlay.swift。
@MainActor
final class WelcomeScene {
    private final class Present {
        let holder = Entity()
        let owner: Actor
        let from: SIMD3<Float>
        /// 王冠飘在头顶上，花捧在身前。
        let isAbove: Bool
        var age: Float = 0
        var gone: Float?
        init(owner: Actor, from: SIMD3<Float>, isAbove: Bool) { (self.owner, self.from, self.isAbove) = (owner, from, isAbove) }
    }

    private static let size: Float = 0.5, reach: Float = 1.1
    private unowned let world: World3D
    private var presents: [Present] = []

    init(world: World3D) { self.world = world }

    /// color：她给这样东西涂的颜色。做不出来返回 false。
    func give(_ gift: Welcome.Gift, color: String?, to actor: Actor) -> Bool {
        guard let source = world.entities[gift.by] else { return false }
        let box = world.box(gift.by), present = Present(owner: actor, from: box.center, isAbove: gift.prop != nil)
        if let prop = gift.prop {
            let mine = Garden.Prop(parts: prop.parts, colors: [color ?? prop.colors[0]] + prop.colors.dropFirst())
            guard let toy = GardenScene.toy(mine, id: "gift-" + gift.by, size: Self.size, isLush: world.lush != nil) else { return false }
            present.holder.addChild(toy)
        } else {
            // 照着世界里的那个复制一份，她画的都在上面
            let copy = source.clone(recursive: true), middle = Entity(), k = Self.size / max(box.extents.max(), 0.01)
            copy.transform = Transform(matrix: source.transformMatrix(relativeTo: nil))
            middle.addChild(copy)
            middle.scale = SIMD3(repeating: k)
            middle.position = SIMD3<Float>(0, box.extents.y / 2, 0) * k - box.center * k
            present.holder.addChild(middle)
        }
        present.holder.name = "gift"
        present.holder.scale = SIMD3(repeating: 0.001)
        world.root.addChild(present.holder)
        presents.append(present)
        return true
    }

    /// 散场了：慢慢变小收起来。
    func rest() { for one in presents where one.gone == nil { one.gone = 0 } }

    func clear() {
        presents.forEach { $0.holder.removeFromParent() }
        presents = []
    }

    func update(dt: Float) {
        guard !presents.isEmpty else { return }
        for one in presents {
            one.age += dt
            if let gone = one.gone { one.gone = gone + dt }
            let actor = one.owner, ahead = actor.upright.act(SIMD3<Float>(1, 0, 0))
            let goal = actor.entity.position + (one.isAbove ? SIMD3<Float>(0, actor.height + 0.1 + sin(one.age * 2) * 0.03, 0)
                                                            : ahead * (actor.size * 0.5 + 0.15) + SIMD3<Float>(0, actor.height * 0.25, 0))
            let k = min(1, one.age / Self.reach), e = k * k * (3 - 2 * k)
            one.holder.position = one.from + (goal - one.from) * e + SIMD3<Float>(0, 4 * 0.6 * e * (1 - e), 0)
            // 正面朝着镜头
            let eye = world.eye
            one.holder.orientation = simd_quatf(angle: atan2(eye.x - one.holder.position.x, eye.z - one.holder.position.z), axis: [0, 1, 0])
            one.holder.scale = SIMD3(repeating: max(0.001, e * (1 - min(1, (one.gone ?? 0) / 0.6))))
        }
        for one in presents where (one.gone ?? 0) > 0.6 { one.holder.removeFromParent() }
        presents.removeAll { ($0.gone ?? 0) > 0.6 }
    }
}
