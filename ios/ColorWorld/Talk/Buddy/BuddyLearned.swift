import SwiftUI

/// 她聊天时练过的英语，给家长看。记录是中转写的，格式约好了：
/// { "fly": { "2026-12-28": { "free": 1, "own": 0, "choice": 2, "echo": 1, "zh": 0, "tap": 0 } } }，数字缺了当 0。
struct BuddyLearned: Equatable, Identifiable {
    let word: String
    /// 用英语说了几次；其中没给提示、自己说的几次；今天说了几次。
    var said = 0, own = 0, today = 0
    /// 隔了两天以上再练，还能自己说出来。
    var isKept = false
    var last = ""
    var id: String { word }

    /// 最近练的排前面。看不懂的跳过。
    static func read(_ record: JSON?, today: String) -> [BuddyLearned] {
        (record?.object ?? [:]).compactMap { word, days -> BuddyLearned? in
            var one = BuddyLearned(word: word), before: Int?
            let all = (days.object ?? [:]).compactMap { day, counts -> (day: String, number: Int, counts: [String: JSON])? in
                guard let number = number(of: day), let counts = counts.object else { return nil }
                return (day, number, counts)
            }.sorted { $0.number < $1.number }
            for (day, number, counts) in all {
                func n(_ key: String) -> Int { max(0, counts[key]?.count ?? 0) }
                let own = n("free") + n("own"), said = own + n("choice") + n("echo")
                guard said + n("zh") + n("tap") > 0 else { continue }
                one.said += said
                one.own += own
                if day == today { one.today = said }
                if own > 0, let before, number - before >= 2 { one.isKept = true }
                before = number
                one.last = day
            }
            return one.last.isEmpty ? nil : one
        }.sorted { ($1.last, $0.word) < ($0.last, $1.word) }
    }

    /// "2026-12-28" 是第几天，只用来算隔了几天。
    private static func number(of day: String) -> Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, let zone = TimeZone(identifier: "UTC") else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])).map { Int(($0.timeIntervalSince1970 / 86400).rounded()) }
    }
}

struct BuddyLearnedList: View {
    @ObservedObject var store: BuddyStore

    var body: some View {
        let all = BuddyLearned.read(store.record.learned, today: BuddyWire.day(Date()))
        List {
            Section {
                if all.isEmpty { Text("还没有").foregroundStyle(.secondary) }
                ForEach(all) { one in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(one.word).font(.headline)
                            if one.isKept { Label("隔几天还会", systemImage: "checkmark.seal.fill").font(.footnote).foregroundStyle(.green) }
                        }
                        Text(one.said == 0 ? "听过、点过，还没用英语说" : "用英语说了 \(one.said) 次，其中自己说的 \(one.own) 次").foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("「自己说的」是没给提示就说出来的。其余的是二选一，或者听小伙伴说了一遍再说的。")
            }
        }
        .navigationTitle("她练过的英语")
    }
}
