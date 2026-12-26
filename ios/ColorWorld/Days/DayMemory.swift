import Foundation

/// 小动物记得她做过的一件事。从作品和愿望的存档里现找，不另外记账。
/// 只说高兴的事，不说「你好几天没来了」。
struct DayMemory: Equatable {
    enum Deed: Equatable {
        /// 给它画过吃的
        case food(word: String, zh: String)
        /// 白纸上给它画过惊喜
        case surprise
        /// 把它涂成这个颜色
        case painted
        /// 在别的世界里涂过的东西，这里没有它。换了世界，那边学的词也还听得到
        case faraway(word: String, zh: String)
    }

    let who: String
    let deed: Deed
    /// 她用得最多的颜色（英文、中文）；没教过英文的是 nil。
    let color: (en: String, zh: String)?
    /// 哪天的事（LanguageBook.dayNumber）。
    let day: Int
    /// 那张画在哪：愿望的编号，或者元素自己。
    let picture: String
    /// 画在哪个世界；没写就是现在这个。
    var world: String?

    static func == (a: DayMemory, b: DayMemory) -> Bool { a.picture == b.picture && a.who == b.who && a.day == b.day }

    /// 说哪一件：今天以前最近的那天；同一天先说吃的，再说惊喜，最后是涂色。上次说过的换一件。
    static func pick(from all: [DayMemory], today: Int, told: String?) -> DayMemory? {
        let old = all.filter { $0.day < today && ($0.deed != .painted || $0.color != nil) }
        let fresh = old.filter { $0.picture != told }
        return (fresh.isEmpty ? old : fresh).max { a, b in
            if a.day != b.day { return a.day < b.day }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.picture > b.picture
        }
    }

    private var rank: Int {
        switch deed {
        case .food: return 2
        case .surprise: return 1
        case .painted, .faraway: return 0
        }
    }

    /// 句式，和里面的词分开记听过几遍（见 Ladder.canHearSentence）。
    var frame: String {
        switch deed {
        case .painted: return "day:painted"
        case .faraway: return "day:like"
        case .food, .surprise: return "day:gave"
        }
    }
    /// 句子里要先会的词。
    var words: [String] {
        var list = color.map { ["color:" + $0.en] } ?? []
        switch deed {
        case .food(let word, _): list.append(word)
        case .faraway(let word, _): return [word]      // 一次只听一样，颜色不说
        case .surprise, .painted: break
        }
        return list
    }

    /// 昨天的才说「昨天」。knows：说整句；不能就只说那个东西，中文照样是整句。
    @MainActor
    func line(today: Int, knows: Bool) -> Wish.Line {
        let time = day == today - 1 ? "昨天" : "上次", tint = color.map { $0.zh + "的" } ?? ""
        switch deed {
        case .food(let word, let zh):
            let thing = Voice.article([color?.en, word].compactMap { $0 }.joined(separator: " "))
            return Wish.Line(en: knows ? "You gave me \(thing)!" : thing.capitalizedFirst + "!", zh: "你\(time)给我画了\(tint)\(zh)！", retold: "{}记得你\(time)给它画了\(tint)\(zh)！", key: knows ? frame : word)
        case .surprise:
            return Wish.Line(en: knows ? "You gave me a surprise!" : "A surprise!", zh: "你\(time)给我画了一个惊喜！", retold: "{}记得你\(time)给它画了一个惊喜！", key: knows ? frame : "wish:surprise")
        case .faraway(let word, let zh):
            return Wish.Line(en: knows ? "I like your \(word)!" : Voice.article(word).capitalizedFirst + "!", zh: "我喜欢你画的\(zh)！", retold: "{}喜欢你画的\(zh)！", key: word)
        case .painted:
            let en = color?.en ?? ""
            return Wish.Line(en: knows ? "You painted me \(en)!" : en.capitalizedFirst + "!", zh: "你\(time)把我涂成了\(color?.zh ?? "")！", retold: "{}记得你\(time)把它涂成了\(color?.zh ?? "")！", key: knows ? frame : "color:" + en)
        }
    }
}
