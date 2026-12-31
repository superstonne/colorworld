import Foundation
import RealityKit

/// 我的小岛的 3D 那一层，安卓版。规则（怎么拼、怎么走、什么形状）和 iPad 是同一份；这里只记着画面上该有哪些网格、各摆在哪，
/// 编上号交给 Kotlin 画。分片、蹦出来、开门都照着 iPad 的 Island/IslandScene.swift，影子由安卓的引擎自己算。
@MainActor
final class IsleScene {
    /// 同一种、同一张花纹的画在一起。
    struct Look: Hashable {
        let kind: IslandKind
        let skin: String?
        /// 告诉 Kotlin 贴哪张画："block" 是白的那张，"block:编号" 是她画的。
        var name: String { kind.rawValue + (skin.map { ":" + $0 } ?? "") }
    }

    private struct Patch: Hashable {
        static let wide = 8
        let look: Look
        let x: Int, z: Int

        init(_ c: IslandCell, _ piece: IslandPiece) {
            look = Look(kind: piece.kind, skin: piece.skin)
            x = c.x / Self.wide
            z = c.z / Self.wide
        }
    }

    /// 摆在哪、朝哪、多大。
    struct Spot: Equatable {
        var at = SIMD3<Float>.zero, turn = simd_quatf(angle: 0, axis: [0, 1, 0]), scale: Float = 1
        var numbers: [Float] {
            let q = turn.vector
            return [at.x, at.y, at.z, q.x, q.y, q.z, q.w, scale]
        }
    }

    enum Change {
        /// 第 id 件是这个网格、贴这张画。clear 是半透明的。带来的东西没有网格，Kotlin 自己鼓。
        case put(id: Int, look: String, isClear: Bool, isHidden: Bool)
        case drop(id: Int)
        case hide(id: Int, isHidden: Bool)
    }

    private(set) var grid: IslandGrid
    private(set) var walkers: [IslandWalker] = []
    private var bodies: [Entity] = []
    private(set) var driver: CameraDriver
    private let around = Surroundings(field: nil)
    private var isPlaced = false
    private(set) var width: Float = 0, height: Float = 0

    /// 还没交给 Kotlin 的。网格等它来拿。
    private var changes: [Change] = []
    private var shapes: [Int: IslandShape] = [:]
    private var moved: [Int: Spot] = [:]
    private var last = 0

    private var groups: [Patch: Int] = [:]
    private var ghosts: [Int] = []
    private(set) var ghostCells: [IslandCell: IslandPiece] = [:]
    private var leaves: [IslandCell: Leaf] = [:]
    private var toys: [IslandCell: Toy] = [:]
    private var pops: [Pop] = []

    private struct Leaf {
        let id: Int
        var turn: Int
        let skin: String?
        var open: Float = 0
        var side: Float = 1
        var spin: Float = 0
    }
    private struct Toy {
        let id: Int
        let thing: String
        var yaw: Float
        var want: Float
    }
    /// 刚放下的蹦出来，刚拿走的缩回去，转方向的转过去。
    private struct Pop {
        let cells: Set<IslandCell>
        let ids: [Int]
        let middle: SIMD3<Float>
        let isIn: Bool
        var spin: Float = 0
        var goal: Float = 0
        var angle: Float = 0
        var time: Float = 0
    }

    /// 掀开屋顶看里面。
    var isPeeking = false {
        didSet { for (patch, id) in groups where patch.look.kind == .roof { changes.append(.hide(id: id, isHidden: isPeeking)) } }
    }

    init(grid: IslandGrid) {
        self.grid = grid
        let size = Float(grid.size)
        var rules = CameraRules(home: CameraPose(target: SIMD3(0, 0.35, 0), distance: size * 2.42, pitch: -0.72, yaw: 0.5), halfView: 20 * .pi / 180)
        rules.scope = CameraRules.Scope(farthest: rules.home.distance * 1.2, reach: size / 2 + 1, top: Float(grid.height) + 0.5, roam: size / 2, sink: size * 0.4)
        driver = CameraDriver(rules: rules)
        makeLand()
    }

    // MARK: 交给 Kotlin

    func next() -> Change? { changes.isEmpty ? nil : changes.removeFirst() }
    /// 第 id 件的网格，只给一次。
    func shape(_ id: Int) -> IslandShape? { shapes.removeValue(forKey: id) }
    /// 这一帧挪了地方的，最多 most 件，剩下的下一帧再给。
    func moves(_ most: Int) -> [(id: Int, spot: Spot)] {
        let some = moved.prefix(most).map { (id: $0.key, spot: $0.value) }
        for one in some { moved[one.id] = nil }
        return some
    }

    private func add(_ shape: IslandShape?, _ look: String, isClear: Bool = false, isHidden: Bool = false) -> Int {
        last += 1
        if let shape { shapes[last] = shape }
        changes.append(.put(id: last, look: look, isClear: isClear, isHidden: isHidden))
        return last
    }
    private func drop(_ id: Int) {
        shapes[id] = nil
        moved[id] = nil
        changes.append(.drop(id: id))
    }

    // MARK: 镜头

    /// 刚打开时离多近；矮的屏幕（手机）再近一些，一格至少这么多点。
    private static let close: Float = 15, cellAtLeast: Float = 57
    /// 一格在画面上小于这么多点就点不准了：点一下是走近，不是放东西。
    static let tooSmall: Float = 30
    private var points: Float { driver.rules.height / (2 * tan(driver.rules.halfView)) }
    var cellPoints: Float { points / max(driver.pose.distance, 0.1) }

    func resize(_ width: Float, _ height: Float) {
        guard width > 0, height > 0 else { return }
        (self.width, self.height) = (width, height)
        driver.rules.width = width
        driver.rules.height = height
        guard !isPlaced else { return }
        isPlaced = true
        look(at: nearby, seconds: 0)
    }

    /// 在她盖的东西跟前。
    var nearby: CameraPose {
        let built = grid.pieces.keys.map { grid.floor($0) }
        var sum = SIMD3<Float>.zero
        for p in built { sum += p }
        return closeUp(on: built.isEmpty ? .zero : sum / Float(built.count))
    }

    func closeUp(on at: SIMD3<Float>) -> CameraPose {
        let far = min(Self.close, points / Self.cellAtLeast)
        return CameraPose(target: SIMD3(at.x, 0.35, at.z), distance: far, pitch: driver.rules.rig.pitch(at: far), yaw: driver.pose.yaw)
    }

    var isWide: Bool { driver.destination.distance > driver.rules.home.distance * 0.55 }
    /// 整座岛都看得见的地方。
    var overview: CameraPose {
        var pose = driver.rules.home
        pose.target.y -= driver.rules.sink(at: pose.distance)
        return pose
    }
    func look(at pose: CameraPose, seconds: Float) { driver.fly(to: pose, duration: seconds, slack: 100, around: around) }
    func grab() { _ = driver.grab(around: around) }
    func spin(dx: Float) { driver.turn(by: -dx * Hand.turnRate / max(driver.rules.width, 1)) }
    func pinch(by factor: Float, from: SIMD2<Float>, to: SIMD2<Float>) { driver.pinch(by: factor, from: from, to: to, level: 0.5) }
    func twist(by angle: Float) { driver.turn(by: angle) }
    func release(still: Bool) { driver.release(still: still) }
    /// 绕到另一边看：每点一下转四分之一圈。
    func walkAround() {
        var pose = driver.destination
        pose.yaw += .pi / 2
        look(at: pose, seconds: 0.7)
    }

    /// 从孩子这边往里看，最接近哪个方向（IslandCell.ways）。
    var away: Int {
        let x = -sin(driver.pose.yaw), z = -cos(driver.pose.yaw)
        return abs(x) > abs(z) ? (x > 0 ? 0 : 2) : (z > 0 ? 1 : 3)
    }

    // MARK: 手指

    /// old：照那时候的岛算，连着敲时不会一下一下往里钻。
    func hit(at point: SIMD2<Float>, in old: IslandGrid? = nil) -> IslandHit? {
        (old ?? grid).hit(from: driver.pose.eye, along: driver.rules.ray(through: point, from: driver.pose), skipping: isPeeking ? [.roof] : [])
    }

    /// 手指指着第 y 层的哪一格，指到岛外面也算；指着天空是 nil。
    func column(at point: SIMD2<Float>, level y: Int) -> (x: Int, z: Int)? {
        guard let p = driver.rules.point(under: point, height: Float(y), from: driver.pose) else { return nil }
        let half = Float(grid.size) / 2
        return (Int((p.x + half).rounded(.down)), Int((p.z + half).rounded(.down)))
    }

    /// 点中了哪只小动物；被墙挡着的不算。
    func walker(at point: SIMD2<Float>) -> IslandWalker? {
        let far = hit(at: point)?.far ?? .infinity, eye = driver.pose.eye
        var best: (walker: IslandWalker, gap: Float)?
        for w in walkers {
            let half = SIMD3<Float>(0, w.height / 2, 0), middle = w.holder.position + half
            guard let p = screen(middle), let top = screen(middle + half), simd_distance(eye, middle) < far + 0.6 else { continue }
            let gap = simd_distance(p, point)
            if gap < max(simd_distance(p, top) * 1.1, 30), gap < best?.gap ?? .infinity { best = (w, gap) }
        }
        return best?.walker
    }

    /// 世界里的一点在画面的哪里（点）。
    func screen(_ p: SIMD3<Float>) -> SIMD2<Float>? {
        guard height > 0 else { return nil }
        let pose = driver.pose, v = p - pose.eye
        let forward = SIMD3<Float>(-cos(pose.pitch) * sin(pose.yaw), sin(pose.pitch), -cos(pose.pitch) * cos(pose.yaw))
        let right = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw))
        let up = SIMD3<Float>(sin(pose.pitch) * sin(pose.yaw), cos(pose.pitch), sin(pose.pitch) * cos(pose.yaw))
        let deep = simd_dot(v, forward)
        guard deep > 0.1 else { return nil }
        let k: Float = height / 2 / tan(driver.rules.halfView) / deep
        let x: Float = width / 2 + simd_dot(v, right) * k, y: Float = height / 2 - simd_dot(v, up) * k
        return SIMD2(x, y)
    }

    // MARK: 岛

    private static let rim: Float = 0.45

    private func makeLand() {
        let half = Float(grid.size) / 2, up = SIMD3<Float>(0, 1, 0)
        var tiles = IslandShape()
        for z in 0..<grid.size {
            for x in 0..<grid.size {
                let at = grid.corner(IslandCell(x, 0, z))
                tiles.quad([at + SIMD3(0, 0, 1), at + SIMD3(1, 0, 1), at + SIMD3(1, 0, 0), at], [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)], out: up)
            }
        }
        _ = add(tiles, "ground")

        // 岛边和底下的石头：一圈圈圆角方块叠起来，越往下越小
        func ring(_ r: Float, _ y: Float) -> [SIMD3<Float>] {
            (0..<48).map { k -> SIMD3<Float> in
                let a = Float(k) / 48 * 2 * .pi, c = cos(a), s = sin(a)
                let x: Float = (c < 0 ? -1 : 1) * pow(abs(c), 0.2) * r, z: Float = (s < 0 ? -1 : 1) * pow(abs(s), 0.2) * r
                return SIMD3(x, y, z)
            }
        }
        func band(_ levels: [(Float, Float)], _ color: String) {
            var s = IslandShape()
            let none = [SIMD2<Float>](repeating: .zero, count: 4)
            for i in 0..<(levels.count - 1) {
                let a = ring(levels[i].0, levels[i].1), b = ring(levels[i + 1].0, levels[i + 1].1)
                let slant = levels[i].0 - levels[i + 1].0, drop = levels[i].1 - levels[i + 1].1
                // 往下收的朝下，往下放的朝上
                func out(_ p: SIMD3<Float>) -> SIMD3<Float> {
                    let flat = SIMD3<Float>(p.x, 0, p.z) / max(simd_length(SIMD2<Float>(p.x, p.z)), 0.01)
                    return simd_normalize(flat * drop + SIMD3<Float>(0, -slant, 0))
                }
                for k in 0..<48 {
                    let j = (k + 1) % 48
                    s.quad([a[k], a[j], b[j], b[k]], none, out: out(a[k]) + out(b[j]), smooth: [out(a[k]), out(a[j]), out(b[j]), out(b[k])])
                }
            }
            _ = add(s, color)
        }
        let edge = half + Self.rim
        band([(half * 0.98, -0.012), (edge, -0.02), (edge + 0.1, -0.16), (edge - 0.02, -0.42)], "#a9d67c")
        // 岛大了，底下的石头跟着厚
        let k = half / 5, deep = 1 + (k - 1) * 0.6
        band([(edge - 0.06, -0.36), (edge - 0.5 * k, -1.0 * deep), (edge - 1.7 * k, -1.9 * deep), (edge - 3.4 * k, -2.7 * deep), (0.4, -3.2 * deep)], "#dcc3a1")

        // 几朵云，摆在旁边和下面
        let cloud = 1 + (k - 1) * 0.5
        var puffs = IslandShape()
        for (x, y, z, s) in [(-9.5, -1.8, -4.0, 1.0), (8.8, -2.6, -6.5, 1.3), (-7.5, -3.6, 6.0, 0.9), (9.5, -3.2, 4.5, 1.1)] as [(Float, Float, Float, Float)] {
            for (dx, r) in [(-0.95, 0.65), (0, 1.0), (1.0, 0.7)] as [(Float, Float)] {
                let at = SIMD3<Float>(x * k + dx * s * cloud, y * deep, z * k)
                Self.ball(&puffs, at: at, radius: SIMD3<Float>(1, 0.72, 1) * (r * s * cloud))
            }
        }
        _ = add(puffs, "#ffffff")
    }

    private static func ball(_ s: inout IslandShape, at: SIMD3<Float>, radius r: SIMD3<Float>) {
        func on(_ i: Int, _ j: Int) -> SIMD3<Float> {
            let up = Float(i) / 10 * .pi, round = Float(j) / 20 * 2 * .pi
            return SIMD3(sin(up) * cos(round), cos(up), sin(up) * sin(round))
        }
        for i in 0..<10 {
            for j in 0..<20 {
                let p = [on(i, j), on(i, j + 1), on(i + 1, j + 1), on(i + 1, j)]
                let n = p.map { simd_normalize($0 / r) }
                // 两头的四边形有两个点叠在一起，按那三个点算朝向
                let corners = i == 0 ? [2, 3, 0, 1] : [0, 1, 2, 3]
                s.quad(corners.map { at + p[$0] * r }, [SIMD2<Float>](repeating: .zero, count: 4), out: on(i, j) + on(i + 1, j + 1), smooth: corners.map { n[$0] })
            }
        }
    }

    // MARK: 放、拿走

    /// 先看看放在那里是什么样：半透明的，不算放下。空的就是收起来。
    func preview(_ cells: [IslandCell: IslandPiece]) {
        guard cells != ghostCells else { return }
        ghostCells = cells
        ghosts.forEach(drop)
        ghosts = []
        guard !cells.isEmpty else { return }
        // 和旁边已经有的一起算，栅栏、屋顶才连得上
        var all = grid
        for (c, piece) in cells { all.put(piece, at: c) }
        for (look, list) in sorted(Set(cells.keys), in: cells) {
            let shape = IslandShape.make(list, in: all)
            if !shape.isEmpty { ghosts.append(add(shape, look.name, isClear: true)) }
        }
        for (c, piece) in cells where piece.kind == .thing {
            guard let thing = piece.thing else { continue }
            let id = add(nil, "thing:" + thing, isClear: true)
            moved[id] = Spot(at: grid.floor(c), turn: simd_quatf(angle: Self.front(piece.turn), axis: [0, 1, 0]))
            ghosts.append(id)
        }
    }

    /// 同一种花纹的分在一起；带来的东西另外摆。
    private func sorted(_ cells: Set<IslandCell>, in pieces: [IslandCell: IslandPiece]) -> [Look: [IslandCell]] {
        var out: [Look: [IslandCell]] = [:]
        for c in cells { if let p = pieces[c], p.kind != .thing { out[Look(kind: p.kind, skin: p.skin), default: []].append(c) } }
        return out
    }

    /// 换成新的样子。只重做变了的那几片。
    func show(_ new: IslandGrid, isQuiet: Bool = false) {
        let old = grid
        guard new != old || isQuiet else { return }
        grid = new
        let changed = Set(old.pieces.keys).union(new.pieces.keys).filter { old[$0] != new[$0] }
        let added = changed.filter { new[$0] != nil && (old[$0]?.kind != new[$0]?.kind || old[$0]?.thing != new[$0]?.thing) }
        let gone = changed.filter { old[$0] != nil && new[$0] == nil }
        // 动到一半的又变了：旧的那份不要了，下面重新画
        var stale: Set<IslandCell> = []
        pops.removeAll { pop in
            guard pop.isIn, !pop.cells.isDisjoint(with: changed) else { return false }
            let isSpin = pop.spin != 0 && changed == pop.cells && gone.isEmpty && added.isEmpty
            guard !isSpin else { return false }
            pop.ids.forEach(drop)
            stale.formUnion(pop.cells)
            return true
        }
        if !isQuiet {
            if !gone.isEmpty { pop(gone, in: old, isIn: false) }
            if !added.isEmpty { pop(added, in: new, isIn: true) }
            for c in changed where !added.contains(c) && !gone.contains(c) {
                guard let a = old[c]?.turn, let b = new[c]?.turn, a != b else { continue }
                let step = ((b - a) % 4 + 4) % 4
                pop([c], in: new, isIn: true, spin: Float(step == 3 ? -1 : step) * .pi / 2)
            }
        }
        var patches: Set<Patch> = []
        for c in stale { if let p = new[c] { patches.insert(Patch(c, p)) } }
        for c in isQuiet ? Set(new.pieces.keys) : changed {
            for piece in [old[c], new[c]].compactMap({ $0 }) { patches.insert(Patch(c, piece)) }
            guard !isQuiet else { continue }
            // 旁边的屋顶、栅栏、墙的样子也跟着变；屋顶隔一格也看
            for dx in -2...2 {
                for dy in -1...1 {
                    for dz in -2...2 {
                        let n = IslandCell(c.x + dx, c.y + dy, c.z + dz)
                        if let p = new[n] { patches.insert(Patch(n, p)) }
                    }
                }
            }
        }
        rebuild(patches)
        hang()
        placeToys()
        let claims = walkers.map(\.claims)
        for (i, walker) in walkers.enumerated() {
            walker.rethink(new, taken: Set(claims.indices.filter { $0 != i }.flatMap { claims[$0] }))
        }
    }

    private func rebuild(_ patches: Set<Patch>) {
        let hidden = pops.reduce(into: Set<IslandCell>()) { if $1.isIn { $0.formUnion($1.cells) } }
        for patch in patches where patch.look.kind != .thing {
            let look = patch.look, wide = Patch.wide
            var cells: [IslandCell] = []
            for y in 0..<grid.height {
                for z in (patch.z * wide)..<((patch.z + 1) * wide) {
                    for x in (patch.x * wide)..<((patch.x + 1) * wide) {
                        let c = IslandCell(x, y, z)
                        if let p = grid[c], p.kind == look.kind, p.skin == look.skin, !hidden.contains(c) { cells.append(c) }
                    }
                }
            }
            if let id = groups.removeValue(forKey: patch) { drop(id) }
            let shape = IslandShape.make(cells, in: grid)
            if !shape.isEmpty { groups[patch] = add(shape, look.name, isHidden: isPeeking && look.kind == .roof) }
        }
    }

    /// 单独做一份会动的，动完了再并进大网格。
    private func pop(_ cells: Set<IslandCell>, in grid: IslandGrid, isIn: Bool, spin: Float = 0) {
        let solid = cells.filter { grid[$0]?.kind != .thing }
        guard !solid.isEmpty else { return }
        // 连着点：那一份还在，接着往下转
        if spin != 0, let i = pops.firstIndex(where: { $0.isIn && $0.cells == solid }) {
            pops[i].goal -= spin
            pops[i].spin = pops[i].angle - pops[i].goal
            pops[i].time = 0
            return
        }
        var middle = SIMD3<Float>.zero
        for c in solid { middle += grid.floor(c) }
        middle /= Float(solid.count)
        var ids: [Int] = []
        for (look, list) in sorted(solid, in: grid.pieces) {
            let shape = IslandShape.make(list, in: grid)
            if !shape.isEmpty { ids.append(add(shape, look.name)) }
        }
        let new = Pop(cells: solid, ids: ids, middle: middle, isIn: isIn, spin: spin, angle: spin)
        pops.append(new)
        place(new, scale: isIn && spin == 0 ? 0.3 : 1)
    }

    /// 网格里的点是岛上的位置：绕 middle 转、放大。
    private func place(_ pop: Pop, scale: Float) {
        let turn = simd_quatf(angle: pop.angle, axis: [0, 1, 0]), at = pop.middle - turn.act(pop.middle * scale)
        for id in pop.ids { moved[id] = Spot(at: at, turn: turn, scale: scale) }
    }

    private func stepPops(_ dt: Float) {
        guard !pops.isEmpty else { return }
        var done: [Pop] = []
        for i in pops.indices {
            pops[i].time += dt / (pops[i].isIn ? 0.28 : 0.18)
            let t = min(pops[i].time, 1), back = t - 1
            // 冲过头一点再弹回来
            let s: Float = pops[i].isIn ? 1 + 2.7 * back * back * back + 1.7 * back * back : 1 - t * t
            if pops[i].spin != 0 {
                pops[i].angle = pops[i].goal + pops[i].spin * (1 - s)
                place(pops[i], scale: 1)
            } else { place(pops[i], scale: max(s, 0.02)) }
            if t >= 1 { done.append(pops[i]) }
        }
        guard !done.isEmpty else { return }
        pops.removeAll { $0.time >= 1 }
        var patches: Set<Patch> = []
        for pop in done {
            pop.ids.forEach(drop)
            if pop.isIn { for c in pop.cells { if let p = grid[c] { patches.insert(Patch(c, p)) } } }
        }
        rebuild(patches)
    }

    /// 门扇：每扇门一个，走近了自己开。
    private func hang() {
        let doors = grid.pieces.filter { $0.value.kind == .door }
        for (c, leaf) in leaves where doors[c] == nil || doors[c]?.skin != leaf.skin {
            drop(leaf.id)
            leaves[c] = nil
        }
        for (c, piece) in doors {
            var leaf = leaves[c] ?? Leaf(id: add(IslandShape.leaf, Look(kind: .door, skin: piece.skin).name), turn: -1, skin: piece.skin)
            guard leaf.turn != piece.turn else { continue }
            leaf.turn = piece.turn
            leaf.spin = spin(at: c)
            place(leaf, at: c)
            leaves[c] = leaf
        }
    }

    private func place(_ leaf: Leaf, at c: IslandCell) {
        let way = IslandCell.ways[leaf.turn % 4], side = IslandShape.post + 0.005 - 0.5
        let more = simd_quatf(angle: leaf.spin, axis: [0, 1, 0])
        // 合页在门洞的一边：朝 +x 时在 -z 那边，跟着门一起转
        let off = SIMD3<Float>(-Float(way.z), 0, Float(way.x)) * side
        let swing = simd_quatf(angle: -Float(leaf.turn) * .pi / 2 + leaf.side * leaf.open * 1.6, axis: [0, 1, 0])
        moved[leaf.id] = Spot(at: grid.floor(c) + more.act(off), turn: more * swing)
    }

    /// 这一格离转好还差多少。
    private func spin(at c: IslandCell) -> Float { pops.first { $0.isIn && $0.cells.contains(c) }.map { $0.angle - $0.goal } ?? 0 }

    private func stepLeaves(_ dt: Float) {
        for c in Array(leaves.keys) {
            guard var leaf = leaves[c] else { continue }
            let guest = walkers.first { $0.claims.contains(c) }
            if let guest, leaf.open < 0.02 {
                // 顺着它走的方向推开
                let way = IslandCell.ways[leaf.turn % 4], v = guest.holder.position - grid.floor(c)
                leaf.side = v.x * Float(way.x) + v.z * Float(way.z) < 0 ? 1 : -1
            }
            let want: Float = guest == nil ? 0 : 1, left = spin(at: c)
            guard abs(want - leaf.open) > 0.001 || left != leaf.spin else { continue }
            leaf.spin = left
            leaf.open += min(max(want - leaf.open, -dt * 2), dt * 4)
            place(leaf, at: c)
            leaves[c] = leaf
        }
    }

    private func placeToys() {
        for (c, toy) in toys where grid[c]?.thing != toy.thing {
            drop(toy.id)
            toys[c] = nil
        }
        for (c, piece) in grid.pieces where piece.kind == .thing {
            let want = Self.front(piece.turn)
            if toys[c] != nil {
                toys[c]!.want = want
                continue
            }
            guard let thing = piece.thing else { continue }
            let id = add(nil, "thing:" + thing)
            toys[c] = Toy(id: id, thing: thing, yaw: want, want: want)
            moved[id] = Spot(at: grid.floor(c), turn: simd_quatf(angle: want, axis: [0, 1, 0]))
        }
    }

    private func stepToys(_ dt: Float) {
        for (c, toy) in toys where toy.yaw != toy.want {
            let yaw = abs(Geo.difference(toy.yaw, toy.want)) < 0.01 ? toy.want : Geo.turn(toy.yaw, toward: toy.want, limit: dt * 7)
            toys[c]!.yaw = yaw
            moved[toy.id] = Spot(at: grid.floor(c), turn: simd_quatf(angle: yaw, axis: [0, 1, 0]))
        }
    }

    /// 带来的东西正面朝着放下它时孩子站的那边。
    private static func front(_ turn: Int) -> Float {
        let away = IslandCell.ways[turn % 4]
        return atan2(-Float(away.x), -Float(away.z))
    }

    // MARK: 小动物

    /// 量好了大小的一只住进来；放不下就不来。
    func welcome(_ element: WorldPack.Element, box: BoundingBox) -> Bool {
        let model = Entity()
        model.ownBounds = box
        model.components.set(ModelComponent())
        model.availableAnimations = [.timeline]
        let taken = Set(walkers.flatMap(\.claims)), m = grid.margin
        let corner = [IslandCell(m + 2, 0, m + 8), IslandCell(m + 5, 0, m + 8), IslandCell(m + 8, 0, m + 7)][walkers.count % 3]
        guard let start = grid.refuge(near: corner, besides: taken), let walker = IslandWalker(element: element, model: model, id: element.id, at: start, in: grid) else { return false }
        walkers.append(walker)
        bodies.append(model)
        return true
    }

    /// 每只 11 个数：在哪、朝哪、多大，动作放到第几秒、上一段第几秒、新的占几成。和 Life 的一样。
    var cast: [Float] {
        var out: [Float] = []
        for (walker, body) in zip(walkers, bodies) {
            let old = body.fading, now = body.player?.moment ?? 0
            out += Spot(at: walker.holder.position, turn: walker.holder.orientation, scale: walker.holder.scale.x).numbers
            out += [now, old?.player.moment ?? now, old.map { 1 - $0.left / $0.whole } ?? 1]
        }
        return out
    }

    // MARK: 每一帧

    func update(_ dt: Float) {
        _ = driver.step(dt: dt, still: false, around: around)
        stepPops(dt)
        let claims = walkers.map(\.claims), eye = driver.pose.eye
        for (i, walker) in walkers.enumerated() {
            var taken: Set<IslandCell> = []
            for (j, list) in claims.enumerated() where j != i { taken.formUnion(list) }
            // 这一帧里先走的刚占上的也算
            for j in 0..<i { taken.formUnion(walkers[j].claims) }
            walker.update(dt: dt, grid: grid, taken: taken, eye: eye)
            bodies[i].stepAnimation(dt)
        }
        stepLeaves(dt)
        stepToys(dt)
    }
}
