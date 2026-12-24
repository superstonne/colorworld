import simd
import UIKit

/// 天空这种包着整个世界的东西：笔迹原样贴上去会放得很大，整个画面乱成一团。
/// 这里把她的画化成柔和的色带：每一笔都在它原来的高度和位置留下颜色，只是没有硬边；没画到的地方还是原来的样子。
/// 涂色纸文件夹里有 base.png（没涂时的样子）的才这样画，见 Sheet.base。
///
/// 颜色叠在一起时不能发灰：直接平均，红加绿会变成泥色。所以同一种颜色先各自晕开，再让每个地方最多的那种颜色做主；
/// 还是混淡了的，补回鲜艳，补不回来的变白，像云，不像泥。
enum SoftPaint {
    /// 在很小的格子上算，放大后自然是软的。
    static let width = 80, height = 60
    /// 往左右、上下各晕开多少格。横着晕得远，看起来像天边的云霞。
    private static let reach = (x: 8, y: 4)
    /// 碰到一点就看得出颜色：越大，小小的一笔越明显。
    private static let gain: Float = 20
    /// 颜色按色相分成几种，最后再加一种：黑白灰。
    private static let hues = 12
    /// 混淡了最多补回几倍鲜艳：颜色和颜色之间，颜色和天空之间（太多会冒出荧光色的边）。
    private static let revive: (inks: Float, sky: Float) = (1.7, 1.2)

    /// 一层颜色。
    struct Layer {
        /// 每种颜色一张，每格是它的颜色（sRGB，预乘），w 是盖住了几成。
        let inks: [[SIMD4<Float>]]
        /// 最浓时盖住几成底色，和提亮多少。
        let strength: Float, lift: Float
    }

    /// base 是没涂时的颜色，inside 是每格有几成属于这个元素（纸边的框不算）。
    static func blend(base: [SIMD4<Float>], inside: [Float], layers: [Layer]) -> [SIMD4<Float>] {
        guard layers.contains(where: { !$0.inks.isEmpty }) else { return base }
        // 底色越浅的地方，她的颜色也越浅：天空原来的上深下浅留着
        let pale: [Float] = base.map { min($0.x, min($0.y, $0.z)) }
        let low = pale.min() ?? 0, span = max((pale.max() ?? 1) - low, 0.001)
        let room = blur(inside.map { SIMD4<Float>(repeating: $0) })
        let white = SIMD4<Float>(repeating: 1)
        var out = base
        for layer in layers {
            let soft = layer.inks.map(blur)
            for i in out.indices {
                var sum = SIMD4<Float>.zero, weight: Float = 0, vivid: Float = 0, cover: Float = 0
                for ink in soft where ink[i].w > 0.00001 {
                    let color = ink[i] / ink[i].w
                    let c: Float = min(ink[i].w / max(room[i].x, 0.001), 1)
                    // 先看得见再比多少，小小一笔旁边有大片颜色时也不会没了
                    let seen: Float = 1 - exp(-gain * c)
                    let share: Float = seen * seen.squareRoot()
                    sum += color * share
                    weight += share
                    vivid += chroma(color) * share
                    cover += c
                }
                guard weight > 0.000001 else { continue }
                let color = clean(sum / weight, vivid: vivid / weight, most: revive.inks)
                let light: Float = layer.lift + 0.5 * (pale[i] - low) / span
                let tint: SIMD4<Float> = color + (white - color) * light
                let amount: Float = layer.strength * (1 - exp(-gain * min(cover, 1)))
                let want: Float = chroma(out[i]) * (1 - amount) + chroma(tint) * amount
                let mixed: SIMD4<Float> = out[i] + (tint - out[i]) * amount
                out[i] = clean(mixed, vivid: want, most: revive.sky)
            }
        }
        // 两种颜色交界的地方再抹匀一点。只抹她加上去的，天空原来的渐变不动
        var added = [SIMD4<Float>](repeating: .zero, count: base.count)
        for i in base.indices { added[i] = out[i] - base[i] }
        let full = [SIMD4<Float>](repeating: white, count: base.count)
        let sum = smooth(added, x: 2, y: 1, times: 2), share = smooth(full, x: 2, y: 1, times: 2)
        for i in base.indices { out[i] = base[i] + sum[i] / share[i] }
        return out
    }

    /// 有多鲜艳：0 是灰。
    private static func chroma(_ c: SIMD4<Float>) -> Float {
        max(c.x, max(c.y, c.z)) - min(c.x, min(c.y, c.z))
    }

    /// 混完应该有 vivid 这么鲜艳：不够就补，最多 most 倍；还差的变白。
    private static func clean(_ c: SIMD4<Float>, vivid: Float, most: Float) -> SIMD4<Float> {
        let have = chroma(c)
        guard vivid > have else { return c }
        let times: Float = min(vivid / max(have, 0.0001), most)
        let middle: Float = (max(c.x, max(c.y, c.z)) + min(c.x, min(c.y, c.z))) / 2
        let gray = SIMD4<Float>(repeating: middle), white = SIMD4<Float>(repeating: 1)
        let back: SIMD4<Float> = gray + (c - gray) * times
        let lost: Float = max(vivid - have * times, 0)
        return back + (white - back) * min(lost * 0.5, 1)
    }

    /// 连着平均三次，接近高斯模糊。
    private static func blur(_ cells: [SIMD4<Float>]) -> [SIMD4<Float>] {
        smooth(cells, x: reach.x, y: reach.y, times: 3)
    }

    private static func smooth(_ cells: [SIMD4<Float>], x: Int, y: Int, times: Int) -> [SIMD4<Float>] {
        var now = cells
        for _ in 0..<times {
            now = average(now, count: width, step: 1, lines: height, lineStep: width, reach: x)
            now = average(now, count: height, step: width, lines: width, lineStep: 1, reach: y)
        }
        return now
    }

    /// 每格换成前后 reach 格的平均，边外算 0。窗口一格格往前挪，不用每格都从头加。
    private static func average(_ cells: [SIMD4<Float>], count: Int, step: Int, lines: Int, lineStep: Int, reach: Int) -> [SIMD4<Float>] {
        var out = cells
        let share = 1 / Float(reach * 2 + 1)
        for line in 0..<lines {
            let start = line * lineStep
            var sum = SIMD4<Float>.zero
            for j in 0..<min(reach, count) { sum += cells[start + j * step] }
            for i in 0..<count {
                if i + reach < count { sum += cells[start + (i + reach) * step] }
                if i - reach - 1 >= 0 { sum -= cells[start + (i - reach - 1) * step] }
                out[start + i * step] = sum * share
            }
        }
        return out
    }

    // MARK: 图片

    /// 把图片缩成小格子，第一行是最上面。
    static func cells(of image: CGImage) -> [SIMD4<Float>]? {
        var out = [SIMD4<Float>](repeating: .zero, count: width * height)
        guard scan(image, mask: nil, { cell, color in out[cell] += color }) else { return nil }
        return out
    }

    /// 同样缩小，但是每种颜色分开放，见 Layer.inks。mask 只留下这些地方。
    static func inks(of image: CGImage, mask: CGImage? = nil) -> [[SIMD4<Float>]]? {
        var out = [[SIMD4<Float>]](repeating: [], count: hues + 1)
        let done = scan(image, mask: mask) { cell, color in
            guard color.w > 0 else { return }
            let kind = hue(color / color.w)
            if out[kind].isEmpty { out[kind] = [SIMD4<Float>](repeating: .zero, count: width * height) }
            out[kind][cell] += color
        }
        return done ? out.filter { !$0.isEmpty } : nil
    }

    /// 这个颜色算哪一种；最后一种是黑白灰。
    static func hue(_ c: SIMD4<Float>) -> Int {
        let top = max(c.x, max(c.y, c.z)), much = chroma(c)
        guard much >= 0.12 else { return hues }
        var h: Float
        if top == c.x { h = (c.y - c.z) / much } else if top == c.y { h = (c.z - c.x) / much + 2 } else { h = (c.x - c.y) / much + 4 }
        if h < 0 { h += 6 }
        return Int(h / 6 * Float(hues) + 0.5) % hues
    }

    /// 缩小着读一遍图片，每个点告诉 body 它在哪个格子、给这个格子添多少颜色。
    private static func scan(_ image: CGImage, mask: CGImage?, _ body: (Int, SIMD4<Float>) -> Void) -> Bool {
        let k = 4   // 先缩到 4 倍大再平均，细线不会漏掉
        guard let context = Paper.makeContext(width: width * k, height: height * k), let data = context.data else { return false }
        context.interpolationQuality = .high
        let all = Paper.bounds(context)
        if let mask { context.clip(to: all, mask: mask) }
        context.draw(image, in: all)
        let share = 1 / Float(255 * k * k)
        for y in 0..<(height * k) {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<(width * k) {
                let p = row[x]
                let r = Float(p >> 16 & 0xff), g = Float(p >> 8 & 0xff), b = Float(p & 0xff), a = Float(p >> 24)
                body(y / k * width + x / k, SIMD4<Float>(r, g, b, a) * share)
            }
        }
        return true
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
