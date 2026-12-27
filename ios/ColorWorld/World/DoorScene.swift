import RealityKit
import UIKit

/// 守护者之门的一整套动静：门长出来、挑战时每找对一个就有一颗星星飞到门框上亮起来、全亮了门就打开。
/// 门的模型和点选在 World3D 的「门」一段，这里只管效果；什么时候放由 AppModel 决定。
@MainActor
final class DoorScene {
    private struct Star {
        let entity: Entity
        let glow: Entity?
        /// 亮起来以后过了几秒；没亮是 nil。
        var lit: Float?
    }

    /// 从找到的那个飞向门框的星星。
    private struct Flyer {
        let entity: Entity
        let from: SIMD3<Float>
        let index: Int
        var time: Float = 0
    }

    /// 门长出来几秒；星星飞几秒；光涨满要几秒。
    static let growTime: Float = 0.9, flyTime: Float = 0.95
    private static let swellTime: Float = 1.6
    /// 星星的半径（米）。整座岛都在画面里时，也看得出亮了几颗。
    private static let starSize: Float = 0.19
    /// 门洞里那团光的位置和大小。它一直朝着镜头，是斜的，要整片都在门框的星星前面，不然会把星星切成两半。
    static let corePlace = SIMD3<Float>(0, 1.0, 1.0), coreSize: Float = 1.7
    static let swellMost: Float = 0.04
    private static let hidden = SIMD3<Float>(repeating: 0.001)
    private static let gold = "#ffc93c", pale = "#fffaf0"

    private unowned let world: World3D
    private weak var arch: Entity?
    private var stars: [Star] = []
    private var flyers: [Flyer] = []
    /// 门后面的大光团、门洞里的小光团、转着的光芒。
    private var halo: Entity?, core: Entity?, rays: Entity?
    private var growing: Float?
    private var opening: Float?
    private var time: Float = 0
    /// 第几颗星星亮了，从 0 数。
    var onLit: ((Int) -> Void)?

    init(world: World3D) { self.world = world }

    /// 门打开以后，门里的光跟着涨大多少。再大就从门框外面露出来了。
    var swell: Float { opening.map { 1 + Self.swellMost * Self.ease($0 / Self.swellTime) } ?? 1 }

    // MARK: 摆法（只有计算，单元测试直接测）

    /// 星星在门框外面排成一道拱，从左到右一颗颗亮；相对门底的正中间。
    static func slots(_ count: Int) -> [SIMD3<Float>] {
        (0..<max(count, 0)).map { k in
            let t = count > 1 ? Float(k) / Float(count - 1) : 0.5, a = Float.pi * (1 - t)
            return SIMD3<Float>(cos(a) * 1.3, 1.15 + sin(a) * 1.45, 0.5)
        }
    }

    /// 回到门边的站成一个半圆，朝着孩子那边敞开，不挤在一起也不挡住门。相对门底的正中间。
    static func waiting(_ index: Int, of count: Int) -> SIMD3<Float> {
        let t = count > 1 ? Float(min(max(index, 0), count - 1)) / Float(count - 1) : 0.5, a = (t - 0.5) * 2.5
        return SIMD3<Float>(sin(a) * 1.7, 0, 0.35 + cos(a) * 1.15)
    }

    /// 长出来：先冲过头一点，再收回来。
    static func growth(_ t: Float) -> Float {
        let x = min(max(t / growTime, 0), 1) - 1
        return max(0.01, 1 + 2.7 * x * x * x + 1.7 * x * x)
    }

    private static func ease(_ t: Float) -> Float {
        let k = min(max(t, 0), 1)
        return k * k * (3 - 2 * k)
    }

    // MARK: 放效果

    /// 换了一扇门，或者门收走了。
    func attach(_ door: Entity?, growing isNew: Bool) {
        close()
        arch = door
        guard isNew, let door, !UIAccessibility.isReduceMotionEnabled else { return }
        growing = 0
        door.scale = SIMD3(repeating: Self.growth(0))
        world.sparkle(at: door.position + SIMD3<Float>(0, 1.1, 0.3), size: 2, colors: [])
    }

    /// 挑战开始：门框上排好 count 颗还没亮的星星。
    func prepare(_ count: Int) {
        close()
        guard let arch, let mesh = Self.star else { return }
        for spot in Self.slots(count) {
            let star = ModelEntity(mesh: mesh, materials: [Self.paint(Self.pale)])
            star.name = "shadow_star"      // 点不到它
            star.position = spot
            star.scale = SIMD3(repeating: Self.starSize * 0.7)
            star.components.set(OpacityComponent(opacity: 0.6))
            arch.addChild(star)
            let glow = Self.light("#ffe27a", width: 1)
            if let glow { world.keepFacing(glow) }
            glow?.position = spot - SIMD3<Float>(0, 0, 0.05)
            glow?.scale = Self.hidden
            if let glow { arch.addChild(glow) }
            stars.append(Star(entity: star, glow: glow))
        }
    }

    /// 找对了一个：一颗星星从它那儿飞到门框上。
    func collect(_ index: Int, from start: SIMD3<Float>) {
        guard stars.indices.contains(index), let mesh = Self.star else { return }
        guard !UIAccessibility.isReduceMotionEnabled else { return light(index) }
        let star = ModelEntity(mesh: mesh, materials: [Self.paint(Self.gold)])
        star.name = "shadow_star"
        star.scale = SIMD3(repeating: Self.starSize)
        star.position = start
        var trail = ParticleEmitterComponent()
        trail.emitterShape = .point
        trail.speed = 0.05
        trail.mainEmitter.birthRate = 80
        trail.mainEmitter.lifeSpan = 0.7
        trail.mainEmitter.size = 0.04
        trail.mainEmitter.color = .constant(.single(UIColor(hex: "#ffe27a")))
        trail.mainEmitter.blendMode = .alpha
        star.components.set(trail)
        world.root.addChild(star)
        flyers.append(Flyer(entity: star, from: start, index: index))
    }

    private func light(_ index: Int) {
        guard stars.indices.contains(index), stars[index].lit == nil else { return }
        stars[index].lit = 0
        stars[index].entity.components.set(OpacityComponent(opacity: 1))
        if var model = stars[index].entity.components[ModelComponent.self] {
            model.materials = [Self.paint(Self.gold)]
            stars[index].entity.components.set(model)
        }
        world.sparkle(at: stars[index].entity.position(relativeTo: nil), size: 0.4, colors: [])
        onLit?(index)
    }

    /// 门打开：光从门里涌出来，光芒慢慢转，星星一起跳。
    func open() {
        guard let arch, opening == nil else { return }
        opening = 0
        // 还在路上的星星直接到位
        for flyer in flyers {
            flyer.entity.removeFromParent()
            light(flyer.index)
        }
        flyers = []
        // 大光团在门框后面，门框和上面的花才看得清；门洞里另有一小团
        if let halo = Self.light("#fff3c4", width: 1) {
            halo.position = [0, 1.15, -0.3]
            halo.scale = Self.hidden
            arch.addChild(halo)
            self.halo = halo
        }
        if let core = Self.light("#fffbe8", width: 1) {
            world.keepFacing(core)
            core.position = Self.corePlace
            core.scale = Self.hidden
            arch.addChild(core)
            self.core = core
        }
        if let material = Self.shineMaterial {
            let rays = ModelEntity(mesh: .generatePlane(width: 2, height: 2), materials: [material])
            rays.name = "shadow_rays"
            rays.position = [0, 1.15, -0.35]
            rays.scale = Self.hidden
            arch.addChild(rays)
            self.rays = rays
        }
        world.sparkle(at: arch.position + SIMD3<Float>(0, 1.2, 0.4), size: 2, colors: [])
    }

    /// 都收起来，门还在，和平常一样。
    func close() {
        for star in stars {
            world.shrinkAway(star.entity)
            if let glow = star.glow { world.shrinkAway(glow) }
        }
        for one in flyers.map(\.entity) + [halo, core, rays].compactMap({ $0 }) { world.shrinkAway(one) }
        stars = []
        flyers = []
        halo = nil
        core = nil
        rays = nil
        opening = nil
        if growing != nil { arch?.scale = .one }
        growing = nil
    }

    // MARK: 每帧

    func update(dt: Float) {
        time += dt
        guard let arch else { return }
        if let t = growing.map({ $0 + dt }) {
            growing = t < Self.growTime ? t : nil
            arch.scale = SIMD3(repeating: t < Self.growTime ? Self.growth(t) : 1)
        }
        stepFlyers(dt, to: arch)
        let still = UIAccessibility.isReduceMotionEnabled
        for i in stars.indices {
            guard let t = stars[i].lit.map({ $0 + dt }) else { continue }
            stars[i].lit = t
            // 刚亮时蹦一下；门打开以后一个接一个轻轻跳
            var size: Float = still ? 1 : 1 + 0.9 * max(0, 1 - t / 0.45)
            if opening != nil, !still { size *= 1 + 0.22 * max(0, sin(time * 5 - Float(i) * 0.7)) }
            stars[i].entity.scale = SIMD3(repeating: Self.starSize * size)
            stars[i].glow?.scale = SIMD3(repeating: Self.starSize * 4 * min(1, t / 0.25) * size)
        }
        guard let t = opening.map({ $0 + dt }) else { return }
        opening = t
        let k = still ? 1 : Self.ease(t / Self.swellTime)
        let breath: Float = still ? 1 : 1 + 0.05 * sin(time * 4)
        halo?.scale = SIMD3(repeating: 5 * k * breath)
        core?.scale = SIMD3(repeating: Self.coreSize * k * breath)
        rays?.scale = SIMD3(repeating: 4.6 * k)
        if !still { rays?.orientation = simd_quatf(angle: time * 0.35, axis: [0, 0, 1]) }
    }

    private func stepFlyers(_ dt: Float, to arch: Entity) {
        var landed: [Int] = []
        for i in flyers.indices {
            flyers[i].time = min(1, flyers[i].time + dt / Self.flyTime)
            let f = flyers[i], k = Self.ease(f.time), to = stars[f.index].entity.position(relativeTo: nil)
            var p = f.from + (to - f.from) * k
            p.y += sin(k * .pi) * min(max(simd_distance(f.from, to) * 0.3, 0.4), 1.6)
            f.entity.position = p
            f.entity.orientation = simd_quatf(angle: -f.time * 2 * .pi, axis: [0, 0, 1])
            if f.time >= 1 { landed.append(f.index) }
        }
        guard !landed.isEmpty else { return }
        for flyer in flyers where flyer.time >= 1 { flyer.entity.removeFromParent() }
        flyers.removeAll { $0.time >= 1 }
        for index in landed { light(index) }
    }

    // MARK: 形状

    private static func paint(_ hex: String) -> UnlitMaterial {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: UIColor(hex: hex))
        return material
    }

    /// 一团柔光。要一直朝着镜头的，交给 world.keepFacing。
    private static func light(_ hex: String, width: Float) -> Entity? {
        guard let material = Mood.light(UIColor(hex: hex)) else { return nil }
        let glow = ModelEntity(mesh: .generatePlane(width: width, height: width), materials: [material])
        glow.name = "shadow_doorlight"
        return glow
    }

    /// 圆一点的五角星，外角到中心 1 米，正面朝 +Z。
    private static let star: MeshResource? = {
        var points: [SIMD3<Float>] = [.zero], triangles: [UInt32] = []
        for k in 0..<10 {
            let a = Float(k) / 10 * 2 * .pi, r: Float = k % 2 == 0 ? 1 : 0.52
            points.append(SIMD3<Float>(sin(a) * r, cos(a) * r, 0))
            triangles += [0, UInt32((k + 1) % 10 + 1), UInt32(k + 1)]
        }
        return StoryBits.sheet(points, triangles, normal: [0, 0, 1])
    }()

    /// 光芒在这一点有多亮，0–1。x、y 从正中间量，到边是 1。十二道，一长一短，越往外越淡，两边也是慢慢淡掉。
    static func shine(x: Float, y: Float) -> Float {
        let r = (x * x + y * y).squareRoot()
        guard r < 1 else { return 0 }
        let turn = atan2(x, y) / (2 * .pi) * 12, near = turn.rounded(), off = abs(turn - near) * 2
        let long = Int(near) % 2 == 0, reach: Float = long ? 1 : 0.74
        let along = max(0, 1 - r / reach), across = max(0, 1 - off / 0.8)
        return 0.85 * along * across * across * (3 - 2 * across)
    }

    /// 光芒的图，第一次开门时画一次。
    private static let shineMaterial: UnlitMaterial? = {
        let side = 256
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for j in 0..<side {
            let y = 1 - (Float(j) + 0.5) / Float(side) * 2
            for i in 0..<side {
                let x = (Float(i) + 0.5) / Float(side) * 2 - 1
                let a = DoorScene.shine(x: x, y: y), k = (j * side + i) * 4
                pixels[k] = UInt8(a * 255)
                pixels[k + 1] = UInt8(a * 250)
                pixels[k + 2] = UInt8(a * 224)
                pixels[k + 3] = UInt8(a * 255)
            }
        }
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let data = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: data,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent),
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return nil }
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: .white, texture: UnlitMaterial.Texture(texture))
        material.blending = .transparent(opacity: 1.0)
        return material
    }()
}
