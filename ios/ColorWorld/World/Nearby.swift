import Foundation
import simd

/// 请谁上台。
enum Nearby {
    /// 平常的步子走几秒以内算近。
    static let soon: Float = 14
    /// 请它来时想让它几秒走到；最快、最慢几倍。
    static let wanted: Float = 6, pace: ClosedRange<Float> = 2...3.2

    /// walks：每只平常走过来要几秒。近的几只里随便挑，上次来过的排在它们后面；都不近就最近的先。
    static func order(_ walks: [String: Float], last: String? = nil) -> [String] {
        let near = walks.filter { $0.value <= soon && $0.key != last }.map { $0.key }.shuffled()
        let again = walks.filter { $0.value <= soon && $0.key == last }.map { $0.key }
        let far = walks.filter { $0.value > soon }.sorted { $0.value < $1.value }.map { $0.key }
        return near + again + far
    }

    /// 谁去哪个位置：离得最近的先配，不从别人前面穿过去。返回的次序和 places 一样，没配到的是 nil。
    static func seats(_ from: [String: SIMD2<Float>], at places: [SIMD2<Float>]) -> [String?] {
        var left = from, all = [String?](repeating: nil, count: places.count)
        while !left.isEmpty, all.contains(where: { $0 == nil }) {
            var best: (id: String, place: Int, far: Float)?
            for (id, spot) in left.sorted(by: { $0.key < $1.key }) {
                for (k, place) in places.enumerated() where all[k] == nil {
                    let far = Geo.distance(spot, place)
                    if best == nil || far < (best?.far ?? .infinity) { best = (id: id, place: k, far: far) }
                }
            }
            guard let best else { break }
            all[best.place] = best.id
            left[best.id] = nil
        }
        return all
    }

    /// 走这么久的要快几倍。
    static func haste(for walk: Float) -> Float { min(max(walk / wanted, pace.lowerBound), pace.upperBound) }
}

/// 不让她干等：一点就要有反应，开口前、等小动物走过来时，空着的时间都有个头。只算时间，可以单独测试。
struct Quiet {
    enum Act { case call, hurry }
    /// 安静这么久先招呼一声；再安静这么久，走着的就停在半路接着演；停下转过身最多再等这么久。加起来不超过 10 秒。
    static let soon = 2.0, most = 5.5, turn = 2.5

    private var silence = 0.0
    private var hasCalled = false

    /// isWaiting：还没开口，或者正等谁走过来。等她点的时候不算，那边自己会提醒。
    mutating func step(_ dt: Double, isTalking: Bool, isWaiting: Bool) -> Act? {
        guard isWaiting else {
            silence = 0
            hasCalled = false
            return nil
        }
        guard !isTalking else {
            silence = 0
            return nil
        }
        silence += dt
        if !hasCalled, silence >= Self.soon {
            hasCalled = true
            silence = 0
            return .call
        }
        guard hasCalled, silence >= Self.most else { return nil }
        silence = 0
        return .hurry
    }
}
