import Foundation

/// 小岛上的一格。y 是第几层，从 0 起。存成 [x, y, z]。
struct IslandCell: Hashable, Codable {
    var x: Int, y: Int, z: Int

    init(_ x: Int, _ y: Int, _ z: Int) {
        self.x = x
        self.y = y
        self.z = z
    }

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer()
        x = try list.decode(Int.self)
        y = try list.decode(Int.self)
        z = try list.decode(Int.self)
    }

    func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(x)
        try list.encode(y)
        try list.encode(z)
    }

    /// 四个方向，按 turn 0–3：+x、+z、-x、-z。
    static let ways: [(x: Int, z: Int)] = [(1, 0), (0, 1), (-1, 0), (0, -1)]

    func next(_ way: Int, up: Int = 0) -> IslandCell {
        let w = Self.ways[((way % 4) + 4) % 4]
        return IslandCell(x + w.x, y + up, z + w.z)
    }

    var above: IslandCell { IslandCell(x, y + 1, z) }
    var below: IslandCell { IslandCell(x, y - 1, z) }
}

/// 能放的几种东西。什么词、画纸长什么样在 Resources/island.json 里；怎么拼、怎么走是规则，在代码里。
enum IslandKind: String, CaseIterable {
    case block, roof, door, window, stairs, fence, thing

    /// 严严实实的一格：墙、窗。
    var isFull: Bool { self == .block || self == .window }
    /// 能围成屋子的。
    var isWall: Bool { isFull || self == .door }
    /// 拖一下放一排；门、楼梯、屋顶、带来的东西一次一个。
    var makesRows: Bool { self == .block || self == .window || self == .fence }
    /// 上面站得住。
    var hasTop: Bool { isWall }
}

struct IslandPiece: Equatable {
    var kind: IslandKind
    /// 楼梯往哪边上去；门顺着哪边走。
    var turn = 0
    /// 用的是她画的哪张花纹；nil 是白的。
    var skin: String?
    /// 从别的世界带来的："forest/tree1"。
    var thing: String?
}

/// 一座小岛上放了什么。只有规则，和画面无关，可以单独测试。
struct IslandGrid: Equatable {
    /// 一边几格、几层高、最多放几块。
    let size: Int
    let height: Int
    let most: Int
    /// 从别的世界带来的最多几样：鼓鼓的，面比较多。
    let mostThings: Int
    private(set) var pieces: [IslandCell: IslandPiece] = [:]

    init(size: Int = 10, height: Int = 5, most: Int = 300, mostThings: Int = 16) {
        self.size = size
        self.height = height
        self.most = most
        self.mostThings = mostThings
    }

    /// 最早的小岛一边 10 格。岛大了以后往四周各多出这么多格；存档的坐标一直照最早那座数，盖好的东西就还在原地（见 IslandSave）。
    var margin: Int { (size - 10) / 2 }

    /// 整个挪几格，录像用。
    func moved(by n: Int) -> IslandGrid {
        var g = self
        g.pieces = pieces.reduce(into: [:]) { $0[IslandCell($1.key.x + n, $1.key.y, $1.key.z + n)] = $1.value }
        return g
    }

    subscript(_ c: IslandCell) -> IslandPiece? { pieces[c] }

    func holds(_ c: IslandCell) -> Bool {
        c.x >= 0 && c.z >= 0 && c.y >= 0 && c.x < size && c.z < size && c.y < height
    }

    func isFree(_ c: IslandCell) -> Bool { holds(c) && pieces[c] == nil }

    func room(for kind: IslandKind) -> Int {
        let left = most - pieces.count
        guard kind == .thing else { return max(0, left) }
        return max(0, min(left, mostThings - pieces.values.reduce(0) { $0 + ($1.kind == .thing ? 1 : 0) }))
    }

    // MARK: 放、拿走

    /// 放一块。放不下返回 false。
    @discardableResult
    mutating func put(_ piece: IslandPiece, at c: IslandCell) -> Bool {
        guard isFree(c), room(for: piece.kind) > 0 else { return false }
        pieces[c] = piece
        alignDoors(around: c)
        return true
    }

    @discardableResult
    mutating func take(_ c: IslandCell) -> IslandPiece? {
        guard let old = pieces.removeValue(forKey: c) else { return nil }
        alignDoors(around: c)
        return old
    }

    mutating func turn(_ c: IslandCell, to turn: Int) { pieces[c]?.turn = turn }

    mutating func wear(_ skin: String?, at c: IslandCell) { pieces[c]?.skin = skin }

    /// 拿走这一格时一起走的：连着的屋顶是一整片，别的只有自己。
    func whole(_ c: IslandCell) -> [IslandCell] {
        guard let piece = pieces[c] else { return [] }
        return piece.kind == .roof ? patch(c, flat: true) { $0.kind == .roof } : [c]
    }

    /// 和这块连着、种类和花纹都一样的：涂一次，整面墙一起变。
    func alike(_ c: IslandCell) -> [IslandCell] {
        guard let piece = pieces[c] else { return [] }
        return patch(c, flat: false) { $0.kind == piece.kind && $0.skin == piece.skin }
    }

    private func patch(_ start: IslandCell, flat: Bool, _ fits: (IslandPiece) -> Bool) -> [IslandCell] {
        var seen: Set<IslandCell> = [start], todo = [start], found: [IslandCell] = []
        while let c = todo.popLast() {
            found.append(c)
            var near = (0..<4).map { c.next($0) }
            if !flat { near += [c.above, c.below] }
            for n in near where !seen.contains(n) {
                guard let p = pieces[n], fits(p) else { continue }
                seen.insert(n)
                todo.append(n)
            }
        }
        return found
    }

    /// 从 start 往 (x, z) 拖：顺着拖得远的那个方向排成一排，碰到东西、到了岛边就停。start 自己放不下时是空的。
    func row(from start: IslandCell, toX x: Int, z: Int) -> [IslandCell] {
        let dx = min(max(x, 0), size - 1) - start.x, dz = min(max(z, 0), size - 1) - start.z
        let isAcross = abs(dx) >= abs(dz), n = isAcross ? dx : dz, step = n < 0 ? -1 : 1
        var cells: [IslandCell] = []
        for k in 0...abs(n) {
            let c = isAcross ? IslandCell(start.x + k * step, start.y, start.z) : IslandCell(start.x, start.y, start.z + k * step)
            guard isFree(c) else { break }
            cells.append(c)
        }
        return cells
    }

    /// 把 c 那一块挪到 to，花纹和方向都跟着；门到了墙中间会顺着墙。挪不了返回 nil。
    func moving(_ c: IslandCell, to: IslandCell) -> IslandGrid? {
        guard let piece = pieces[c], c != to, isFree(to) else { return nil }
        var g = self
        g.take(c)
        g.put(g.fitted(piece, at: to), at: to)
        return g
    }

    /// 摆在这里时朝哪边：只有门要顺着墙，别的还是她转好的方向。
    func fitted(_ piece: IslandPiece, at c: IslandCell) -> IslandPiece {
        var p = piece
        if p.kind == .door, let turn = doorTurn(c), p.turn % 2 != turn { p.turn = turn }
        return p
    }

    // MARK: 自动对齐

    /// 这一格的门顺着哪边走：两边有墙，就从墙中间穿过去。看不出来时是 nil。
    private func doorTurn(_ c: IslandCell) -> Int? {
        func wall(_ way: Int) -> Int { pieces[c.next(way)]?.kind.isWall == true ? 1 : 0 }
        let x = wall(0) + wall(2), z = wall(1) + wall(3)
        return x == z ? nil : x > z ? 1 : 0
    }

    private mutating func alignDoors(around c: IslandCell) {
        for way in 0..<4 {
            let n = c.next(way)
            guard let door = pieces[n], door.kind == .door, let turn = doorTurn(n) else { continue }
            // 已经顺着墙了就不动：往哪边开是她转的
            if door.turn % 2 != turn { pieces[n]?.turn = turn }
        }
    }

    /// 放在这里应该朝哪边。away 是从孩子这边往里看的方向。
    func turn(for kind: IslandKind, at c: IslandCell, away: Int) -> Int {
        switch kind {
        case .door:
            return doorTurn(c) ?? away % 2
        case .stairs:
            // 旁边有能踩的平台就朝着它上去；几边都有，挑往里走的那边
            for k in [0, 1, 3, 2] {
                let way = (away + k) % 4, to = c.next(way)
                if pieces[to]?.kind.hasTop == true, isFree(to.above) { return way }
            }
            // 接着下面那级往上；或者和旁边那级并排，拼成宽的
            for way in 0..<4 {
                let low = pieces[c.next(way + 2).below]
                if low?.kind == .stairs, low?.turn == way { return way }
            }
            for way in 0..<4 {
                if let side = pieces[c.next(way)], side.kind == .stairs, side.turn % 2 != way % 2 { return side.turn }
            }
            return away % 4
        default:
            return away % 4
        }
    }

    /// 再点一下它转到哪边。方方正正的、自己会连起来的没有方向，是 nil。
    func turned(_ c: IslandCell) -> Int? {
        guard let piece = pieces[c] else { return nil }
        switch piece.kind {
        case .stairs, .thing: return (piece.turn + 1) % 4
        // 装在墙上的门横过来就堵住了，只换一边开
        case .door: return (piece.turn + (doorTurn(c) == nil ? 1 : 2)) % 4
        case .fence:
            let isAlone = !(0..<4).contains { way in pieces[c.next(way)].map { $0.kind == .fence || $0.kind.isWall } ?? false }
            return isAlone ? (piece.turn + 1) % 4 : nil
        case .block, .window, .roof: return nil
        }
    }

    // MARK: 屋顶

    /// 屋子最大多少格，屋顶才一次盖好。
    static let largest = 144

    /// 在 c（一堵墙的顶上）盖屋顶：墙要是围成一圈，整间一起盖；没围起来就只盖这一格。
    func roof(over c: IslandCell) -> [IslandCell] {
        let alone = isFree(c) ? [c] : []
        guard c.y > 0, pieces[c.below]?.kind.isWall == true else { return alone }
        var cells: Set<IslandCell> = []
        // 点在墙角上也算，所以斜着的也看
        for (sx, sz) in [(1, 0), (0, 1), (-1, 0), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
            guard let inside = enclosed(from: IslandCell(c.x + sx, c.y - 1, c.z + sz)) else { continue }
            for i in inside {
                for dx in -1...1 {
                    for dz in -1...1 {
                        let n = IslandCell(i.x + dx, i.y, i.z + dz)
                        if inside.contains(n) || pieces[n]?.kind.isWall == true { cells.insert(n.above) }
                    }
                }
            }
        }
        guard cells.contains(c) else { return alone }
        return cells.filter(isFree).sorted { ($0.z, $0.x) < ($1.z, $1.x) }
    }

    /// 从这一格出发，被墙围住的一片；漏到岛边上就不算。
    private func enclosed(from start: IslandCell) -> Set<IslandCell>? {
        guard holds(start), pieces[start]?.kind.isWall != true else { return nil }
        var seen: Set<IslandCell> = [start], todo = [start]
        while let c = todo.popLast() {
            for way in 0..<4 {
                let n = c.next(way)
                guard holds(n) else { return nil }
                if seen.contains(n) || pieces[n]?.kind.isWall == true { continue }
                seen.insert(n)
                if seen.count > Self.largest { return nil }
                todo.append(n)
            }
        }
        return seen
    }

    // MARK: 屋子

    struct Room: Equatable {
        let inside: Set<IslandCell>
        let walls: Set<IslandCell>
        let doors: Int
    }

    /// 围起来、有屋顶、有门的，就是一间屋子。
    func rooms() -> [Room] {
        var found: [Room] = [], seen: Set<IslandCell> = []
        for door in pieces.keys.filter({ pieces[$0]?.kind == .door }).sorted(by: { ($0.y, $0.z, $0.x) < ($1.y, $1.z, $1.x) }) {
            for way in 0..<4 {
                let start = door.next(way)
                guard !seen.contains(start), let inside = enclosed(from: start) else { continue }
                seen.formUnion(inside)
                guard inside.allSatisfy(isCovered) else { continue }
                var walls: Set<IslandCell> = []
                for c in inside { for w in 0..<4 where pieces[c.next(w)]?.kind.isWall == true { walls.insert(c.next(w)) } }
                found.append(Room(inside: inside, walls: walls, doors: walls.reduce(0) { $0 + (pieces[$1]?.kind == .door ? 1 : 0) }))
            }
        }
        return found
    }

    private func isCovered(_ c: IslandCell) -> Bool {
        guard c.y + 1 < height else { return false }
        for y in (c.y + 1)..<height {
            if let kind = pieces[IslandCell(c.x, y, c.z)]?.kind, kind.isWall || kind == .roof { return true }
        }
        return false
    }
}
