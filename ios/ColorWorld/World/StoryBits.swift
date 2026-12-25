import RealityKit
import UIKit

/// 小故事里的小东西：水花、水圈、睡觉时冒的泡泡、问好时的爱心。
/// 第一次用到时建好，之后反复用；平时都藏着，不画。
@MainActor
final class StoryBits {
    private struct Drop {
        let entity: Entity
        var speed = SIMD3<Float>.zero
        var left: Float = 0
        var last: Float = 1
        var size: Float = 0
        /// 往下掉多快；泡泡是 0，慢慢往上飘。
        var pull: Float = 0
    }
    private struct Ring {
        let entity: Entity
        var time: Float = 9
        var big: Float = 1
    }
    private struct Heart {
        let entity: Entity
        var at = SIMD3<Float>.zero
        var time: Float = 9
        var size: Float = 0
        var side: Float = 0
    }

    private static let ringTime: Float = 1.3, heartTime: Float = 1.5
    private let root: Entity
    /// 用不用新画面的准颜色；第一次建的时候问。
    private let isLush: () -> Bool
    private var drops: [Drop] = []
    private var rings: [Ring] = []
    private var hearts: [Heart] = []
    private var next = 0
    private var isBusy = false

    init(root: Entity, isLush: @escaping () -> Bool = { false }) {
        self.root = root
        self.isLush = isLush
    }

    private func build() {
        guard drops.isEmpty else { return }
        func many(_ count: Int, _ mesh: MeshResource, _ color: String, glows: Bool = false) -> [Entity] {
            var material: any Material = UnlitMaterial(color: UIColor(hex: color))
            if isLush() {
                if glows {
                    // 爱心自己发亮，夜里也看得清；不过曝光那一道，屏幕上就是这个颜色
                    var flat = UnlitMaterial(applyPostProcessToneMap: false)
                    flat.color = UnlitMaterial.BaseColor(tint: UIColor(hex: color))
                    material = flat
                } else {
                    // 水花、水圈、泡泡和别的东西一样有明有暗，夜里跟着暗
                    var plain = PhysicallyBasedMaterial()
                    plain.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: color))
                    material = Toon.convert(plain)
                }
            }
            return (0..<count).map { _ in
                let e = ModelEntity(mesh: mesh, materials: [material])
                e.name = "shadow_bit"      // 点不到它
                e.isEnabled = false
                root.addChild(e)
                return e
            }
        }
        drops = many(24, .generateSphere(radius: 1), "#cbecff").map { Drop(entity: $0) }
        if let mesh = Self.ring() { rings = many(4, mesh, "#e7f7ff").map { Ring(entity: $0) } }
        if let mesh = Self.heart() { hearts = many(9, mesh, "#ffacc7", glows: true).map { Heart(entity: $0) } }
    }

    // MARK: 放出来

    func splash(at p: SIMD3<Float>, big: Float) {
        build()
        for k in 0..<10 {
            let a = Float(k) * 2.39996, out: Float = 0.35 + Float(k % 4) * 0.12, up: Float = 1.1 + Float(k * 7 % 5) * 0.22
            let speed = SIMD3<Float>(cos(a) * out, up, sin(a) * out) * big
            add(at: p, speed: speed, size: 0.024 + Float(k % 3) * 0.009, last: 0.75, pull: 4.2)
        }
        for k in 0..<2 {
            guard let i = rings.indices.max(by: { rings[$0].time < rings[$1].time }) else { return }
            rings[i].entity.position = p + SIMD3<Float>(0, 0.01, 0)
            rings[i].time = -Float(k) * 0.22
            rings[i].big = big
        }
    }

    func bubble(at p: SIMD3<Float>, size: Float) {
        build()
        add(at: p, speed: [0.05, 0.2, 0], size: size, last: 2.2, pull: 0)
    }

    /// 头顶冒几颗爱心。eye 是镜头：远处看也不能太小。
    func cheer(at p: SIMD3<Float>, size: Float, eye: SIMD3<Float>) {
        build()
        isBusy = true
        let big = max(size * 0.13, simd_distance(p, eye) * 0.0105)
        for k in 0..<3 {
            guard let i = hearts.indices.max(by: { hearts[$0].time < hearts[$1].time }) else { return }
            hearts[i].at = p
            hearts[i].time = -Float(k) * 0.16
            hearts[i].size = big * (1 - Float(k) * 0.2)
            hearts[i].side = Float(k - 1) * big * 1.4
        }
    }

    private func add(at p: SIMD3<Float>, speed: SIMD3<Float>, size: Float, last: Float, pull: Float) {
        isBusy = true
        let i = next % drops.count
        next += 1
        drops[i].entity.position = p
        drops[i].speed = speed
        drops[i].size = size
        drops[i].left = last
        drops[i].last = last
        drops[i].pull = pull
    }

    // MARK: 每帧

    /// camera 是镜头的朝向，爱心一直正面对着孩子。
    func update(dt: Float, camera: simd_quatf) {
        guard isBusy else { return }
        var any = false
        for i in drops.indices where drops[i].left > 0 {
            drops[i].left -= dt
            let drop = drops[i]
            drop.entity.isEnabled = drop.left > 0
            guard drop.left > 0 else { continue }
            any = true
            drops[i].speed.y -= drop.pull * dt
            drop.entity.position += drops[i].speed * dt
            let k = drop.left / drop.last
            let grown: Float = drop.pull > 0 ? min(1, k * 2.5) * min(1, (1 - k) * 12) : min(1, (1 - k) * 4) * min(1, k * 6)
            drop.entity.scale = SIMD3(repeating: max(drop.size * grown, 0.0001))
        }
        for i in rings.indices where rings[i].time <= Self.ringTime {
            rings[i].time += dt
            let ring = rings[i], t = ring.time
            ring.entity.isEnabled = t > 0 && t < Self.ringTime
            any = true
            guard ring.entity.isEnabled else { continue }
            ring.entity.scale = SIMD3(repeating: 0.08 + t * 0.36 * ring.big)
            ring.entity.components.set(OpacityComponent(opacity: 0.75 * (1 - t / Self.ringTime) * min(1, t * 6)))
        }
        for i in hearts.indices where hearts[i].time <= Self.heartTime {
            hearts[i].time += dt
            let heart = hearts[i], t = heart.time
            heart.entity.isEnabled = t > 0 && t < Self.heartTime
            any = true
            guard heart.entity.isEnabled else { continue }
            let grown: Float = min(1, t * 6) * min(1, (Self.heartTime - t) * 3)
            let sway: Float = heart.side + sin(t * 5) * heart.size * 0.4
            var p = heart.at + camera.act(SIMD3<Float>(sway, 0, 0))
            p.y += t * heart.size * 3.2
            heart.entity.position = p
            heart.entity.orientation = camera
            heart.entity.scale = SIMD3(repeating: max(heart.size * grown, 0.0001))
        }
        isBusy = any
    }

    // MARK: 形状

    /// 两面都看得见的一片。
    static func sheet(_ points: [SIMD3<Float>], _ triangles: [UInt32], normal: SIMD3<Float>) -> MeshResource? {
        var shape = MeshDescriptor(name: "bit")
        shape.positions = MeshBuffer(points)
        shape.normals = MeshBuffer([SIMD3<Float>](repeating: normal, count: points.count))
        var both = triangles
        for t in stride(from: 0, to: triangles.count, by: 3) { both += [triangles[t], triangles[t + 2], triangles[t + 1]] }
        shape.primitives = .triangles(both)
        return try? MeshResource.generate(from: [shape])
    }

    /// 平放在水面上的一个圈，半径 1。
    private static func ring() -> MeshResource? {
        let count = 28
        var points: [SIMD3<Float>] = [], triangles: [UInt32] = []
        for k in 0..<count {
            let a = Float(k) / Float(count) * 2 * .pi, x = cos(a), z = sin(a)
            points.append(SIMD3(x * 0.86, 0, z * 0.86))
            points.append(SIMD3(x, 0, z))
            let i = UInt32(k * 2), j = UInt32((k + 1) % count * 2)
            triangles += [i, i + 1, j + 1, i, j + 1, j]
        }
        return sheet(points, triangles, normal: [0, 1, 0])
    }

    /// 一颗小爱心，正面朝 +Z，大约两米高，用的时候缩小。
    private static func heart() -> MeshResource? {
        let count = 28
        var points: [SIMD3<Float>] = [.zero], triangles: [UInt32] = []
        for k in 0..<count {
            let a = Float(k) / Float(count) * 2 * .pi, s = sin(a)
            let x: Float = s * s * s
            let y: Float = (13 * cos(a) - 5 * cos(2 * a) - 2 * cos(3 * a) - cos(4 * a)) / 16
            points.append(SIMD3(x, y, 0))
            triangles += [0, UInt32(k + 1), UInt32((k + 1) % count + 1)]
        }
        return sheet(points, triangles, normal: [0, 0, 1])
    }
}
