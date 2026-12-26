import Foundation

/// 家长中心「这一周」的数字：只从已有的记录算，每个数字都能说出是哪天、怎么来的。
struct Week {
    /// 哪个词、哪一天；detail 是当时怎么来的。
    struct Item: Identifiable, Equatable {
        let key: String
        let day: Int
        let detail: String
        var id: String { "\(key)-\(day)" }
    }

    static let length = 7
    /// 隔了这么多天再问，才算「还记得」。
    static let rest = 7

    /// 这周第一次独立听懂的。
    let understood: [Item]
    /// 这周听清她说过的，一个词一条，日子是最近那次。
    let said: [Item]
    /// 隔了 7 天以上再问的；其中不给提示、第一下就点对的。
    let asked: [Item]
    let remembered: [Item]

    init(words: [String: WordRecord], said: [String: Said], today: Int) {
        func isThisWeek(_ day: Int) -> Bool { today - day < Self.length && day <= today }
        func sorted(_ items: [Item]) -> [Item] { items.sorted { ($1.day, $0.key) < ($0.day, $1.key) } }

        understood = sorted(words.compactMap { key, record in
            guard let day = record.independentDays.min(), isThisWeek(day) else { return nil }
            return Item(key: key, day: day, detail: "没给提示，第一下就点对")
        })
        self.said = sorted(said.compactMap { key, one in
            guard let day = one.days.last, isThisWeek(day) else { return nil }
            return Item(key: key, day: day, detail: Self.place(one.place))
        })
        var asked: [Item] = [], remembered: [Item] = []
        for (key, record) in words {
            // 一个词一周里最多隔 7 天一次，所以一个词最多一条
            for (before, now) in zip(record.trials, record.trials.dropFirst()) where now.day - before.day >= Self.rest && isThisWeek(now.day) {
                let isRight = now.correct && !now.hinted
                let item = Item(key: key, day: now.day, detail: "隔了 \(now.day - before.day) 天，" + (isRight ? "不用提示就点对" : now.correct ? "提示后点对" : "没点对"))
                asked.append(item)
                if isRight { remembered.append(item) }
            }
        }
        self.asked = sorted(asked)
        self.remembered = sorted(remembered)
    }

    private static func place(_ place: String) -> String {
        switch Chat.Kind(rawValue: place) {
        case .call: return "叫它的名字"
        case .choose: return "二选一的时候"
        case .guess: return "猜包裹的时候"
        case nil: return "让小动物照着做"
        }
    }
}
