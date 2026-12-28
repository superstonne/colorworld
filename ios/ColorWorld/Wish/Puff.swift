import Foundation

/// 把一张画的剪影鼓成胖乎乎的立体形状：离边越远越鼓，圆的地方正好鼓成球。和界面无关，可以单独测试。
/// 数字和浏览器试玩版 playground/src/food.js 的 inflate 一致。
struct Puff {
    var positions: [SIMD3<Float>]
    var normals: [SIMD3<Float>]
    /// v 从下往上，和内容包里的模型一样（见 Toon.metal）。正面和背面都是同一张画。
    var uvs: [SIMD2<Float>]
    var indices: [UInt32]
    /// 有多高（米）。底边在 y = 0，左右居中，正面朝 +Z。
    var height: Float

    /// 一把固定的尺子：一格多大（米）、左右的中间在第几格、底边在第几格。
    /// 她画的东西被咬掉一口以后（Draw/），剩下的不能跟着变大、挪地方，就用没咬时的这一把。
    struct Frame: Equatable {
        let scale: Float, middle: Float, base: Float
    }

    /// 鼓得多陡、最多鼓多高（格）。平时鼓得像球，边上直直地立着，从上往下看时，下半边会被肚子挡住；
    /// 她随便画的东西每一笔都要看得见（Draw/），就用这个压平一点。
    struct Relief: Equatable {
        let slope: Float, deep: Float
    }

    /// 剪影缩到这么多格，第一行是纸的最上面，每格 0–1。
    static let columns = 200, rows = 150

    /// 小小一个点也按这么多格宽来缩放，变成小球，不会放大成大球。
    private static let least: Float = 25
    /// 比这还淡的算没画。
    private static let faint: Float = 0.02
    private static let bulge: Float = 0.62

    /// 笔画围起来的空白也算在里面。
    static func fillHoles(_ mask: [Float]) -> [Float] {
        guard mask.count == columns * rows else { return mask }
        var isOutside = [Bool](repeating: false, count: mask.count)
        var todo: [Int] = []
        func visit(_ x: Int, _ y: Int) {
            guard x >= 0, y >= 0, x < columns, y < rows else { return }
            let i = y * columns + x
            guard !isOutside[i], mask[i] < 0.5 else { return }
            isOutside[i] = true
            todo.append(i)
        }
        for x in 0..<columns { visit(x, 0); visit(x, rows - 1) }
        for y in 0..<rows { visit(0, y); visit(columns - 1, y) }
        while let i = todo.popLast() {
            let x = i % columns, y = i / columns
            visit(x - 1, y)
            visit(x + 1, y)
            visit(x, y - 1)
            visit(x, y + 1)
        }
        return mask.indices.map { isOutside[$0] ? mask[$0] : 1 }
    }

    /// 最长的一边是 size 米。什么都没画时是 nil。
    /// skip：边上这么多格不取色，改取再往里一点的。印好的外圈黑线到了侧面会被拉成一条宽带子，所以跳过它。
    /// frame：用这把尺子，不按这张画自己的大小来（size 就不看了）。
    static func make(mask: [Float], size: Float, skip: Float = 0, frame: Frame? = nil, relief: Relief? = nil) -> Puff? {
        guard mask.count == columns * rows, let top = mask.max(), top > faint else { return nil }
        // 四周多留两格：画到纸边上的也鼓得起来。太细太淡的点整体加深，不让它消失
        let pad = 2, w = columns + pad * 2, h = rows + pad * 2, gain = top < 0.75 ? 1 / top : 1
        var f = [Float](repeating: 0, count: w * h)
        for y in 0..<rows { for x in 0..<columns { f[(y + pad) * w + x + pad] = min(mask[y * columns + x] * gain, 1) } }
        let isInside = f.map { $0 >= 0.5 }
        var x0 = w, x1 = 0, y0 = h, y1 = 0
        for y in 0..<h {
            for x in 0..<w where isInside[y * w + x] {
                x0 = min(x0, x); x1 = max(x1, x)
                y0 = min(y0, y); y1 = max(y1, y)
            }
        }
        let u = swell(isInside, w, x0...x1, y0...y1)

        let s = frame?.scale ?? size / max(Float(max(x1 - x0, y1 - y0)), least)
        let middle = frame.map { $0.middle + Float(pad) } ?? Float(x0 + x1) / 2
        var puff = Puff(positions: [], normals: [], uvs: [], indices: [], height: 0)
        var front = [Int: UInt32](), back = [Int: UInt32]()
        func vertex(_ i: Int, _ isFront: Bool) -> UInt32 {
            let shared = isFront || !isInside[i]      // 边上的点前后共用
            if let known = shared ? front[i] : back[i] { return known }
            var x = Float(i % w), y = Float(i / w), z: Float = 0
            if isInside[i] {
                z = lift(u, i, w, relief) * s * (isFront ? 1 : -1)
            } else {
                // 外面的点拉回到轮廓线上，边才圆滑
                let gx = ((x + 1 < Float(w) ? f[i + 1] : 0) - (x > 0 ? f[i - 1] : 0)) / 2
                let gy = ((i + w < f.count ? f[i + w] : 0) - (i >= w ? f[i - w] : 0)) / 2
                let m = gx * gx + gy * gy
                if m > 1e-4 {
                    let k = min((0.5 - f[i]) / m, 0.8 / m.squareRoot())
                    x += gx * k
                    y += gy * k
                }
            }
            let id = UInt32(puff.positions.count)
            puff.positions.append(SIMD3((x - middle) * s, -y * s, z))
            let from = skip > 0 ? inward(SIMD2(x, y), by: skip, f, isInside, w) : SIMD2(x, y)
            let across = (from.x - Float(pad) + 0.5) / Float(columns), down = (from.y - Float(pad) + 0.5) / Float(rows)
            puff.uvs.append(SIMD2(min(max(across, 0), 1), 1 - min(max(down, 0), 1)))
            if shared { front[i] = id } else { back[i] = id }
            return id
        }
        for y in (y0 - 1)...y1 {
            for x in (x0 - 1)...x1 {
                let q = [y * w + x, y * w + x + 1, (y + 1) * w + x + 1, (y + 1) * w + x]
                guard q.contains(where: { isInside[$0] }) else { continue }
                let a = q.map { vertex($0, true) }, b = q.map { vertex($0, false) }
                puff.indices += [a[0], a[2], a[1], a[0], a[3], a[2]]
                puff.indices += [b[0], b[1], b[2], b[0], b[2], b[3]]
            }
        }
        puff.settle(on: frame.map { -($0.base + Float(pad)) * s })
        return puff
    }

    /// p 离轮廓线不到 skip 格时，往里挪到正好 skip 格深的地方。东西太细就少挪一点，不挪到外面去。
    private static func inward(_ p: SIMD2<Float>, by skip: Float, _ f: [Float], _ isInside: [Bool], _ w: Int) -> SIMD2<Float> {
        let h = f.count / w, cx = Int(p.x.rounded()), cy = Int(p.y.rounded())
        var way = SIMD2<Float>(0, 0), near = Float.infinity
        for y in max(cy - 3, 1)...min(cy + 3, h - 2) {
            for x in max(cx - 3, 1)...min(cx + 3, w - 2) {
                let i = y * w + x
                way += SIMD2(Float(x - cx), Float(y - cy)) * f[i]
                guard !isInside[i] else { continue }
                // 这个外面的点对应的轮廓线，和 vertex 里一样算
                let gx = (f[i + 1] - f[i - 1]) / 2, gy = (f[i + w] - f[i - w]) / 2, m = gx * gx + gy * gy
                guard m > 1e-4 else { continue }
                let k = min((0.5 - f[i]) / m, 0.8 / m.squareRoot())
                let gap = SIMD2(Float(x) + gx * k, Float(y) + gy * k) - p
                near = min(near, (gap * gap).sum().squareRoot())
            }
        }
        let length = (way * way).sum().squareRoot()
        guard near < skip, length > 1e-3 else { return p }
        var step = skip - near
        while step > 0.2 {
            let to = p + way * (step / length), x = Int(to.x.rounded()), y = Int(to.y.rounded())
            if x >= 0, y >= 0, x < w, y < h, isInside[y * w + x] { return to }
            step *= 0.7
        }
        return p
    }

    /// 解一个小方程：每格比四周的平均高一点，边上是 0。
    private static func swell(_ isInside: [Bool], _ w: Int, _ across: ClosedRange<Int>, _ down: ClosedRange<Int>) -> [Float] {
        var u = [Float](repeating: 0, count: isInside.count)
        for _ in 0..<160 {
            for y in down {
                for x in across {
                    let i = y * w + x
                    guard isInside[i] else { continue }
                    let around = u[i - 1] + u[i + 1] + u[i - w] + u[i + w]
                    u[i] += 1.9 * ((around + 4) / 4 - u[i])
                }
            }
        }
        return u
    }

    /// 这一格鼓多高（格）。
    private static func lift(_ u: [Float], _ i: Int, _ w: Int, _ relief: Relief?) -> Float {
        let round = max(u[i], 0).squareRoot() * bulge
        guard let relief else { return round }
        // 从 swell 的结果估出离边多远，比直接量的平滑，中间不会起棱
        let half = max(u[i], 0) / 4, gx = (u[i + 1] - u[i - 1]) / 8, gy = (u[i + w] - u[i - w]) / 8, steep = gx * gx + gy * gy
        let away = (steep + half * 2).squareRoot() - steep.squareRoot()
        let flat = relief.deep * (1 - exp(-relief.slope * away / relief.deep))
        return round * flat / max((round * round + flat * flat).squareRoot(), 1e-6)
    }

    /// 落到地上，算好每个点朝哪。floor：地面在哪；没给就是最低的那个点。
    private mutating func settle(on floor: Float?) {
        let low = floor ?? positions.map(\.y).min() ?? 0, high = positions.map(\.y).max() ?? 0
        for i in positions.indices { positions[i].y -= low }
        height = high - low
        smooth()
    }

    /// 重新算每个点朝哪。挪过点以后叫一次。
    mutating func smooth() {
        normals = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for t in stride(from: 0, to: indices.count, by: 3) {
            let i = Int(indices[t]), j = Int(indices[t + 1]), k = Int(indices[t + 2])
            let n = Self.cross(positions[j] - positions[i], positions[k] - positions[i])
            normals[i] += n
            normals[j] += n
            normals[k] += n
        }
        for i in normals.indices {
            let length = (normals[i] * normals[i]).sum().squareRoot()
            normals[i] = length > 0 ? normals[i] / length : SIMD3(0, 0, 1)
        }
    }

    static func cross(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> {
        SIMD3(a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
}
