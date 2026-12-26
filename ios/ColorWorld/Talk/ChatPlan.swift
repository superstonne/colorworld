import Foundation

/// 说过的一个词：说过几次、哪几天、上次在什么场合。只有听清了是哪个词才记，没有录音，也没有对错。
struct Said: Codable, Equatable {
    var times = 0
    /// 最近十个说过它的日子（LanguageBook.dayNumber）。
    var days: [Int] = []
    var place = ""
}

/// 开口的三种理由。只管这次玩哪种、用哪个词，和界面、麦克风无关，可以单独测试。
struct Chat: Equatable {
    enum Kind: String, CaseIterable {
        /// 叫名字："Rabbit!" 它就跑过来
        case call
        /// 二选一："Apple or banana?" 说哪个就吃哪个
        case choose
        /// 小熊拿着包裹："What is it?"
        case guess
    }

    let kind: Kind
    /// 叫名字时是那只动物，猜包裹时是她画的那样东西（元素 id）；二选一没有。
    var id: String?
    let word: String
    /// 二选一的两样。
    var options: [String] = []
}

enum ChatPlan {
    /// 说过的词隔几天再给一次机会：第一次说过以后 1 天，然后 3 天、7 天。
    static let gaps = [1, 3, 7]

    /// 可以拿来说的：有空的动物、听熟的食物、她画过的东西。
    struct Here {
        var animals: [(id: String, word: String)] = []
        var foods: [String] = []
        var things: [(id: String, word: String)] = []
    }

    static func isDue(_ said: Said?, today: Int) -> Bool {
        guard let said, said.times > 0, let last = said.days.last else { return true }
        return today - last >= gaps[min(said.days.count, gaps.count) - 1]
    }

    /// 下一次。说过、到了日子、上次又不是这种玩法的词先来；再是没说过的。不和上次玩同一种，除非没有别的。
    static func next(_ here: Here, said: [String: Said], today: Int, last: Chat.Kind?, only: Chat.Kind? = nil,
                     using rng: inout some RandomNumberGenerator) -> Chat? {
        var all: [Chat] = here.animals.map { Chat(kind: .call, id: $0.id, word: $0.word) } + here.things.map { Chat(kind: .guess, id: $0.id, word: $0.word) }
        if here.foods.count >= 2 { all += here.foods.map { Chat(kind: .choose, word: $0) } }
        if let only { all = all.filter { $0.kind == only } }
        let others = all.filter { $0.kind != last }
        let pool = others.isEmpty ? all : others
        let due = pool.filter { isDue(said[$0.word], today: today) }
        // 只有一种玩法能用到的词，就还用那种
        let again = due.filter { one in
            guard let before = said[one.word] else { return false }
            return before.place != one.kind.rawValue || !all.contains { $0.word == one.word && $0.kind != one.kind }
        }
        let fresh = due.filter { said[$0.word] == nil }
        // 先抽玩哪一种，再抽词：动物少、画过的东西多时，也不会老是猜包裹
        func draw(_ list: [Chat]) -> Chat? {
            let kinds = Chat.Kind.allCases.filter { kind in list.contains { $0.kind == kind } }
            guard let kind = kinds.randomElement(using: &rng) else { return nil }
            return list.filter { $0.kind == kind }.randomElement(using: &rng)
        }
        guard var one = draw(again) ?? draw(fresh) ?? draw(due) ?? draw(pool) else { return nil }
        if one.kind == .choose, let other = here.foods.filter({ $0 != one.word }).randomElement(using: &rng) {
            one.options = [one.word, other].shuffled(using: &rng)
        }
        return one
    }

    /// 叫名字也是一个口令：说了它就跑过来。
    static func call(_ word: String, zh: String) -> Command {
        Command(id: "call-" + word, say: word.capitalizedFirst, zh: zh, move: .come, behaviors: nil, hears: hears(word), word: word)
    }

    /// 可能被听成什么：单数、复数。差一个字母的由 TalkPlan.match 管。
    static func hears(_ word: String) -> [String] { [word, word + "s"] }
}

extension TalkRecord {
    /// 听清她说了 word。同一天只记一个日子。
    mutating func note(_ word: String, at place: String, on day: Int) {
        var all = said ?? [:], one = all[word] ?? Said()
        one.times += 1
        one.place = place
        if one.days.last != day { one.days = Array((one.days + [day]).suffix(10)) }
        all[word] = one
        said = all
    }
}
