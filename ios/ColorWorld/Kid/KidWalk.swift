import Foundation

// 小人怎么走、怎么做动作。只有纯计算，不碰 RealityKit，单元测试直接测；3D 里的样子在 Kid.swift。
// 所有变化都是慢慢来的：起步加速、到了减速、边走边转身，坐着的先站起来再走，正在做的动作做完才接下一个。

/// 小人的身体：在哪、朝哪、走多快、在做什么。每帧 step 一次，然后照着 clip 播动作。
struct KidWalk {
    enum Act: String { case jump, wave, sit, stand, happy, spin }

    /// 该播哪一段：blend 用几秒接过去，rate 播多快。
    struct Clip: Equatable {
        var name: String
        var blend: Double
        var rate: Float = 1
    }

    /// 走、跑的速度（米/秒），加速、减速（米/秒²），转身（弧度/秒）；剩多远才跑、快到了换回走（米）。
    static let walk: Float = 0.78, run: Float = 1.75, speedUp: Float = 3.2, slowDown: Float = 3.6, turn: Float = 8, far: Float = 1.6, near: Float = 0.55
    /// 站着多久自己坐下；停下多久以后转过来看孩子；差多少才算背对着她（弧度）。
    static let tired: Float = 25, glance: Float = 0.7, aside: Float = 0.9

    /// 每段动作几秒；走一轮、跑一轮前进多少米。
    let seconds: [String: Float]
    let stride: (walk: Float, run: Float)

    private(set) var at: SIMD3<Float>
    private(set) var yaw: Float
    private(set) var speed: Float = 0
    /// 还要经过的点。
    private(set) var path: [SIMD3<Float>] = []
    private(set) var act: Act?
    private(set) var isSeated = false
    /// 做完手上的，接着做这些。
    private(set) var queue: [Act] = []
    private(set) var clip = Clip(name: "idle", blend: 0)
    /// 站定以后看着哪里。
    private var look: SIMD2<Float>?
    private var left: Float = 0
    private var isFast = false
    private var rest: Float = 0
    private var idle: Float = 0

    init(at: SIMD3<Float>, yaw: Float, seconds: [String: Float], stride: (walk: Float, run: Float)) {
        self.at = at
        self.yaw = yaw
        self.seconds = seconds
        self.stride = stride
    }

    var spot: SIMD2<Float> { SIMD2(at.x, at.z) }
    /// 停住了，手上也没事。
    var isFree: Bool { path.isEmpty && queue.isEmpty && (act == nil) }
    /// 转圈时比 yaw 多转的角度。
    var twirl: Float { act == .spin ? Ease.smooth(1 - left / length(.spin)) * 2 * .pi : 0 }

    // MARK: 要做什么

    /// 走过去，到了再做 acts，看着 looking。正坐着就先站起来。
    mutating func go(_ route: [SIMD3<Float>], then acts: [Act] = [], looking: SIMD2<Float>? = nil) {
        path = route
        queue = acts
        look = looking
        rest = 0
    }

    /// 路上有人挡着：换一条路走到同一个地方，到了要做的不变。
    mutating func reroute(_ route: [SIMD3<Float>]) { if !route.isEmpty { path = route } }

    /// 停下来做这些。走着的先刹住，不会突然定住。
    mutating func perform(_ acts: [Act], looking: SIMD2<Float>? = nil) {
        brake()
        queue = acts
        look = looking
        rest = 0
    }

    /// 只留下刹得住的那一小段路。
    private mutating func brake() {
        var room = speed * speed / (2 * Self.slowDown) + (speed > 0.06 ? 0.03 : 0), kept: [SIMD3<Float>] = [], from = at
        for p in path where room > 0 {
            let d = Self.distance(from, p)
            kept.append(d <= room ? p : from + (p - from) * (room / d))
            room -= d
            from = p
        }
        path = kept
    }

    // MARK: 每帧

    /// eye 是孩子在哪边（世界平面坐标）。
    mutating func step(_ dt: Float, eye: SIMD2<Float>) {
        if act != nil {
            left -= dt
            if left <= 0 {
                if act == .sit { isSeated = true }
                act = nil
            }
        }
        if act == nil { beginNext() }
        let turned = steer(dt, eye: eye)
        move(dt)
        choose(dt, isTurning: abs(turned) > 1.2 * dt)
    }

    private mutating func beginNext() {
        if isSeated {
            if queue.first == .sit { queue.removeFirst() }
            guard !path.isEmpty || !queue.isEmpty else { return }
            isSeated = false
            return begin(.stand)
        }
        guard path.isEmpty, speed < 0.3, !queue.isEmpty else { return }
        // 先转过来看着，再做
        if let look, Self.distance(look, spot) > 0.05, abs(Geo.difference(yaw, Geo.heading(from: spot, to: look))) > 0.25 { return }
        begin(queue.removeFirst())
    }

    private mutating func begin(_ next: Act) {
        act = next
        left = length(next)
        rest = 0
    }

    /// 差一点点就播完时换下一段，接的时候两段都还在动。
    private func length(_ act: Act) -> Float { max(0.1, seconds[Self.name(of: act)] ?? 1) - 0.04 }

    /// 转圈借用跳的动作：跳起来转一圈。
    private static func name(of act: Act) -> String { act == .spin ? "jump" : act.rawValue }

    /// 朝要去的地方转，返回转了多少。快转到时慢下来。
    private mutating func steer(_ dt: Float, eye: SIMD2<Float>) -> Float {
        var goal: Float?
        if let p = path.first, act == nil {
            if Self.distance(at, p) > 0.02 { goal = Geo.heading(from: spot, to: SIMD2(p.x, p.z)) }
        } else if act == nil || act == .wave, !isSeated, let look, Self.distance(look, spot) > 0.05 {
            goal = Geo.heading(from: spot, to: look)
        } else if act == nil, !isSeated, path.isEmpty, idle > Self.glance, look == nil, abs(Geo.difference(yaw, Geo.heading(from: spot, to: eye))) > Self.aside {
            look = eye      // 停下来一会儿，转过来让孩子看见脸
        }
        guard let goal else { return 0 }
        let off = Geo.difference(yaw, goal), old = yaw
        yaw = Geo.turn(yaw, toward: goal, limit: Self.turn * dt * min(1, abs(off) * 1.6 + 0.12))
        return Geo.difference(old, yaw)
    }

    private mutating func move(_ dt: Float) {
        let left = Self.length(from: at, path)
        isFast = isFast ? left > Self.near : left > Self.far
        var wish: Float = 0
        if act == nil, !isSeated, let p = path.first {
            // 快到了提前减速，正好停在那儿；身子还没转过去时先慢一点
            wish = min(isFast ? Self.run : Self.walk, (2 * Self.slowDown * left).squareRoot() + 0.05)
            let off = abs(Geo.difference(yaw, Geo.heading(from: spot, to: SIMD2(p.x, p.z))))
            if Self.distance(at, p) > 0.02 { wish *= Float(pow(Double(max(0, cos(min(off, .pi / 2)))), 0.7)) }
        }
        speed = wish > speed ? min(wish, speed + Self.speedUp * dt) : max(wish, speed - Self.slowDown * 1.6 * dt)
        var step = path.isEmpty ? 0 : speed * dt
        while step > 0, let p = path.first {
            let d = Self.distance(at, p)
            if d <= step {
                at = p
                path.removeFirst()
                step -= d
            } else {
                at += (p - at) * (step / d)
                step = 0
            }
        }
    }

    private mutating func choose(_ dt: Float, isTurning: Bool) {
        if let act {
            idle = 0
            clip = Clip(name: Self.name(of: act), blend: act == .jump || act == .spin ? 0.12 : 0.2)
        } else if isSeated {
            clip = Clip(name: "sitting", blend: 0.1)
        } else if speed < 0.06, !isTurning, path.isEmpty {
            idle += dt
            rest += dt
            if rest > Self.tired { queue = [.sit] }
            // 站着时两种小动作换着来：两遍平常的，一遍东张西望的
            let once = seconds["idle"] ?? 3, share = (idle / once).truncatingRemainder(dividingBy: 3)
            clip = Clip(name: share < 2 ? "idle" : "idle2", blend: 0.25)
        } else {
            if speed >= 0.06 || !path.isEmpty {
                idle = 0
                rest = 0
            }
            let isRunning = speed > (clip.name == "run" ? 0.95 : 1.15), name = isRunning ? "run" : "walk"
            // 脚步快慢跟着真的走多快，脚才不打滑
            clip = Clip(name: name, blend: 0.18, rate: max(0.45, speed / (isRunning ? stride.run : stride.walk) * (seconds[name] ?? 1)))
        }
    }

    static func distance(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let d = a - b
        return (d * d).sum().squareRoot()
    }

    static func distance(_ a: SIMD2<Float>, _ b: SIMD2<Float>) -> Float { Geo.distance(a, b) }

    static func length(from start: SIMD3<Float>, _ path: [SIMD3<Float>]) -> Float {
        var p = start, sum: Float = 0
        for q in path {
            sum += distance(p, q)
            p = q
        }
        return sum
    }
}

/// 小人找路。小岛被河分成两边，要过桥；桥上的路是内容包 stories.json 里写好的。
struct KidRoute {
    /// 身体半径（米）。
    static let body: Float = 0.1
    let land: NavGrid
    /// 过桥的路，从这头到那头；没有桥就是空的。
    let bridge: [SIMD3<Float>]
    /// 地面多高。
    let ground: Float

    /// 从 start 走到离 goal 最近的地方。crowd 是要绕开的，绕不过去就直接走。
    func plan(from start: SIMD3<Float>, to goal: SIMD2<Float>, avoiding crowd: [Crowd] = []) -> [SIMD3<Float>] {
        let here = SIMD2(start.x, start.z)
        // 点的是桥：走到桥上那一点
        let onto = step(near: goal), from = step(near: here)
        if let from {
            if let onto { return walk(bridge, from: from, to: onto) }
            // 站在桥上：从到得了的那一头下去
            let ends = [bridge.count - 1, 0].map { end in (end: end, path: cross(end, goal, crowd)) }
            let options = ends.compactMap { e in e.path.map { walk(bridge, from: from, to: e.end) + $0 } }
            return options.min { KidWalk.length(from: start, $0) < KidWalk.length(from: start, $1) } ?? []
        }
        let mine = area(from: here)
        guard !bridge.isEmpty else { return path(here, goal, mine, crowd) }
        // 从哪头上桥
        let near = isIn(mine, 0) ? 0 : isIn(mine, bridge.count - 1) ? bridge.count - 1 : nil
        guard let near else { return path(here, goal, mine, crowd) }
        let away = bridge.count - 1 - near
        let up = { path(here, flat(near), mine, crowd) }
        if let onto { return up() + walk(bridge, from: near, to: onto) }
        let other = area(from: flat(away))
        guard let cell = land.nearestOpen(goal, radius: Self.body, where: { mine.contains($0) || other.contains($0) }) else { return [] }
        if mine.contains(cell) { return path(here, goal, mine, crowd) }
        return up() + walk(bridge, from: near, to: away) + path(flat(away), goal, other, crowd)
    }

    private func flat(_ i: Int) -> SIMD2<Float> { SIMD2(bridge[i].x, bridge[i].z) }
    private func isIn(_ cells: Area, _ i: Int) -> Bool {
        guard let cell = land.nearestOpen(flat(i), radius: Self.body) else { return false }
        return cells.contains(cell)
    }

    /// 走得到的一片地方：每一格走不走得到。
    /// 不用 Set 的 contains 当参数传：安装包（Release）里那样写会闪退，iPad 上的闪退记录就指着那一行。
    private struct Area {
        var has: [Bool]
        func contains(_ i: Int) -> Bool { i >= 0 && i < has.count && has[i] }
    }

    private func area(from p: SIMD2<Float>) -> Area {
        var one = Area(has: [Bool](repeating: false, count: land.clear.count))
        for i in land.reachable(from: p, radius: Self.body) { one.has[i] = true }
        return one
    }

    /// 离这里最近的桥上的点；在草地上、离桥远的不算。
    private func step(near p: SIMD2<Float>) -> Int? {
        guard land.clearance(p) <= 0 || bridge.contains(where: { $0.y > ground + 0.05 && Geo.distance(SIMD2($0.x, $0.z), p) < 0.12 }),
              let best = bridge.indices.min(by: { Geo.distance(flat($0), p) < Geo.distance(flat($1), p) }),
              Geo.distance(flat(best), p) < 0.45, bridge[best].y > ground + 0.05 else { return nil }
        return best
    }

    private func walk(_ way: [SIMD3<Float>], from a: Int, to b: Int) -> [SIMD3<Float>] {
        a <= b ? Array(way[a...b]) : way[b...a].reversed()
    }

    /// 从桥的这一头走不走得到。
    private func cross(_ end: Int, _ goal: SIMD2<Float>, _ crowd: [Crowd]) -> [SIMD3<Float>]? {
        let cells = area(from: flat(end))
        let other = area(from: flat(bridge.count - 1 - end))
        guard let cell = land.nearestOpen(goal, radius: Self.body, where: { cells.contains($0) || other.contains($0) }), cells.contains(cell) else { return nil }
        return path(flat(end), goal, cells, crowd)
    }

    private func path(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ cells: Area, _ crowd: [Crowd]) -> [SIMD3<Float>] {
        // 点在树上、房子上、水里：走到最近的空地
        guard let cell = land.nearestOpen(b, radius: Self.body, where: { cells.contains($0) }) else { return [] }
        let end = land.index(b) == cell ? b : land.center(cell)
        let found = land.path(from: a, to: end, radius: Self.body, avoiding: crowd) ?? land.path(from: a, to: end, radius: Self.body) ?? []
        return found.map { SIMD3($0.x, ground, $0.y) }
    }
}
