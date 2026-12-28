import Foundation

/// 迎接客人：点城堡，涂好的客人来敲门，问好，说今天开心还是难过；难过的，她送一样东西逗它开心。
/// 是哪座城堡、客人站哪、送什么写在内容包的 welcome 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Welcome: Decodable, Equatable {
    struct Gift: Decodable, Equatable {
        /// 用哪个元素，涂好了才能送：她涂成什么样，送出去就是什么样。
        let by: String
        /// 世界里的那个拿不起来时（王冠带着底座），另画一个，第一种颜色换成她涂的。
        let prop: Garden.Prop?
    }

    /// 点哪个元素；谁来迎客，它自己就不当客人了。
    let by: String
    let host: String?
    /// 客人在哪敲门、迎客的站哪 [x, z]；进来以后在哪几处跳舞。
    let at: [Float]
    let greeter: [Float]
    let party: [[Float]]
    let gifts: [Gift]

    /// 一次最多几位客人。
    static let guests = 3

    var mistake: String? {
        guard at.count == 2, greeter.count == 2, party.count >= Self.guests, party.allSatisfy({ $0.count == 2 }) else {
            return "at、greeter 写 [x, z]，party 至少 \(Self.guests) 处 [x, z]"
        }
        return gifts.allSatisfy({ gift in gift.prop.map { !$0.parts.isEmpty && $0.parts.count == $0.colors.count } ?? true }) ? nil : "gifts 的 prop：parts 和 colors 要一样多"
    }
}

/// 今天的心情。
enum Feel: String, CaseIterable, Identifiable {
    case happy, sad, fine
    var id: String { rawValue }
    var zh: String {
        switch self {
        case .happy: return "很开心"
        case .sad: return "有点难过"
        case .fine: return "挺好的"
        }
    }
    /// 掌握度里的名字。
    var key: String { "feel:" + rawValue }

    /// 这一轮几位客人各是什么心情：两位以上时总有一位难过的，等她去逗。
    static func plan(_ count: Int, round: Int) -> [Feel] {
        let rows: [[Feel]] = [[.happy, .sad, .fine], [.sad, .fine, .happy], [.fine, .sad, .happy]]
        return Array(rows[round % rows.count].prefix(count))
    }
}

/// 门口怎么说。
@MainActor
enum Greeting {
    static let how = line("How are you?", "你今天怎么样呀？", key: "welcome:how")
    static let here = line("Here you are!", "给你！", key: "welcome:here")
    static let dance = line("Let's dance!", "一起跳舞吧！", key: "say:dance")

    static func hello(_ word: String, _ zh: String) -> Wish.Line {
        Wish.Line(en: "Hello! I'm \(Voice.article(word))!", zh: "你好！我是\(zh)！", retold: "{}说：你好！", key: word)
    }
    static func iAm(_ feel: Feel) -> Wish.Line { Wish.Line(en: "I'm \(feel.rawValue)!", zh: "我\(feel.zh)！", retold: "{}说：我\(feel.zh)。", key: feel.key) }
    static let better = Wish.Line(en: "Thank you! I'm happy!", zh: "谢谢你！我开心啦！", retold: "{}说：谢谢你！我开心啦！", key: Feel.happy.key)
    /// 点错了只说点的那张脸是什么心情。
    static func face(_ feel: Feel) -> Wish.Line { line(feel.rawValue.capitalizedFirst + "!", feel == .fine ? "挺好的。" : feel == .sad ? "难过。" : "开心。", key: feel.key) }
    /// 问她自己：怎么答都对，接着她的话说。
    static func you(_ feel: Feel) -> Wish.Line {
        switch feel {
        case .happy: return line("You're happy! Yay!", "你很开心！太好啦！", key: feel.key)
        case .fine: return line("You're fine! Great!", "你挺好的！真棒！", key: feel.key)
        case .sad: return line("You're sad? Oh! A big hug!", "你有点难过呀？抱一抱！", key: feel.key)
        }
    }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
