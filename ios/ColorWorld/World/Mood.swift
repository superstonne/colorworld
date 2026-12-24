import RealityKit
import UIKit

/// 画面的主次：还没涂的背景是淡灰的、线又细又浅；主角纯白、描边清楚，脚下有一圈柔光。
/// 涂过的东西恢复原色，在灰色的世界里一下就跳出来。
/// 数字和浏览器试玩版 playground/src/rules.js 的 tones、glow 一致。
@MainActor
final class Mood {
    typealias RGB = SIMD3<Float>

    /// 没涂的背景是什么灰（sRGB），按元素 id 去掉数字找，再按下划线前面的部分找。
    private static let tones: [String: RGB] = [
        "sky": [0.95, 0.93, 0.98], "cloud": [0.95, 0.95, 0.99], "cloud_base": [0.88, 0.89, 0.96], "mountain": [0.8, 0.82, 0.91],
        "grass": [0.84, 0.86, 0.91], "sand": [0.88, 0.88, 0.93], "path": [0.93, 0.93, 0.96], "river": [0.71, 0.78, 0.89],
        "pond": [0.71, 0.78, 0.89], "lily": [0.8, 0.84, 0.89], "tree": [0.74, 0.77, 0.84], "apple": [0.76, 0.79, 0.86],
        "orange": [0.76, 0.79, 0.86], "banana": [0.76, 0.79, 0.86], "tuft": [0.73, 0.76, 0.83], "flower": [0.86, 0.86, 0.92],
        "sun": [0.92, 0.92, 0.95], "moon": [0.92, 0.92, 0.95], "star": [0.92, 0.92, 0.95],
    ]
    private static let other: RGB = [0.85, 0.86, 0.93]
    /// 岛底下的云、泥土这些不能涂的布景。
    static let rest: RGB = [0.9, 0.91, 0.97]
    /// 天空只褪掉这么多颜色，留一点淡淡的蓝，不阴沉。
    private static let skyQuiet: Float = 0.62

    /// 这个元素没涂时的底色，和褪掉几成颜色。
    static func quiet(_ id: String) -> (tone: RGB, amount: Float) {
        let base = id.trimmingCharacters(in: .decimalDigits)
        let first = base.split(separator: "_").first.map(String.init) ?? base
        // App 里的明暗是按线性光算的，比试玩版亮一点，压暗半成，主角才同样跳得出来
        return base == "sky" ? (tones[base] ?? other, skyQuiet) : ((tones[base] ?? tones[first] ?? other) * 0.95, 1)
    }

    // MARK: 主角脚下的柔光

    /// scale 是身体的几倍大；least 是在画面上至少多大（点）；pulse 秒呼吸一次；lift 离地多高（米）。
    private static let scale: Float = 2, least: Float = 96, alpha: Float = 0.9, pulse: Float = 2.6, lift: Float = 0.06
    /// 正在请孩子涂某一个时，别的只剩几成亮。
    private static let others: Float = 0.3
    private var glows: [String: Entity] = [:]

    /// 一样东西现在在哪、多大、脚底多高、会不会飞。
    struct Spot {
        let center: SIMD3<Float>, size: Float, foot: SIMD3<Float>, isAir: Bool
    }

    /// 给一个还没涂的东西点上光。会飞的衬在身后、朝着镜头；别的平铺在脚下，像聚光灯照着它。
    func lightUp(_ id: String, isAir: Bool, in root: Entity) {
        guard glows[id] == nil, let material = Self.material else { return }
        let glow = ModelEntity(mesh: isAir ? .generatePlane(width: 1, height: 1) : .generatePlane(width: 1, depth: 1), materials: [material])
        if isAir { glow.components.set(BillboardComponent()) }
        glow.name = "shadow_glow"
        glow.components.set(OpacityComponent(opacity: 0))
        root.addChild(glow)
        glows[id] = glow
    }

    func putOut(_ id: String) { glows.removeValue(forKey: id)?.removeFromParent() }

    /// 每帧：跟着主角走，很远很小时也看得见。invited 是正在请孩子涂的那个。
    func step(time: Float, invited: String?, spot: (String) -> Spot?, eye: SIMD3<Float>, halfView: Float, viewHeight: Float) {
        for (k, id) in glows.keys.sorted().enumerated() {
            guard let glow = glows[id], let at = spot(id) else { continue }
            let away = at.center - eye, far = max(simd_length(away), 0.01)
            let size = max(at.size * Self.scale, Self.least / max(viewHeight, 1) * 2 * far * tan(halfView))
            glow.position = at.isAir ? at.center + away / far * at.size * 0.5 : at.foot + SIMD3(0, Self.lift, 0)
            glow.scale = SIMD3(repeating: size)
            let wave = UIAccessibility.isReduceMotionEnabled ? 1 : 0.72 + 0.28 * sin(time / Self.pulse * 2 * .pi + Float(k + 1) * 1.7)
            glow.components.set(OpacityComponent(opacity: Self.alpha * wave * (invited == nil || invited == id ? 1 : Self.others)))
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
        return material
    }
}
