import Foundation

/// 第一次聊天前给家长看的说明。内容在 Resources/chat-notice.json，苹果和安卓用同一份。
/// 发什么、存哪里有变化时，改那份文件，把 version 加一：家长要重新看一遍才能再聊。中转也认这个数（relay/core.mjs 的 CONSENT），两边一起改。
struct BuddyNotice: Decodable, Equatable {
    struct Part: Decodable, Equatable {
        let symbol: String
        let title: String
        let text: String
    }

    let version: Int
    let title: String
    let parts: [Part]
    let agree: String
    let decline: String

    static let bundled: BuddyNotice? = Bundle.main.url(forResource: "chat-notice", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(BuddyNotice.self, from: $0) }

    static let key = "buddyAgreed"

    /// 家长同意过现在这一版没有。说明读不出来就当没同意。
    static func isAgreed(_ notice: BuddyNotice? = bundled, in defaults: UserDefaults = .standard) -> Bool {
        notice.map { defaults.integer(forKey: key) == $0.version } ?? false
    }
}

/// 今天聊够了：中转说了收场，这一天就不再聊，点小动物照平常那样玩。
struct BuddyRest: Codable, Equatable {
    /// 哪一天，2026-12-31。
    let day: String
    /// day 今天的次数，month 这家这个月的钱，total 所有人的钱，ended 试玩到期。
    let why: String

    static let key = "buddyRest"

    func isOver(on today: String) -> Bool { day != today }

    /// 给家长看的。
    var explained: String {
        switch why {
        case "day": return "今天聊够次数了，明天再来。涂色和别的玩法照常。"
        case "month": return "这个月的聊天用完了，下个月再来。涂色和别的玩法照常。"
        case "ended": return "聊天试玩到期了。想接着用，请找给您配对码的人。"
        default: return "聊天的总费用到上限了，今天先不聊。涂色和别的玩法照常。"
        }
    }

    static func read(_ defaults: UserDefaults = .standard) -> BuddyRest? { defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(BuddyRest.self, from: $0) } }

    static func write(_ rest: BuddyRest?, _ defaults: UserDefaults = .standard) {
        if let rest, let data = try? JSONEncoder().encode(rest) { defaults.set(data, forKey: key) } else { defaults.removeObject(forKey: key) }
    }
}
