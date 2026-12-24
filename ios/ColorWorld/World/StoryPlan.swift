import Foundation
import simd

/// 小故事的内容：谁来演、站在哪。写在内容包的 stories.json 里，没有这个文件的世界就没有小故事。
/// 平面坐标是世界的 (x, z)。
struct StoryPlan: Decodable {
    enum Kind: String, CaseIterable { case bridge, water, nap, hello }

    /// 排队过桥。
    struct Bridge: Decodable {
        /// 刚涂好这里面的一个，下一个就演这个故事。
        let spark: [String]
        /// 桥是哪个元素：栏杆是镂空的，后面的动物也要点得中。
        let rail: String
        let cast: [String]
        /// 桥头排队的地方，第一个最靠前。
        let gate: [[Float]]
        /// 过桥的路 [x, y, z]，从这头到那头。
        let way: [[Float]]
        /// 领头的在桥上停在 x 多大的地方；停下来看哪里。
        let deck: Float
        let look: [Float]
        /// 谁跳出水面给大家看，从哪跳到哪。
        let jumper: String
        let leap: [[Float]]
        /// 下了桥，各自怎么走到站的地方。
        let parks: [String: [[Float]]]
    }

    /// 玩水。
    struct Water: Decodable {
        let spark: [String]
        let spots: [String: [Float]]
        /// 谁在旁边扎猛子，在哪。
        let diver: String
        let duck: [Float]
        /// 谁跳出水面，为每一只从哪跳到哪。
        let jumper: String
        let leaps: [String: [[Float]]]
    }

    /// 树下打盹。
    struct Nap: Decodable {
        let spark: [String]
        let spots: [String: [Float]]
        /// 谁飞来停在头上。
        let guest: String
        /// 躺着时头顶在哪 [x, y, z]，相对它自己（面朝 +X）。
        let crown: [String: [Float]]
    }

    /// 一个接一个问好。
    struct Hello: Decodable { let cast: [String] }

    let bridge: Bridge?
    let water: Water?
    let nap: Nap?
    let hello: Hello?

    var kinds: [Kind] {
        Kind.allCases.filter { kind in
            switch kind {
            case .bridge: return bridge != nil
            case .water: return water != nil
            case .nap: return nap != nil
            case .hello: return hello != nil
            }
        }
    }

    /// 刚涂好 id，想演哪个。
    func sparked(by id: String) -> Kind? {
        if bridge?.spark.contains(id) == true { return .bridge }
        if water?.spark.contains(id) == true { return .water }
        if nap?.spark.contains(id) == true { return .nap }
        return nil
    }

    /// 文件写坏了就当没有，不影响涂色。
    static func load(folder: URL) -> StoryPlan? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("stories.json")) else { return nil }
        do {
            let plan = try JSONDecoder().decode(StoryPlan.self, from: data)
            guard plan.isValid else { throw WorldPack.Invalid(description: "stories.json 里有坐标不对") }
            return plan
        } catch {
            print("小故事不可用：\(error)")
            return nil
        }
    }

    /// 坐标的个数都对，演的时候才不会越界。
    var isValid: Bool {
        func flat(_ p: [Float]) -> Bool { p.count == 2 }
        if let b = bridge {
            guard b.gate.count >= b.cast.count, b.gate.allSatisfy(flat), b.way.count > 2, b.way.allSatisfy({ $0.count == 3 }), flat(b.look),
                  b.leap.count == 2, b.leap.allSatisfy(flat), b.way.dropFirst().contains(where: { $0[0] > b.deck }),
                  b.cast.allSatisfy({ b.parks[$0]?.isEmpty == false }), b.parks.values.allSatisfy({ $0.allSatisfy(flat) }) else { return false }
        }
        if let w = water {
            guard flat(w.duck), w.spots.values.allSatisfy(flat), w.leaps.values.allSatisfy({ $0.count == 2 && $0.allSatisfy(flat) }),
                  w.spots.keys.allSatisfy({ w.leaps[$0] != nil }) else { return false }
        }
        if let n = nap {
            guard n.spots.values.allSatisfy(flat), n.crown.values.allSatisfy({ $0.count == 3 }) else { return false }
        }
        return true
    }
}

/// 下一个演哪个：一轮里每个故事演一次，顺序每轮不同，也不连着演同一个。
struct StoryBag {
    private(set) var queue: [StoryPlan.Kind] = []
    private(set) var last: StoryPlan.Kind?

    /// 从前往后试，canStart 返回 true 的就是它。
    mutating func pick(from kinds: [StoryPlan.Kind], canStart: (StoryPlan.Kind) -> Bool) -> StoryPlan.Kind? {
        if queue.isEmpty {
            queue = kinds.shuffled()
            if queue.count > 1, queue[0] == last { queue.append(queue.removeFirst()) }
        }
        guard let i = queue.firstIndex(where: canStart) else { return nil }
        let kind = queue.remove(at: i)
        last = kind
        return kind
    }

    /// 另外插进来演了一个。
    mutating func note(_ kind: StoryPlan.Kind) { last = kind }
}

/// 桥上的路：从一个点往回数一段距离。
struct BridgeWay {
    struct Stop: Equatable {
        /// 下一个路点是第几个。
        let next: Int
        let at: SIMD3<Float>
    }

    let points: [SIMD3<Float>]

    func back(from stop: Stop, by length: Float) -> Stop {
        var left = length, p = stop.at, k = stop.next
        while k > 0 {
            let q = points[k - 1], d = max(Geo.distance(SIMD2(p.x, p.z), SIMD2(q.x, q.z)), 0.00001)
            if d >= left || k == 1 {
                let share = min(1, left / d)
                return Stop(next: k, at: p + (q - p) * share)
            }
            left -= d
            p = q
            k -= 1
        }
        return stop
    }

    /// 现在站在 spot，沿原路倒着走回第一个点要经过哪些点。还没走到第一个点时是空的。
    func wayBack(from spot: SIMD2<Float>) -> [SIMD3<Float>] {
        var best = (miss: Float.infinity, index: 0, share: Float(0))
        for k in points.indices.dropLast() {
            let a = SIMD2<Float>(points[k].x, points[k].z), b = SIMD2<Float>(points[k + 1].x, points[k + 1].z)
            let line = b - a, share = min(1, max(0, simd_dot(spot - a, line) / max(simd_length_squared(line), 0.00001)))
            let miss = Geo.distance(a + line * share, spot)
            if miss < best.miss - 0.0001 { best = (miss, k, share) }
        }
        guard best.index > 0 || best.share > 0 else { return [] }
        return Array(points[...best.index].reversed())
    }

    /// 桥上每只停在哪：第一只在 deck，后面的往回数，前后不碰。reaches 是每只的 reach。
    func stops(deck: Float, reaches: [Float], gap: Float) -> [Stop] {
        guard let cut = points.indices.dropFirst().first(where: { points[$0].x > deck }) else { return [] }
        var list: [Stop] = []
        for (i, reach) in reaches.enumerated() {
            if let last = list.last {
                list.append(back(from: last, by: reach + reaches[i - 1] + gap))
            } else {
                list.append(back(from: Stop(next: cut, at: points[cut]), by: 0.001))
            }
        }
        return list
    }
}
