import Foundation

/// 给小动物穿衣服：穿在哪、换的时候脱哪件、怎么说。和界面、模型无关，可以单独测试。
/// 哪些东西能穿写在内容包元素的 wear 里，商店在哪、谁来买写在内容包的 shop 里，约定见 docs/WEAR.md。
enum Wear {
    /// 穿在哪。
    enum Slot: String, Codable, CaseIterable {
        case top, bottom, whole, head, socks, shoes

        /// 穿上它要先脱掉哪些。
        var clears: Set<Slot> {
            switch self {
            case .whole: return [.top, .bottom]
            case .top, .bottom: return [.whole]
            case .head, .socks, .shoes: return []
            }
        }
    }

    /// 身上现在穿着什么。存档用，往后加字段一律可选。
    struct Outfit: Codable, Equatable {
        struct Piece: Codable, Equatable {
            /// 哪一件（元素 id）。
            let id: String
            /// 穿的是她画过的哪一版。
            var print: String?
        }

        private(set) var pieces: [String: Piece] = [:]

        func piece(_ slot: Slot) -> Piece? { pieces[slot.rawValue] }
        func isWearing(_ id: String) -> Bool { pieces.values.contains { $0.id == id } }

        mutating func put(_ piece: Piece, on slot: Slot) {
            for other in slot.clears { pieces[other.rawValue] = nil }
            pieces[slot.rawValue] = piece
        }

        mutating func takeOff(_ id: String) { pieces = pieces.filter { $0.value.id != id } }
    }

    // MARK: 怎么说

    static let frame = "wear:wearing", jump = "wear:jump"
    static let question = Wish.Line(en: "What are you wearing?", zh: "你穿着什么呀？", retold: "你穿着什么呀？", key: "wear:what")

    /// "a red t-shirt"、"blue socks"、"red pants"。
    @MainActor
    static func phrase(_ word: String, color: String?, isMany: Bool) -> String {
        let said = [color, isMany ? Count.plural(word) : word].compactMap { $0 }.joined(separator: " ")
        return isMany ? said : Voice.article(said)
    }

    /// "I'm wearing a red t-shirt!" hex 是她涂得最多的颜色。
    @MainActor
    static func wearing(_ element: WorldPack.Element, color hex: String?) -> Wish.Line {
        let word = element.word ?? element.id, name = Voice.describeChinese(name: element.chinese, color: hex)
        return Wish.Line(en: "I'm wearing \(phrase(word, color: Voice.english(hex), isMany: element.isMany))!", zh: "我穿着\(name)！", retold: "{}穿着\(name)！", key: frame)
    }

    /// 鞋穿好了先问自己，再跳给她看。
    static let canJump = Wish.Line(en: "Can I jump?", zh: "我能跳吗？", retold: "{}能跳吗？", key: jump)
    static let yesJump = Wish.Line(en: "Yes, I can!", zh: "能，我会跳！", retold: "能，{}会跳！", key: jump)

    /// 客人要买什么："A red t-shirt, please!"、"Two blue socks, please!"
    @MainActor
    static func order(_ element: WorldPack.Element, color: String?) -> (en: String, zh: String, thing: String) {
        let word = element.word ?? element.id
        let tone = color.flatMap { c in PaintColor.all.last { $0.en == c }?.spokenName }
        let name = (tone.map { $0 + "的" } ?? "") + element.chinese
        let bare = phrase(word, color: color, isMany: element.isMany)
        guard element.isMany, let n = element.count, let many = Count.word(n) else { return (bare.capitalizedFirst + ", please!", "我想要\(name)！", bare) }
        return ("\(many) \(bare)".capitalizedFirst + ", please!", "我想要\(Count.phraseChinese(n, word, name: name))！", "\(many) \(bare)")
    }

    /// 聊天时要知道谁穿着什么。没涂颜色、说不出颜色的，color 是空的。
    struct Worn: Codable, Equatable {
        let en: String
        let zh: String
        let color: String
    }
}

/// 商店：客人站在哪点东西，小动物在哪试衣服，谁会来买。写在内容包里，没有就没有这些玩法。
struct Shop: Decodable, Equatable {
    let counter: [Float]
    let fit: [Float]
    let guests: [String]
}

/// 被风吹跑以后落在哪："It's under the umbrella!"
struct LostSpot: Decodable, Equatable {
    /// in、on、under。
    let how: String
    /// 旁边那件东西的 id。
    let by: String
    /// 落下来以后底面的中心，[x, y, z]。
    let at: [Float]
}

extension WorldPack {
    /// 能穿的东西。
    var garments: [Element] { elements.filter { $0.wear != nil && $0.word != nil } }

    /// 这只动物穿这一件的模型。没做的是 nil，这件就不请它试。
    func wearFile(_ id: String, by who: String) -> URL? {
        let file = url("wear/\(who)/\(id).usdz")
        return FileManager.default.fileExists(atPath: file.path) ? file : nil
    }
}
