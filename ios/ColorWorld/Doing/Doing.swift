import Foundation
import simd

/// 它在做什么：她点一处涂好的地方，一只小动物跑过去，在那里做一件事。
/// 哪处做什么写在内容包的 doing 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Doing: Decodable, Equatable {
    enum Act: String, Decodable, CaseIterable {
        case swim, sleep, eat, jump, run, walk, fly

        /// 正在做的说法。
        var ing: String {
            switch self {
            case .swim: return "swimming"
            case .sleep: return "sleeping"
            case .eat: return "eating"
            case .jump: return "jumping"
            case .run: return "running"
            case .walk: return "walking"
            case .fly: return "flying"
            }
        }
        var zh: String {
            switch self {
            case .swim: return "游泳"
            case .sleep: return "睡觉"
            case .eat: return "吃东西"
            case .jump: return "跳"
            case .run: return "跑"
            case .walk: return "走路"
            case .fly: return "飞"
            }
        }
        /// 掌握度里的名字，和口令（talk.json）是同一个。
        var key: String { "say:" + rawValue }
        /// 沿着一圈路走的；别的都待在一处做。
        var isLap: Bool { self == .run || self == .walk }
    }

    struct Spot: Decodable, Equatable {
        /// 点哪个元素；在那里做什么；先走到哪 [x, z]。
        let by: String
        let act: Act
        let from: [Float]
        /// 在哪里做 [x, y, z]：游泳是水面中间，睡觉是趴在上面的那处，吃东西是食物。没写就在 from 做。
        let at: [Float]?
        /// 游泳：在水里绕多大的圈 [横, 竖]（米）。
        let loop: [Float]?
        /// 身子不超过多大（米）的才上得去 at，大的就在 from 做。没写就都行。
        let fits: Float?
        /// 跑、走：绕过哪几处，走完再来 [[x, z], …]。
        let way: [[Float]]?

        init(by: String, act: Act, from: [Float], at: [Float]? = nil, loop: [Float]? = nil, fits: Float? = nil, way: [[Float]]? = nil) {
            (self.by, self.act, self.from, self.at, self.loop, self.fits, self.way) = (by, act, from, at, loop, fits, way)
        }

        var mistake: String? {
            if from.count != 2 { return "\(by) 的 from 要写 [x, z]" }
            if let at, at.count != 3 { return "\(by) 的 at 要写 [x, y, z]" }
            if act == .swim, at == nil || loop?.count != 2 { return "\(by) 是游泳的，要写 at 和 loop" }
            if act == .eat, at == nil { return "\(by) 是吃东西的，要写 at" }
            if act.isLap, (way?.count ?? 0) < 2 || way?.allSatisfy({ $0.count == 2 }) != true { return "\(by) 要写 way，至少两处 [x, z]" }
            return nil
        }

        func holds(_ body: Float) -> Bool { at != nil && body <= (fits ?? .infinity) }
    }

    let spots: [Spot]

    var mistake: String? {
        if spots.count < 2 { return "spots 至少两处" }
        // 问 "It's sleeping. What is it?" 时只能有一个答案
        if Set(spots.map(\.act)).count != spots.count || Set(spots.map(\.by)).count != spots.count { return "每处的 by 和 act 都不能重复" }
        return spots.lazy.compactMap(\.mistake).first
    }

    /// 小鸟在旁边的空中绕的圈：离 from 多高、多远。
    static func circle(over from: [Float], floor: Float, radius: Float = 0.6, high: Float = 1.7) -> [SIMD3<Float>] {
        (0..<8).map { i in
            let t = Float(i) / 8 * 2 * .pi
            return SIMD3<Float>(from[0] + cos(t) * radius, floor + high, from[1] + sin(t) * radius)
        }
    }

    /// 这回请不请本来就会的（小鸟去飞、小鱼去游）：头一回请，以后轮着来，别的也有机会。
    static func isOwnTurn(_ visits: Int) -> Bool { visits % 2 == 0 }

    /// 水里绕圈的路，从离 start 最近的地方开始。大的转小圈，不会伸出池子。
    static func ring(_ center: SIMD3<Float>, _ loop: [Float], body: Float, start: SIMD2<Float>, laps: Int = 12) -> [SIMD3<Float>] {
        let k = max(0.35, 1 - max(0, body - 0.15) * 2.5), a = loop[0] * k, b = loop[1] * k, n = 12
        let begin = atan2((start.y - center.z) / b, (start.x - center.x) / a)
        return (0..<n * laps).map { i in
            let t = begin + Float(i) / Float(n) * 2 * .pi
            return SIMD3(center.x + cos(t) * a, center.y, center.z + sin(t) * b)
        }
    }
}

/// 游乐园里怎么问、怎么说。
@MainActor
enum Playtime {
    static let ask = "doing:what"
    /// 她请了一只过去：先问，停一下，再说答案。
    static let what = line("What is it doing?", "它在做什么呀？", key: ask)
    static func answer(_ act: Doing.Act) -> Wish.Line { line("It's \(act.ing)!", "它在\(act.zh)！", key: act.key) }
    /// 大家都忙起来了：听动作，找是谁。
    static func who(_ act: Doing.Act) -> Wish.Line { line("It's \(act.ing). What is it?", "它在\(act.zh)，它是谁呀？", key: act.key) }
    static func found(_ word: String, _ zh: String) -> Wish.Line { line("It's \(Voice.article(word))!", "是\(zh)！", key: word) }
    /// 最后把大家在做的都说一遍："Swimming, sleeping, jumping!"
    static func all(_ acts: [Doing.Act]) -> String { acts.map(\.ing).joined(separator: ", ").capitalizedFirst + "!" }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
