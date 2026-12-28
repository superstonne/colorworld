import Foundation

/// 它说完以后等多久：等她开口，等久了再逗她一次，一直没人理就收场。只算时间，不碰别的。
struct BuddyPace {
    /// 多久没人理就收场（秒）。
    static let quiet: TimeInterval = 60
    /// 快收场了就不再逗她，免得刚问完就走。
    static let lastCall: TimeInterval = 45

    /// 这句说完要等几秒；说完就收场。
    private var patience: TimeInterval?
    private(set) var isOver = false
    /// 到什么时候再逗她。
    private var due: Date?
    /// 她最后一次理它是什么时候。
    private var touched = Date()

    mutating func touch(_ now: Date = Date()) { touched = now }

    /// 又去问了：上一句约好的都不算了。
    mutating func ask() {
        patience = nil
        due = nil
        isOver = false
    }

    mutating func answered(wait: Double?, over: Bool) {
        patience = wait.flatMap { $0 > 0 ? min(max($0, 1), Self.quiet) : nil }
        isOver = over
        due = nil
    }

    /// 说完了，开始等。
    mutating func settle(_ now: Date = Date()) { due = patience.map { now.addingTimeInterval($0) } }

    /// 她按着说话，不计时。
    mutating func hold() { due = nil }

    /// 该逗她了。一次等待只说一回「该」。
    mutating func isDue(_ now: Date = Date()) -> Bool {
        guard let due, now >= due else { return false }
        self.due = nil
        return now.timeIntervalSince(touched) < Self.lastCall
    }

    func isTired(_ now: Date = Date()) -> Bool { now.timeIntervalSince(touched) > Self.quiet }
}
