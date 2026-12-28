import Foundation
import simd

/// 帐篷里是谁：点帐篷，几只涂好的小动物钻进去，一只露出一点点，她猜是谁。
/// 是哪顶帐篷、门在哪写在内容包的 tent 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Tent: Decodable, Equatable {
    /// 帐篷的元素 id。
    let by: String
    /// 门帘的位置 [x, y, z]，y 是地面；门多宽、多高（米）。
    let door: [Float]
    let size: [Float]
    /// 门前站哪 [x, z]；后来的在哪几处等。
    let front: [Float]
    let line: [[Float]]

    /// 一次最多几只；一次次露出身子的几成。
    static let guests = 3, peeks: [Float] = [0.2, 0.36, 0.52]

    var mistake: String? {
        guard door.count == 3, size.count == 2, front.count == 2, line.count >= Self.guests - 1, line.allSatisfy({ $0.count == 2 }) else {
            return "door 写 [x, y, z]，size 写 [宽, 高]，front 写 [x, z]，line 至少 \(Self.guests - 1) 处 [x, z]"
        }
        return simd_distance(SIMD2(door[0], door[2]), SIMD2(front[0], front[1])) > 0.3 ? nil : "front 离门太近"
    }

    /// 从门里往外的方向。
    var out: SIMD3<Float> {
        let d = SIMD3<Float>(front[0] - door[0], 0, front[1] - door[2])
        return d / max(simd_length(d), 0.001)
    }

    /// 钻进去要缩小几成：大的也要过得了门，露出来时不会顶穿旁边的布。
    func shrink(tall: Float, wide: Float) -> Float { min(1, size[1] * 0.92 / max(tall, 0.01), size[0] * 0.9 / max(wide, 0.01)) }

    /// 露出 share 成时，身子中心在哪。long 是（缩小以后）从头到尾多长。0 是整个藏在帘子后面。
    func spot(share: Float, long: Float) -> SIMD3<Float> { SIMD3(door[0], door[1], door[2]) + out * (long * (share - 0.5) - (share > 0 ? 0 : 0.15)) }
}

/// 猜的时候怎么说。
@MainActor
enum Guess {
    static let what = line("What is it?", "它是谁呀？", key: "tent:what")
    /// 提示一次说一样：先说她涂的颜色，再说身上有什么。
    static func hints(hex: String?, body: [WorldPack.BodyPart]) -> [Wish.Line] {
        let parts = body.filter { ($0.count ?? 1) > 1 } + body.filter { ($0.count ?? 1) == 1 && $0.word != "head" }
        return [hex.flatMap { Colors.answer($0) }].compactMap { $0 } + parts.prefix(2).map { part in
            let n = part.count ?? 1
            return line("It has \(n > 1 ? Count.phrase(n, part.word) : Voice.article(part.word))!", "它有\(part.zh)！", key: part.word)
        }
    }
    static func found(_ word: String, _ zh: String) -> Wish.Line { line("It's \(Voice.article(word))!", "是\(zh)！", key: word) }
    /// 点错了只说点的是谁。
    static func thats(_ word: String, _ zh: String) -> Wish.Line { line(Count.thats(word), "这是\(zh)。", key: word) }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
