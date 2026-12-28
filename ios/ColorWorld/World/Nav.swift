import Foundation

// 动物在整张地图上自由走：能走的地图、寻路、挑目的地、转身。
// 这里只有纯计算，不碰 RealityKit，单元测试直接测。平面坐标 SIMD2 是世界坐标的 (x, z)。

/// 内容包里「能走的地图」：陆地和水里各一张。由 Blender 那边的 nav.py 生成。
struct NavMap: Decodable {
    let land: NavGrid
    let water: NavGrid

    private enum CodingKeys: String, CodingKey { case origin, cell, unit, land, water }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let origin = try c.decode([Float].self, forKey: .origin)
        let cell = try c.decode(Float.self, forKey: .cell)
        let unit = try c.decode(Float.self, forKey: .unit)
        func grid(_ key: CodingKeys) throws -> NavGrid {
            guard origin.count == 2, let g = NavGrid(origin: SIMD2(origin[0], origin[1]), cell: cell, unit: unit,
                                                    rows: try c.decode([String].self, forKey: key)) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "能走的地图格式不对")
            }
            return g
        }
        land = try grid(.land)
        water = try grid(.water)
    }
}

/// 另一只动物占着的地方。
struct Crowd: Equatable {
    let at: SIMD2<Float>
    let radius: Float
}

/// 一只动物现在的样子，给别的动物避让用：站在哪、转一圈扫到多远、从多高到多高。
struct Presence {
    let id: String
    let at: SIMD2<Float>
    let reach: Float
    let low: Float
    let high: Float
    let isAir: Bool
    /// 是哪一只，找伙伴、轮着打盹和招呼孩子时用。
    weak var actor: Actor? = nil

    /// 两只身体之间至少留多少米。
    static let gap: Float = 0.03

    /// 碰得着的动物换算成要避开的圆：不管它在走、坐着、睡着还是发呆。
    /// 圆的半径再加上自己找路用的 body，就是两只不能再靠近的距离。
    func crowd(_ others: [Presence], body: Float) -> [Crowd] {
        others.filter { $0.low < high && $0.high > low }.map { Crowd(at: $0.at, radius: $0.reach + reach + Self.gap - body) }
    }

    /// 会飞的从别的动物头顶上过：返回至少要飞多高。两只都在飞时，高的那只让。
    /// near：多近才升高。
    func clearing(_ others: [Presence], near: Float = 0.9) -> Float {
        var least = -Float.infinity
        for o in others where Geo.distance(o.at, at) < o.reach + reach + near && o.high > low - 2 {
            if !o.isAir || low > o.low || (low == o.low && id > o.id) { least = max(least, o.high + 0.12) }
        }
        return least
    }

    /// 往前挪到 next、升高 climb 会不会撞上谁。
    func bumps(into others: [Presence], at next: SIMD2<Float>, climb: Float) -> Bool {
        others.contains { o in
            let d = Geo.distance(o.at, next)
            return o.low < high + climb && o.high > low + climb && d < o.reach + reach && d < Geo.distance(o.at, at)
        }
    }
}

/// 从一片荷叶跳到另一片：只在动作腾空的那一段（20%–74%）前进，落地时正好站住。
struct Leap {
    let from: SIMD3<Float>
    let to: SIMD3<Float>
    /// 动作播到几成。
    var time: Float = 0

    var position: SIMD3<Float> {
        let k = min(max((time - 0.2) / 0.54, 0), 1)
        return from + (to - from) * k + SIMD3<Float>(0, 0.1 * sin(.pi * k), 0)
    }
}

/// 点到时弹一下：先鼓起来再弹回去。t 是过了多少秒，返回放大几倍。
func tapBounce(_ t: Float) -> Float {
    guard t >= 0, t <= 0.6 else { return 1 }
    return 1 + 0.16 * sin(t / 0.6 * .pi * 3) * pow(1 - t / 0.6, 1.5)
}

/// 点到树和草时多摇几下，慢慢停。t 是过了多少秒，返回多歪几弧度。
func tapShake(_ t: Float) -> Float {
    guard t >= 0, t <= 0.9 else { return 0 }
    let left = 1 - t / 0.9
    return 0.09 * sin(t * 16) * left * left
}

/// 一张格子图：每格记着离最近的障碍还有多远（米）。
struct NavGrid {
    let origin: SIMD2<Float>
    let cell: Float
    let width: Int
    let height: Int
    let clear: [Float]

    /// 每行一个字符串，行沿 +z、列沿 +x，每个字符 0–9，乘 unit 就是离障碍的米数。
    init?(origin: SIMD2<Float>, cell: Float, unit: Float, rows: [String]) {
        guard cell > 0, unit > 0, let first = rows.first, !first.isEmpty else { return nil }
        let w = first.utf8.count
        var values: [Float] = []
        values.reserveCapacity(w * rows.count)
        for row in rows {
            guard row.utf8.count == w else { return nil }
            for ch in row.utf8 {
                guard ch >= 48, ch <= 57 else { return nil }
                values.append(Float(ch - 48) * unit)
            }
        }
        self.origin = origin
        self.cell = cell
        width = w
        height = rows.count
        clear = values
    }

    /// 点落在哪一格；在图外返回 nil。
    func index(_ p: SIMD2<Float>) -> Int? {
        let x = ((p.x - origin.x) / cell).rounded(.down), y = ((p.y - origin.y) / cell).rounded(.down)
        guard x >= 0, y >= 0, x < Float(width), y < Float(height) else { return nil }
        return Int(y) * width + Int(x)
    }

    func center(_ i: Int) -> SIMD2<Float> {
        SIMD2(origin.x + (Float(i % width) + 0.5) * cell, origin.y + (Float(i / width) + 0.5) * cell)
    }

    func clearance(_ p: SIMD2<Float>) -> Float { index(p).map { clear[$0] } ?? 0 }

    /// 比较时留一点点余量，免得 0.15 和 3×0.05 因为小数误差判错。
    private func open(_ i: Int, _ radius: Float) -> Bool { clear[i] > 0 && clear[i] + 0.0005 >= radius }

    /// 离 p 最近的、站得下的格子。
    func nearestOpen(_ p: SIMD2<Float>, radius: Float, where allowed: (Int) -> Bool = { _ in true }) -> Int? {
        if let i = index(p), open(i, radius), allowed(i) { return i }
        var best: (d: Float, i: Int)?
        for i in clear.indices where open(i, radius) && allowed(i) {
            let d = Geo.distance(center(i), p)
            if d < (best?.d ?? .infinity) { best = (d, i) }
        }
        return best?.i
    }

    /// 从 p 走得到的所有格子（身体半径 radius）。
    func reachable(from p: SIMD2<Float>, radius: Float) -> [Int] {
        guard let start = nearestOpen(p, radius: radius) else { return [] }
        var seen = [Bool](repeating: false, count: clear.count)
        var list = [start]
        seen[start] = true
        var k = 0
        while k < list.count {
            let i = list[k]
            k += 1
            let x = i % width, y = i / width
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                let n = ny * width + nx
                if !seen[n], open(n, radius) {
                    seen[n] = true
                    list.append(n)
                }
            }
        }
        return list
    }

    /// 两点之间能不能直着走过去。
    func isStraight(_ a: SIMD2<Float>, _ b: SIMD2<Float>, radius: Float, avoiding crowd: [Crowd] = []) -> Bool {
        let d = Geo.distance(a, b)
        let steps = max(1, Int((d / (cell * 0.4)).rounded(.up)))
        for k in 0...steps {
            let p = a + (b - a) * (Float(k) / Float(steps))
            guard let i = index(p), open(i, radius), !Self.blocked(p, from: a, radius: radius, by: crowd) else { return false }
        }
        return true
    }

    /// 会不会撞上别的动物。已经挨在一起时，往外走不算撞，免得两只都走不掉。
    private static func blocked(_ p: SIMD2<Float>, from start: SIMD2<Float>, radius: Float, by crowd: [Crowd]) -> Bool {
        crowd.contains { c in
            let d = Geo.distance(p, c.at)
            return d < c.radius + radius && d < Geo.distance(start, c.at)
        }
    }

    /// 从 a 到 b 的路，拉直以后只剩拐点（不含起点，含终点）。走不通返回 nil。
    /// 起点或终点不在能走的地方时，用最近的能走的格子代替。
    func path(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float, avoiding crowd: [Crowd] = []) -> [SIMD2<Float>]? {
        // 起点站不下时挪到旁边的空格子，尽量别往另一只动物身上挪
        guard let start = nearestOpen(a, radius: radius, where: { !Self.blocked(center($0), from: a, radius: radius, by: crowd) })
                ?? nearestOpen(a, radius: radius), let goal = nearestOpen(b, radius: radius) else { return nil }
        let startOpen = index(a) == start, goalOpen = index(b) == goal
        let from = startOpen ? a : center(start), end = goalOpen ? b : center(goal)
        let lead = startOpen ? [] : [from]
        if isStraight(from, end, radius: radius, avoiding: crowd) { return lead + [end] }

        var cost = [Float](repeating: .infinity, count: clear.count)
        var came = [Int](repeating: -1, count: clear.count)
        var closed = [Bool](repeating: false, count: clear.count)
        var heap = MinHeap()
        cost[start] = 0
        heap.push(Geo.distance(center(start), end), start)
        while let i = heap.pop() {
            if i == goal { break }
            if closed[i] { continue }
            closed[i] = true
            let x = i % width, y = i / width
            for dy in -1...1 {
                for dx in -1...1 where dx != 0 || dy != 0 {
                    let nx = x + dx, ny = y + dy
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { continue }
                    let n = ny * width + nx
                    guard !closed[n], open(n, radius) else { continue }
                    // 斜着走时两边都要空，不从障碍的角上擦过去
                    if dx != 0, dy != 0, !open(y * width + nx, radius) || !open(ny * width + x, radius) { continue }
                    let p = center(n)
                    if Self.blocked(p, from: from, radius: radius, by: crowd) { continue }
                    let c = cost[i] + cell * (dx != 0 && dy != 0 ? 1.41421 : 1)
                    if c < cost[n] {
                        cost[n] = c
                        came[n] = i
                        heap.push(c + Geo.distance(p, end), n)
                    }
                }
            }
        }
        guard cost[goal] < .infinity else { return nil }
        var cells: [SIMD2<Float>] = [end]
        var i = came[goal]
        while i >= 0, i != start {
            cells.append(center(i))
            i = came[i]
        }
        cells.append(from)
        cells.reverse()
        // 拉直：能直着看到的最远的点，中间的都不要
        var result = lead
        var k = 0
        while k < cells.count - 1 {
            var far = k + 1
            var j = k + 2
            while j < cells.count, isStraight(cells[k], cells[j], radius: radius, avoiding: crowd) {
                far = j
                j += 1
            }
            result.append(cells[far])
            k = far
        }
        return result
    }
}

/// 小顶堆，寻路用。
private struct MinHeap {
    private var items: [(key: Float, value: Int)] = []

    mutating func push(_ key: Float, _ value: Int) {
        items.append((key, value))
        var i = items.count - 1
        while i > 0 {
            let up = (i - 1) / 2
            guard items[i].key < items[up].key else { break }
            items.swapAt(i, up)
            i = up
        }
    }

    mutating func pop() -> Int? {
        guard let top = items.first else { return nil }
        let last = items.removeLast()
        guard !items.isEmpty else { return top.value }
        items[0] = last
        var i = 0
        while true {
            let l = i * 2 + 1, r = l + 1
            var small = i
            if l < items.count, items[l].key < items[small].key { small = l }
            if r < items.count, items[r].key < items[small].key { small = r }
            if small == i { break }
            items.swapAt(i, small)
            i = small
        }
        return top.value
    }
}

/// 平面几何和转身。朝向是绕 Y 轴的角度，模型本身面朝 +X。
enum Geo {
    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float {
        let d = a - b
        return (d.x * d.x + d.y * d.y).squareRoot()
    }

    /// p 离线段 a–b 多远。
    static func distance(_ p: SIMD2<Float>, from a: SIMD2<Float>, to b: SIMD2<Float>) -> Float {
        let way = b - a, off = p - a
        let long: Float = max(way.x * way.x + way.y * way.y, 1e-6)
        let k: Float = min(max((off.x * way.x + off.y * way.y) / long, 0), 1)
        return distance(p, a + way * k)
    }

    /// 折线总长，从 start 开始。
    static func length(from start: SIMD2<Float>, _ path: [SIMD2<Float>]) -> Float {
        var p = start, sum: Float = 0
        for q in path {
            sum += distance(p, q)
            p = q
        }
        return sum
    }

    /// 从 a 看向 b 时的朝向。
    static func heading(from a: SIMD2<Float>, to b: SIMD2<Float>) -> Float { atan2(-(b.y - a.y), b.x - a.x) }

    /// 两个朝向差多少，-π…π。
    static func difference(_ from: Float, _ to: Float) -> Float {
        let d = (to - from).truncatingRemainder(dividingBy: 2 * .pi)
        return d > .pi ? d - 2 * .pi : d < -.pi ? d + 2 * .pi : d
    }

    /// 朝目标转，最多转 limit。
    static func turn(_ from: Float, toward to: Float, limit: Float) -> Float {
        let d = difference(from, to)
        return abs(d) <= limit ? to : from + (d > 0 ? limit : -limit)
    }

    /// 身子还没转过来时走慢一点；差得太多就先原地转。
    static func pace(off difference: Float) -> Float {
        let c = cos(difference)
        return c < 0.35 ? 0 : c
    }
}

/// 飞行的高度：起飞先爬到巡航高度，快到家才往下落，全程平滑。
enum Flight {
    /// 离落点还有 distance（水平）时应该飞多高。
    static func height(landing y: Float, cruise: Float, distance: Float) -> Float {
        let top = max(cruise, y)
        // 最后约一倍高度差的距离用来下降，两头缓
        let run = max((top - y) * 1.3, 0.2)
        let t = min(max(distance / run, 0), 1)
        return y + (top - y) * t * t * (3 - 2 * t)
    }

    /// 这一帧升降多少：差得远时按速度封顶，快到了慢下来。
    static func climb(from y: Float, to wanted: Float, speed: Float, dt: Float) -> Float {
        let gap = wanted - y
        let rate = min(speed * 0.9, max(abs(gap) * 3, 0.12))
        return abs(gap) <= rate * dt ? gap : (gap > 0 ? rate : -rate) * dt
    }

    /// 还没爬到该有的高度时往前慢一点，免得低着头撞上东西。
    static func pace(below gap: Float) -> Float { 1 - 0.75 * min(max(gap / 0.5, 0), 1) }
}

/// 挑下一个目的地。
struct TripPlanner {
    /// 走完一整轮动作要多远：出门至少走这么远，动作才播得完。
    let stride: Float
    /// 走得到的格子；没有地图时为空，在活动圈里挑。
    let cells: [Int]
    let grid: NavGrid?
    /// 蝴蝶搬到涂好的花上住时会变。
    var center: SIMD2<Float>
    let radius: Float
    let body: Float

    /// 活动的地方够不够走完一轮动作。不够就原地做动作。
    var canTravel: Bool { grid != nil ? cells.count > 1 : radius * 2 >= stride }

    /// 从 p 出发去哪、怎么走。几次都挑不到合适的就返回 nil。
    func trip<R: RandomNumberGenerator>(from p: SIMD2<Float>, avoiding crowd: [Crowd], using rng: inout R) -> [SIMD2<Float>]? {
        guard canTravel else { return nil }
        // 有远有近：想走的距离随机，离它最接近的候选优先
        let wish = stride * Float.random(in: 1...6, using: &rng)
        var options: [SIMD2<Float>] = []
        for _ in 0..<24 {
            let q: SIMD2<Float>
            if let grid, let i = cells.randomElement(using: &rng) {
                q = grid.center(i)
            } else {
                let a = Float.random(in: 0..<(2 * .pi), using: &rng), r = Float.random(in: 0...1, using: &rng).squareRoot() * radius
                q = center + SIMD2(cos(a), sin(a)) * r
            }
            if Geo.distance(p, q) >= stride, !crowd.contains(where: { Geo.distance($0.at, q) < $0.radius + body }) { options.append(q) }
        }
        options.sort { abs(Geo.distance(p, $0) - wish) < abs(Geo.distance(p, $1) - wish) }
        for q in options.prefix(4) {
            if let path = route(from: p, to: q, avoiding: crowd) { return path }
        }
        // 圈子刚够大时随机点常常太近：直接走到对面的边上
        guard grid == nil else { return nil }
        let away = p - center, d = Geo.distance(p, center)
        let dir = d > 0.01 ? away / d : SIMD2(1, 0)
        let q = center - dir * radius
        return Geo.distance(p, q) >= stride * 0.9 ? route(from: p, to: q, avoiding: crowd) : nil
    }

    func route(from p: SIMD2<Float>, to q: SIMD2<Float>, avoiding crowd: [Crowd]) -> [SIMD2<Float>]? {
        if let grid { return grid.path(from: p, to: q, radius: body, avoiding: crowd) }
        // 没有地图：直着走，路上有别的动物就不去
        for k in 0...20 {
            let s = p + (q - p) * (Float(k) / 20)
            if crowd.contains(where: { Geo.distance(s, $0.at) < $0.radius + body && Geo.distance(s, $0.at) < Geo.distance(p, $0.at) }) { return nil }
        }
        return [q]
    }
}

/// 双指放大时镜头怎么跟着变低：远看是俯视整座岛，凑近了接近平视，像走进了这个世界。
struct ZoomRig {
    /// 世界平常的距离和俯仰角（弧度，负数往下看）。
    let farDistance: Float
    let farPitch: Float
    let nearDistance: Float
    /// 最近时的俯仰角。
    static let nearPitch: Float = -0.3

    /// 0 = 最近，1 = 平常的距离或更远。
    func amount(_ distance: Float) -> Float {
        let t = log(max(distance, nearDistance) / nearDistance) / log(max(farDistance / nearDistance, 1.01))
        return min(max(t, 0), 1)
    }

    func pitch(at distance: Float) -> Float {
        guard farPitch < Self.nearPitch else { return farPitch }
        let t = amount(distance), s = t * t * (3 - 2 * t)
        return Self.nearPitch + (farPitch - Self.nearPitch) * s
    }

    /// 缩放一步后的俯仰角：跟着距离变化走；原来的角度不在这条线上时慢慢靠回来，不跳。
    func pitch(from pitch: Float, distance old: Float, to new: Float) -> Float {
        let moved = pitch + self.pitch(at: new) - self.pitch(at: old)
        let pull = min(1, abs(log(new / old)) * 1.5)
        return moved + (self.pitch(at: new) - moved) * pull
    }
}
