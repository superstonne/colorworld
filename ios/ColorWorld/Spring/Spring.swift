import Foundation

/// 颜色喷泉：她涂过什么颜色，喷泉就喷什么颜色的水。
/// 是哪座喷泉、水从哪里出来写在内容包的 spring 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Spring: Decodable, Equatable {
    /// 喷泉的元素 id。
    let by: String
    /// 水从哪里出来 [x, y, z]；落在多大的一圈里（米）；水面多高。
    let top: [Float]
    let pool: Float
    let low: Float
    /// 来看的小动物站哪 [x, z]。
    let guest: [Float]

    /// 一道水几滴；从出来到落下几秒；冲多高；最多几道。
    static let drops = 7, fall: Float = 1.15, high: Float = 0.75, most = 6

    var mistake: String? {
        guard top.count == 3, guest.count == 2 else { return "top 要写 [x, y, z]，guest 要写 [x, z]" }
        return pool > 0.1 && low < top[1] ? nil : "pool 要大于 0.1，low 要比 top 低"
    }

    /// 第 jet 道水的第 k 滴现在在哪、多大（0 到 1）。一滴落下去，下一滴接着出来，一直连着。
    func drop(_ k: Int, jet: Int, of jets: Int, time: Float) -> (at: SIMD3<Float>, size: Float) {
        let turns = time / Self.fall + Float(k) / Float(Self.drops), t = turns - turns.rounded(.down)
        let angle = (Float(jet) + 0.5) / Float(max(jets, 1)) * 2 * Float.pi
        // 从 top 冲上去再落到水面：t = 0 在 top，t = 1 在 low
        let down = low - top[1], up = 4 * Self.high * t * (1 - t) + down * t * t
        let at = SIMD3<Float>(top[0] + sin(angle) * pool * t, top[1] + up, top[2] + cos(angle) * pool * t)
        return (at, min(1, t * 6) * min(1, (1 - t) * 8))
    }
}

/// 喷泉边怎么说、轮到问什么。
@MainActor
enum Colors {
    /// 她涂好的一样东西。
    struct Thing: Equatable {
        let id: String
        /// 东西的英文、中文；她用得最多的颜色。
        let word: String
        let zh: String
        let hex: String
        /// 好几个合成一样的："What colour are the balloons?"
        var isMany = false
        @MainActor var en: String? { Voice.english(hex) }
    }

    enum Ask: Equatable {
        /// 指着一样问它是什么颜色："What colour is the sun?" 点它，喷泉就喷出来。
        case what(Thing)
        /// 小动物想要一种颜色："Blue, please!" 是这个颜色的点哪个都行。
        case want(String)
    }

    static let frame = "spring:what", order = "spring:want"

    /// 下一个问什么：先问还没喷过的颜色，问完一种换一种问法；都喷过了是 nil。
    static func next(_ things: [Thing], shown: [String], round: Int) -> Ask? {
        let fresh = things.filter { $0.en.map { !shown.contains($0) } ?? false }
        guard !fresh.isEmpty else { return nil }
        let one = fresh[round % fresh.count]
        return round % 2 == 1 ? one.en.map { .want($0) } : .what(one)
    }

    static func question(_ thing: Thing?) -> Wish.Line {
        guard let thing else { return line("What colour is it?", "它是什么颜色呀？", key: frame) }
        let isMany = thing.isMany || Count.isPair(thing.word)
        return line("What colour \(isMany ? "are" : "is") the \(thing.word)?", "\(thing.zh)是什么颜色呀？", key: frame)
    }

    /// "It's pink!" 说不出名字的颜色只说中文名。
    static func answer(_ hex: String) -> Wish.Line? {
        guard let en = Voice.english(hex) else { return nil }
        return line("It's \(en)!", "是\(chinese(hex))！", key: Ladder.color(en))
    }

    static let blank = line("It's white!", "是白色的！", key: Ladder.color("white"))

    static func please(_ en: String) -> Wish.Line {
        let zh = PaintColor.all.last { $0.en == en }?.spokenName ?? en
        return Wish.Line(en: en.capitalizedFirst + ", please!", zh: "我想要\(zh)！", retold: "{}想要\(zh)！", key: order)
    }

    /// 最后把喷出来的都说一遍："Red, yellow, blue!"
    static func all(_ shown: [String]) -> String { shown.joined(separator: ", ").capitalizedFirst + "!" }

    static let rainbow = line("Wow! It's a rainbow!", "哇！是彩虹！", key: "rainbow")

    private static func chinese(_ hex: String) -> String { PaintColor.find(hex)?.spokenName ?? "" }
    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
