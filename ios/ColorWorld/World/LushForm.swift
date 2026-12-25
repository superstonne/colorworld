import Foundation
import simd

// 新画面里换掉的网格：木纹石纹要多带一个坐标，太阳月亮星星换成磨圆的，孩子涂的云外面多一朵软的。
// 数据在 lush-form.bin（playground/tools/bake-lush.mjs 算好的），这里只做纯计算，单元测试直接测；放进画面在 LushShape.swift。

struct LushForm {
    /// 一个元素的纹路坐标在文件里从哪开始、几份。
    struct Span: Decodable { let first: Int, count: Int }
    /// 一张网：从哪开始、几个点、画面和描边各几个下标。
    struct NetSpan: Decodable { let first: Int, points: Int, corners: Int, inkCorners: Int }
    /// 一个点是什么做的，和纹路坐标（要收起来的是收到哪）。
    struct Mark: Equatable { let kind: UInt8, spot: SIMD3<Float> }

    /// 种类，和 playground/tools/lush-form.mjs 的 KIND 一样；1~5 是木、石、叶、土、山。
    static let open: UInt8 = 6, sink: UInt8 = 7
    static let markBytes = 20, pointBytes = 24
    /// 第三个数存成两个字节，能放下正负这么多米。
    static let reach: Float = 32

    /// 模型里的一份：画面或者描边。
    struct Piece {
        var points: [SIMD3<Float>], normals: [SIMD3<Float>], papers: [SIMD2<Float>], corners: [UInt32]
        let material: Int
    }

    /// 可以直接交给显卡的网格。
    struct Shape {
        var vertices: [LushVertex] = [], indices: [UInt32] = []
        var parts: [(first: Int, count: Int, material: Int)] = []
        var low = SIMD3<Float>(repeating: .infinity), high = SIMD3<Float>(repeating: -.infinity)
        /// 有几个点对上了。
        var found = 0
    }

    // MARK: 读文件

    /// 位置存成 0~65535，和 LushRoot 一样盖住正负 8 米。
    static func key(_ p: SIMD3<Float>) -> SIMD3<Int32> {
        let q = ((p / 16 + 0.5) * 65535).clamped(lowerBound: .zero, upperBound: SIMD3<Float>(repeating: 65535))
        return SIMD3<Int32>(Int32(q.x.rounded()), Int32(q.y.rounded()), Int32(q.z.rounded()))
    }

    /// 文件不对就是 nil，那个元素照旧，没有纹路。
    static func marks(_ span: Span, in bin: Data) -> [SIMD3<Int32>: Mark]? {
        guard span.first >= 0, span.count > 0, span.first + span.count * markBytes <= bin.count else { return nil }
        var all: [SIMD3<Int32>: Mark] = [:]
        all.reserveCapacity(span.count)
        bin.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            for i in 0..<span.count {
                let o = span.first + i * markBytes
                func word(_ k: Int) -> Int32 { Int32(raw[o + k * 2]) | Int32(raw[o + k * 2 + 1]) << 8 }
                func number(_ k: Int) -> Float { raw.loadUnaligned(fromByteOffset: o + 8 + k * 4, as: Float.self) }
                all[SIMD3<Int32>(word(0), word(1), word(2))] = Mark(kind: raw[o + 6], spot: SIMD3<Float>(number(0), number(1), number(2)))
            }
        }
        return all
    }

    /// 这个位置的那一份。两边各自四舍五入，可能差一格，旁边的也看看。
    static func find(_ p: SIMD3<Float>, in marks: [SIMD3<Int32>: Mark]) -> Mark? {
        let at = key(p)
        if let one = marks[at] { return one }
        for x: Int32 in -1...1 { for y: Int32 in -1...1 { for z: Int32 in -1...1 {
            if let one = marks[at &+ SIMD3<Int32>(x, y, z)] { return one }
        } } }
        return nil
    }

    /// 整张网，坐标是世界里的。先画面再描边；没有描边就只有一份。
    static func pieces(_ span: NetSpan, in bin: Data, paint: Int, ink: Int?) -> [Piece]? {
        let end = span.first + span.points * pointBytes + (span.corners + span.inkCorners) * 4
        guard span.first >= 0, span.points > 0, span.corners > 0, span.inkCorners >= 0, end <= bin.count else { return nil }
        var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], papers: [SIMD2<Float>] = [], corners: [UInt32] = []
        bin.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Void in
            for i in 0..<span.points {
                let o = span.first + i * pointBytes
                func number(_ k: Int) -> Float { raw.loadUnaligned(fromByteOffset: o + k, as: Float.self) }
                func side(_ k: Int) -> Float { Float(Int8(bitPattern: raw[o + 12 + k])) / 127 }
                points.append(SIMD3<Float>(number(0), number(4), number(8)))
                normals.append(SIMD3<Float>(side(0), side(1), side(2)))
                papers.append(SIMD2<Float>(number(16), number(20)))
            }
            let o = span.first + span.points * pointBytes
            corners = (0..<span.corners + span.inkCorners).map { raw.loadUnaligned(fromByteOffset: o + $0 * 4, as: UInt32.self) }
        }
        guard (corners.max() ?? 0) < UInt32(span.points) else { return nil }
        func piece(_ part: ArraySlice<UInt32>, _ material: Int) -> Piece {
            Piece(points: points, normals: normals, papers: papers, corners: Array(part), material: material).compact
        }
        var all = [piece(corners[..<span.corners], paint)]
        if span.inkCorners > 0, let ink { all.append(piece(corners[span.corners...], ink)) }
        return all
    }

    // MARK: 拼网格

    /// 把几份拼成一张网。turn：模型的坐标换到世界里（东西不晃时）。
    /// mark：按世界里的位置查是什么做的；查不到就是 0，没有纹路。
    static func shape(_ pieces: [Piece], turn: simd_float4x4, mark: (SIMD3<Float>) -> Mark?) -> Shape {
        var s = Shape()
        let back = turn.inverse
        for piece in pieces {
            let from = UInt32(s.vertices.count), first = s.indices.count
            for i in piece.points.indices {
                let p = piece.points[i], one = mark(move(p, by: turn))
                if one != nil { s.found += 1 }
                // 收到哪是世界里的位置，换成模型自己的
                let spot = one.map { $0.kind == sink ? move($0.spot, by: back) : $0.spot } ?? .zero
                s.vertices.append(vertex(p, piece.normals[i], piece.papers[i], kind: one?.kind ?? 0, spot: spot))
                s.low = simd_min(s.low, p)
                s.high = simd_max(s.high, p)
            }
            s.indices += piece.corners.map { $0 + from }
            s.parts.append((first, piece.corners.count, piece.material))
        }
        return s
    }

    static func move(_ p: SIMD3<Float>, by m: simd_float4x4) -> SIMD3<Float> {
        let q = m * SIMD4<Float>(p, 1)
        return SIMD3<Float>(q.x, q.y, q.z)
    }

    /// 和草叶用同一种点。uv1 是坐标的前两个数；color 的 r 是种类，g、b 是第三个数。在 Lush.metal 的 skinIn 里拆开。
    static func vertex(_ p: SIMD3<Float>, _ n: SIMD3<Float>, _ paper: SIMD2<Float>, kind: UInt8, spot: SIMD3<Float>) -> LushVertex {
        func small(_ v: Float) -> Int8 { Int8(max(-127, min(127, (v * 127).rounded()))) }
        let deep = UInt16(min(max((spot.z + reach) / (reach * 2), 0), 1) * 65535 + 0.5)
        return LushVertex(x: p.x, y: p.y, z: p.z, nx: small(n.x), ny: small(n.y), nz: small(n.z),
                          seed: kind * 17, part: UInt8(deep >> 8), size: UInt8(deep & 255), rank: 255,
                          u: paper.x, v: paper.y, shapeX: spot.x, shapeY: spot.y)
    }

    /// 上面那个的反过来，测试用；和 Lush.metal 的 skinIn 一样。
    static func mark(of v: LushVertex) -> Mark {
        Mark(kind: v.seed / 17, spot: SIMD3<Float>(v.shapeX, v.shapeY, (Float(v.part) * 256 + Float(v.size)) / 65535 * reach * 2 - reach))
    }
}

extension LushForm.Piece {
    /// 只留用到的点。
    var compact: LushForm.Piece {
        var known: [UInt32: UInt32] = [:], one = LushForm.Piece(points: [], normals: [], papers: [], corners: [], material: material)
        one.corners = corners.map { c in
            if let old = known[c] { return old }
            let new = UInt32(one.points.count), i = Int(c)
            one.points.append(points[i])
            one.normals.append(normals[i])
            one.papers.append(papers[i])
            known[c] = new
            return new
        }
        return one
    }

    /// 从世界换到模型自己的坐标。描边外扩多少米记在贴图坐标里，跟着缩放。
    func moved(by m: simd_float4x4, isInk: Bool) -> LushForm.Piece {
        let net = LushNet(points: points, normals: normals, corners: []).moved(by: m)
        var one = self
        one.points = net.points
        one.normals = net.normals
        let scale = simd_length(SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z))
        if isInk { one.papers = papers.map { SIMD2<Float>($0.x * scale, $0.y) } }
        return one
    }
}

/// 换画的时候旧画还剩几成；草叶多带的一个数。
enum LushMix {
    /// 从 1 慢慢到 0。
    static func old(_ time: Float, of span: Float) -> Float { 1 - Ease.smooth(span > 0 ? time / span : 1) }

    /// 硬云往里收了几成，和 LushMath.h 的 lushSink 一样：软的显出来一半以后才开始收，快满时收完。
    static func sink(_ alive: Float) -> Float { Ease.smooth((alive - 0.5) / 0.47) }

    /// 草叶形状的 x 平常在 -1 到 1，多带一个数 0~255 时加上 10 × (数 + 1)；在 Lush.metal 的 extraIn 里拆开。
    static func pack(_ x: Float, extra: UInt8) -> Float { x + 10 * (Float(extra) + 1) }
    static func unpack(_ x: Float) -> (x: Float, extra: Int?) {
        guard x >= 5 else { return (x, nil) }
        let k = ((x - 5) / 10).rounded(.down)
        return (x - 10 * (k + 1), Int(k))
    }

    /// 描边的粗细（÷ 到镜头的距离）、多浅、多暖。soft 是没涂时退到后面几成，warm 是活过来（或者画了一半）几成，
    /// gone 是收没了几成：负的粗细会缩到表面里面去，边上不会剩下黑点。
    static func line(soft: Float, warm: Float, gone: Float) -> SIMD3<Float> {
        var wide = Toon.inkLine + (Toon.softLine - Toon.inkLine) * soft
        wide += (0.0007 - wide) * warm
        wide += (-0.0005 - wide) * gone
        return SIMD3<Float>(wide, soft * (1 - warm), warm)
    }
}
