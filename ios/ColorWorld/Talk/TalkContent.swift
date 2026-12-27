import Foundation

/// 「开口说」和「教小熊」说什么：英文、中文、可能被听成什么。在 Resources/talk.json 里，加一个口令只改那里，不改代码。
struct TalkContent: Decodable {
    struct Line: Decodable {
        let en: String
        let zh: String
        /// 主播转述小熊的话，见 Voice.hostSpeaksChinese。
        var told: String?

        /// 把 {say}、{phrase} 这些换成真的词。
        func filled(_ words: [String: String]) -> (en: String, zh: String, told: String?) {
            func fill(_ s: String) -> String { words.reduce(s) { $0.replacingOccurrences(of: "{\($1.key)}", with: $1.value) } }
            return (fill(en), fill(zh), told.map(fill))
        }
    }

    struct Bear: Decodable {
        let help, ask, oh, hmm, thanks, remember: Line
    }

    let ask: Line
    /// 请她叫一只动物的名字。
    let call: Line
    /// 二选一；选好以后。
    let choose, chosen: Line
    /// 小熊拿着包裹；打开以后；叫来的那只说的。
    let guess, guessed, here: Line
    let commands: [Command]
    let bear: Bear
    /// 每种颜色可能被听成什么。
    let colors: [String: [String]]

    static let bundled: TalkContent? = {
        guard let url = Bundle.main.url(forResource: "talk", withExtension: "json") else { return nil }
        do { return try load(Data(contentsOf: url)) } catch {
            print("开口说的内容读不出来：\(error)")
            return nil
        }
    }()

    static func load(_ data: Data) throws -> TalkContent { try JSONDecoder().decode(TalkContent.self, from: data) }
}

/// 一个口令：孩子说 "Jump!"，小动物就跳。
struct Command: Decodable, Equatable {
    /// 会做的动作，怎么动在 TalkMoves.swift。
    enum Move: String, Decodable { case hop, jump, run, walk, fly, swim, sleep, dance, spin, sit, go, come }

    let id: String
    let say: String
    let zh: String
    let move: Move
    /// 哪些动物会（内容包里的 behavior），小人是 kid。没写就是都会。
    let behaviors: [String]?
    /// 幼儿发音不准，系统常听成别的词，听到这些都算。
    let hears: [String]
    /// go：走到世界里的哪个东西那儿（元素 id）。
    var to: String?
    /// 正在做的说法："jumping"。有的，小动物会一边做一边说。
    var doing: String?
    /// 「正在做」的中文；没写就用 zh。
    var doingZh: String?
    /// 站在原地做、一眼看得出来的，可以问 "Who is jumping?"。跑、飞、游平时也在做，分不清，不问。
    var isShown: Bool?

    enum CodingKeys: String, CodingKey { case id, say, zh, move, behaviors = "for", hears, to, doing, doingZh, isShown = "shown" }

    var during: String { doingZh ?? zh }

    /// 一边做一边说：先只说动作，听熟了才说整句。
    @MainActor
    func telling(heard: Int) -> Wish.Line {
        Wish.Line(en: heard < Ladder.familiar || doing == nil ? say + "!" : "I'm \(doing ?? "")!", zh: "我在\(during)！", retold: "{}在\(during)！", key: key)
    }

    static var all: [Command] { TalkContent.bundled?.commands ?? [] }
    /// 可以拿来问的动作。
    static var shown: [Command] { (TalkContent.bundled?.commands ?? []).filter { $0.isShown == true && $0.doing != nil } }

    func fits(_ behavior: String?) -> Bool { behaviors?.contains(behavior ?? "walk") ?? true }
    /// 叫名字时，说的就是这个词。
    var word: String?
    /// 掌握度里的名字，和东西的词分开记；叫名字的就记在名字上。
    var key: String { word ?? "say:" + id }
}
