import UIKit

/// 一个世界的内容包，由 tools/build-world.py 生成，放在 Resources/worlds/<id>/。
/// App 里不写死任何世界：加世界只需要加内容包。
struct WorldPack: Decodable {
    let id: String
    let version: Int
    let name: String
    let en: String
    /// 语言阶梯，1 起。
    let level: Int
    /// 世界大小，世界坐标（点），原点在左上角、y 向下，和美术图一致。
    let size: [Double]
    /// 未涂色时纸的颜色。
    let paper: String
    let map: Map
    let start: Camera
    let elements: [Element]
    /// 守护者挑战的门在世界里的位置 [x, y]。
    let door: [Double]?

    struct Map: Decodable {
        let tiles: [Tile]
        /// 点到环境元素用的查找表：每格一个字节，0 是空地，n 是 elements[n-1]。
        let hit: String
        let hitScale: Int
    }

    struct Tile: Decodable {
        let file: String
        let x, y, w, h: Double
    }

    struct Camera: Decodable {
        let x, y, zoom: Double
    }

    struct Element: Decodable, Identifiable {
        enum Kind: String, Decodable { case actor, scenery }
        let id: String
        let kind: Kind
        /// 这个元素承载的英语词（考核用）。没有的元素只念不考。
        let word: String?
        /// 只念、不考的词，例如 sky、bridge。
        let say: String?
        let name: String
        let sheet: String
        let z: Double
        // 角色
        let x, y: Double?
        /// 世界里每个纸面单位多少点。
        let scale: Double?
        /// 角色站在地上的那个点，纸面坐标。
        let foot: [Double]?
        let parts: [Part]?
        let behavior: String?
        /// 角色能走动的范围 [x, y, w, h]，世界坐标。
        let roam: [Double]?
        // 环境
        /// 整张纸（800×600）在世界里对应的矩形 [x, y, w, h]。
        let rect: [Double]?
        /// 原地怎么动：flow、sway、drift、glow、twinkle、none。
        let motion: String?

        var spoken: String? { word ?? say }
    }

    /// 角色的一个部件：几个色块 + 一个转动支点（纸面坐标）。
    struct Part: Decodable {
        let id: String
        let parent: String?
        let regions: [Int]
        let pivot: [Double]
        /// 动作里怎么动：ear、tail、leg、wing、head、none。
        let role: String?
    }

    var worldSize: CGSize { CGSize(width: size[0], height: size[1]) }

    // MARK: 读取与检查

    let folder: URL

    enum CodingKeys: String, CodingKey { case id, version, name, en, level, size, paper, map, start, elements, door }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        version = try c.decode(Int.self, forKey: .version)
        name = try c.decode(String.self, forKey: .name)
        en = try c.decode(String.self, forKey: .en)
        level = try c.decode(Int.self, forKey: .level)
        size = try c.decode([Double].self, forKey: .size)
        paper = try c.decode(String.self, forKey: .paper)
        map = try c.decode(Map.self, forKey: .map)
        start = try c.decode(Camera.self, forKey: .start)
        elements = try c.decode([Element].self, forKey: .elements)
        door = try c.decodeIfPresent([Double].self, forKey: .door)
        folder = decoder.userInfo[.packFolder] as? URL ?? URL(fileURLWithPath: "/")
    }

    static func load(folder: URL) throws -> WorldPack {
        let decoder = JSONDecoder()
        decoder.userInfo[.packFolder] = folder
        let pack = try decoder.decode(WorldPack.self, from: Data(contentsOf: folder.appendingPathComponent("world.json")))
        try pack.validate()
        return pack
    }

    struct Invalid: Error, CustomStringConvertible { let description: String }

    /// 有一处不对就整份不用。
    func validate() throws {
        func fail(_ s: String) throws -> Never { throw Invalid(description: "\(id): \(s)") }
        guard size.count == 2, size[0] > 0, size[1] > 0 else { try fail("size") }
        guard !elements.isEmpty, elements.count < 255 else { try fail("elements 数量") }
        guard Set(elements.map(\.id)).count == elements.count else { try fail("元素 id 重复") }
        let fm = FileManager.default
        for tile in map.tiles where !fm.fileExists(atPath: folder.appendingPathComponent(tile.file).path) {
            try fail("缺少 \(tile.file)")
        }
        guard fm.fileExists(atPath: folder.appendingPathComponent(map.hit).path) else { try fail("缺少 \(map.hit)") }
        for e in elements {
            let sheet = folder.appendingPathComponent(e.sheet)
            for file in ["labels.bin", "lines.png"] where !fm.fileExists(atPath: sheet.appendingPathComponent(file).path) {
                try fail("\(e.id) 缺少 \(file)")
            }
            switch e.kind {
            case .actor:
                guard e.x != nil, e.y != nil, (e.scale ?? 0) > 0, e.foot?.count == 2,
                      let parts = e.parts, !parts.isEmpty, e.roam?.count == 4 else { try fail("\(e.id) 角色缺字段") }
                let ids = Set(parts.map(\.id))
                guard ids.count == parts.count else { try fail("\(e.id) 部件 id 重复") }
                guard parts.filter({ $0.parent == nil }).count == 1 else { try fail("\(e.id) 要有且只有一个根部件") }
                for p in parts {
                    guard p.pivot.count == 2, !p.regions.isEmpty else { try fail("\(e.id).\(p.id) 部件缺字段") }
                    if let parent = p.parent, !ids.contains(parent) { try fail("\(e.id).\(p.id) 父部件不存在") }
                }
            case .scenery:
                guard e.rect?.count == 4 else { try fail("\(e.id) 环境元素缺 rect") }
            }
        }
    }

    /// App 自带的所有世界，按阶梯排好。
    static func bundled() -> [WorldPack] {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("worlds", isDirectory: true),
              let names = try? FileManager.default.contentsOfDirectory(atPath: root.path) else { return [] }
        return names.compactMap { name in
            do { return try load(folder: root.appendingPathComponent(name, isDirectory: true)) } catch {
                print("世界 \(name) 不可用：\(error)")
                return nil
            }
        }.sorted { $0.level < $1.level }
    }

    func element(_ id: String) -> Element? { elements.first { $0.id == id } }

    func sheet(for element: Element) -> Sheet? {
        Sheet.load(id: element.id, folder: folder.appendingPathComponent(element.sheet, isDirectory: true))
    }

    /// 世界坐标上的环境元素。
    func hitTable() -> HitTable? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(map.hit)) else { return nil }
        let w = Int(size[0]) / map.hitScale, h = Int(size[1]) / map.hitScale
        guard data.count == w * h else { return nil }
        return HitTable(cells: [UInt8](data), width: w, height: h, scale: map.hitScale)
    }
}

struct HitTable {
    let cells: [UInt8]
    let width, height, scale: Int

    /// 世界坐标（y 向下）上是哪个环境元素，返回 elements 的下标。
    func element(at p: CGPoint) -> Int? {
        let x = Int(p.x) / scale, y = Int(p.y) / scale
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        let v = Int(cells[y * width + x])
        return v == 0 ? nil : v - 1
    }
}

extension CodingUserInfoKey {
    static let packFolder = CodingUserInfoKey(rawValue: "packFolder")!
}
