import Foundation

/// 点了东西、挑了颜色、涂好了，该念什么。规则全用 iPad 那几份（Ladder、Voice、WordRecord），这里只把它们串起来，
/// 做法照着 AppModel 的 name 和 say(color:)。出声在安卓那边。
@MainActor
final class Teacher {
    struct Said: Encodable, Equatable {
        let en: String?
        var zh: String?
        /// 中文等 4 秒，她没有别的动作再说。
        var isLater = false
    }

    let book: LanguageBook
    /// 哪些世界开了、哪些门走完了。
    let progress: ProgressStore
    let wishes: WishBook
    /// 每天的惊喜。
    let gifts: GiftBook
    /// 种过的菜。
    let crops: CropBook
    /// 开口和教小熊的记录。
    let talk: TalkStore
    /// 衣柜存在哪（worlds/_wardrobe）。
    let closets: URL?
    /// 随便画的存在哪（worlds/_drawn）。不存的时候写在临时文件夹里。
    let drawings: URL
    /// 各个世界里她涂好的："世界/元素" 和用得最多的颜色（没有就是空的）。Kotlin 打开世界时告诉它，放电影要用。
    var painted: [String: String] = [:]
    private let root: URL
    private var packs: [String: WorldPack] = [:]
    /// 家长定的：什么时候说中文；朗读关没关（关了就不记「听过」）。
    var help = ChineseHelp.needed
    var isSilent: Bool { get { book.isMuted } set { book.isMuted = newValue } }

    /// content 是内容文件夹，book 是学习记录存在哪；不写就不存。
    init(content: URL, book: URL?) {
        root = content
        // 早先的安卓版九个世界全开着。已经玩过的，开过的一个也不收回
        let file = book?.deletingLastPathComponent().appendingPathComponent("progress.json")
        let isOld = book.map { FileManager.default.fileExists(atPath: $0.path) } ?? false && !(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? true)
        self.book = LanguageBook(file: book)
        progress = ProgressStore(file: file, first: nil)
        let works = book?.deletingLastPathComponent().appendingPathComponent("worlds", isDirectory: true)
        wishes = WishBook(works: works)
        gifts = GiftBook(works: works)
        crops = CropBook(works: works)
        drawings = (works ?? FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)).appendingPathComponent("_drawn", isDirectory: true)
        closets = works?.appendingPathComponent("_wardrobe", isDirectory: true)
        talk = TalkStore(file: book?.deletingLastPathComponent().appendingPathComponent("talk.json"))
        let order = all().map(\.id)
        for id in isOld ? order : Array(order.prefix(1)) { progress.unlock(id) }
    }

    /// 模型在安装包里、不在这个文件夹，所以只读说明，不查文件齐不齐。
    func pack(_ id: String) -> WorldPack? {
        if let known = packs[id] { return known }
        let folder = root.appendingPathComponent("worlds/\(id)", isDirectory: true)
        let decoder = JSONDecoder()
        decoder.userInfo[.packFolder] = folder      // 小故事的剧本要从这个文件夹里读
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("world.json")), let pack = try? decoder.decode(WorldPack.self, from: data) else { return nil }
        packs[id] = pack
        return pack
    }

    /// 能去的世界，按等级排。
    func all() -> [WorldPack] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("worlds").path)) ?? []
        return names.compactMap(pack).filter { !$0.isDraft }.sorted { $0.level < $1.level }
    }

    /// 走完这个世界的门以后去哪；没有就留在这里。
    func next(after world: String) -> WorldPack? { WorldOrder.next(after: world, in: all().map(\.id), progress: progress.progress).flatMap(pack) }

    /// 念出一个东西的名字。waking：刚涂好，带上她涂的颜色 color。
    func name(_ id: String, in world: String, color: String?, waking: Bool, again: Bool) -> Said? {
        guard let pack = pack(world), let element = pack.element(id), let word = element.spoken else { return nil }
        let context = waking ? "wake" : "tap"
        if let line = Ladder.spotted(element, color: color, waking: waking, in: pack, book: book) {
            let said = say(line.en, line.zh, word: line.fresh ?? word, again: again, waits: !waking)
            for one in line.heard { book.heard(one, in: context) }
            if element.word != nil { book.heard(word, in: context) }
            return said
        }
        let how = Ladder.naming(element, color: color, waking: waking, book: book)
        let said = say(Voice.describe(word: word, color: how.color, size: how.size),
                       Voice.describeChinese(name: element.chinese, color: how.color, size: how.size), word: word, again: again, waits: !waking)
        if let size = how.size { book.heard(Ladder.size(size), in: context) }
        if let en = Voice.english(how.color) { book.heard(Ladder.color(en), in: context) }
        book.heard(word, in: context)
        return said
    }

    func name(color hex: String, again: Bool) -> Said? {
        guard let c = PaintColor.find(hex) else { return nil }
        guard let en = c.en else { return Said(en: nil, zh: c.spokenName) }
        let said = say(en, c.spokenName, word: Ladder.color(en), again: again, waits: false)
        book.heard(Ladder.color(en), in: "paint")
        return said
    }

    /// 打开画板：这个词又遇到一次，只记，不念。
    func opened(_ id: String, in world: String) {
        if let word = pack(world)?.element(id)?.word { book.heard(word, in: "paint") }
    }

    func say(_ en: String, _ zh: String, word: String, again: Bool, waits: Bool) -> Said {
        switch WordRecord.chinese(for: book.words[word], help: help, again: again) {
        case .silent: return Said(en: en)
        case .now:
            book.introduced(word)
            return Said(en: en, zh: zh)
        case .later: return waits ? Said(en: en, zh: zh, isLater: true) : Said(en: en)
        }
    }

    /// 上面几个可能念到的每一句，打包时只带这些录音。一行一句，格式和录音编号用的一样（见 RecordedSpeech.number）。
    func everyLine() -> [String] {
        let colors = ColorBox.all.flatMap(\.colors), taught = colors.filter { $0.en != nil }
        var en = Set(colors.compactMap(\.en)), zh = Set(colors.map(\.spokenName))
        zh.insert("让眼睛休息一下吧") // 休息提醒
        zh.insert(Buddy.again)
        for pack in all() {
            en.insert(pack.en + "!")
            en.insert("A new world! \(pack.en)!")
            zh.insert("新的世界，\(pack.name)！")
            zh.insert(pack.name)
            for one in pack.elements {
                guard let word = one.spoken else { continue }
                for hex in [nil] + taught.map({ Optional($0.hex) }) {
                    for size in Set([nil, one.size]) {
                        en.insert(Voice.describe(word: word, color: hex, size: size))
                        zh.insert(Voice.describeChinese(name: one.chinese, color: hex, size: size))
                    }
                    if one.isMany { en.insert([Voice.english(hex), Count.plural(word)].compactMap { $0 }.joined(separator: " ").capitalizedFirst + "!") }
                }
                if let n = one.count {
                    en.insert(Count.phrase(n, word).capitalizedFirst + "!")
                    zh.insert(Count.phraseChinese(n, word, name: one.chinese))
                }
                if let spot = one.spot, let by = pack.element(spot.by), let thing = by.spoken {
                    en.insert("The \(one.isMany ? Count.plural(word) + " are" : word + " is") \(spot.how) the \(thing)!")
                    zh.insert(one.chinese + "在" + Count.placeChinese(spot.how, by.chinese))
                }
            }
        }
        var slow = Set<String>()
        for pack in all() {
            let more = Play.everyLine(pack)
            en.formUnion(more.en)
            slow.formUnion(more.slow)
            zh.formUnion(more.zh)
            let chats = PaintTalk.everyLine(pack)
            en.formUnion(chats.en)
            zh.formUnion(chats.zh)
        }
        let isle = Isle.everyLine(all())
        en.formUnion(isle.en)
        zh.formUnion(isle.zh)
        return en.sorted().map { "en-US|normal|" + $0 } + slow.sorted().map { "en-US|slow|" + $0 } + zh.sorted().map { "zh-CN|normal|" + $0 }
    }
}
