import RealityKit
import UIKit

/// 画面的主次：还没涂的背景是奶白的、线又细又浅；主角纯白、描边清楚，脚下有一圈柔光。
/// 涂过的东西恢复原色，在奶白的世界里一下就跳出来。
/// 数字和浏览器试玩版 playground/src/rules.js 的 tones、glow 一致。
@MainActor
final class Mood {
    typealias RGB = SIMD3<Float>

    /// 没涂的背景是什么颜色（sRGB）：奶白黏土，各种东西只差一点点。每样东西自己的写在内容包的 tone 里，没写的用这个。
    private static let other: RGB = [0.965, 0.95, 0.925]
    /// 岛底下的云、泥土这些不能涂的布景。
    static let rest: RGB = [0.95, 0.945, 0.94]
    /// 天空只褪掉这么多颜色，留一点淡淡的蓝，不阴沉。
    private static let skyQuiet: Float = 0.62

    /// 这个元素没涂时的底色，和褪掉几成颜色。
    static func quiet(_ element: WorldPack.Element?) -> (tone: RGB, amount: Float) {
        (element?.tone?.vec3 ?? other, element?.place == .sky ? skyQuiet : 1)
    }

    // MARK: 主角脚下的柔光

    /// scale 是身体的几倍大；least 是在画面上至少多大（点）；pulse 秒呼吸一次，只轻轻地亮暗一点，不然看着像底座在闪。
    private static let scale: Float = 2, least: Float = 96, alpha: Float = 0.9, pulse: Float = 4
    /// 平铺的光离地多高（米）。比它低的脚会被光盖住，描边发黄发毛，所以只比小路高一点点。
    static let lift: Float = 0.024
    /// 正在请孩子涂某一个时，别的只剩几成亮。
    private static let others: Float = 0.3
    private var glows: [String: Entity] = [:]
    /// 每团光亮到几成了；正在熄的留到全暗了再拿走。
    private var levels: [String: Float] = [:]
    private var leaving: Set<String> = []
    /// 别的主角现在剩几成亮，请到谁、换到谁都慢慢变。
    private var shares: [String: Float] = [:]

    /// 一样东西现在在哪、多大、脚底多高、会不会飞。
    struct Spot {
        let center: SIMD3<Float>, size: Float, foot: SIMD3<Float>, isAir: Bool
    }

    /// 给一个还没涂的东西点上光。会飞的衬在身后、朝着镜头；别的平铺在脚下，像聚光灯照着它。
    func lightUp(_ id: String, isAir: Bool, in root: Entity) {
        leaving.remove(id)
        guard glows[id] == nil, let material = Self.material else { return }
        let glow = ModelEntity(mesh: isAir ? .generatePlane(width: 1, height: 1) : .generatePlane(width: 1, depth: 1), materials: [material])
        glow.name = "shadow_glow"
        glow.components.set(OpacityComponent(opacity: 0))
        if !isAir { glow.components.set(Toon.sheetOrder(1)) }      // 和脚下的影子片几乎一样高，先后写死
        root.addChild(glow)
        glows[id] = glow
    }

    func putOut(_ id: String) { if glows[id] != nil { leaving.insert(id) } }

    /// 每帧：跟着主角走，很远很小时也看得见。invited 是正在请孩子涂的那个。
    func step(time: Float, dt: Float, invited: String?, spot: (String) -> Spot?, eye: SIMD3<Float>, halfView: Float, viewHeight: Float) {
        for (k, id) in glows.keys.sorted().enumerated() {
            guard let glow = glows[id], let at = spot(id) else { continue }
            let isLeaving = leaving.contains(id), level = min(max(levels[id, default: 0] + (isLeaving ? -dt : dt) / 0.4, 0), 1)
            levels[id] = level
            if isLeaving, level <= 0 {
                glow.removeFromParent()
                glows[id] = nil
                levels[id] = nil
                shares[id] = nil
                leaving.remove(id)
                continue
            }
            let goal: Float = invited == nil || invited == id ? 1 : Self.others
            let share = shares[id, default: goal] + (goal - shares[id, default: goal]) * min(1, dt * 6)
            shares[id] = share
            let away = at.center - eye, far = max(simd_length(away), 0.01)
            let size = max(at.size * Self.scale, Self.least / max(viewHeight, 1) * 2 * far * tan(halfView))
            glow.position = at.isAir ? at.center + away / far * at.size * 0.5 : at.foot + SIMD3(0, Self.lift, 0)
            glow.scale = SIMD3(repeating: size)
            if at.isAir { glow.orientation = Facing.turn(from: glow.position, to: eye) }
            let wave = UIAccessibility.isReduceMotionEnabled ? 1 : 0.92 + 0.08 * sin(time / Self.pulse * 2 * .pi + Float(k + 1) * 1.7)
            glow.components.set(OpacityComponent(opacity: Self.alpha * wave * level * share))
        }
    }

    private static let material = light(UIColor(red: 1, green: 0.97, blue: 0.8, alpha: 1))

    /// 中间亮、边上透明的一团光。
    static func light(_ color: UIColor) -> UnlitMaterial? {
        let side = 128
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let stops: [(at: CGFloat, alpha: CGFloat)] = [(0, 1), (0.45, 0.75), (0.7, 0.3), (1, 0)]
        let colors = stops.map { color.withAlphaComponent($0.alpha).cgColor }
        guard let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: stops.map(\.at)) else { return nil }
        let middle = CGPoint(x: side / 2, y: side / 2)
        context.drawRadialGradient(gradient, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: CGFloat(side) / 2, options: [])
        guard let image = context.makeImage(),
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return nil }
        // 不过曝光那一道，光才比地面亮，不会发黄发脏
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: .white, texture: UnlitMaterial.Texture(texture))
        material.blending = .transparent(opacity: 1.0)
        material.writesDepth = false      // 和影子片叠在一起不互相挡，见 Toon.dull
        return material
    }
}
