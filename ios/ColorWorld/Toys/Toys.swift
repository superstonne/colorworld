import Foundation

/// 玩具房里的几样玩法：我带了什么、插笔筒、玩具熊没有玩具、拼图。
/// 点哪个开始、站哪里写在内容包的 toys 里，没写的那样就没有。和界面无关，可以单独测试。
struct Toys: Decodable, Equatable {
    /// 我带了什么：大家站好，一只一只拿出玩具；她也拿一样。
    struct Show: Decodable, Equatable {
        let by: String
        let spots: [[Float]]
        /// 她拿的那样放哪 [x, z]。
        let mine: [Float]
    }
    /// 插笔筒：要几支，她点一支飞进去一支。
    struct Cup: Decodable, Equatable {
        let by: String
        let things: [String]
        /// 笔底放在哪 [x, y, z]；要笔的站哪 [x, z]。
        let at: [Float]
        let asker: [Float]
    }
    /// 有一只什么玩具也没有，大家一人拿来一样。
    struct Gift: Decodable, Equatable {
        let by: String
        let who: String
        let at: [Float]
        let friends: [[Float]]
    }
    /// 拼图：拼好了从画架里跳到 at。
    struct Puzzle: Decodable, Equatable {
        let by: String
        let at: [Float]
    }

    /// 能拿在手上的玩具，涂好了才有。
    let things: [String]
    let show: Show?
    let cup: Cup?
    let gift: Gift?
    let puzzle: Puzzle?

    /// 下面摆几样；插笔筒玩几轮，一次最多几支。
    static let choices = 3, rounds = 3, most = 5

    var mistake: String? {
        if things.count < 2 { return "things 至少两样" }
        if let show, show.mine.count != 2 || show.spots.count < 2 || show.spots.contains(where: { $0.count != 2 }) { return "show 的 spots 至少两处 [x, z]，mine 写 [x, z]" }
        if let cup, cup.things.isEmpty || cup.at.count != 3 || cup.asker.count != 2 { return "cup 要有 things，at 写 [x, y, z]，asker 写 [x, z]" }
        if let gift, gift.at.count != 2 || gift.friends.isEmpty || gift.friends.contains(where: { $0.count != 2 }) { return "gift 的 at、friends 写 [x, z]" }
        if let puzzle, puzzle.at.count != 2 { return "puzzle 的 at 写 [x, z]" }
        return nil
    }

    /// 要几支：从少到多，不要一支，听得出是好几支。
    static func count(round: Int) -> Int { [2, 4, 3, 5][round % 4] }

    /// 第 k 支插在哪、往哪边歪：围成一圈，口上散开。
    static func slot(_ k: Int) -> (at: SIMD3<Float>, lean: SIMD3<Float>) {
        let a = Float(k) / Float(most) * 2 * .pi + 0.4
        return (at: SIMD3(cos(a) * 0.07, 0, sin(a) * 0.07), lean: SIMD3(cos(a), 0, sin(a)))
    }
}

/// 四块拼图。块号 0 左上、1 右上、2 左下、3 右下。和界面无关。
struct Jigsaw: Equatable {
    static let pieces = 4
    /// 还没放的从哪里开始：第几块在板子的哪一边、上还是下。
    let order: [Int]
    private(set) var placed: Set<Int> = []

    init(order: [Int] = Array(0..<Jigsaw.pieces).shuffled()) { self.order = order }

    var isDone: Bool { placed.count == Self.pieces }

    /// 自己那格的正中，板子边长算 1，左上角是原点。
    static func home(_ piece: Int) -> SIMD2<Double> { SIMD2(piece % 2 == 0 ? 0.25 : 0.75, piece < 2 ? 0.25 : 0.75) }
    /// 开始时放在板子两边。
    func start(_ piece: Int) -> SIMD2<Double> {
        let k = order.firstIndex(of: piece) ?? 0
        return SIMD2(k % 2 == 0 ? -0.36 : 1.36, k < 2 ? 0.24 : 0.76)
    }

    /// 放在 spot：离自己那格够近就吸进去。
    mutating func drop(_ piece: Int, at spot: SIMD2<Double>) -> Bool {
        let d = spot - Self.home(piece)
        guard !placed.contains(piece), (d.x * d.x + d.y * d.y).squareRoot() < 0.24 else { return false }
        placed.insert(piece)
        return true
    }
}

/// 玩具房里怎么说。
@MainActor
enum Playroom {
    static let what = line("What do you have?", "你有什么呀？", key: "toys:what")
    static let none = Wish.Line(en: "I don't have a toy.", zh: "我没有玩具。", retold: "{}说：我没有玩具。", key: "toys:none")
    static let play = line("Let's play!", "一起玩吧！", key: "toys:play")
    static let whatIsIt = Tasting.what

    static func have(_ word: String, _ zh: String) -> Wish.Line { have(Voice.article(word), zh, key: word) }
    static func you(_ word: String, _ zh: String) -> Wish.Line { line("You have \(Voice.article(word))! Wow!", "你有\(zh)！哇！", key: word) }
    static func who(_ word: String, _ zh: String) -> Wish.Line { line("Who has the \(word)?", "\(zh)在谁那里呀？", key: word) }
    static func please(_ n: Int, _ word: String, _ zh: String) -> Wish.Line {
        let some = Count.phraseChinese(n, word, name: zh)
        return Wish.Line(en: "\(Count.phrase(n, word).capitalizedFirst), please!", zh: "请给我\(some)！", retold: "{}想要\(some)！", key: "toys:please")
    }
    static func howMany(_ word: String, _ zh: String) -> Wish.Line { line("How many \(Count.plural(word)) are there?", "一共有\(Count.many(word))\(zh)呀？", key: "toys:many") }
    static func total(_ n: Int, _ word: String, _ zh: String) -> Wish.Line { have(Count.phrase(n, word), Count.phraseChinese(n, word, name: zh), key: "toys:total") }
    static func isA(_ word: String, _ zh: String) -> Wish.Line { line("It's \(Voice.article(word))!", "是\(zh)！", key: word) }

    private static func have(_ thing: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: "I have \(thing)!", zh: "我有\(zh)！", retold: "{}说：我有\(zh)！", key: key) }
    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
