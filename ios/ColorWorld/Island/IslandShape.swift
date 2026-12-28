import Foundation

/// 小岛上每样东西的形状：只算点和面，和画面无关，可以单独测试。
/// 花纹是一张正方形的画，贴图坐标左下角是 (0, 0)、右上角是 (1, 1)，每样东西都至少把整张画完整地露出来一次，孩子画的一笔不少。
struct IslandShape {
    private(set) var positions: [SIMD3<Float>] = []
    private(set) var normals: [SIMD3<Float>] = []
    private(set) var uvs: [SIMD2<Float>] = []
    private(set) var indices: [UInt32] = []
    var isEmpty: Bool { indices.isEmpty }

    /// 棱角磨掉多少。
    private static let bevel: Float = 0.025
    /// 门洞两边的门框多宽、墙多厚的一半、门洞多高。
    static let post: Float = 0.1, depth: Float = 0.36, lintel: Float = 0.9
    /// 屋顶边上多厚、每米升多高、最高多少。
    static let eave: Float = 0.1, slope: Float = 0.85, peak: Float = 0.95

    // MARK: 拼面

    /// 一个四边形。点的先后不用管，按 out（朝外的方向）自动排好。
    mutating func quad(_ p: [SIMD3<Float>], _ uv: [SIMD2<Float>], out: SIMD3<Float>, smooth: [SIMD3<Float>]? = nil) {
        let n = Self.unit(Puff.cross(p[1] - p[0], p[2] - p[0])), isFlipped = (n * out).sum() < 0
        let start = UInt32(positions.count)
        positions += p
        normals += smooth ?? [SIMD3<Float>](repeating: isFlipped ? -n : n, count: p.count)
        uvs += uv
        for k in 1..<(p.count - 1) {
            let b = UInt32(k), c = UInt32(k + 1)
            indices += isFlipped ? [start, start + c, start + b] : [start, start + b, start + c]
        }
    }

    private static func unit(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let long = (v * v).sum().squareRoot()
        return long > 1e-7 ? v / long : SIMD3(0, 1, 0)
    }

    private static let whole = [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)]

    /// 盒子的一面：axis 是 0 x、1 y、2 z，sign 是朝正还是朝负。四个点从左下角起，从外面看是正的。
    private static func face(_ low: SIMD3<Float>, _ high: SIMD3<Float>, axis: Int, sign: Float) -> [SIMD3<Float>] {
        let at = sign > 0 ? high[axis] : low[axis]
        switch axis {
        case 0:
            let z = sign > 0 ? (high.z, low.z) : (low.z, high.z)
            return [SIMD3(at, low.y, z.0), SIMD3(at, low.y, z.1), SIMD3(at, high.y, z.1), SIMD3(at, high.y, z.0)]
        case 1:
            let z = sign > 0 ? (high.z, low.z) : (low.z, high.z)
            return [SIMD3(low.x, at, z.0), SIMD3(high.x, at, z.0), SIMD3(high.x, at, z.1), SIMD3(low.x, at, z.1)]
        default:
            let x = sign > 0 ? (low.x, high.x) : (high.x, low.x)
            return [SIMD3(x.0, low.y, at), SIMD3(x.1, low.y, at), SIMD3(x.1, high.y, at), SIMD3(x.0, high.y, at)]
        }
    }

    private static func way(_ axis: Int, _ sign: Float) -> SIMD3<Float> {
        var v = SIMD3<Float>(0, 0, 0)
        v[axis] = sign
        return v
    }

    /// 直角的盒子，六面都是整张画。
    mutating func box(_ low: SIMD3<Float>, _ high: SIMD3<Float>, skipping: (Int, Float) -> Bool = { _, _ in false }) {
        for axis in 0..<3 {
            for sign in [Float(1), -1] where !skipping(axis, sign) {
                quad(Self.face(low, high, axis: axis, sign: sign), Self.whole, out: Self.way(axis, sign))
            }
        }
    }

    // MARK: 每样东西

    /// 把这几格拼成一个形状。at 是哪几格，grid 用来看旁边有什么。
    static func make(_ cells: [IslandCell], in grid: IslandGrid) -> IslandShape {
        var shape = IslandShape()
        for c in cells {
            guard let piece = grid[c] else { continue }
            let at = grid.corner(c)
            switch piece.kind {
            case .block: shape.block(at, hidden: { grid[$0]?.kind.isFull == true }, c)
            case .window: shape.window(at, hidden: { grid[$0]?.kind.isFull == true }, c)
            case .door: shape.doorway(at, turn: piece.turn)
            case .stairs: shape.stairs(at, turn: piece.turn)
            case .fence: shape.fence(at, arms: arms(c, piece, in: grid))
            case .roof: shape.roof(at, c, in: grid)
            case .thing: break
            }
        }
        return shape
    }

    /// 这一面外面是哪一格。
    private static func outside(_ c: IslandCell, _ axis: Int, _ sign: Float) -> IslandCell {
        let s = sign > 0 ? 1 : -1
        return IslandCell(c.x + (axis == 0 ? s : 0), c.y + (axis == 1 ? s : 0), c.z + (axis == 2 ? s : 0))
    }

    /// 磨掉棱角的方块。和旁边严严实实贴着的面不画。
    private mutating func block(_ at: SIMD3<Float>, hidden: (IslandCell) -> Bool, _ c: IslandCell, sides: Bool = true) {
        let b = Self.bevel, low = at, high = at + SIMD3<Float>(1, 1, 1)
        var shown: [Bool] = []
        for axis in 0..<3 {
            for sign in [Float(1), -1] {
                let isShown = !hidden(Self.outside(c, axis, sign)) && !(axis == 1 && sign < 0 && c.y == 0)
                shown.append(isShown)
                guard isShown, sides || axis == 1 else { continue }
                var inLow = low, inHigh = high
                for k in 0..<3 where k != axis {
                    inLow[k] += b
                    inHigh[k] -= b
                }
                quad(Self.face(inLow, inHigh, axis: axis, sign: sign), Self.whole, out: Self.way(axis, sign))
            }
        }
        // 十二条棱：贴着边上的印线取色
        for (a, other) in [(0, 1), (0, 2), (1, 2)] {
            let along = 3 - a - other
            for sa in [Float(1), -1] {
                for so in [Float(1), -1] {
                    guard shown[a * 2 + (sa > 0 ? 0 : 1)] || shown[other * 2 + (so > 0 ? 0 : 1)] else { continue }
                    var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = []
                    for (end, onA) in [(false, true), (true, true), (true, false), (false, false)] {
                        var v = SIMD3<Float>(0, 0, 0)
                        v[along] = end ? high[along] - b : low[along] + b
                        v[a] = (sa > 0 ? high[a] : low[a]) - (onA ? 0 : sa * b)
                        v[other] = (so > 0 ? high[other] : low[other]) - (onA ? so * b : 0)
                        p.append(v)
                        n.append(onA ? Self.way(a, sa) : Self.way(other, so))
                    }
                    quad(p, [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 0), SIMD2(0, 0)], out: Self.way(a, sa) + Self.way(other, so), smooth: n)
                }
            }
        }
    }

    /// 窗户：四面的格子凹进去一点，上下是平的。
    private mutating func window(_ at: SIMD3<Float>, hidden: (IslandCell) -> Bool, _ c: IslandCell) {
        block(at, hidden: hidden, c, sides: false)
        let rim: Float = 0.13, deep: Float = 0.07
        for axis in [0, 2] {
            for sign in [Float(1), -1] where !hidden(Self.outside(c, axis, sign)) {
                let out = Self.way(axis, sign), face = Self.face(at, at + SIMD3<Float>(1, 1, 1), axis: axis, sign: sign)
                func on(_ s: Float, _ t: Float, _ back: Float) -> SIMD3<Float> {
                    face[0] + (face[1] - face[0]) * s + (face[3] - face[0]) * t - out * back
                }
                let a = rim, z = 1 - rim
                let square: [(Float, Float)] = [(0, 0), (1, 0), (1, 1), (0, 1)], hole: [(Float, Float)] = [(a, a), (z, a), (z, z), (a, z)]
                for k in 0..<4 {
                    let j = (k + 1) % 4
                    let p = [square[k], square[j], hole[j], hole[k]]
                    quad(p.map { on($0.0, $0.1, 0) }, p.map { SIMD2($0.0, $0.1) }, out: out)
                    // 凹进去的边，朝着洞中间
                    let edge = [hole[k], hole[j]], mid = on(0.5, 0.5, 0) - (on(edge[0].0, edge[0].1, 0) + on(edge[1].0, edge[1].1, 0)) / 2
                    quad([on(edge[0].0, edge[0].1, 0), on(edge[1].0, edge[1].1, 0), on(edge[1].0, edge[1].1, deep), on(edge[0].0, edge[0].1, deep)],
                         [edge[0], edge[1], edge[1], edge[0]].map { SIMD2($0.0, $0.1) }, out: mid)
                }
                quad(hole.map { on($0.0, $0.1, deep) }, hole.map { SIMD2($0.0, $0.1) }, out: out)
            }
        }
    }

    /// 转到 turn 那边：形状先按朝 +x 做。
    private static func turned(_ p: SIMD3<Float>, _ turn: Int) -> SIMD3<Float> {
        let x = p.x - 0.5, z = p.z - 0.5
        switch ((turn % 4) + 4) % 4 {
        case 0: return p
        case 1: return SIMD3(0.5 - z, p.y, 0.5 + x)
        case 2: return SIMD3(0.5 - x, p.y, 0.5 - z)
        default: return SIMD3(0.5 + z, p.y, 0.5 - x)
        }
    }

    private mutating func add(_ other: IslandShape, at: SIMD3<Float>, turn: Int) {
        let start = UInt32(positions.count), zero = Self.turned(SIMD3(0, 0, 0), turn)
        positions += other.positions.map { Self.turned($0, turn) + at }
        normals += other.normals.map { Self.turned($0, turn) - zero }
        uvs += other.uvs
        indices += other.indices.map { $0 + start }
    }

    /// 门框：两根柱子一根横梁，中间走得过去。门扇另外做（会开），见 leaf。
    private mutating func doorway(_ at: SIMD3<Float>, turn: Int) {
        var s = IslandShape()
        let a = 0.5 - Self.depth, b = 0.5 + Self.depth, w = Self.post
        s.box(SIMD3(a, 0, 0), SIMD3(b, 1, w))
        s.box(SIMD3(a, 0, 1 - w), SIMD3(b, 1, 1))
        s.box(SIMD3(a, Self.lintel, w), SIMD3(b, 1, 1 - w))
        add(s, at: at, turn: turn)
    }

    /// 门扇，合页在原点，往 +z 伸，正反面都是整张画。
    static let leaf: IslandShape = {
        var s = IslandShape()
        s.box(SIMD3(-0.035, 0.01, 0), SIMD3(0.035, lintel - 0.01, 1 - post * 2 - 0.01))
        return s
    }()

    /// 绕着原点转 angle（弧度），再挪到 at。
    func swung(_ angle: Float, at: SIMD3<Float>) -> IslandShape {
        let c = cos(angle), s = sin(angle)
        func turn(_ p: SIMD3<Float>) -> SIMD3<Float> { SIMD3(p.x * c + p.z * s, p.y, -p.x * s + p.z * c) }
        var other = self
        other.positions = positions.map { turn($0) + at }
        other.normals = normals.map(turn)
        return other
    }

    /// 四级台阶，往 +x 上去。整张画从最下面一级铺到最上面。
    private mutating func stairs(_ at: SIMD3<Float>, turn: Int) {
        var s = IslandShape()
        let n = 4
        for i in 0..<n {
            let x0 = Float(i) / Float(n), x1 = Float(i + 1) / Float(n), y0 = x0, y1 = x1
            let v0 = Float(i * 2) / Float(n * 2), v1 = Float(i * 2 + 1) / Float(n * 2), v2 = Float(i * 2 + 2) / Float(n * 2)
            s.quad([SIMD3(x0, y0, 0), SIMD3(x0, y0, 1), SIMD3(x0, y1, 1), SIMD3(x0, y1, 0)],
                   [SIMD2(0, v0), SIMD2(1, v0), SIMD2(1, v1), SIMD2(0, v1)], out: SIMD3(-1, 0, 0))
            s.quad([SIMD3(x0, y1, 0), SIMD3(x0, y1, 1), SIMD3(x1, y1, 1), SIMD3(x1, y1, 0)],
                   [SIMD2(0, v1), SIMD2(1, v1), SIMD2(1, v2), SIMD2(0, v2)], out: SIMD3(0, 1, 0))
            for z in [Float(0), 1] {
                s.quad([SIMD3(x0, 0, z), SIMD3(x1, 0, z), SIMD3(x1, y1, z), SIMD3(x0, y1, z)],
                       [SIMD2(x0, 0), SIMD2(x1, 0), SIMD2(x1, y1), SIMD2(x0, y1)], out: SIMD3(0, 0, z > 0 ? 1 : -1))
            }
        }
        s.quad([SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(1, 1, 1), SIMD3(1, 1, 0)], Self.whole, out: SIMD3(1, 0, 0))
        add(s, at: at, turn: turn)
    }

    /// 栅栏往哪几边伸：旁边是栅栏或者墙就连上去；谁也不挨着就横着一整段。
    static func arms(_ c: IslandCell, _ piece: IslandPiece, in grid: IslandGrid) -> [Int] {
        let near = (0..<4).filter { way in grid[c.next(way)].map { $0.kind == .fence || $0.kind.isWall } ?? false }
        if near.isEmpty { return [(piece.turn + 1) % 4, (piece.turn + 3) % 4] }
        // 只挨着一边：另一边也伸出去，整张画才露得全
        return near.count == 1 ? [near[0], (near[0] + 2) % 4] : near
    }

    private mutating func fence(_ at: SIMD3<Float>, arms: [Int]) {
        let tall: Float = 0.56, half: Float = 0.035
        for way in arms {
            var s = IslandShape()
            // 往 +x 伸的半段。画的左半张还是右半张：+x、+z 那边是右半张，对着的那边是左半张
            let isRight = way < 2, u: (Float, Float) = isRight ? (0.5, 1) : (0.5, 0)
            for z in [0.5 - half, 0.5 + half] {
                s.quad([SIMD3(0.5, 0.02, z), SIMD3(1, 0.02, z), SIMD3(1, tall, z), SIMD3(0.5, tall, z)],
                       [SIMD2(u.0, 0), SIMD2(u.1, 0), SIMD2(u.1, 1), SIMD2(u.0, 1)], out: SIMD3(0, 0, z - 0.5))
            }
            s.quad([SIMD3(0.5, tall, 0.5 - half), SIMD3(1, tall, 0.5 - half), SIMD3(1, tall, 0.5 + half), SIMD3(0.5, tall, 0.5 + half)],
                   [SIMD2(u.0, 0.97), SIMD2(u.1, 0.97), SIMD2(u.1, 1), SIMD2(u.0, 1)], out: SIMD3(0, 1, 0))
            s.quad([SIMD3(1, 0.02, 0.5 - half), SIMD3(1, 0.02, 0.5 + half), SIMD3(1, tall, 0.5 + half), SIMD3(1, tall, 0.5 - half)],
                   [SIMD2(u.1, 0), SIMD2(u.1, 0), SIMD2(u.1, 1), SIMD2(u.1, 1)], out: SIMD3(1, 0, 0))
            // 每条木板一个尖头，一看就是栅栏。颜色接着画最上面那一条
            for i in 0..<2 {
                let a = 0.5 + Float(i) * 0.25 + 0.02, b = a + 0.21, q = (a + b) / 2, top = tall + 0.14
                func on(_ x: Float, _ v: Float) -> SIMD2<Float> { SIMD2(isRight ? x : 1 - x, v) }
                for z in [0.5 - half, 0.5 + half] {
                    s.quad([SIMD3(a, tall, z), SIMD3(b, tall, z), SIMD3(q, top, z)], [on(a, 0.94), on(b, 0.94), on(q, 0.99)], out: SIMD3(0, 0, z - 0.5))
                }
                for (x, side) in [(a, Float(-1)), (b, Float(1))] {
                    s.quad([SIMD3(x, tall, 0.5 - half), SIMD3(x, tall, 0.5 + half), SIMD3(q, top, 0.5 + half), SIMD3(q, top, 0.5 - half)],
                           [on(x, 0.94), on(x, 0.94), on(q, 0.99), on(q, 0.99)], out: SIMD3(side, 0.7, 0))
                }
            }
            add(s, at: at, turn: way)
        }
        box(at + SIMD3(0.43, 0, 0.43), at + SIMD3(0.57, tall + 0.2, 0.57))
    }

    // MARK: 屋顶

    /// 屋顶自己连成一片：离边越远越高，怎么摆都有尖顶。
    static func rise(_ p: SIMD2<Float>, around c: IslandCell, in grid: IslandGrid) -> Float {
        let reach = 2, most = (peak - eave) / slope
        var near = most
        for dz in -reach...reach {
            for dx in -reach...reach {
                let n = IslandCell(c.x + dx, c.y, c.z + dz)
                if grid[n]?.kind == .roof { continue }
                let x = max(Float(n.x) - p.x, p.x - Float(n.x + 1), 0), z = max(Float(n.z) - p.y, p.y - Float(n.z + 1), 0)
                near = min(near, max(x, z))
            }
        }
        return eave + near * slope
    }

    private mutating func roof(_ at: SIMD3<Float>, _ c: IslandCell, in grid: IslandGrid) {
        // 一格分成四小块，九个点各有各的高
        func point(_ i: Int, _ k: Int) -> (SIMD3<Float>, SIMD2<Float>) {
            let s = Float(i) / 2, t = Float(k) / 2
            return (at + SIMD3(s, Self.rise(SIMD2(Float(c.x) + s, Float(c.z) + t), around: c, in: grid), t), SIMD2(s, 1 - t))
        }
        let up = SIMD3<Float>(0, 1, 0)
        for i in 0..<2 {
            for k in 0..<2 {
                let a = point(i, k), b = point(i + 1, k), d = point(i + 1, k + 1), e = point(i, k + 1)
                // 折线要顺着屋脊走：b、e 一样高，不一样的是 a 或 d，就从 a 折到 d
                let folded = abs(b.0.y - e.0.y) < 1e-4 ? [[a, b, d], [a, d, e]] : [[a, b, e], [b, d, e]]
                for tri in folded {
                    quad(tri.map { $0.0 }, tri.map { $0.1 }, out: up)
                }
            }
        }
        // 露在外面的边，和从屋里抬头看到的天花板
        for way in 0..<4 where grid[c.next(way)]?.kind != .roof {
            var s = IslandShape()
            s.quad([SIMD3(1, 0, 0), SIMD3(1, 0, 1), SIMD3(1, Self.eave, 1), SIMD3(1, Self.eave, 0)],
                   [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, Self.eave), SIMD2(0, Self.eave)], out: SIMD3(1, 0, 0))
            add(s, at: at, turn: way)
        }
        quad([at, at + SIMD3(1, 0, 0), at + SIMD3(1, 0, 1), at + SIMD3(0, 0, 1)], Self.whole, out: SIMD3(0, -1, 0))
    }
}

extension Puff {
    /// 小岛上一次摆好多个，面要少：每 cells 小格合成一个点，看着还是一样鼓。
    func thinned(by cells: Float) -> Puff {
        guard let low = positions.map(\.x).min(), let high = positions.map(\.x).max(), high > low, height > 0 else { return self }
        let step = max(high - low, height) / Float(Self.columns) * cells
        struct Spot: Hashable { let x: Int, y: Int, side: Int }
        var ids: [Spot: Int] = [:], place: [Int] = [], count: [Float] = []
        var small = Puff(positions: [], normals: [], uvs: [], indices: [], height: height)
        for i in positions.indices {
            let p = positions[i]
            let spot = Spot(x: Int((p.x / step).rounded()), y: Int((p.y / step).rounded()), side: p.z > 1e-4 ? 1 : p.z < -1e-4 ? -1 : 0)
            let id = ids[spot] ?? small.positions.count
            if id == small.positions.count {
                ids[spot] = id
                small.positions.append(.zero)
                small.normals.append(.zero)
                small.uvs.append(.zero)
                count.append(0)
            }
            small.positions[id] += p
            small.normals[id] += normals[i]
            small.uvs[id] += uvs[i]
            count[id] += 1
            place.append(id)
        }
        for i in count.indices {
            small.positions[i] /= count[i]
            small.uvs[i] /= count[i]
            let long = (small.normals[i] * small.normals[i]).sum().squareRoot()
            small.normals[i] = long > 1e-6 ? small.normals[i] / long : SIMD3(0, 0, 1)
        }
        for t in stride(from: 0, to: indices.count, by: 3) {
            let a = place[Int(indices[t])], b = place[Int(indices[t + 1])], c = place[Int(indices[t + 2])]
            if a != b, b != c, a != c { small.indices += [UInt32(a), UInt32(b), UInt32(c)] }
        }
        return small
    }
}
