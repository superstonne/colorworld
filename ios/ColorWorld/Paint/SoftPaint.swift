import simd
import UIKit

/// 天空这种包着整个世界的东西：笔迹原样贴上去会放得很大，整个画面乱成一团。
/// 这里把她的画化成柔和的色带：每一笔都在它原来的高度和位置留下颜色，只是没有硬边；没画到的地方还是原来的样子。
/// 涂色纸文件夹里有 base.png（没涂时的样子）的才这样画，见 Sheet.base。
enum SoftPaint {
    /// 在很小的格子上算，放大后自然是软的。
    static let width = 80, height = 60
    /// 往左右、上下各晕开多少格。横着晕得远，看起来像天边的云霞。
    private static let reach = (x: 12, y: 4)
    /// 碰到一点就看得出颜色：越大，小小的一笔越明显。
    private static let gain: Float = 8

    /// 一层颜色。
    struct Layer {
        /// 每格的颜色（sRGB，预乘），w 是盖住了几成。
        let ink: [SIMD4<Float>]
        /// 最浓时盖住几成底色，和提亮多少。
        let strength: Float, lift: Float
    }

    /// base 是没涂时的颜色，inside 是每格有几成属于这个元素（纸边的框不算）。
    static func blend(base: [SIMD4<Float>], inside: [Float], layers: [Layer]) -> [SIMD4<Float>] {
        // 底色越浅的地方，她的颜色也越浅：天空原来的上深下浅留着
        let pale = base.map { min($0.x, min($0.y, $0.z)) }
        let low = pale.min() ?? 0, span = max((pale.max() ?? 1) - low, 0.001)
        let room = blur(inside.map { SIMD4<Float>(repeating: $0) })
        var out = base
        for layer in layers {
            let soft = blur(layer.ink)
            for i in out.indices where soft[i].w > 0.0001 {
                let cover = min(soft[i].w / max(room[i].x, 0.001), 1)
                let color = soft[i] / soft[i].w
                let light = layer.lift + 0.5 * (pale[i] - low) / span
                let tint: SIMD4<Float> = color + (SIMD4<Float>(repeating: 1) - color) * light
                let amount: Float = layer.strength * (1 - exp(-gain * cover))
                out[i] += (tint - out[i]) * amount
            }
        }
        return out
    }

    /// 连着平均三次，接近高斯模糊。
    private static func blur(_ cells: [SIMD4<Float>]) -> [SIMD4<Float>] {
        var now = cells
        for _ in 0..<3 {
            now = average(now, count: width, step: 1, lines: height, lineStep: width, reach: reach.x)
            now = average(now, count: height, step: width, lines: width, lineStep: 1, reach: reach.y)
        }
        return now
    }

    private static func average(_ cells: [SIMD4<Float>], count: Int, step: Int, lines: Int, lineStep: Int, reach: Int) -> [SIMD4<Float>] {
        var out = cells
        let share = 1 / Float(reach * 2 + 1)
        for line in 0..<lines {
            let start = line * lineStep
            for i in 0..<count {
                var sum = SIMD4<Float>.zero
                for j in max(0, i - reach)...min(count - 1, i + reach) { sum += cells[start + j * step] }
                out[start + i * step] = sum * share
            }
        }
        return out
    }

    // MARK: 图片

    /// 把图片缩成小格子，第一行是最上面。mask 只留下这些地方。
    static func cells(of image: CGImage, mask: CGImage? = nil) -> [SIMD4<Float>]? {
        let k = 4   // 先缩到 4 倍大再平均，细线不会漏掉
        guard let context = Paper.makeContext(width: width * k, height: height * k), let data = context.data else { return nil }
        context.interpolationQuality = .high
        let all = Paper.bounds(context)
        if let mask { context.clip(to: all, mask: mask) }
        context.draw(image, in: all)
        var out = [SIMD4<Float>](repeating: .zero, count: width * height)
        for y in 0..<(height * k) {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<(width * k) {
                let p = row[x]
                let r = Float(p >> 16 & 0xff), g = Float(p >> 8 & 0xff), b = Float(p & 0xff), a = Float(p >> 24)
                out[y / k * width + x / k] += SIMD4<Float>(r, g, b, a)
            }
        }
        let share = 1 / Float(255 * k * k)
        return out.map { $0 * share }
    }

    /// 小格子放大成整张贴图，不透明。
    static func image(_ cells: [SIMD4<Float>], scale: CGFloat) -> CGImage? {
        guard let small = Paper.makeContext(width: width, height: height), let data = small.data,
              let context = Paper.makeContext(scale: scale) else { return nil }
        for y in 0..<height {
            let row = (data + y * small.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width {
                let c = cells[y * width + x].clamped(lowerBound: .zero, upperBound: SIMD4<Float>(repeating: 1)) * 255
                let r = UInt32(c.x + 0.5), g = UInt32(c.y + 0.5), b = UInt32(c.z + 0.5)
                row[x] = 0xff00_0000 | r << 16 | g << 8 | b
            }
        }
        guard let image = small.makeImage() else { return nil }
        // 先铺一层不插值的，插值时最边上才不会透明
        for quality in [CGInterpolationQuality.none, .high] {
            context.interpolationQuality = quality
            context.draw(image, in: Paper.bounds(context))
        }
        return context.makeImage()
    }
}
