import Foundation

/// 潜水艇巡游：点潜水艇，它问 "Where is the shark?"，她点一只，灯就照过去。照对了，那只动物做一个动作："What is it doing? It's dancing!"
/// 哪个元素是潜水艇、能开到哪写在内容包的 patrol 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Patrol: Decodable, Equatable {
    let by: String
    /// 能开到哪几处停下，船身正中的位置 [x, y, z]。原来的地方不用写。
    let stops: [[Float]]

    /// 一次最多找几只；至少涂好几只才开。
    static let most = 3, least = 2

    var mistake: String? { stops.allSatisfy { $0.count == 3 } ? nil : "stops 每处要写 [x, y, z]" }

    /// 照这一只时停在哪：离它最近的一处，home 是原来的地方。
    func stop(near target: SIMD3<Float>, home: SIMD3<Float>) -> SIMD3<Float> {
        ([home] + stops.map(\.vec3)).min { a, b in
            let p = a - target, q = b - target
            return p.x * p.x + p.z * p.z < q.x * q.x + q.z * q.z
        } ?? home
    }

    /// 问的词和点的那只对不对得上。两只海龟都叫 turtle，点哪只都对。
    static func matches(asked: String, tapped: String) -> Bool { asked == tapped }

    /// 挑几只来找，叫法不重复。
    static func pick(_ all: [(id: String, word: String)]) -> [(id: String, word: String)] {
        var seen: Set<String> = []
        return Array(all.filter { seen.insert($0.word).inserted }.prefix(most))
    }
}

/// 巡游时怎么问、怎么说。
@MainActor
enum Lookout {
    static func find(_ word: String, _ zh: String) -> Wish.Line { line("Where is the \(word)?", "\(zh)在哪里呀？", key: word) }
    /// 照对了；照到别的只说照到的是谁。
    static func here(_ word: String, _ zh: String) -> Wish.Line { line("Here is the \(word)!", "\(zh)在这里！", key: word) }
    static func other(_ word: String, _ zh: String) -> Wish.Line { line("It's \(Voice.article(word))!", "是\(zh)！", key: word) }
    static let what = line("What is it doing?", "它在做什么呀？", key: "doing:what")
    static func answer(_ ing: String, _ zh: String, key: String) -> Wish.Line { line("It's \(ing)!", "它在\(zh)！", key: key) }
    /// 都找到了，听动作找是谁。
    static func who(_ ing: String, _ zh: String, key: String) -> Wish.Line { line("It's \(ing). What is it?", "它在\(zh)，它是谁呀？", key: key) }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
