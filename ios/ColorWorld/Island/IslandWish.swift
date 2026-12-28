import Foundation

/// 小动物想请她放的一样东西。只用她听过的词；不理它也没关系，过一会儿就算了。
struct IslandWish: Equatable {
    let id = UUID()
    let word: String
    let zh: String
    let isMany: Bool
    /// 想要的颜色，英文。
    var color: String?
    var count = 1
    /// 已经放在哪几格了。
    private(set) var spots: Set<IslandCell> = []
    var done: Int { spots.count }

    init(word: String, zh: String, isMany: Bool, color: String? = nil, count: Int = 1) {
        self.word = word
        self.zh = zh
        self.isMany = isMany
        self.color = color
        self.count = count
    }

    static func == (a: IslandWish, b: IslandWish) -> Bool { a.id == b.id && a.done == b.done }

    /// 能要的一样东西。
    struct Noun: Equatable {
        let word: String
        let zh: String
        var isMany = false
        /// 能涂颜色的才说颜色。
        var hasColor = true
    }

    /// 想要什么。heard 是一个词听过几遍；dice 是三个 0–1 的随机数。没有学过的东西可要时是 nil。
    @MainActor
    static func make(_ nouns: [Noun], heard: (String) -> Int, dice: (Float, Float, Float)) -> IslandWish? {
        func pick<T>(_ list: [T], _ d: Float) -> T? { list.isEmpty ? nil : list[min(Int(d * Float(list.count)), list.count - 1)] }
        guard let noun = pick(nouns.filter { heard($0.word) > 0 }, dice.0) else { return nil }
        var wish = IslandWish(word: noun.word, zh: noun.zh, isMany: noun.isMany)
        let numbers = noun.isMany ? [] : (2...4).filter { heard(Ladder.number($0)) > 0 }
        if dice.1 < 0.35, let n = pick(numbers, dice.2) {
            wish.count = n
        } else if noun.hasColor {
            wish.color = pick(colors.filter { heard(Ladder.color($0)) > 0 }, dice.2)
        }
        return wish
    }

    /// 颜色盒里有英文名的，白色不要：白的不用她涂。
    static let colors: [String] = ColorBox.all.flatMap(\.colors).compactMap(\.en).filter { $0 != "white" }.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }

    /// 这个英文名的代表色。同一个名字有好几种颜色，挑中文名最短的：蓝，不是天蓝。
    static func paint(_ en: String) -> PaintColor? {
        ColorBox.all.flatMap(\.colors).filter { $0.en == en }.min { $0.name.count < $1.name.count }
    }

    /// "a blue door"、"three windows"、"blue stairs"。
    @MainActor
    static func phrase(_ word: String, isMany: Bool, color: String?, size: String? = nil, count: Int = 1) -> String {
        if count > 1 { return Count.phrase(count, word) }
        let all = [size, color, word].compactMap { $0 }.joined(separator: " ")
        return isMany ? all : Voice.article(all)
    }

    static func chinese(_ zh: String, word: String = "", color: String?, size: String? = nil, count: Int = 1) -> String {
        if count > 1 { return Count.phraseChinese(count, word, name: zh) }
        let name = color.flatMap(paint)
        let big = size == "big" ? "大" : size == "small" ? "小" : ""
        return (name.map { $0.spokenName + "的" } ?? "") + big + zh
    }

    @MainActor var phrase: String { Self.phrase(word, isMany: isMany, color: color, count: count) }
    var chinese: String { Self.chinese(zh, word: word, color: color, count: count) }

    /// 还差几个："one more tree"、"two more trees"。
    var left: Int { max(0, count - done) }
    @MainActor var morePhrase: String { "\(Count.word(left) ?? "\(left)") more \(left == 1 ? word : Count.plural(word))" }
    var moreChinese: String { Count.phraseChinese(left, word, name: zh) }

    /// 她在这一格放了一个：算不算它要的。
    mutating func got(_ word: String, color: String?, at c: IslandCell) -> Bool {
        guard word == self.word, self.color == nil || self.color == color else { return false }
        spots.insert(c)
        return true
    }
    /// 又拿走了的不算数。
    mutating func keep(_ isThere: (IslandCell) -> Bool) { spots = spots.filter(isThere) }
    var isGranted: Bool { done >= count }
}
