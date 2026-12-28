import Foundation

/// 小故事，要她帮忙的那种：一只难过了，她帮它找到、逗开心。和自己演的小故事（StoryPlan）不是一回事。
/// 谁难过、点哪里开始写在内容包的 tale 里，没有就没有。和界面无关，可以单独测试。
struct Tale: Decodable, Equatable {
    /// 找妈妈：一只找另一只，她点对了就过去。
    struct Seek: Decodable, Equatable {
        /// 找谁；管它叫什么。
        let goal: String
        let call: String
        let zh: String
    }

    /// 躲起来难过：先找到它，再给它最爱吃的。
    struct Cheer: Decodable, Equatable {
        /// 躲在哪、出来站哪；朋友们站哪 [x, z]。
        let hide: [Float]
        let front: [Float]
        let friends: [[Float]]
        /// 最爱吃什么：feast 的 fruits 里的词，要不靠元素的，没涂过也有。
        let likes: String
    }

    /// 同一个世界里再来一个有几幕的，点另一样东西开始。
    struct Extra: Decodable, Equatable {
        let by: String
        let who: String
        let plot: Plot
    }

    struct Skills: Decodable, Equatable {
        let by: String
    }

    /// 点哪个元素开始；谁难过。
    let by: String
    let who: String
    let seek: Seek?
    let cheer: Cheer?
    /// 有几幕的（Plot.swift）。
    let plot: Plot?
    /// 本领大集合（SkillShow.swift）：点哪个元素开始。和上面的故事各玩各的。
    var skills: Skills?
    var more: [Extra]?

    /// 所有有几幕的。
    var plots: [Extra] { (plot.map { [Extra(by: by, who: who, plot: $0)] } ?? []) + (more ?? []) }

    var mistake: String? {
        if [seek != nil, cheer != nil, plot != nil].filter({ $0 }).count != 1 { return "seek、cheer、plot 写一个" }
        var doors: [String] = [by]
        if let one = skills?.by { doors.append(one) }
        doors += (more ?? []).map { $0.by }
        if Set(doors).count < doors.count { return "几个故事、skills 的 by 不能一样" }
        for one in plots {
            if one.plot.cast[one.who] == nil { return "\(one.by) 的 cast 里要有 who" }
            if let mistake = one.plot.mistake { return mistake }
        }
        if seek?.goal == who { return "seek 的 goal 不能是它自己" }
        guard let cheer else { return nil }
        return cheer.hide.count == 2 && cheer.front.count == 2 && !cheer.friends.isEmpty && cheer.friends.allSatisfy({ $0.count == 2 }) ? nil : "cheer 的 hide、front、friends 要写 [x, z]"
    }

    /// 找到了，停在对方旁边：从来的方向靠过去，隔开 gap 米，和对方一样高。
    static func beside(_ goal: SIMD3<Float>, from: SIMD3<Float>, gap: Float) -> SIMD3<Float> {
        let x = from.x - goal.x, z = from.z - goal.z, far = max((x * x + z * z).squareRoot(), 0.01)
        return SIMD3(goal.x + x / far * gap, goal.y, goal.z + z / far * gap)
    }
}

/// 小故事里怎么说。
@MainActor
enum Telling {
    static let how = Greeting.how
    static let hello = Wish.Line(en: "Hello!", zh: "你好！", retold: "{}说：你好！", key: "say:hello")
    static let sad = Greeting.iAm(.sad)
    static let better = Greeting.better
    static let here = Greeting.here
    static let imHere = Wish.Line(en: "I'm here!", zh: "我在这里！", retold: "{}说：我在这里！", key: "tale:here")

    static func whereIs(_ call: String, _ zh: String) -> Wish.Line { Wish.Line(en: "Where is my \(call)?", zh: "我的\(zh)在哪里呀？", retold: "{}问：我的\(zh)在哪里呀？", key: "tale:where") }
    static func found(_ call: String, _ zh: String) -> Wish.Line { Wish.Line(en: "\(call.capitalizedFirst)! I'm happy!", zh: "\(zh)！我好开心！", retold: "{}说：\(zh)！我好开心！", key: Feel.happy.key) }
    /// 点到别的，它自己说自己是谁。
    static func iAm(_ word: String, _ zh: String) -> Wish.Line { Wish.Line(en: "I'm \(Voice.article(word))!", zh: "我是\(zh)！", retold: "{}说：我是\(zh)！", key: word) }
    static let sizes = ["big": "大", "small": "小"]
    static func itIs(_ word: String, _ zh: String, key: String, isMany: Bool = false) -> Wish.Line { Wish.Line(en: "\(Voice.itIs(word, isMany: isMany)).", zh: "是\(zh)。", retold: "{}说：是\(zh)。", key: key) }
    static func likes(_ word: String, _ zh: String) -> Wish.Line { Wish.Line(en: "I like \(Count.plural(word))!", zh: "我喜欢\(zh)！", retold: "{}说：我喜欢\(zh)！", key: word) }
}
