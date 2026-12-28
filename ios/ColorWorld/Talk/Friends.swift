import Foundation

/// 每个角色聊天时要知道的「我是谁」，还有能叫小动物走去哪。写在 Resources/friend.json，按英文词查，代码里不写死哪个世界。
/// 会什么、不会什么先看内容包（can、cannot），内容包没写的才看这里。
struct Friends: Decodable {
    struct Food: Codable, Equatable {
        let en: String
        let zh: String
    }

    struct Card: Decodable {
        var name: String?
        var likes: Food?
        /// 一句要守住的话，例如「你是镇上的妈妈，不是她的妈妈」。
        var note: String?
        var cannot: [String]?
    }

    let cards: [String: Card]
    /// 世界 id → 「走到树那儿」这样的口令。
    let goals: [String: [Command]]

    static let bundled: Friends? = {
        guard let url = Bundle.main.url(forResource: "friend", withExtension: "json") else { return nil }
        do { return try JSONDecoder().decode(Friends.self, from: Data(contentsOf: url)) } catch {
            print("角色的卡片读不出来：\(error)")
            return nil
        }
    }()

    func goals(in world: String) -> [Command] { goals[world] ?? [] }

    /// 聊天时能边说边做的动作，名字和中转 src/who.mjs 里的 ACTS 一样。走去哪另算（goals）。
    static let acts = ["jump", "run", "walk", "fly", "swim", "dance", "spin", "sleep"]

    /// 它真的会、画面里也演得出来的。
    /// 卡片上写了不会的也不算：小蛇在地上走来走去，可它没有脚，不说自己会跑。
    static func able(_ element: WorldPack.Element, card: Card? = nil, commands: [Command]) -> [String] {
        let cannot = element.cannot ?? card?.cannot ?? []
        return commands.filter { c -> Bool in
            guard acts.contains(c.id) else { return false }
            if element.can?.contains(c.id) == true { return true }
            return c.fits(element.behavior) && !cannot.contains(c.id)
        }.map(\.id)
    }

    func unable(_ element: WorldPack.Element, able: [String]) -> [String] {
        (element.cannot ?? element.word.flatMap { cards[$0]?.cannot } ?? []).filter { Self.acts.contains($0) && !able.contains($0) }
    }
}
