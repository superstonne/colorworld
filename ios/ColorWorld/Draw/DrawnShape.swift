import Foundation
import simd

/// 她在白纸上随便画的东西，变成一整块能咬、能坐的形状。画得多乱、多扁、多小都要能用：
/// 断开的几笔，背后垫一张白贴纸把它们连成一块，一笔不丢；很细的，白边自动加宽。
/// 和界面无关，可以单独测试。做法和浏览器试玩版 playground/src/toy.js 一致。
/// 格子和 Puff 一样大。米的坐标：正面朝 +Z，底边在 y = 0，左右居中。
struct DrawnShape {
    enum Use { case eat, ride }

    static let columns = Puff.columns, rows = Puff.rows
    /// 吃的最长一边多大；坐的放进多宽、多高的框里（米）。
    static let bite: Float = 0.6, wide: Float = 1.35, tall: Float = 0.85

    /// 哪些格是它。
    private(set) var cells: [Bool]
    /// 咬之前有几格。
    let whole: Int
    /// 一格多大（米）；左右的中间、底边在第几格。只在第一次定，咬掉以后不挪。
    let frame: Puff.Frame
    /// 边上不超过这么陡，镜头从上面看下来，下半边的笔画也不会被肚子挡住。
    let relief: Puff.Relief
    /// 是不是垫了一整张板。
    let isBoard: Bool

    var left: Float { Float(cells.lazy.filter { $0 }.count) / Float(max(whole, 1)) }

    /// ink：她的笔画（0–1）。什么都没画时是 nil。
    init?(ink: [Float], use: Use) {
        guard ink.count == Self.columns * Self.rows else { return nil }
        // 很淡、很细的也算，一笔不丢
        let top = ink.max() ?? 0
        guard top > 0.02 else { return nil }
        let drawn = ink.map { $0 >= min(0.12, top * 0.5) }
        guard let box = Self.bounds(drawn) else { return nil }
        let w = Float(box.x.count), h = Float(box.y.count), long = max(w, h), unit = max(long, 25) / 115
        // 只有很小一点的也不放得太大
        let scale = use == .eat ? Self.bite / max(long, 25) : min(Self.wide / max(w, 25), Self.tall / max(h, 19))
        // 白边：最少两格；坐的东西太细时加到坐得住（半宽约 6 厘米）
        let inner = Self.away(Self.filled(drawn), from: false).max() ?? 0
        let rim = min(max(2.2 * unit, (use == .ride ? 0.062 : 0.034) / scale - inner), 24 * unit)
        let made = Self.joined(drawn, rim: max(rim, 1), unit: unit)
        guard let all = Self.bounds(made.cells) else { return nil }
        cells = made.cells
        isBoard = made.isBoard
        whole = made.cells.lazy.filter { $0 }.count
        relief = Puff.Relief(slope: 0.8, deep: max(Float(max(all.x.count, all.y.count)) * 0.08, 1))
        frame = Puff.Frame(scale: scale, middle: Float(all.x.lowerBound + all.x.upperBound) / 2, base: Float(all.y.upperBound) + 0.5)
    }

    // MARK: 立体

    /// 鼓起来。咬过的也用同一把尺子，剩下的不会变大、不会挪地方。
    func puff() -> Puff? {
        Puff.make(mask: Self.soft(Self.soft(cells.map { $0 ? 1 : 0 })), size: 1, skip: 0.6, frame: frame, relief: relief)
    }

    /// 左右和上下占到哪（米）。
    var span: (x: ClosedRange<Float>, y: ClosedRange<Float>) {
        guard let box = Self.bounds(cells) else { return (0...0, 0...0) }
        return (x(box.x.lowerBound)...x(box.x.upperBound), y(box.y.upperBound)...y(box.y.lowerBound))
    }

    private func x(_ column: Int) -> Float { (Float(column) - frame.middle) * frame.scale }
    private func y(_ row: Int) -> Float { (frame.base - Float(row)) * frame.scale }

    // MARK: 吃

    /// side 那一边（-1 左，1 右）最靠外、又离 height 近的一格：嘴对着它。吃光了是 nil。
    private func tip(_ side: Float, near height: Float) -> (column: Int, row: Int)? {
        let row = frame.base - height / frame.scale
        var best: (cost: Float, i: Int)?
        for i in cells.indices where cells[i] {
            let cost = -side * Float(i % Self.columns) + abs(Float(i / Self.columns) - row) * 0.9
            if cost < best?.cost ?? .infinity { best = (cost, i) }
        }
        return best.map { ($0.i % Self.columns, $0.i / Self.columns) }
    }

    func edge(_ side: Float, near height: Float) -> SIMD2<Float>? { tip(side, near: height).map { SIMD2(x($0.column), y($0.row)) } }

    /// 一口多大（米）：大约七口吃完。
    var mouthful: Float { min(max((Float(whole) * frame.scale * frame.scale / 7 / .pi).squareRoot() * 1.35, 0.045), 0.12) }

    /// 从 side 那一边咬掉一口。咬断了只留最大的一块。
    func bitten(from side: Float, near height: Float) -> DrawnShape {
        guard let tip = tip(side, near: height) else { return self }
        var next = self
        let r = max(mouthful / frame.scale, 1.5), cx = Float(tip.column) - side * r * 0.15, cy = Float(tip.row)
        for i in cells.indices where cells[i] {
            let dx = Float(i % Self.columns) - cx, dy = Float(i / Self.columns) - cy
            // 边上一个个小牙印
            if (dx * dx + dy * dy).squareRoot() < r * (0.9 + 0.1 * abs(sin(atan2(dy, dx) * 4))) { next.cells[i] = false }
        }
        next.cells[tip.row * Self.columns + tip.column] = false
        let parts = Self.pieces(next.cells)
        next.cells = [Bool](repeating: false, count: cells.count)
        for i in parts.first ?? [] { next.cells[i] = true }
        return next
    }

    // MARK: 坐

    /// 最好坐的地方（米）：平、靠中间、不太高。
    var seat: SIMD2<Float> {
        var tops = [Float?](repeating: nil, count: Self.columns)
        for c in 0..<Self.columns {
            if let row = (0..<Self.rows).first(where: { cells[$0 * Self.columns + c] }) { tops[c] = y(row) }
        }
        let half = 0.12 / frame.scale, across = span.x.upperBound - span.x.lowerBound
        var best: (cost: Float, at: SIMD2<Float>)?
        for c in tops.indices where tops[c] != nil {
            var part: [Float] = [], gap: Float = 0
            for q in Int((Float(c) - half).rounded(.up))...Int(Float(c) + half) {
                if tops.indices.contains(q), let top = tops[q] { part.append(top) } else { gap += 1 }
            }
            part.sort()
            guard let low = part.first, let high = part.last else { continue }
            let middle = part[Int(Float(part.count) * 0.45)], at = x(c)
            var cost = (high - low) * 1.2 + gap * frame.scale
            cost += abs(at) / max(across, 0.3) * 0.35
            cost += max(0, middle - 0.5) * 0.7 + max(0, 0.16 - middle) * 0.6
            if cost < best?.cost ?? .infinity { best = (cost, SIMD2(at, middle)) }
        }
        return best?.at ?? .zero
    }

    /// 坐垫：把要坐的那一小块压平一点。画还在，只是压扁了，耳朵、尖角不会戳进小动物肚子里。
    static func dent(_ puff: inout Puff, at seat: SIMD2<Float>) {
        let line = seat.y - 0.06, peak = puff.positions.filter { abs($0.x - seat.x) < 0.2 }.map(\.y).max() ?? seat.y
        for i in puff.positions.indices {
            let p = puff.positions[i], far = min(max((abs(p.x - seat.x) - 0.12) / 0.12, 0), 1), share = 1 - far * far * (3 - 2 * far)
            guard share > 0, p.y > line else { continue }
            let pressed = line + (p.y - line) * min(1, 0.06 / max(peak - line, 0.06))
            puff.positions[i].y = p.y + (pressed - p.y) * share
        }
        puff.smooth()
    }

    // MARK: 连成一块

    /// 断开的连上，再加一圈白边。隔得太远的几笔，垫一整张板。
    private static func joined(_ drawn: [Bool], rim: Float, unit: Float) -> (cells: [Bool], isBoard: Bool) {
        let far = away(drawn, from: true)
        for step in [1.5, 3, 5, 8, 12, 17] as [Float] {
            let r = step * unit, inside = away(filled(far.map { $0 <= r }), from: false)
            let closed = filled(inside.indices.map { inside[$0] > r || drawn[$0] })
            let made = grown(closed, by: rim)
            if pieces(made).count == 1 { return (made, false) }
        }
        return (grown(hull(drawn), by: max(rim, 4 * unit)), true)
    }

    private static func grown(_ cells: [Bool], by r: Float) -> [Bool] { away(cells, from: true).map { $0 <= r } }

    /// 每格到最近的「是 want」的格有多远（格）。
    static func away(_ cells: [Bool], from want: Bool) -> [Float] {
        let huge: Float = 1e9
        var g = cells.map { $0 == want ? 0 : huge }
        func sweep(_ start: Int, _ step: Int, _ n: Int) {
            let f = (0..<n).map { g[start + $0 * step] }
            var v = [Int](repeating: 0, count: n), z = [Float](repeating: 0, count: n + 1), k = 0
            z[0] = -.infinity
            z[1] = .infinity
            for q in 1..<n {
                func cross(_ p: Int) -> Float { ((f[q] + Float(q * q)) - (f[p] + Float(p * p))) / Float(2 * (q - p)) }
                var at = cross(v[k])
                while k > 0, at <= z[k] {
                    k -= 1
                    at = cross(v[k])
                }
                k += 1
                v[k] = q
                z[k] = at
                z[k + 1] = .infinity
            }
            var i = 0
            for q in 0..<n {
                while z[i + 1] < Float(q) { i += 1 }
                g[start + q * step] = min(Float((q - v[i]) * (q - v[i])) + f[v[i]], huge)
            }
        }
        for x in 0..<columns { sweep(x, columns, rows) }
        for y in 0..<rows { sweep(y * columns, 1, columns) }
        return g.map { $0.squareRoot() }
    }

    private static func filled(_ cells: [Bool]) -> [Bool] { Puff.fillHoles(cells.map { $0 ? 1 : 0 }).map { $0 >= 0.5 } }

    /// 连在一起的几块，大的在前。
    static func pieces(_ cells: [Bool]) -> [[Int]] {
        var seen = [Bool](repeating: false, count: cells.count), all: [[Int]] = []
        for start in cells.indices where cells[start] && !seen[start] {
            var part = [start], k = 0
            seen[start] = true
            while k < part.count {
                let i = part[k], x = i % columns
                k += 1
                for j in [x > 0 ? i - 1 : -1, x < columns - 1 ? i + 1 : -1, i - columns, i + columns] where cells.indices.contains(j) && cells[j] && !seen[j] {
                    seen[j] = true
                    part.append(j)
                }
            }
            all.append(part)
        }
        return all.sorted { $0.count > $1.count }
    }

    /// 把所有笔画绷起来的一张板。
    private static func hull(_ cells: [Bool]) -> [Bool] {
        var points: [SIMD2<Int>] = []
        for x in 0..<columns { for y in 0..<rows where cells[y * columns + x] { points.append(SIMD2(x, y)) } }
        func turn(_ a: SIMD2<Int>, _ b: SIMD2<Int>, _ c: SIMD2<Int>) -> Int { (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) }
        func half(_ list: [SIMD2<Int>]) -> [SIMD2<Int>] {
            var line: [SIMD2<Int>] = []
            for p in list {
                while line.count > 1, turn(line[line.count - 2], line[line.count - 1], p) <= 0 { line.removeLast() }
                line.append(p)
            }
            return Array(line.dropLast())
        }
        let edge = half(points) + half(points.reversed())
        guard edge.count > 2 else { return cells }
        return cells.indices.map { i in
            let p = SIMD2(i % columns, i / columns)
            return edge.indices.allSatisfy { turn(edge[$0], edge[($0 + 1) % edge.count], p) >= 0 }
        }
    }

    private static func bounds(_ cells: [Bool]) -> (x: ClosedRange<Int>, y: ClosedRange<Int>)? {
        var x0 = columns, x1 = -1, y0 = rows, y1 = -1
        for i in cells.indices where cells[i] {
            x0 = min(x0, i % columns)
            x1 = max(x1, i % columns)
            y0 = min(y0, i / columns)
            y1 = max(y1, i / columns)
        }
        return x1 < 0 ? nil : (x0...x1, y0...y1)
    }

    /// 边上柔一点，轮廓才圆滑。纸边上的照旧。
    private static func soft(_ f: [Float]) -> [Float] {
        var out = f
        for y in 1..<rows - 1 {
            for x in 1..<columns - 1 {
                let i = y * columns + x
                let near = f[i - 1] + f[i + 1] + f[i - columns] + f[i + columns]
                let corners = f[i - columns - 1] + f[i - columns + 1] + f[i + columns - 1] + f[i + columns + 1]
                out[i] = (f[i] * 4 + near * 2 + corners) / 16
            }
        }
        return out
    }
}

/// 坐着绕的一圈：扁扁的椭圆，长的一边顺着画面，画的正面看得最久。
struct Lap: Equatable {
    /// 一圈上的点，首尾相接。
    let points: [SIMD2<Float>]
    let center: SIMD2<Float>
    private let marks: [Float]
    let length: Float

    /// 从大到小试这几种；路两边至少空多少。
    private static let sizes: [SIMD2<Float>] = [[1.9, 1], [1.6, 0.85], [1.3, 0.75], [1.05, 0.65], [0.8, 0.5]]
    static let room: Float = 0.3
    private static let count = 48

    /// 椭圆。turn：长的一边朝哪（和 Geo.heading 一样算）。从靠近镜头的那一边出发，往长边的方向走。
    init(center: SIMD2<Float>, half: SIMD2<Float>, turn: Float) {
        let long = SIMD2<Float>(cos(turn), -sin(turn)), near = SIMD2<Float>(sin(turn), cos(turn))
        points = (0..<Self.count).map { k in
            let a = Float(k) / Float(Self.count) * 2 * .pi
            return center + long * (sin(a) * half.x) + near * (cos(a) * half.y)
        }
        self.center = center
        var sum: Float = 0, marks: [Float] = [0]
        for k in points.indices {
            sum += Geo.distance(points[k], points[(k + 1) % points.count])
            marks.append(sum)
        }
        self.marks = marks
        length = sum
    }

    /// 走了 gone 米时在哪、朝哪。
    func at(_ gone: Float) -> (spot: SIMD2<Float>, heading: Float) {
        let p = place(gone)
        return (p, Geo.heading(from: place(gone - 0.08), to: place(gone + 0.08)))
    }

    private func place(_ gone: Float) -> SIMD2<Float> {
        var g = gone.truncatingRemainder(dividingBy: length)
        if g < 0 { g += length }
        let k = min(max((marks.firstIndex { $0 > g } ?? marks.count - 1) - 1, 0), points.count - 1)
        let share = (g - marks[k]) / max(marks[k + 1] - marks[k], 0.0001)
        return points[k] + (points[(k + 1) % points.count] - points[k]) * share
    }

    /// 离 near 近、一圈都宽敞、碰不到 crowd 的。cells：走得到的格子。turn：画面的右边朝哪。
    static func find(in grid: NavGrid, cells: [Int], near: SIMD2<Float>, turn: Float, avoiding crowd: [Crowd]) -> Lap? {
        var best: (cost: Float, lap: Lap)?
        // 从近的找起，找到以后更远的就不用看了
        var places: [(at: SIMD2<Float>, far: Float)] = []
        for i in cells where i % grid.width % 2 == 0 && i / grid.width % 2 == 0 {
            let c = grid.center(i)
            places.append((at: c, far: Geo.distance(c, near)))
        }
        places.sort { $0.far < $1.far }
        for (k, half) in sizes.enumerated() {
            for slant in [0, 0.4, -0.4, 0.8, -0.8, 1.57] as [Float] {
                // 位置只差平移：圈的样子先算一次
                let shape = Lap(center: .zero, half: half, turn: turn + slant).points
                for (c, far) in places {
                    let cost = far + abs(slant) * 1.4 + Float(k) * 0.7
                    guard cost < best?.cost ?? .infinity else { break }
                    let isOpen = shape.allSatisfy { p in
                        let q = p + c
                        return grid.clearance(q) + 0.0005 >= room && !crowd.contains { Geo.distance($0.at, q) < $0.radius + room }
                    }
                    if isOpen { best = (cost, Lap(center: c, half: half, turn: turn + slant)) }
                }
            }
        }
        return best?.lap
    }
}

/// 做好的一种样子：能吃的，或者能坐的。只有数，可以在后台算。
struct DrawnForm {
    let shape: DrawnShape
    let puff: Puff
    /// 坐在哪（米）。
    let seat: SIMD2<Float>
    /// 多宽（米）。
    let wide: Float
    let isRide: Bool

    static func make(_ ink: [Float], _ use: DrawnShape.Use) -> DrawnForm? {
        guard let shape = DrawnShape(ink: ink, use: use), var puff = shape.puff() else { return nil }
        let seat = shape.seat
        if use == .ride { DrawnShape.dent(&puff, at: seat) }
        let across = shape.span.x
        return DrawnForm(shape: shape, puff: puff, seat: seat, wide: across.upperBound - across.lowerBound, isRide: use == .ride)
    }
}
