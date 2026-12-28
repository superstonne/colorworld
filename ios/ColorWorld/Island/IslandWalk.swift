import Foundation

/// 小动物在小岛上能走哪：平地、站得住的顶上、门里、楼梯上。墙、窗、栅栏、屋顶和摆着的东西都挡路。
/// 只走格子中间的直线，不斜着穿角；身子比一格小，所以不会蹭进墙里。
extension IslandGrid {
    /// 站得了吗。
    func canStand(_ c: IslandCell) -> Bool {
        guard holds(c) else { return false }
        switch pieces[c]?.kind {
        case .stairs: return pieces[c.above] == nil        // 上面要空着，不然会撞到头
        case nil, .door: return c.y == 0 || pieces[c.below]?.kind.hasTop == true
        default: return false
        }
    }

    /// 从这一格往 way 走出去，脚下是第几层；走不出去是 nil。
    private func sill(_ c: IslandCell, _ way: Int) -> Int? {
        guard let piece = pieces[c] else { return c.y }
        switch piece.kind {
        case .door: return way % 2 == piece.turn % 2 ? c.y : nil
        case .stairs: return way == piece.turn ? c.y + 1 : way == (piece.turn + 2) % 4 ? c.y : nil
        default: return nil
        }
    }

    /// 一步能走到哪几格。
    func steps(from c: IslandCell) -> [IslandCell] {
        guard canStand(c) else { return [] }
        var out: [IslandCell] = []
        for way in 0..<4 {
            guard let level = sill(c, way) else { continue }
            for y in [level, level - 1] {
                var to = c.next(way)
                to.y = y
                if canStand(to), sill(to, (way + 2) % 4) == level { out.append(to) }
            }
        }
        return out
    }

    /// 从 start 走得到的每一格，记着上一格是谁。
    func reach(from start: IslandCell) -> [IslandCell: IslandCell] {
        guard canStand(start) else { return [:] }
        var from = [start: start], todo = [start], k = 0
        while k < todo.count {
            let c = todo[k]
            k += 1
            for n in steps(from: c) where from[n] == nil {
                from[n] = c
                todo.append(n)
            }
        }
        return from
    }

    /// 最短的路，不含起点；走不到是 nil。
    func path(from start: IslandCell, to goal: IslandCell) -> [IslandCell]? {
        let from = reach(from: start)
        guard from[goal] != nil else { return nil }
        var way: [IslandCell] = [], c = goal
        while c != start, let before = from[c] {
            way.append(c)
            c = before
        }
        return way.reversed()
    }

    /// 这里忽然站不了了（她在这里放了一块）：最近的能站的地方。
    func refuge(near c: IslandCell, besides taken: Set<IslandCell> = []) -> IslandCell? {
        var best: (far: Int, cell: IslandCell)?
        for y in 0..<height {
            for z in 0..<size {
                for x in 0..<size {
                    let n = IslandCell(x, y, z)
                    guard pieces[n]?.kind != .stairs, !taken.contains(n), canStand(n) else { continue }
                    let d = (x - c.x) * (x - c.x) + (z - c.z) * (z - c.z) + (y - c.y) * (y - c.y) * 2
                    if d < best?.far ?? .max { best = (d, n) }
                }
            }
        }
        return best?.cell
    }
}

/// 手指点中了哪里。
struct IslandHit: Equatable {
    /// 点中的那块；点在空地上是 nil。
    var cell: IslandCell?
    /// 往这里放。
    var beside: IslandCell
    /// 点中的是顶上。
    var isTop: Bool
    var far: Float
}

extension IslandGrid {
    /// 点选时每种东西占多大（一格里的比例）：低的 x、y、z 和高的。
    static func box(_ kind: IslandKind) -> (low: SIMD3<Float>, high: SIMD3<Float>) {
        switch kind {
        case .roof: return (SIMD3(0, 0, 0), SIMD3(1, 0.7, 1))
        case .fence: return (SIMD3(0, 0, 0), SIMD3(1, 0.7, 1))
        case .thing: return (SIMD3(0.12, 0, 0.12), SIMD3(0.88, 0.9, 0.88))
        default: return (SIMD3(0, 0, 0), SIMD3(1, 1, 1))
        }
    }

    /// 岛的中心在原点，一格 1 米。
    func corner(_ c: IslandCell) -> SIMD3<Float> {
        SIMD3(Float(c.x) - Float(size) / 2, Float(c.y), Float(c.z) - Float(size) / 2)
    }
    /// 一格地面的正中。
    func floor(_ c: IslandCell) -> SIMD3<Float> { corner(c) + SIMD3(0.5, 0, 0.5) }

    /// 沿着手指的方向看过去，先碰到什么。skipping：藏起来的不算。
    func hit(from eye: SIMD3<Float>, along dir: SIMD3<Float>, skipping: Set<IslandKind> = []) -> IslandHit? {
        var best: IslandHit?
        for (c, piece) in pieces where !skipping.contains(piece.kind) {
            let box = Self.box(piece.kind), at = corner(c)
            guard let (far, axis) = Self.enter(eye, dir, low: at + box.low, high: at + box.high), far < best?.far ?? .infinity else { continue }
            var beside = c
            switch axis {
            case 0: beside.x += dir.x > 0 ? -1 : 1
            case 1: beside.y += dir.y > 0 ? -1 : 1
            default: beside.z += dir.z > 0 ? -1 : 1
            }
            best = IslandHit(cell: c, beside: beside, isTop: axis == 1 && dir.y < 0, far: far)
        }
        if dir.y < -1e-4 {
            let far = -eye.y / dir.y, at = eye + dir * far, half = Float(size) / 2
            if far > 0, far < best?.far ?? .infinity, abs(at.x) < half, abs(at.z) < half {
                let c = IslandCell(Int((at.x + half).rounded(.down)), 0, Int((at.z + half).rounded(.down)))
                best = IslandHit(cell: nil, beside: c, isTop: true, far: far)
            }
        }
        return best
    }

    /// 射线从哪一面进盒子。
    private static func enter(_ o: SIMD3<Float>, _ d: SIMD3<Float>, low: SIMD3<Float>, high: SIMD3<Float>) -> (Float, Int)? {
        var near = -Float.infinity, far = Float.infinity, axis = 0
        for k in 0..<3 {
            if abs(d[k]) < 1e-6 {
                if o[k] < low[k] || o[k] > high[k] { return nil }
                continue
            }
            let a = (low[k] - o[k]) / d[k], b = (high[k] - o[k]) / d[k]
            if min(a, b) > near {
                near = min(a, b)
                axis = k
            }
            far = min(far, max(a, b))
        }
        return near > 0 && near <= far ? (near, axis) : nil
    }

    /// 选着 kind 点了 hit：要放在哪几格。空的就是放不了。
    func spots(for kind: IslandKind, at hit: IslandHit) -> [IslandCell] {
        if kind == .roof {
            // 点在屋顶上：往旁边接一格，不往上摞
            if let c = hit.cell, hit.isTop, pieces[c]?.kind == .roof {
                return (0..<4).map { c.next($0) }.first(where: isFree).map { [$0] } ?? []
            }
            if hit.isTop { return roof(over: hit.beside) }
            // 点在围起来的墙的侧面，也是想给它盖顶
            if let c = hit.cell, pieces[c]?.kind.isWall == true {
                var top = c
                while pieces[top.above]?.kind.isWall == true { top = top.above }
                let all = roof(over: top.above)
                if all.count > 1 { return all }
            }
        }
        return isFree(hit.beside) ? [hit.beside] : []
    }
}
