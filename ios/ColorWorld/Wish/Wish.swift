import Foundation

/// 小动物许的一个愿。每个愿一个编号、一个文件夹，所以新画永远不会盖掉旧画。
struct Wish: Codable, Identifiable, Equatable {
    enum Kind: String, Codable {
        /// 想吃东西：涂一张印好线条的画纸
        case food
        /// 想换颜色：重新涂它自己
        case color
        /// 给个惊喜：一张白纸，画什么都行
        case surprise
        /// 不是愿望：换颜色之前的旧样子，收起来留着
        case keepsake
    }

    var id = UUID().uuidString
    /// 哪个世界、谁许的（元素 id）。
    let world: String
    let who: String
    let kind: Kind
    /// 想要的东西或颜色（英文）。惊喜没有。
    let word: String?
    var made = Date()
    /// 什么时候画好的；没画好的是 nil，下次打开还是它。
    var granted: Date?
    /// 旧样子：是为哪个愿收起来的。一个愿只收一次。
    var keptFor: String?

    static let order: [Kind] = [.food, .color, .surprise, .food, .food, .surprise]
    /// 几天没听到就该再听一次。
    static let restDays = 3
    static var colors: [String] { WishContent.bundled.colors }

    /// 下一个愿。past 是以前的愿（旧样子不算）；walkers 是涂好了、走得到东西跟前的动物；colorOf 是它现在的颜色（英文）。
    /// 想吃的先挑这个世界里学的词，再挑新的。rested：这个词几天没听到了，搁了几天的先拿出来，许愿也是复习。
    static func next(in world: String, words: [String], walkers: [String], past: [Wish],
                     rested: (String) -> Int = { _ in 0 }, colorOf: (String) -> String?) -> Wish? {
        guard !walkers.isEmpty else { return nil }
        let past = past.filter { $0.kind != .keepsake }
        let kind = order[past.count % order.count]
        // 上次许过的歇一歇，换一只
        let last = past.max { $0.made < $1.made }?.who
        let others = walkers.filter { $0 != last }, turn = others.isEmpty ? walkers : others
        let who = turn.min { a, b in
            let na = past.filter { $0.who == a }.count, nb = past.filter { $0.who == b }.count
            return na == nb ? a < b : na < nb
        } ?? turn[0]
        let before = past.filter { $0.kind == kind }.count
        switch kind {
        case .food:
            let foods = Food.all.filter { words.contains($0.word) } + Food.all.filter { !words.contains($0.word) }
            guard !foods.isEmpty else { return Wish(world: world, who: who, kind: .surprise, word: nil) }
            let turn = foods[before % foods.count].word
            let longest = foods.map(\.word).filter { rested($0) >= restDays }.max { rested($0) < rested($1) }
            return Wish(world: world, who: who, kind: .food, word: longest ?? turn)
        case .color:
            // 已经是这个颜色的就不许了
            let options = colors.filter { $0 != colorOf(who) }
            guard !options.isEmpty else { return Wish(world: world, who: who, kind: .surprise, word: nil) }
            return Wish(world: world, who: who, kind: .color, word: options[before % options.count])
        case .surprise, .keepsake:
            return Wish(world: world, who: who, kind: .surprise, word: nil)
        }
    }

    // MARK: 说什么

    /// 一句话：英文、它自己说的中文、主播转述的中文（{} 换成它的名字），和记「听过几次」用的名字（决定要不要跟着说中文）。
    struct Line: Equatable {
        let en: String
        let zh: String
        let retold: String
        let key: String

        func told(by name: String) -> String { retold.replacingOccurrences(of: "{}", with: name) }
    }

    /// 句式，和里面的词分开记听过几遍。惊喜那句没有要换的词。
    var frame: String? {
        switch kind {
        case .food: return "wish:want"
        case .color: return "wish:paint"
        case .surprise, .keepsake: return nil
        }
    }

    /// 许愿的那句。knows：能说整句，不能就只说那个词（语言阶梯第 7 级，见 Ladder.canHearSentence）。
    /// newFrame：这个句式还没听熟，中文跟着句式走；不然 apple 早会了，第一次听到整句时就没有中文。
    @MainActor
    func asking(knows: Bool, newFrame: Bool = false) -> Line {
        switch kind {
        case .food:
            let word = word ?? "", name = Food.find(word)?.zh ?? word
            return Line(en: knows ? "I want \(Voice.article(word))!" : word.capitalizedFirst + "!", zh: "我想吃\(name)！", retold: "{}想吃\(name)！",
                        key: knows && newFrame ? frame ?? word : word)
        case .color:
            let word = word ?? "", name = tint?.spokenName ?? word
            return Line(en: knows ? "Paint me \(word), please!" : word.capitalizedFirst + "!", zh: "把我涂成\(name)吧！", retold: "{}想变成\(name)！",
                        key: knows && newFrame ? frame ?? word : key ?? word)
        case .surprise, .keepsake:
            return Line(en: "Surprise me!", zh: "给我一个惊喜吧，画什么都行！", retold: "{}想要一个惊喜，画什么都行！", key: "wish:surprise")
        }
    }

    /// 掌握度里的名字：颜色和东西分开记。和 Ladder.color 一样的写法。
    var key: String? { word.map { kind == .color ? "color:" + $0 : $0 } }

    /// 想要的颜色。
    var tint: PaintColor? { kind == .color ? PaintColor.all.last { $0.en == word } : nil }

    /// 说的时候头像旁边的气泡里放什么；想吃的直接放那张图。
    var symbols: [String] {
        switch kind {
        case .food: return []
        case .color: return ["paintbrush.pointed.fill"]
        case .surprise, .keepsake: return ["gift.fill"]
        }
    }

    /// 谢谢的那句。
    var thanks: Line {
        kind == .color ? Line(en: "I love it! Thank you!", zh: "我好喜欢！谢谢你！", retold: "{}好喜欢！它说谢谢你！", key: "wish:love")
            : Line(en: "Yummy! Thank you!", zh: "真好吃！谢谢你！", retold: "{}说真好吃！谢谢你！", key: "wish:yummy")
    }
}
