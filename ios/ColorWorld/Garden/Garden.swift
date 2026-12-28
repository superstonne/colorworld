import Foundation

/// 菜地：她画一个，地里长出一排一样的，摘一个数一声，再送给来要的小动物。
/// 地在哪、种什么写在内容包的 garden 里，没有就没有这些玩法。和界面无关，可以单独测试。
struct Garden: Decodable, Equatable {
    /// 小芽和篮子的样子：线稿写法和 wishes.json 里的食物一样，每块一个颜色。
    struct Prop: Decodable, Equatable {
        let parts: [String]
        let colors: [String]
    }

    /// 一排能长几个，每个长在哪，[x, z]。第一个是最左边的。
    let beds: [[Float]]
    /// 翻好的土有多大，[左, 后, 右, 前]。这一块里不长草。
    let plot: [Float]
    /// 篮子放哪；来要菜的小动物站哪。
    let basket: [Float]
    let guest: [Float]
    /// 能种什么，wishes.json 里的词。
    let crops: [String]
    let sprout: Prop
    let crate: Prop

    /// 这里是不是翻好的土。
    func isBare(_ x: Float, _ z: Float) -> Bool { plot.count == 4 && x > plot[0] && x < plot[2] && z > plot[1] && z < plot[3] }

    /// 哪里写错了；没错是 nil。
    var mistake: String? {
        guard (2...5).contains(beds.count), beds.allSatisfy({ $0.count == 2 }) else { return "beds 要写 2 到 5 个 [x, z]" }
        guard plot.count == 4, plot[0] < plot[2], plot[1] < plot[3], beds.allSatisfy({ isBare($0[0], $0[1]) }) else { return "plot 要写 [左, 后, 右, 前]，beds 都在里面" }
        guard basket.count == 2, guest.count == 2 else { return "要写 basket、guest 两个地方" }
        guard crops.count >= 2, crops.allSatisfy({ Food.find($0) != nil }) else { return "crops 至少两样，都要在 wishes.json 里" }
        for prop in [sprout, crate] where prop.parts.isEmpty || prop.parts.count != prop.colors.count { return "sprout、crate 每块要有一个颜色" }
        return nil
    }
}

/// 她种的一次：画了一张，长出几个，摘了几个，送出去几个。存档用，往后加字段一律可选。
struct Crop: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    let word: String
    let world: String
    var made = Date()
    /// 什么时候画好种下的；还没画好是 nil，下次种同样的接着画。
    var planted: Date?
    var count: Int?
    var picked: Int?
    var given: Int?
    /// 用得最多的颜色。
    var color: String?

    /// 地里还剩几个；篮子里还有几个。
    var ripe: Int { max(0, (count ?? 0) - (picked ?? 0)) }
    var stored: Int { max(0, (picked ?? 0) - (given ?? 0)) }
}

/// 篮子里怎么摆。
extension Garden {
    /// 篮子里第 kind 种的第 k 个摆在哪：[左右, 高, 前后]。一共 kinds 种。
    /// 篮子边高半米，第一层就露出大半个，上面的一层比一层高、一层比一层靠后：几个都看得见、数得清、点得到。
    /// 只有一两种时一种占几列，不摞那么高。
    static func shelf(kind: Int, k: Int, kinds: Int) -> SIMD3<Float> {
        let wide = max(1, columns / max(kinds, 1)), all = max(kinds, 1) * wide, column = kind * wide + k % wide, row = Float(k / wide)
        return SIMD3<Float>((Float(column) - Float(all - 1) / 2) * 0.235, 0.44 + row * 0.16, -0.04 - row * 0.04)
    }

    static let columns = 4
}

/// 种菜时怎么说、长几个、小动物要几个。
@MainActor
enum Harvest {
    static let frame = "garden:many", total = "garden:there", order = "garden:order", eating = "garden:eating"

    /// 这次长几个：每次都不一样，但总在 2 到 most 之间。
    static func count(before: Int, most: Int) -> Int { min(max(most, 2), [3, 2, 4, 5][before % 4]) }

    /// 小动物要什么。
    struct Order: Equatable {
        let word: String
        /// 说得出名字的颜色（英文）；说不出就只说要几个。
        let color: String?
        let count: Int

        @MainActor
        func fits(_ crop: Crop) -> Bool { crop.word == word && (color == nil || Voice.english(crop.color) == color) }
    }

    /// 篮子里有什么就要什么。轮着来，够两个就要两个以上，这样才听得出是好几个。
    static func next(from basket: [Crop], round: Int) -> Order? {
        let full = basket.filter { $0.stored > 0 }
        guard !full.isEmpty else { return nil }
        let crop = full[round % full.count], left = min(crop.stored, 3)
        return Order(word: crop.word, color: Voice.english(crop.color), count: left < 3 ? left : 2 + round % 2)
    }

    private static func zh(_ word: String) -> String { Food.find(word)?.zh ?? word }

    /// 长出来了："They are carrots!"
    static func they(_ word: String) -> Wish.Line { line("They are \(Count.plural(word))!", "是\(zh(word))！", key: word) }

    static func howMany(_ word: String) -> Wish.Line {
        line("How many \(Count.plural(word)) are there?", "有\(Count.many(word))\(zh(word))呀？", key: frame)
    }

    /// 摘到第几个："Two!"
    static func counted(_ n: Int) -> Wish.Line { line((Count.word(n) ?? "\(n)").capitalizedFirst + "!", (n == 2 ? "二" : Count.chinese(n)) + "！", key: Ladder.number(n)) }

    static func thereAre(_ n: Int, _ word: String) -> Wish.Line {
        line("There \(n == 1 ? "is" : "are") \(Count.phrase(n, word))!", "有\(Count.phraseChinese(n, word, name: zh(word)))！", key: total)
    }

    /// "Two red carrots, please!"
    static func please(_ order: Order) -> Wish.Line {
        let word = [order.color, order.word].compactMap { $0 }.joined(separator: " ")
        let tone = order.color.flatMap { c in PaintColor.all.last { $0.en == c }?.spokenName }.map { $0 + "的" } ?? ""
        let what = Count.phraseChinese(order.count, order.word, name: tone + zh(order.word))
        return Wish.Line(en: Count.phrase(order.count, word).capitalizedFirst + ", please!", zh: "我想要\(what)！", retold: "{}想要\(what)！", key: Self.order)
    }

    /// 拿的是别的：只说出它是什么。
    static func thats(_ crop: Crop) -> Wish.Line {
        let said = [Voice.english(crop.color), crop.word].compactMap { $0 }.joined(separator: " ")
        return line(Count.thats(said), "这是\(Voice.describeChinese(name: zh(crop.word), color: crop.color))！", key: crop.word)
    }

    static let eats = line("It's eating!", "它在吃呢！", key: eating)

    /// 吃完了：酸的说酸，别的都说好吃。
    static func taste(_ word: String) -> Wish.Line {
        if let taste = Food.find(word)?.taste { return Wish.Line(en: taste.en, zh: taste.zh, retold: "{}说：" + taste.zh, key: "taste:" + word) }
        return Wish(world: "", who: "", kind: .food, word: word).thanks
    }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
