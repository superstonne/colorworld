import Foundation
import simd

// 草、花、叶长在哪由内容包里的 lush.json、lush.bin 给（playground/tools/bake-lush.mjs 算好的），这里把它们变成网格。
// 只有纯计算，在后台做。App 不认识任何一个世界：没有 lush.json 的世界就没有新画面。

/// lush.json。
struct LushPlan: Decodable {
    struct Patch: Decodable {
        let kind: LushKind
        /// 颜色从哪个元素的画上取；它活过来了才长出来。
        let paper: String
        /// 跟着哪个元素一起晃（树叶跟着树）。
        let follow: String?
        let first: Int, count: Int
    }
    struct View: Decodable {
        let target: [Float]
        let distance: Float, pitch: Float, yaw: Float
        var pose: CameraPose { CameraPose(target: target.vec3, distance: distance, pitch: pitch, yaw: yaw) }
    }
    let version: Int
    /// 岸边图的边长（像素），盖住 15 米见方、中心在原点。
    let shorePixels: Int
    let records: Int
    let patches: [Patch]
    /// 平铺在地上的（去掉末尾的数字）：柔影从地面图里查。
    let ground: [String]
    let water: [String]
    let sky: String?
    /// 岛底下的云海在 scene.usdz 里叫什么。
    let sea: String?
    /// 涂好的东西颜色深浅变化有多明显。
    let grain: [String: Float]
    /// lush-form.bin 里有哪些：元素的纹路坐标；磨圆的日月星（元素名）和软云（soft_元素名）的网。没有就照旧。
    let skins: [String: LushForm.Span]?
    let nets: [String: LushForm.NetSpan]?
    /// 走进草里看时镜头在哪。
    let walk: View?
    /// 演示用的几个镜头。
    let demoViews: [String: View]?

    func grain(of id: String, isActor: Bool) -> Float {
        let base = id.trimmingCharacters(in: .decimalDigits)
        return (isActor ? grain["actors"] : grain[base]) ?? grain["usual"] ?? 0.6
    }

    func isGround(_ id: String) -> Bool { ground.contains(id.trimmingCharacters(in: .decimalDigits)) }

    /// 给世界的文件夹，或者直接给 lush.json。
    static func load(_ place: URL) -> LushPlan? {
        guard let data = try? Data(contentsOf: place.pathExtension == "json" ? place : place.appendingPathComponent("lush.json")),
              let plan = try? JSONDecoder().decode(LushPlan.self, from: data), plan.version == 1 else { return nil }
        return plan
    }
}

/// 一丛草、一朵花、一片叶子：根在哪、在纸上取哪里的颜色、多大、朝哪。
struct LushRoot {
    static let bytes = 16
    let at: SIMD3<Float>, paper: SIMD2<Float>, normal: SIMD3<Float>
    /// 随机数和大小（÷ 0.3 米），存成 0~255 直接放进顶点。
    let seed: UInt8, size: UInt8
    /// 草：1 是长在岛边往外垂的；叶子：1~255 是香蕉叶朝哪边长；0 是普通的。
    let extra: UInt8

    /// 小端：x y z u v 各 2 字节，extra、seed 各 1 字节，size 1 字节，朝向 3 个有符号字节。
    init(_ raw: UnsafeRawBufferPointer, at o: Int) {
        func word(_ k: Int) -> Float { Float(UInt16(raw[o + k * 2]) | UInt16(raw[o + k * 2 + 1]) << 8) / 65535 }
        func side(_ k: Int) -> Float { Float(Int8(bitPattern: raw[o + 13 + k])) / 127 }
        at = SIMD3<Float>(word(0) - 0.5, word(1) - 0.5, word(2) - 0.5) * 16
        paper = SIMD2<Float>(word(3), word(4))
        extra = raw[o + 10]
        seed = raw[o + 11]
        size = raw[o + 12]
        normal = SIMD3<Float>(side(0), side(1), side(2))
    }
}

/// 网格上的一个点，36 字节，和 Lush.swift 里报给显卡的排法一致。所有点都放在根上，伸到哪由 Lush.metal 算。
struct LushVertex {
    var x: Float, y: Float, z: Float
    var nx: Int8, ny: Int8, nz: Int8, nw: Int8 = 0
    /// 随机数、第几片（÷ 4）、多大、在这一块里排在第几成（降档时先收后面的）。
    var seed: UInt8, part: UInt8, size: UInt8, rank: UInt8
    var u: Float, v: Float
    var shapeX: Float, shapeY: Float
}

/// 合成一块的草、花或叶子，一次画完。
struct LushSprig {
    let kind: LushKind
    let paper: String
    let follow: String?
    var vertices: [LushVertex] = []
    var indices: [UInt32] = []
    /// 一共几丛（朵、片），每丛几个下标。
    var count = 0
    let stride: Int
    var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)

    /// 点已经交给显卡，这份不用再留着。
    var bare: LushSprig {
        var s = self
        s.vertices = []
        s.indices = []
        return s
    }

    /// 只画前面几成时用几个下标。
    func indexCount(share: Float) -> Int { min(count, max(0, Int((Float(count) * share).rounded()))) * stride }

    /// 一丛的样子：每个点在哪（x、y）、是第几片，和三角形怎么连。
    struct Shape {
        var points: [(x: Float, y: Float, part: Int)] = []
        var corners: [UInt32] = []

        static func of(_ kind: LushKind, _ plenty: LushPlenty) -> Shape {
            var s = Shape()
            func add(_ points: [(Float, Float)], part: Int, _ corners: [Int]) {
                let from = s.points.count
                s.points += points.map { (x: $0.0, y: $0.1, part: part) }
                s.corners += corners.map { UInt32(from + $0) }
            }
            switch kind {
            case .grass:
                for blade in 0..<plenty.blades {
                    // 只有 3 片时取中间和两边的，还是一丛的宽度
                    let part = plenty.blades == 3 ? blade * 2 : blade
                    if plenty.isSmooth {
                        add([(-1, 0), (1, 0), (-0.75, 0.5), (0.75, 0.5), (0, 1)], part: part, [0, 1, 2, 2, 1, 3, 2, 3, 4])
                    } else {
                        add([(-1, 0), (1, 0), (0, 1)], part: part, [0, 1, 2])
                    }
                }
            case .bloom:
                for k in 0..<5 {
                    let a = Float(k) / 5 * 2 * .pi
                    func at(_ r: Float, _ d: Float) -> (Float, Float) { (cos(a + d) * r, sin(a + d) * r) }
                    add([(0, 0), at(0.72, -0.5), at(1, -0.17), at(1, 0.17), at(0.72, 0.5)], part: 0, [0, 1, 2, 0, 2, 3, 0, 3, 4])
                }
                let rim = (0..<6).map { k -> (Float, Float) in
                    let a = Float(k) * .pi / 3
                    return (cos(a) * 0.32, sin(a) * 0.32)
                }
                add([(0, 0)] + rim, part: 1, (0..<6).flatMap { [0, 1 + $0, 1 + ($0 + 1) % 6] })
                add([(-0.12, 0), (0.12, 0), (0, 1)], part: 2, [0, 1, 2])
            case .leaf:
                if plenty.isFoldedLeaf {
                    add([(0, 0), (-0.34, 0.45), (0.34, 0.45), (0, 1)], part: 0, [0, 1, 3, 0, 3, 2])
                } else {
                    add([(-0.34, 0.15), (0.34, 0.15), (0, 1)], part: 0, [0, 1, 2])
                }
            }
            return s
        }
    }

    /// 按这一档种好。bin 是整个 lush.bin，前面是岸边图。文件不对就返回空的。
    /// garden：翻好的菜地里不长草。
    static func grow(_ plan: LushPlan, bin: Data, level: LushLevel, around garden: Garden? = nil) -> [LushSprig] {
        let plenty = LushPlenty.of(level), start = plan.shorePixels * plan.shorePixels
        guard level > .skyOnly, bin.count == start + plan.records * LushRoot.bytes else { return [] }
        var sprigs: [LushSprig] = []
        var place: [String: Int] = [:]
        bin.withUnsafeBytes { raw in
            for (n, patch) in plan.patches.enumerated() where patch.first >= 0 && patch.count > 0 && patch.first + patch.count <= plan.records {
                let shape = Shape.of(patch.kind, plenty)
                let key = plenty.isTiled ? "\(n)" : "\(patch.kind.rawValue) \(patch.paper)"
                let spot = place[key] ?? sprigs.count
                if spot == sprigs.count {
                    place[key] = spot
                    sprigs.append(LushSprig(kind: patch.kind, paper: patch.paper, follow: patch.follow, stride: shape.corners.count))
                }
                let take = Int((Float(patch.count) * plenty.share(patch.kind)).rounded(.down))
                sprigs[spot].vertices.reserveCapacity(sprigs[spot].vertices.count + take * shape.points.count)
                sprigs[spot].indices.reserveCapacity(sprigs[spot].indices.count + take * shape.corners.count)
                for i in 0..<take {
                    let root = LushRoot(raw, at: start + (patch.first + i) * LushRoot.bytes)
                    if let garden, patch.kind != .leaf, garden.isBare(root.at.x, root.at.z) { continue }
                    sprigs[spot].add(root, shape, rank: UInt8(i * 255 / max(take, 1)))
                }
            }
        }
        return sprigs.filter { $0.count > 0 }
    }

    private mutating func add(_ root: LushRoot, _ shape: Shape, rank: UInt8) {
        let from = UInt32(vertices.count)
        func small(_ v: Float) -> Int8 { Int8(max(-127, min(127, v * 127))) }
        // 多带的数放进形状里：岛边的草是 0，香蕉叶是 1~255
        let more: UInt8? = root.extra == 0 || kind == .bloom ? nil : kind == .grass ? 0 : root.extra
        for p in shape.points {
            vertices.append(LushVertex(x: root.at.x, y: root.at.y, z: root.at.z, nx: small(root.normal.x), ny: small(root.normal.y), nz: small(root.normal.z),
                                       seed: root.seed, part: UInt8(Float(p.part) / 4 * 255), size: root.size, rank: rank,
                                       u: root.paper.x, v: root.paper.y, shapeX: more.map { LushMix.pack(p.x, extra: $0) } ?? p.x, shapeY: p.y))
        }
        for c in shape.corners { indices.append(from + c) }
        low = simd_min(low, root.at)
        high = simd_max(high, root.at)
        count += 1
    }
}

/// 一张三角网。
struct LushNet {
    var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
    var corners: [UInt32] = []

    /// 换到另一个坐标里（只有转动、挪动和一样的缩放）。
    func moved(by m: simd_float4x4) -> LushNet {
        var net = self
        net.points = points.map { p in
            let q = m * SIMD4<Float>(p, 1)
            return SIMD3<Float>(q.x, q.y, q.z)
        }
        net.normals = normals.map { n in
            let q = m * SIMD4<Float>(n, 0), v = SIMD3<Float>(q.x, q.y, q.z), long = simd_length(v)
            return long > 1e-6 ? v / long : [0, 1, 0]
        }
        return net
    }

    /// 每个三角形分成 4 个。新的点不放在直线中间，顺着两头的朝向鼓出去，圆的还是圆的。
    func rounder() -> LushNet {
        var net = self, known: [UInt64: UInt32] = [:]
        net.corners = []
        net.corners.reserveCapacity(corners.count * 4)
        func middle(_ a: UInt32, _ b: UInt32) -> UInt32 {
            let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
            if let old = known[key] { return old }
            let p = points[Int(a)], q = points[Int(b)], n = normals[Int(a)], m = normals[Int(b)], half = (p + q) / 2
            let lift = (n * simd_dot(p - half, n) + m * simd_dot(q - half, m)) / 4
            let sum = n + m, long = simd_length(sum), new = UInt32(net.points.count)
            net.points.append(half + lift)
            net.normals.append(long > 1e-4 ? sum / long : n)
            known[key] = new
            return new
        }
        for i in stride(from: 0, to: corners.count - corners.count % 3, by: 3) {
            let a = corners[i], b = corners[i + 1], c = corners[i + 2]
            let ab = middle(a, b), bc = middle(b, c), ca = middle(c, a)
            net.corners += [a, ab, ca, ab, b, bc, ca, bc, c, ab, bc, ca]
        }
        return net
    }
}
