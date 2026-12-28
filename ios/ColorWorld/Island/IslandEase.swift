import Foundation

/// 小岛转不动的时候自己降一点细节，不让她觉得卡。只降不升，离开小岛才重来，免得画面一会儿一变。只有规则，可以单独测试。
struct IslandEase {
    enum Level: Int, Comparable {
        /// 全开；边缘不做平滑；再去掉云和影子。
        case full, plain, bare
        static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }

    private(set) var level = Level.full
    /// 看多久算一段（秒）；每秒少于多少张算慢；连着几段慢才降。
    static let window: Float = 3, least: Float = 27, patience = 2
    private var sum: Float = 0
    private var frames = 0
    private var slow = 0

    /// 每一帧叫一次；要降了返回 true。
    mutating func add(_ dt: Float) -> Bool {
        // 刚切回来、刚开画板时会空很久，那不是慢
        guard dt < 0.5 else { return false }
        sum += dt
        frames += 1
        guard sum >= Self.window else { return false }
        let isSlow = Float(frames) / sum < Self.least
        sum = 0
        frames = 0
        slow = isSlow ? slow + 1 : 0
        guard slow >= Self.patience, let next = Level(rawValue: level.rawValue + 1) else { return false }
        slow = 0
        level = next
        return true
    }

    /// 歇了一会儿再回来：这一段重新数。
    mutating func pause() {
        sum = 0
        frames = 0
        slow = 0
    }
}
