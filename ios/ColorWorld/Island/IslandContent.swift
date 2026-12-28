import Foundation

/// 小岛的内容：能放什么、画纸长什么样、谁住在这里、怎么说。都在 Resources/island.json 里，加一样只改那里。
struct IslandContent: Decodable {
    struct Piece: Decodable {
        /// 规则认得的种类，见 IslandKind。
        let kind: String
        let word: String
        let zh: String
        /// stairs 这种本来就是复数的，前面不加 a，也不数。
        var many: Bool?
        /// 画纸上的线，和许愿的吃的同一种写法（见 Food）。
        let parts: [String]
        /// 小动物会不会开口要。
        var asked: Bool?

        var isMany: Bool { many ?? false }
    }

    struct Ground: Decodable {
        let zh: String
        let parts: [String]
        /// 没涂时的颜色，还有线的颜色。
        let color: String
        let line: String
    }

    /// 从别的世界带来的：哪个词，摆多大（米）。
    struct Thing: Decodable {
        let word: String
        let size: Float
    }

    struct Line: Decodable {
        let en: String
        let zh: String
        var told: String?

        /// 填空：{phrase}、{zh}、{who}。
        func filled(_ phrase: String, _ name: String, who: String) -> (en: String, zh: String, told: String?) {
            func fill(_ s: String) -> String {
                s.replacingOccurrences(of: "{phrase}", with: phrase).replacingOccurrences(of: "{zh}", with: name).replacingOccurrences(of: "{who}", with: who)
            }
            return (fill(en).capitalizedFirst, fill(zh), told.map(fill))
        }
    }

    struct Lines: Decodable {
        let hello: Line
        let ask: Line
        let count: Line
        let thanks: Line
        let house: Line
        /// 还没放够数。
        let more: Line
        let full: Line
    }

    let size: Int
    let height: Int
    let most: Int
    let mostThings: Int
    /// 每种最多留几张花纹。
    let mostSkins: Int
    /// 画纸上的花纹是哪一块正方形：左、上、边长（1600×1200 的纸）。
    let square: [Double]
    let ground: Ground
    let pieces: [Piece]
    let things: [Thing]
    /// 住在这里的，"世界/元素"，涂过的优先；一次来几只。
    let animals: [String]
    let guests: Int
    /// 房子：整间盖好时说的词。
    let house: Piece
    let lines: Lines

    static let bundled: IslandContent? = {
        guard let url = Bundle.main.url(forResource: "island", withExtension: "json") else { return nil }
        do { return try JSONDecoder().decode(IslandContent.self, from: Data(contentsOf: url)) } catch {
            print("小岛的内容读不出来：\(error)")
            return nil
        }
    }()

    var grid: IslandGrid { IslandGrid(size: size, height: height, most: most, mostThings: mostThings) }

    func piece(_ kind: IslandKind) -> Piece? { pieces.first { $0.kind == kind.rawValue } }
    /// 托盘里从左到右。
    var kinds: [IslandKind] { pieces.compactMap { IslandKind(rawValue: $0.kind) } }

    /// 画纸：种类的名字，地面是 ground。
    func food(_ kind: String) -> Food? {
        if kind == "ground" { return Food(word: "island-ground", zh: ground.zh, parts: ground.parts) }
        return pieces.first { $0.kind == kind }.map { Food(word: "island-" + kind, zh: $0.zh, parts: $0.parts) }
    }
}

/// 她画的一张花纹。画本身存在 ArtStore 里。
struct IslandSkin: Codable, Equatable {
    let id: String
    let kind: String
    /// 主要的颜色，说话时用。
    var color: String?
}

/// 存下来的小岛。以后加的字段都要是可选的，旧存档才读得出来。
/// 坐标照最早那座 10 格的岛数，多出来的地方是负数和 10 以上：岛再变大，旧的房子也不会挪地方。
struct IslandSave: Codable, Equatable {
    struct Item: Codable, Equatable {
        var at: IslandCell
        var kind: String
        var turn: Int?
        var skin: String?
        var thing: String?
    }

    var pieces: [Item] = []
    var skins: [IslandSkin]?
    /// 地面的花纹。
    var ground: String?
    /// 每种最近画的是哪张，下次打开还拿着它。
    var latest: [String: String]?
    /// 正画着、还没收起画板的那张：退出去了，下次打开接着收好。
    var unfinished: IslandSkin?

    init() {}

    /// 刚打开时每种拿着哪张：最近画的；旧存档没记，就拿最后加的那张。
    var hands: [IslandKind: String] {
        var hands: [IslandKind: String] = [:]
        for skin in skins ?? [] { if let kind = IslandKind(rawValue: skin.kind) { hands[kind] = skin.id } }
        for (name, id) in latest ?? [:] {
            if let kind = IslandKind(rawValue: name), skins?.contains(where: { $0.id == id && $0.kind == name }) == true { hands[kind] = id }
        }
        return hands
    }

    init(grid: IslandGrid, skins: [IslandSkin], ground: String?, strange: [Item], latest: [String: String]? = nil, unfinished: IslandSkin? = nil) {
        self.latest = latest
        self.unfinished = unfinished
        let m = grid.margin
        pieces = grid.pieces.map { Item(at: IslandCell($0.key.x - m, $0.key.y, $0.key.z - m), kind: $0.value.kind.rawValue, turn: $0.value.turn, skin: $0.value.skin, thing: $0.value.thing) }
            .sorted { ($0.at.y, $0.at.z, $0.at.x) < ($1.at.y, $1.at.z, $1.at.x) } + strange
        self.skins = skins
        self.ground = ground
    }

    /// 摆回岛上。不认得的（以后的版本放的）原样还回来，下次存的时候带上，不弄丢。
    func unpack(into empty: IslandGrid) -> (grid: IslandGrid, strange: [Item]) {
        var grid = empty, strange: [Item] = []
        let known = Set((skins ?? []).map(\.id)), m = empty.margin
        func place(_ item: Item) -> IslandCell { IslandCell(item.at.x + m, item.at.y, item.at.z + m) }
        for item in pieces {
            guard let kind = IslandKind(rawValue: item.kind), kind != .thing || item.thing != nil else {
                strange.append(item)
                continue
            }
            let piece = IslandPiece(kind: kind, turn: ((item.turn ?? 0) % 4 + 4) % 4, skin: item.skin.flatMap { known.contains($0) ? $0 : nil }, thing: item.thing)
            if !grid.put(piece, at: place(item)) { strange.append(item) }
        }
        // 放的时候门会跟着墙转；存的是什么样就什么样
        for item in pieces where grid[place(item)]?.kind.rawValue == item.kind { grid.turn(place(item), to: ((item.turn ?? 0) % 4 + 4) % 4) }
        return (grid, strange)
    }
}
