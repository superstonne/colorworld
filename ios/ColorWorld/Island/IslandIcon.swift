#if canImport(UIKit)
import CoreGraphics
#endif
import Foundation
import simd

/// 托盘里的小图：拿岛上真的那个形状，包上花纹，从斜上方画一张。画出来是什么样，放下去就是什么样。
/// 自己一个点一个点算，不用显卡，可以单独测试；小样在 ios/tools/island/icons.py，两边是同一套算法。
enum IslandIcon {
    /// 从哪边看：转多少、低头多少。
    private static func angle(_ kind: IslandKind) -> (yaw: Float, pitch: Float) {
        switch kind {
        case .door: return (0.32, 0.22)
        case .fence: return (0.3, 0.3)
        case .roof: return (0.55, 0.3)
        default: return (0.55, 0.45)
        }
    }

    /// 要画的形状；屋顶下面垫一圈没有花纹的矮墙，才看得出是屋顶。
    private static func shapes(_ kind: IslandKind) -> [(shape: IslandShape, isPlain: Bool)] {
        var grid = IslandGrid(size: 4, height: 2, most: 9)
        let c = IslandCell(1, 0, 1)
        switch kind {
        case .roof:
            let cells = [c, IslandCell(2, 0, 1), IslandCell(1, 0, 2), IslandCell(2, 0, 2)]
            for one in cells { grid.put(IslandPiece(kind: .roof), at: one) }
            let low = grid.corner(c)
            var walls = IslandShape()
            walls.box(low + SIMD3(0.12, -0.6, 0.12), low + SIMD3(1.88, 0, 1.88))
            return [(IslandShape.make(cells, in: grid), false), (walls, true)]
        case .door:
            grid.put(IslandPiece(kind: .door, turn: 1), at: c)
            // 门开着一半，一看就是门。合页的位置和 IslandScene.hang 一样
            let open: Float = 1 - .pi / 2, at = grid.floor(c) + SIMD3(0.495 - IslandShape.post, 0, 0)
            return [(IslandShape.make([c], in: grid), false), (IslandShape.leaf.swung(open, at: at), false)]
        case .stairs:
            grid.put(IslandPiece(kind: .stairs, turn: 2), at: c)
        case .fence:
            // 正面朝着看的人，尖头才一个个数得出来
            grid.put(IslandPiece(kind: .fence, turn: 1), at: c)
        case .thing:
            return []
        default:
            grid.put(IslandPiece(kind: kind), at: c)
        }
        return [(IslandShape.make([c], in: grid), false)]
    }

    /// paint 要的花纹有几个点见方，每个点四个字节。
    static let grain = 256

    // 安卓用同一套算法画小图，图片从 Kotlin 那边来（shared/core），所以这一段只给苹果
    #if canImport(UIKit)
    /// 花纹缩成 grain 见方的点。
    private static func read(_ image: CGImage) -> [UInt8]? {
        var dots = [UInt8](repeating: 255, count: grain * grain * 4)
        let isDone = dots.withUnsafeMutableBytes { raw -> Bool in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: raw.baseAddress, width: grain, height: grain, bitsPerComponent: 8, bytesPerRow: grain * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: grain, height: grain))
            return true
        }
        return isDone ? dots : nil
    }

    /// picture 是这种东西的花纹（正方形）。
    static func draw(_ kind: IslandKind, picture: CGImage, side: Int = 192) -> CGImage? {
        guard let dots = read(picture), let data = paint(kind, dots, side: side), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    #endif

    /// 每个点画成 2×2 个再缩小，边上才光滑。
    private static let fine = 2

    static func paint(_ kind: IslandKind, _ dots: [UInt8], side: Int) -> [UInt8]? {
        let parts = shapes(kind), wide = side * fine, (yaw, pitch) = angle(kind)
        let right = SIMD3<Float>(cos(yaw), 0, -sin(yaw))
        let up = SIMD3<Float>(-sin(yaw) * sin(pitch), cos(pitch), -cos(yaw) * sin(pitch))
        let near = SIMD3<Float>(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
        // 转到画面上，再放大到正好占满
        let turned = parts.map { part in part.shape.positions.map { SIMD3(simd_dot($0, right), simd_dot($0, up), simd_dot($0, near)) } }
        let all = turned.flatMap { $0 }
        guard let x0 = all.map(\.x).min(), let x1 = all.map(\.x).max(), let y0 = all.map(\.y).min(), let y1 = all.map(\.y).max(), x1 > x0, y1 > y0 else { return nil }
        let scale = Float(wide) * 0.94 / max(x1 - x0, y1 - y0), middle = SIMD2((x0 + x1) / 2, (y0 + y1) / 2)

        var colors = [SIMD3<Float>](repeating: .zero, count: wide * wide)
        var deep = [Float](repeating: -.infinity, count: wide * wide)
        let half = Float(wide) / 2
        let low = SIMD3<Float>(0.74, 0.70, 0.78), sky = SIMD3<Float>(0.83, 0.835, 0.92), warm = SIMD3<Float>(1.045, 1.02, 0.98)
        let light = simd_normalize(SIMD3<Float>(-0.62, 0.8, 0.42))
        for (part, points) in zip(parts, turned) {
            let shape = part.shape
            for t in stride(from: 0, to: shape.indices.count, by: 3) {
                let ids = [Int(shape.indices[t]), Int(shape.indices[t + 1]), Int(shape.indices[t + 2])]
                let n = shape.normals[ids[0]]
                guard simd_dot(n, near) > 0 else { continue }
                // 明暗和岛上的一样，见 ToonShared.h 的 toonShade
                let high = n.y * 0.5 + 0.5, k = min(max((simd_dot(n, light) + 0.15) / 0.9, 0), 1), lit = k * k * (3 - 2 * k)
                let cool: SIMD3<Float> = simd_mix(low, sky, SIMD3<Float>(repeating: high))
                let shade: SIMD3<Float> = simd_mix(cool, warm, SIMD3<Float>(repeating: lit))
                let p = ids.map { i -> SIMD2<Float> in
                    let x = (points[i].x - middle.x) * scale, y = (points[i].y - middle.y) * scale
                    return SIMD2<Float>(half + x, half - y)
                }
                let a = p[1] - p[0], b = p[2] - p[0], area = a.x * b.y - b.x * a.y
                guard abs(area) > 1e-5 else { continue }
                let xs = [p[0].x, p[1].x, p[2].x], ys = [p[0].y, p[1].y, p[2].y]
                let left = max(Int(xs.min() ?? 0), 0), far = min(Int(xs.max() ?? 0) + 1, wide - 1)
                let top = max(Int(ys.min() ?? 0), 0), bottom = min(Int(ys.max() ?? 0) + 1, wide - 1)
                guard left <= far, top <= bottom else { continue }
                let z = SIMD3(points[ids[0]].z, points[ids[1]].z, points[ids[2]].z)
                let u = SIMD3(shape.uvs[ids[0]].x, shape.uvs[ids[1]].x, shape.uvs[ids[2]].x), v = SIMD3(shape.uvs[ids[0]].y, shape.uvs[ids[1]].y, shape.uvs[ids[2]].y)
                for y in top...bottom {
                    for x in left...far {
                        let q = SIMD2<Float>(Float(x) + 0.5, Float(y) + 0.5) - p[0]
                        let s = (q.x * b.y - b.x * q.y) / area, r = (a.x * q.y - q.x * a.y) / area
                        let w = SIMD3<Float>(1 - s - r, s, r)
                        guard w.x >= -1e-4, w.y >= -1e-4, w.z >= -1e-4 else { continue }
                        let d = simd_dot(w, z), at = y * wide + x
                        guard d > deep[at] else { continue }
                        deep[at] = d
                        var color = SIMD3<Float>(repeating: 0.93)
                        if !part.isPlain {
                            let across = Int(simd_dot(w, u) * Float(grain)), down = Int((1 - simd_dot(w, v)) * Float(grain))
                            let i = min(max(across, 0), grain - 1), j = min(max(down, 0), grain - 1)
                            let o = (j * grain + i) * 4
                            color = SIMD3<Float>(Float(dots[o]), Float(dots[o + 1]), Float(dots[o + 2])) / Float(255)
                        }
                        colors[at] = simd_min(color * shade, SIMD3<Float>(repeating: 1))
                    }
                }
            }
        }

        // 外面描一圈线，和线稿一样
        var isOn = deep.map { $0 > -.infinity }
        let body = isOn, thick = max(side * fine / 90, 1), ink = SIMD3<Float>(0.45, 0.36, 0.38)
        for y in 0..<wide {
            for x in 0..<wide where body[y * wide + x] {
                let isEdge = x == 0 || y == 0 || x == wide - 1 || y == wide - 1
                    || !body[y * wide + x - 1] || !body[y * wide + x + 1] || !body[(y - 1) * wide + x] || !body[(y + 1) * wide + x]
                guard isEdge else { continue }
                for dy in -thick...thick {
                    for dx in -thick...thick where dx * dx + dy * dy <= thick * thick {
                        let i = x + dx, j = y + dy
                        guard i >= 0, j >= 0, i < wide, j < wide, !body[j * wide + i] else { continue }
                        isOn[j * wide + i] = true
                        colors[j * wide + i] = ink
                    }
                }
            }
        }

        var out = [UInt8](repeating: 0, count: side * side * 4)
        for y in 0..<side {
            for x in 0..<side {
                var sum = SIMD3<Float>.zero, count: Float = 0
                for j in 0..<fine {
                    for i in 0..<fine {
                        let at = (y * fine + j) * wide + x * fine + i
                        if isOn[at] {
                            sum += colors[at]
                            count += 1
                        }
                    }
                }
                let c = sum / Float(fine * fine) * 255, o = (y * side + x) * 4
                out[o] = UInt8(c.x)
                out[o + 1] = UInt8(c.y)
                out[o + 2] = UInt8(c.z)
                out[o + 3] = UInt8(count / Float(fine * fine) * 255)
            }
        }
        return out
    }
}
