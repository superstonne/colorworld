import Foundation

/// 彩虹大游行：点气球摊，涂好的小动物排队来要气球，听一句发一发；都拿到了，牵着气球在城堡前走一圈。
/// 摊子在哪、怎么走写在内容包的 parade 里，没写就没有。和界面无关，可以单独测试。
struct Parade: Decodable, Equatable {
    /// 摊子、来要气球的站哪 [x, z]；摊子多高（米）；怎么画；一圈走过哪几处。
    let at: [Float]
    let guest: [Float]
    let size: Float
    let prop: Garden.Prop
    let way: [[Float]]

    var mistake: String? {
        guard at.count == 2, guest.count == 2, size > 0.2 else { return "at、guest 要写 [x, z]，size 要大于 0.2" }
        guard way.count >= 2, way.allSatisfy({ $0.count == 2 }) else { return "way 至少两处，每处 [x, z]" }
        return !prop.parts.isEmpty && prop.parts.count == prop.colors.count ? nil : "prop 的 parts 和 colors 要一样多"
    }
}

/// 要什么气球、怎么说。
@MainActor
enum Balloons {
    /// 一次摆几种颜色；最多几只小动物来要；一只最多要几个。
    static let choices = 4, guests = 3, most = 3
    static let noun = "balloon", order = "parade:order"
    /// 她用过的颜色不够时补上的。
    private static let spare = ["#ff3b30", "#0a84ff", "#ffd60a", "#34c759"]

    struct Order: Equatable {
        /// 英文颜色名。
        let color: String
        let count: Int
    }

    /// 摊子上摆什么颜色：先摆她用过的，同一个名字的只摆一种。
    static func shelf(used: [String]) -> [String] {
        var names = Set<String>()
        let all = (used + spare).filter { hex in Voice.english(hex).map { names.insert($0).inserted } ?? false }
        return Array(all.prefix(choices))
    }

    /// 要的颜色轮着来，数目 1、2、3 换着来，头一个从两个开始，听得出是好几个。
    static func next(_ shelf: [String], round: Int) -> Order? {
        guard !shelf.isEmpty, let color = Voice.english(shelf[(round * 3 + 1) % shelf.count]) else { return nil }
        return Order(color: color, count: [2, 3, 1][round % 3])
    }

    /// "Two blue balloons, please!"
    static func please(_ order: Order) -> Wish.Line {
        let what = Count.phraseChinese(order.count, noun, name: "\(chinese(order.color))的气球")
        return Wish.Line(en: Count.phrase(order.count, "\(order.color) \(noun)").capitalizedFirst + ", please!", zh: "我想要\(what)！", retold: "{}想要\(what)！", key: Self.order)
    }

    /// 发到第几个："Two!"
    static func counted(_ n: Int) -> Wish.Line { Harvest.counted(n) }

    /// 拿的是别的颜色：只说出它是什么。
    static func thats(_ color: String) -> Wish.Line { line(Count.thats("\(color) \(noun)"), "这是\(chinese(color))的气球！", key: Ladder.color(color)) }

    static let thanks = Wish.Line(en: "Thank you!", zh: "谢谢你！", retold: "{}说谢谢你！", key: "thank you")
    static let go = line("Let's go!", "出发啦！", key: "let's go")
    static let bye = line("Bye-bye, balloons!", "气球再见！", key: "bye")

    private static func chinese(_ en: String) -> String { PaintColor.all.last { $0.en == en }?.spokenName ?? en }
    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
