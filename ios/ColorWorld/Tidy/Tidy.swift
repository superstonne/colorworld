import Foundation

/// 一起收拾：点桌子，文具飞得到处都是。老师问 "Where is the pencil?"，她找到了，听一句放哪里，点那个地方，它就飞过去。
/// 有哪些东西、会飞到哪、收到哪写在内容包的 tidy 里，没有就没有这个玩法。和界面无关，可以单独测试。
struct Tidy: Decodable, Equatable {
    /// 收到哪里：同一个地方放得下几样，一样一处。
    struct Home: Decodable, Equatable {
        let how: String
        let by: String
        let at: [[Float]]
    }

    /// 点哪个元素开始；谁当老师，它不在就主播来问。
    let by: String
    let teacher: String?
    /// 会乱跑的几样，涂好的才跑。
    let things: [String]
    /// 会飞到哪几处，at 是东西底边的正中。
    let spots: [LostSpot]
    let homes: [Home]

    /// 一次收几样。
    static let rounds = 3
    /// 两样东西隔开多远才不打架（米）。
    static let apart: Float = 0.34

    var mistake: String? {
        if things.isEmpty { return "things 至少一样" }
        if spots.count < Self.rounds + 1 || spots.contains(where: { $0.at.count != 3 }) { return "spots 至少 \(Self.rounds + 1) 处，at 写 [x, y, z]" }
        if homes.isEmpty || homes.contains(where: { $0.at.count < Self.rounds || $0.at.contains { $0.count != 3 } }) { return "homes 每处至少写 \(Self.rounds) 个 [x, y, z]" }
        if (spots.map { $0.how } + homes.map { $0.how }).contains(where: { !Count.places.contains($0) }) { return "how 只能是 \(Count.places.joined(separator: "、"))" }
        return nil
    }

    /// 每样飞到哪：各去各的，不落在还摆着的东西（busy）上。地方不够的那几样不动。
    func scatter(_ ids: [String], busy: [SIMD3<Float>], shuffle: ([LostSpot]) -> [LostSpot] = { $0.shuffled() }) -> [(id: String, spot: LostSpot)] {
        var taken: Set<String> = [], left = shuffle(spots.filter { one in !busy.contains { Self.isClose($0, one.at.vec3) } })
        var all: [(id: String, spot: LostSpot)] = []
        for id in ids {
            // 说「在桌子下面」时只有一样，先挑没用过的说法
            guard let k = left.firstIndex(where: { !taken.contains($0.how + $0.by) }) else { break }
            let spot = left.remove(at: k)
            taken.insert(spot.how + spot.by)
            all.append((id: id, spot: spot))
        }
        return all
    }

    /// 收到哪：不是它现在待的那处。
    func home(for spot: LostSpot, round: Int) -> Home? {
        let open = homes.filter { $0.by != spot.by || $0.how != spot.how }
        return open.isEmpty ? nil : open[round % open.count]
    }

    /// 这个地方放哪一处：第 slot 个空着的，不压在还摆着的东西上。
    func seat(in home: Home, slot: Int, busy: [SIMD3<Float>]) -> SIMD3<Float> {
        let all = home.at.map(\.vec3), free = all.filter { one in !busy.contains { Self.isClose($0, one, 0.2) } }, open = free.isEmpty ? all : free
        return open[slot % open.count]
    }

    static func isClose(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ apart: Float = Tidy.apart) -> Bool {
        let d = a - b
        return (d.x * d.x + d.y * d.y + d.z * d.z).squareRoot() < apart
    }
}

/// 收拾的时候怎么说。
@MainActor
enum Classroom {
    static let oops = line("Oh no! What a mess!", "哎呀！好乱呀！", key: "tidy:mess")
    static let thanks = line("Thank you!", "谢谢你！", key: "wear:thanks")
    static let done = line("All done! Hooray!", "收拾好啦！太棒啦！", key: "tidy:done")
    static func find(_ word: String, _ zh: String) -> Wish.Line { line("Where is the \(word)?", "\(zh)在哪里呀？", key: word) }
    static func place(_ how: String, _ word: String, _ zh: String) -> Wish.Line { line("It's \(how) the \(word)!", "在\(Count.placeChinese(how, zh))！", key: Ladder.place(how)) }
    static func put(_ how: String, _ word: String, _ zh: String) -> Wish.Line { line("Put it \(how) the \(word), please!", "请把它放到\(Count.placeChinese(how, zh))！", key: Ladder.place(how)) }
    static func other(_ word: String, _ zh: String) -> Wish.Line { line("It's \(Voice.article(word))!", "是\(zh)！", key: word) }

    private static func line(_ en: String, _ zh: String, key: String) -> Wish.Line { Wish.Line(en: en, zh: zh, retold: zh, key: key) }
}
