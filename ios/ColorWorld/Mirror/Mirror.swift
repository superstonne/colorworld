import Foundation

/// 照镜子：涂好的小动物走到镜子前，镜子里是她画的那张。她点哪里，哪里就动一动，说出那是什么、有几个。
/// 镜子立在哪、长什么样写在内容包的 mirror 里；身体的部位在 body 里（见 docs/CONTENT.md）。和界面无关，可以单独测试。
struct Mirror: Decodable, Equatable {
    /// 镜子、来照镜子的小动物站哪 [x, z]；镜子多高（米）；怎么画。
    let at: [Float]
    let guest: [Float]
    let size: Float
    let prop: Garden.Prop

    var mistake: String? {
        guard at.count == 2, guest.count == 2, size > 0.2 else { return "at、guest 要写 [x, z]，size 要大于 0.2" }
        return !prop.parts.isEmpty && prop.parts.count == prop.colors.count ? nil : "prop 的 parts 和 colors 要一样多"
    }
}

/// 镜子前怎么说、点到的是哪里、轮到问什么。
enum Looks {
    typealias Part = WorldPack.BodyPart

    /// 点到了哪个部位的第几个。
    struct Touch: Equatable {
        let part: Part
        let spot: Int
    }

    enum Ask: Equatable {
        /// "Where's its nose?" 点中就行。
        case find(Part)
        /// "How many ears does it have?" 一个一个点着数。
        case count(Part)
        var part: Part {
            switch self { case .find(let part), .count(let part): return part }
        }
    }

    /// 先随便点几处再开始问；一共问几个。
    static let free = 3, asks = 4

    /// 能照镜子的部位：每一个在纸上哪里都标好了的。
    static func parts(of element: WorldPack.Element) -> [Part] { (element.body ?? []).filter { !$0.places.isEmpty && $0.places.count == $0.count ?? 1 } }

    /// 点在纸上 p：眼睛、鼻子这些小的先看，再看点中了哪一块。都没有是 nil。
    static func touch(_ p: CGPoint, region: Int?, parts: [Part]) -> Touch? {
        func far(_ place: Part.Place) -> CGFloat { hypot(place.at.x - p.x, place.at.y - p.y) }
        let small = parts.filter(\.regions.isEmpty).flatMap { part in part.places.enumerated().map { (touch: Touch(part: part, spot: $0.offset), far: far($0.element) / $0.element.reach) } }
        if let near = small.min(by: { $0.far < $1.far }), near.far <= 1 { return near.touch }
        guard let region, let part = parts.first(where: { $0.regions.contains(region) }),
              let spot = part.places.indices.min(by: { far(part.places[$0]) < far(part.places[$1]) }) else { return nil }
        return Touch(part: part, spot: spot)
    }

    /// 下一个问什么：好几个的问有几个，一个的问在哪，轮着来；问过的不再问。
    static func next(_ parts: [Part], asked: Set<String>, round: Int) -> Ask? {
        let left = parts.filter { !asked.contains($0.word) }
        let many = left.filter { ($0.count ?? 1) > 1 }, single = left.filter { ($0.count ?? 1) == 1 }
        let turn = round % 2 == 0 ? (many.isEmpty ? single : many) : (single.isEmpty ? many : single)
        guard !turn.isEmpty else { return nil }
        let part = turn[(round / 2) % turn.count]
        return (part.count ?? 1) > 1 ? .count(part) : .find(part)
    }

    static func question(_ ask: Ask) -> Wish.Line {
        let part = ask.part, key = PaintChat.key(part.word)
        switch ask {
        case .find: return line("Where's its \(part.word)?", "它的\(part.name)在哪里呀？", key)
        case .count: return line("How many \(Count.plural(part.word)) does it have?", "它有几\(unit(part))\(part.name)呀？", key)
        }
    }

    /// "It has two pink ears!" 这个部位没涂成一种颜色，就不说颜色。
    static func tell(_ part: Part, tint: PaintChat.Tint?) -> Wish.Line {
        let n = part.count ?? 1, key = PaintChat.key(part.word), zh = tint.map { part.zh.replacingOccurrences(of: part.name, with: "\($0.zh)的\(part.name)") } ?? part.zh
        let bare = [tint?.en, n > 1 ? Count.plural(part.word) : part.word].compactMap { $0 }.joined(separator: " ")
        let thing = n > 1 ? "\(Count.word(n) ?? "\(n)") \(bare)" : ("aeiou".contains(bare.prefix(1)) ? "an " : "a ") + bare
        return line("It has \(thing)!", "它有\(zh)！", key)
    }

    /// 数到第几个。
    static func number(_ n: Int) -> String { (Count.word(n) ?? "\(n)").capitalizedFirst + "!" }

    /// 「两只耳朵」里的「只」。
    private static func unit(_ part: Part) -> String {
        let head = part.zh.replacingOccurrences(of: part.name, with: "")
        return head.count > 1 ? String(head.dropFirst()) : "个"
    }

    private static func line(_ en: String, _ zh: String, _ key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }

    // MARK: 她涂成了什么颜色

    /// 这些点大多是同一种叫得出名字的颜色，就是它；花的、大半没涂的是 nil。每个点是红绿蓝 0 到 255。
    static func color(of dots: [SIMD3<Int>], in palette: [(hex: String, en: String)]) -> String? {
        guard !dots.isEmpty else { return nil }
        let known = palette.compactMap { one in rgb(one.hex).map { (hex: one.hex, en: one.en, rgb: $0) } }
        var hexes: [String: Int] = [:], names: [String: Int] = [:]
        for dot in dots {
            func far(_ c: SIMD3<Int>) -> Int { let d = c &- dot; return d.x * d.x + d.y * d.y + d.z * d.z }
            guard let best = known.min(by: { far($0.rgb) < far($1.rgb) }), far(best.rgb) < 40 * 40 else { continue }
            hexes[best.hex, default: 0] += 1
            names[best.en, default: 0] += 1
        }
        guard let top = names.max(by: { $0.value < $1.value }), Double(top.value) >= Double(dots.count) * 0.6, top.key != "white" else { return nil }
        return known.filter { $0.en == top.key }.max { hexes[$0.hex, default: 0] < hexes[$1.hex, default: 0] }?.hex
    }

    static func rgb(_ hex: String) -> SIMD3<Int>? {
        Int(hex.dropFirst(), radix: 16).map { SIMD3($0 >> 16 & 255, $0 >> 8 & 255, $0 & 255) }
    }
}
