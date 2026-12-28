import Foundation

/// 数字和方位怎么说：three balloons、under the table。只管文字，可以单独测试。
enum Count {
    static let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    private static let chinese = ["一", "两", "三", "四", "五", "六", "七", "八", "九", "十"]
    /// 中文的量词，没写的用「个」。
    private static let units = [
        "flower": "朵", "cloud": "朵", "tree": "棵", "star": "颗", "leaf": "片", "flag": "面", "kite": "只", "fish": "条", "boat": "条",
        "bird": "只", "duck": "只", "rabbit": "只", "cat": "只", "dog": "只", "frog": "只", "butterfly": "只", "shell": "只", "book": "本",
        "table": "张", "ball": "个", "hat": "顶", "umbrella": "把", "horse": "匹", "cow": "头", "pig": "头", "sheep": "只", "plane": "架", "car": "辆", "train": "列", "bus": "辆", "banana": "根", "carrot": "根", "bean": "根", "t-shirt": "件", "sweater": "件", "dress": "条", "skirt": "条", "pants": "条", "shorts": "条", "cap": "顶", "sock": "只", "shoe": "只", "cake": "块", "chair": "把", "gift": "份", "pencil": "支", "crayon": "支", "pen": "支", "ruler": "把",
    ]
    private static let irregular = [
        "fish": "fish", "sheep": "sheep", "leaf": "leaves", "mouse": "mice", "goose": "geese", "child": "children", "foot": "feet", "tooth": "teeth", "man": "men", "woman": "women", "snowman": "snowmen", "blocks": "blocks", "bubbles": "bubbles", "lights": "lights", "steps": "steps",
        "goldfish": "goldfish", "starfish": "starfish", "jellyfish": "jellyfish", "deer": "deer", "wolf": "wolves", "scarf": "scarves", "knife": "knives",
        "pants": "pants", "shorts": "shorts", "shelf": "shelves", "tomato": "tomatoes", "potato": "potatoes", "mango": "mangoes",
    ]

    /// 一件也当成好几个说的："red pants"、"Where are the shorts?"
    static let pairs: Set<String> = ["pants", "shorts", "blocks", "bubbles", "lights", "steps"]
    static func isPair(_ phrase: String) -> Bool { phrase.split(separator: " ").last.map { pairs.contains(String($0)) } ?? false }

    /// 3 → "three"。只教 1 到 10。
    static func word(_ n: Int) -> String? { words.indices.contains(n - 1) ? words[n - 1] : nil }
    static func number(_ word: String) -> Int? { words.firstIndex(of: word).map { $0 + 1 } }
    static func chinese(_ n: Int) -> String { chinese.indices.contains(n - 1) ? chinese[n - 1] : "\(n)" }

    /// 复数。两个词的只变最后一个："ice creams"。
    static func plural(_ noun: String) -> String {
        guard let last = noun.split(separator: " ").last.map(String.init) else { return noun }
        let many: String
        if let known = irregular[last] { many = known }
        else if ["s", "x", "ch", "sh"].contains(where: last.hasSuffix) { many = last + "es" }
        else if last.hasSuffix("y"), let before = last.dropLast().last, !"aeiou".contains(before) { many = last.dropLast() + "ies" }
        else { many = last + "s" }
        return String(noun.dropLast(last.count)) + many
    }

    /// "three balloons"、"one balloon"。
    static func phrase(_ n: Int, _ noun: String) -> String { "\(word(n) ?? "\(n)") \(n == 1 ? noun : plural(noun))" }
    /// 「三个气球」。
    static func phraseChinese(_ n: Int, _ noun: String, name: String) -> String { chinese(n) + (units[noun] ?? "个") + name }

    /// 「几根」。
    static func many(_ noun: String) -> String { "几" + (units[noun] ?? "个") }

    /// 点了别的时说它是什么："That's a duck!"；一组东西是 "Those are three balloons!"。
    @MainActor
    static func thats(_ phrase: String) -> String {
        let count = phrase.split(separator: " ").first.flatMap { number(String($0)) }
        if isPair(phrase) || (count ?? 1) > 1 { return "Those are \(phrase)!" }
        return "That's \(count == nil ? Voice.named(phrase) : phrase)!"
    }

    // MARK: 方位

    static let places = ["in", "on", "under"]
    private static let placeNames = ["in": "里面", "on": "上面", "under": "下面"]
    static func placeChinese(_ how: String, _ name: String) -> String { name + (placeNames[how] ?? "") }
}

/// 平时点到一组东西、放在别的东西旁边的东西时怎么念。孩子先在玩里听熟，再拿来问。
struct Spotted: Equatable {
    let en: String
    let zh: String
    /// 除了名字，还让她听到了哪些词（掌握度里的名字）。
    var heard: [String] = []
    /// 新的是哪个词，中文帮不帮看它熟不熟；nil 就看名字。
    var fresh: String?
}

extension WorldPack.Element {
    /// 好几个合成一个元素的：三个气球。
    var isMany: Bool { (count ?? 1) > 1 }
    /// 名牌上写的：一组东西用复数。
    var label: String { spoken.map { isMany ? Count.plural($0) : $0 } ?? name }
    /// 放在哪件东西的哪里：("under", "table")。
    var spot: (how: String, by: String)? { `where`?.first.map { ($0.key, $0.value) } }
}

extension WorldPack {
    /// 问名字时怎么说：全是一组一组的就用复数，"Find the balloons."、"Where are the balloons?"
    @MainActor
    func asking(_ word: String, variant: Int) -> (prompt: String, phrase: String) {
        let same = elements.filter { $0.isA(word) }
        guard !same.isEmpty, same.allSatisfy(\.isMany) else { return (Quest.prompt(for: word, variant: variant, from: lesson.prompts), word) }
        let many = Count.plural(word), prompts = lesson.prompts.map { $0.replacingOccurrences(of: "is the {}", with: "are the {}") }
        return (Quest.prompt(for: many, variant: variant, from: prompts), many)
    }

    /// 能拿来问数目的：同一个词至少有两组，数目不同。one 只在点到时念，不拿来问：三个气球里也有一个气球，点哪组都说得通。
    @MainActor
    var countedGroups: [(noun: String, count: Int, targets: Set<String>)] {
        coreWords.flatMap { noun -> [(noun: String, count: Int, targets: Set<String>)] in
            let same = elements.filter { $0.isA(noun) }, counts = Set(same.compactMap(\.count))
            guard counts.count >= 2 else { return [] }
            return counts.sorted().filter { $0 > 1 }.map { n in (noun, n, Set(same.filter { $0.count == n }.map(\.id))) }
        }
    }

    /// 能拿来问方位的：同一件东西至少有两种方位放着东西。两棵树都叫 tree，听起来是同一个，所以按词合在一起。
    var placedThings: [(how: String, by: Element, targets: Set<String>)] {
        let placed = elements.compactMap { e -> (id: String, how: String, by: String)? in
            guard let spot = e.spot, let word = element(spot.by)?.spoken else { return nil }
            return (e.id, spot.how, word)
        }
        return Set(placed.map(\.by)).sorted().flatMap { by -> [(how: String, by: Element, targets: Set<String>)] in
            let near = placed.filter { $0.by == by }, ways = Set(near.map(\.how))
            guard ways.count >= 2, let thing = elements.first(where: { $0.spoken == by }) else { return [] }
            return ways.sorted().map { how in (how, thing, Set(near.filter { $0.how == how }.map(\.id))) }
        }
    }
}
