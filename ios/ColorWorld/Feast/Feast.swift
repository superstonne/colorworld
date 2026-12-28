import Foundation

/// 水果宴：点宴会桌，盘子用盖子盖着，露出一点点，她猜是什么水果；掀开一个变成三个，分给来的客人。
/// 桌子是哪个、盘子在哪、有哪些水果写在内容包的 feast 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Feast: Decodable, Equatable {
    struct Fruit: Decodable, Equatable {
        /// 世界里的元素，涂好了才上桌，她涂成什么样就是什么样。没写就是 wishes.json 里的词。
        let by: String?
        let word: String
        /// 本来就是一串的，只说好几个："They are grapes!"
        let isMany: Bool?
        /// wishes.json 里的词没画过时，每一块什么颜色。
        let colors: [String]?
    }

    /// 点哪个元素；客人站哪 [x, z]，面朝桌子。
    let by: String
    let seats: [[Float]]
    /// 两只盘子上原来摆着的元素：盖子盖在它们的位置上，别的水果上桌时它们先让开。
    let plates: [String]
    let fruits: [Fruit]
    /// plates 就是盘子，不是盘子上的水果：盖上时盘子留着。
    var keepsPlates: Bool? = nil

    /// 一次猜几样；下面摆几张。掀开以后来了几位客人就变成几个。
    static let rounds = 3, choices = 3
    /// 盖子抬起几成，一次比一次多。
    static let peeks: [Float] = [0.16, 0.34, 0.52]

    var mistake: String? {
        if seats.isEmpty || seats.contains(where: { $0.count != 2 }) { return "seats 至少一处 [x, z]" }
        if plates.isEmpty { return "plates 至少一个" }
        if Set(fruits.map { $0.word }).count != fruits.count { return "fruits 的 word 不能重复" }
        // 都还没涂时也要够她挑
        if fruits.filter({ $0.by == nil }).count < Self.choices { return "fruits 里不靠元素的至少 \(Self.choices) 样" }
        return nil
    }

    /// 这一次猜哪几样：她涂过的先上，其余随便挑。
    static func menu<T>(_ all: [T], isMine: (T) -> Bool) -> [T] {
        Array((all.filter(isMine).shuffled() + all.filter { !isMine($0) }.shuffled()).prefix(rounds))
    }
}

/// 宴会上怎么说。
@MainActor
enum Tasting {
    static let what = line("What is it?", "这是什么呀？", key: "feast:what")
    static let how = Greeting.how
    static let end = line("Yummy! Thank you!", "真好吃！谢谢你！", key: "feast:thanks")

    static func one(_ fruit: Feast.Fruit, _ zh: String) -> Wish.Line {
        fruit.isMany == true ? line("They are \(Count.plural(fruit.word))!", "是\(zh)！", key: fruit.word) : line("It's \(Voice.article(fruit.word))!", "是\(zh)！", key: fruit.word)
    }
    /// 掀开以后变成好几个。
    static func many(_ fruit: Feast.Fruit, _ zh: String) -> Wish.Line { line("They are \(Count.plural(fruit.word))! Yummy!", "好多\(zh)！真好吃！", key: fruit.word) }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
