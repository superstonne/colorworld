import Foundation

/// 门口的一个小惊喜。一天最多一个；几天没来也只有一个，不攒着，也没有「断了几天」。
struct DayGift: Codable, Identifiable, Equatable {
    enum Kind: String, Codable, CaseIterable {
        /// 她画蛋壳，里面出来的小家伙穿着她的画
        case egg
        /// 她画的花种在世界里，第二天长大
        case flower
        /// 一位没有颜色的新客人
        case guest
        /// 信封里是小动物留着的、她以前的画
        case letter
    }

    var id = UUID().uuidString
    let kind: Kind
    /// 画哪张线稿；蛋里出来的是谁（daily.json 里的 id）。
    let shape: String
    var inside: String?
    var world: String
    var made = Date()
    /// 什么时候画好、打开的。没打开的一直等着她，换世界也跟着。
    var opened: Date?
    /// 打开以后住在哪 (x, z)。
    var at: [Float]?
    /// 花：已经让她看过长到第几步。
    var seen: Int?

    /// 打开以后是谁：念它的名字、画它的样子。
    var form: String { inside ?? shape }
    var isFriend: Bool { kind == .egg || kind == .guest }

    // MARK: 今天来不来、来什么

    /// 今天该不该再来一个。有没打开的就等那个；今天来过、打开过的，明天再来。
    static func isDue(past: [DayGift], today: Int, dayOf: (Date) -> Int) -> Bool {
        past.allSatisfy { gift in
            guard let opened = gift.opened else { return false }
            return dayOf(gift.made) != today && dayOf(opened) != today
        }
    }

    /// 轮着来，同一种里也轮着换样子。canPlant：花园里还种得下。canWrite：有小动物能写信。
    static func next(past: [DayGift], in content: DayContent, world: String, canPlant: Bool, canWrite: Bool) -> DayGift? {
        guard !content.order.isEmpty else { return nil }
        for k in content.order.indices {
            let kind = content.order[(past.count + k) % content.order.count], before = past.filter { $0.kind == kind }.count
            func pick(_ list: [DayShape]) -> String? { list.isEmpty ? nil : list[before % list.count].id }
            switch kind {
            case .egg:
                if let inside = pick(content.hatchlings) { return DayGift(kind: kind, shape: content.egg.id, inside: inside, world: world) }
            case .flower:
                if canPlant, let shape = pick(content.flowers) { return DayGift(kind: kind, shape: shape, world: world) }
            case .guest:
                if let shape = pick(content.friends) { return DayGift(kind: kind, shape: shape, world: world) }
            case .letter:
                if canWrite { return DayGift(kind: kind, shape: content.letter.id, world: world) }
            }
        }
        return nil
    }

    // MARK: 花

    /// 花长到第几步：种下那天是 0，第二天 1，再一天就是最大。不用浇水，也不会枯。
    static let sizes: [Float] = [0.45, 0.8, 1]
    static func stage(planted: Int, today: Int) -> Int { min(max(today - planted, 0), sizes.count - 1) }

    // MARK: 说什么（retold 是主播转述的，见 Wish.Line；主播自己说的两句一样）

    /// 门口有东西。
    static let arrives = Wish.Line(en: "Look! What's this?", zh: "快看！这是什么呀？", retold: "快看！这是什么呀？", key: "day:look")
    static let grows = Wish.Line(en: "Look! Your flower is growing!", zh: "快看！你种的花长大了！", retold: "快看！你种的花长大了！", key: "day:grow")
    static let thanks = Wish.Line(en: "Thank you! I love it!", zh: "谢谢你！我好喜欢！", retold: "{}好喜欢！它说谢谢你！", key: "wish:love")

    static let planted = Wish.Line(en: "See you tomorrow, little flower!", zh: "明天见，小花！明天它会长大。", retold: "明天见，小花！明天它会长大。", key: "day:plant")
    static let sleepy = Wish.Line(en: "I'm sleepy!", zh: "我困了！", retold: "{}困了！", key: "day:sleepy")
    static let night = Wish.Line(en: "Good night!", zh: "晚安！", retold: "晚安！", key: "day:night")

    static let hello = "day:iam"
    /// 她要打开了，说出它是什么：回答刚才那句 "What's this?"。
    @MainActor
    static func answer(_ shape: DayShape) -> Wish.Line {
        Wish.Line(en: Voice.article(shape.word).capitalizedFirst + "!", zh: shape.zh + "！", retold: shape.zh + "！", key: shape.word)
    }

    /// 新朋友打招呼：先只报名字，名字听熟了才说整句。没有别的地方会教这个词，所以每次都要说出来。
    @MainActor
    static func greeting(_ shape: DayShape, knows: Bool) -> Wish.Line {
        let name = Voice.article(shape.word)
        return Wish.Line(en: knows ? "Hello! I'm \(name)!" : "Hello! \(shape.word.capitalizedFirst)!", zh: "你好！我是\(shape.zh)！", retold: "这是{}，它说你好！", key: shape.word)
    }
}
