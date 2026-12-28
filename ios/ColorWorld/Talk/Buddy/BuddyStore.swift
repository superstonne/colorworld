import Foundation

/// 聊过的话和小笔记，只存在这台 iPad，不进备份。家长能看、能逐条删、能清空。
struct BuddyRecord: Codable, Equatable {
    var notes: [String] = []
    /// 最近聊的，给家长看；太早的自己走掉。
    var rounds: [BuddyWire.Round] = []
    /// 她说到了可能要紧的事：哪一天、哪一类。不记原话。
    var cares: [Care] = []
    /// 说到第几级，下次打开接着来。以前的存档没有。
    var step: Int?
    /// 中转记账用的（BuddyWire.Memory.tab），里面没有她说的话。家长清空记录时也留着。
    var tab: String?
    /// 练过哪些英语、哪天、怎么说出来的，没有原话。中转写，这边原样存，见 BuddyLearned。
    var learned: JSON?

    struct Care: Codable, Equatable {
        let day: Int
        let kind: String
    }

    static let mostNotes = 30, mostRounds = 60, mostCares = 20

    mutating func add(notes new: [String]) {
        for n in new where !n.isEmpty && !notes.contains(n) { notes.append(n) }
        notes = Array(notes.suffix(Self.mostNotes))
    }

    mutating func add(_ round: BuddyWire.Round) { rounds = Array((rounds + [round]).suffix(Self.mostRounds)) }

    mutating func add(cares kinds: [String], on day: Int) {
        for kind in kinds where !cares.contains(Care(day: day, kind: kind)) { cares.append(Care(day: day, kind: kind)) }
        cares = Array(cares.suffix(Self.mostCares))
    }
}

extension BuddyRecord {
    /// 哪一项读不懂，就只有那一项从头来。
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        notes = (try? all.decode([String].self, forKey: .notes)) ?? []
        rounds = ((try? all.decode([Lossy<BuddyWire.Round>].self, forKey: .rounds)) ?? []).compactMap(\.value)
        cares = ((try? all.decode([Lossy<Care>].self, forKey: .cares)) ?? []).compactMap(\.value)
        step = try? all.decode(Int.self, forKey: .step)
        tab = try? all.decode(String.self, forKey: .tab)
        learned = try? all.decodeIfPresent(JSON.self, forKey: .learned)
    }
}

/// file 是 nil 时只在内存里（演示、测试）。
@MainActor
final class BuddyStore: ObservableObject {
    @Published private(set) var record = BuddyRecord()
    private let file: URL?
    static var defaultFile: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("rabbit-chat.json") }

    init(file: URL?) {
        self.file = file
        if let file, let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(BuddyRecord.self, from: data) { record = saved }
    }

    func change(_ body: (inout BuddyRecord) -> Void) {
        body(&record)
        guard var file, let data = try? JSONEncoder().encode(record) else { return }
        try? data.write(to: file, options: [.atomic, .completeFileProtection])
        var stay = URLResourceValues()
        stay.isExcludedFromBackup = true
        try? file.setResourceValues(stay)
    }
}
