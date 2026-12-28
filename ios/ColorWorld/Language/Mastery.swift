import Foundation

/// 一个词掌握到什么程度（SPEC 6.1）。
enum Mastery: Int, Codable, Comparable, CaseIterable {
    /// 未接触
    case m0
    /// 已接触：听过
    case m1
    /// 熟悉：在至少两种情境里听过 3 次以上
    case m2
    /// 有提示能认
    case m3
    /// 独立理解：无提示首次点对（不和第一次接触同一天）
    case m4
    /// 稳定理解：两个不同日子达到 M4，或在挑战里点对
    case m5

    static func < (a: Mastery, b: Mastery) -> Bool { a.rawValue < b.rawValue }

    var title: String {
        switch self {
        case .m0: return "未接触"
        case .m1: return "听过"
        case .m2: return "熟悉"
        case .m3: return "有提示能认"
        case .m4: return "独立理解"
        case .m5: return "稳定理解"
        }
    }
}

/// 一次作答。
struct Trial: Codable, Equatable {
    let day: Int
    let hinted: Bool
    let correct: Bool
    /// 点错时点的是什么词。
    let picked: String?
    let inChallenge: Bool
}

/// 一个词的全部记录。家长报告只从这里算，不编数据。
struct WordRecord: Codable, Equatable {
    var level = Mastery.m0
    var heard = 0
    var contexts: Set<String> = []
    var firstDay: Int?
    var lastDay: Int?
    /// 达到 M4 的日子。
    var independentDays: Set<Int> = []
    /// 连着答错几次。
    var misses = 0
    /// 答对的次数，决定下次复习间隔。
    var successes = 0
    var nextDue: Int?
    /// 最近 30 次作答。
    var trials: [Trial] = []
    /// 跟着英文说过几次中文。必须是可选的：旧存档里没有这一项，不然整份学习记录都读不出来。
    var introduced: Int?
}

extension WordRecord {
    /// 哪一项缺了、读不懂，就只有那一项从头来。
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        level = (try? all.decode(Mastery.self, forKey: .level)) ?? .m0
        heard = (try? all.decode(Int.self, forKey: .heard)) ?? 0
        contexts = (try? all.decode(Set<String>.self, forKey: .contexts)) ?? []
        firstDay = try? all.decode(Int.self, forKey: .firstDay)
        lastDay = try? all.decode(Int.self, forKey: .lastDay)
        independentDays = (try? all.decode(Set<Int>.self, forKey: .independentDays)) ?? []
        misses = (try? all.decode(Int.self, forKey: .misses)) ?? 0
        successes = (try? all.decode(Int.self, forKey: .successes)) ?? 0
        nextDue = try? all.decode(Int.self, forKey: .nextDue)
        trials = ((try? all.decode([Lossy<Trial>].self, forKey: .trials)) ?? []).compactMap(\.value)
        introduced = try? all.decode(Int.self, forKey: .introduced)
    }
}

/// 所有词的掌握情况，存在 Documents/language.json。
@MainActor
final class LanguageBook: ObservableObject {
    /// 复习间隔（天），和小画家一样。
    static let gaps = [1, 1, 3, 7, 14]

    @Published private(set) var words: [String: WordRecord] = [:]
    private let file: URL?
    /// 今天是第几天。测试里可以换掉。
    var today: () -> Int = { LanguageBook.dayNumber(Date()) }
    /// 家长关了朗读：什么都没念出来，不能算她听过。
    var isMuted = false

    init(file: URL?) {
        self.file = file
        // 有一个词读不出来，别的词照样在
        if let file, let saved = SavedFile.read([String: Lossy<WordRecord>].self, at: file) { words = saved.compactMapValues(\.value) }
    }

    nonisolated static var defaultFile: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("language.json")
    }

    /// 从 2026-01-01 起的第几天，按本地时间。
    static func dayNumber(_ date: Date) -> Int {
        let calendar = Calendar.current
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1)) ?? Date(timeIntervalSince1970: 0)
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: start), to: calendar.startOfDay(for: date)).day ?? 0
    }

    /// 第几天是哪一天。取中午，不受夏令时影响。
    static func date(of day: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1 + day, hour: 12)) ?? Date(timeIntervalSince1970: 0)
    }

    func level(_ word: String) -> Mastery { words[word]?.level ?? .m0 }

    // MARK: 记录

    /// 听到了这个词。context 是情境：tap（点它）、paint（涂它）、wake（它活过来）、talk（它说话）、task（任务里）。
    func heard(_ word: String, in context: String) {
        guard !isMuted else { return }
        var r = words[word] ?? WordRecord()
        let day = today()
        r.heard += 1
        r.contexts.insert(context)
        if r.firstDay == nil { r.firstDay = day }
        r.lastDay = day
        if r.level == .m0 { r.level = .m1 }
        if r.level == .m1, r.heard >= 3, r.contexts.count >= 2 { r.level = .m2 }
        if r.nextDue == nil { r.nextDue = day + 1 }
        words[word] = r
        save()
    }

    /// 任务或挑战里答了一次。firstTry：这一题的第一下；hinted：之前有没有给过提示。
    func answered(_ word: String, correct: Bool, firstTry: Bool, hinted: Bool, picked: String?, inChallenge: Bool) {
        var r = words[word] ?? WordRecord()
        let day = today()
        if r.firstDay == nil { r.firstDay = day }
        r.lastDay = day
        r.trials.append(Trial(day: day, hinted: hinted, correct: correct, picked: picked, inChallenge: inChallenge))
        if r.trials.count > 30 { r.trials.removeFirst(r.trials.count - 30) }
        if correct {
            if firstTry { r.misses = 0 }
            if hinted || !firstTry {
                r.level = max(r.level, .m3)
            } else if day != r.firstDay {
                r.level = max(r.level, .m4)
                r.independentDays.insert(day)
                if r.independentDays.count >= 2 || inChallenge { r.level = .m5 }
            } else {
                // 第一次接触的当天就独立点对，只算有提示能认，免得当天记忆被当成掌握
                r.level = max(r.level, .m3)
            }
            if firstTry, !hinted {
                r.successes += 1
                r.nextDue = day + Self.gaps[min(r.successes, Self.gaps.count - 1)]
            } else if firstTry {
                // 靠提示点对的：明天再问，间隔不拉长
                r.successes = max(r.successes, 1)
                r.nextDue = day + 1
            }
            // 点错以后再点对的，不抵消刚才那次错，今天还会再遇到
        } else if firstTry {
            r.misses += 1
            if r.misses >= 2 {
                if r.level > .m2 { r.level = Mastery(rawValue: r.level.rawValue - 1) ?? .m2 }
                r.misses = 0
            }
            r.nextDue = day // 今天再遇到一次
        }
        words[word] = r
        save()
    }

    /// 刚跟着英文说了一次中文。只记次数，不算学会，也不影响复习。
    func introduced(_ word: String) {
        var r = words[word] ?? WordRecord()
        r.introduced = (r.introduced ?? 0) + 1
        words[word] = r
        save()
    }

    // MARK: 挑选

    /// 到期几天了；没问过的、还没到的都算 0。
    func overdue(_ word: String) -> Int { max(0, today() - (words[word]?.nextDue ?? today())) }

    /// 几天没听到了；从没听过的算 0。
    func rested(_ word: String) -> Int { words[word]?.lastDay.map { max(0, today() - $0) } ?? 0 }

    /// 今天还值不值得问：到了复习的日子，或者还没学会、今天也还没问过。
    func isWorthAsking(_ word: String) -> Bool {
        guard let r = words[word] else { return true }
        // 每一题最后都会点对，所以点对几次就是今天问过几次。同一个一天最多两次，不追着问
        let asked = r.trials.filter { $0.day == today() && $0.correct }.count
        if let due = r.nextDue, due <= today() { return asked < 2 }
        return r.level < .m4 && asked == 0
    }

    /// 没靠提示、第一下就点对过。
    func didAlone(_ word: String) -> Bool { words[word]?.trials.contains { $0.correct && !$0.hinted } ?? false }

    /// 最该练的词：先到期最久的，再看等级低的。只挑听过的词。
    func mostDue(among candidates: [String]) -> [String] {
        let day = today()
        return candidates.filter { level($0) >= .m1 }.sorted { a, b in
            let da = day - (words[a]?.nextDue ?? day), db = day - (words[b]?.nextDue ?? day)
            if da != db { return da > db }
            return level(a) < level(b)
        }
    }

    /// 核心词里有多少达到了 M4 及以上。
    func shareIndependent(_ core: [String]) -> Double {
        guard !core.isEmpty else { return 0 }
        return Double(core.filter { level($0) >= .m4 }.count) / Double(core.count)
    }

    func reset() {
        words = [:]
        save()
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(words) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
