import Foundation

/// 语言阶梯：先听懂东西的名字，再加大小、颜色、形状，最后几个特征一起听。
/// 顺序和用词对照剑桥少儿英语 Pre A1 Starters 的听力和词表（它只有 big/small、long/short 和颜色，形状词是我们加的，所以放在后面）。
/// 每一级都用已经会的词带一个新东西：新的是 big，bird 就得先会。
@MainActor
enum Ladder {
    enum Rung: Int, CaseIterable, Comparable {
        nonisolated static func < (a: Rung, b: Rung) -> Bool { a.rawValue < b.rawValue }
        /// "Find the bird."
        case word
        /// "Who is jumping?" 动作词，和「开口说」的口令记在一起
        case act
        /// "Find the big bird."
        case size
        /// "Find the blue bird." 问的是孩子自己涂的颜色
        case color
        /// "Give the rabbit an apple." 听懂整句才知道把什么给谁
        case give
        /// "Find the heart." 从这里起用魔法宝石
        case shape
        /// "Find the red heart."
        case pair
        /// "Find the big red heart."
        case trio
        /// "Find three balloons." 一组一组的东西，数目不同
        case number
        /// "What is under the table?"
        case place

        /// 内容包里的写法：word、act、size、color、give、shape、pair、trio、number、place。
        nonisolated init?(name: String) {
            guard let rung = Self.allCases.first(where: { "\($0)" == name }) else { return nil }
            self = rung
        }

        var title: String {
            switch self {
            case .word: return "东西的名字"
            case .act: return "动作"
            case .size: return "大小长短"
            case .color: return "颜色"
            case .give: return "听一句话，把吃的给对"
            case .shape: return "形状"
            case .pair: return "颜色和形状一起听"
            case .trio: return "大小、颜色、形状一起听"
            case .number: return "数字"
            case .place: return "在里面、上面、下面"
            }
        }
    }

    /// 一个涂好的东西用了哪些颜色（英文）。main 是用得最多的。
    struct Painted: Equatable {
        let main: String?
        let used: Set<String>
    }

    /// 现在世界里谁手上没事、能来演（元素 id → 怎么走动），有哪些吃的可以给。谁都没空就是空的，这时只问找东西。
    struct Here: Equatable {
        var actors: [String: String] = [:]
        var foods: [String] = []
        /// 涂好的都算，忙着的也在里面：两只鸟都叫 bird，正飞着的那只也能喂。
        var awake: Set<String> = []
        /// 店里的客人各要走几秒到柜台；空的就是不知道，谁来都行。
        var walks: [String: Float] = [:]
        static let nobody = Here()
    }

    static let opposites = ["big": "small", "small": "big", "long": "short", "short": "long"]
    private static let sizeNames = ["big": "大", "small": "小", "long": "长", "short": "短"]
    private static let shapeNames = ["circle": "圆形", "square": "正方形", "triangle": "三角形", "star": "星星", "heart": "爱心"]

    // 掌握度里的名字：和东西的词分开记，orange 可以是橘子也可以是橙色，star 可以是天上的也可以是宝石。
    static func size(_ s: String) -> String { "size:" + s }
    static func color(_ c: String) -> String { "color:" + c }
    static func shape(_ s: String) -> String { "shape:" + s }
    static func number(_ n: Int) -> String { "number:" + (Count.word(n) ?? "\(n)") }
    static func place(_ how: String) -> String { "place:" + how }
    /// 几个特征一起说的，每种说法各记各的："phrase:red heart"。
    static func phrase(_ p: String) -> String { "phrase:" + p }

    // MARK: 哪几级开了

    /// 上一级听懂得差不多了才开下一级。
    static func isOpen(_ rung: Rung, in world: WorldPack, book: LanguageBook) -> Bool {
        guard world.lesson.rungs.contains(rung) else { return false }
        switch rung {
        case .word, .act, .give: return true      // 动作和喂食够不够条件，看世界里有谁、听熟了哪些词（acts、gives）
        case .size: return !keys(.size, in: world).isEmpty
        case .color: return share(keys(.size, in: world), of: .m3, book) >= 0.5
        case .shape: return !world.gems.isEmpty && share(keys(.size, in: world), of: .m3, book) >= 0.5
        case .pair: return !world.gems.isEmpty && share(keys(.shape, in: world), of: .m3, book) >= 0.6
        case .trio: return keys(.pair, in: world).filter(book.didAlone).count >= 3
        // 这个世界不教大小、数字的，不用等它们
        case .number: return !keys(.number, in: world).isEmpty && (!world.lesson.rungs.contains(.size) || share(keys(.size, in: world), of: .m3, book) >= 0.5)
        case .place: return !keys(.place, in: world).isEmpty && (!world.lesson.rungs.contains(.number) || share(keys(.number, in: world), of: .m3, book) >= 0.5)
        }
    }

    /// 这一级在这个世界里要学的东西。
    static func keys(_ rung: Rung, in world: WorldPack) -> [String] {
        switch rung {
        case .word: return world.coreWords
        case .act:
            let ways = world.elements.filter { $0.kind == .actor }.map(\.behavior)
            return Command.shown.filter { c in ways.contains { c.fits($0) } }.map(\.key)
        case .give: return Give.Stage.allCases.map(\.key)
        case .size: return Set(sizePairs(in: world).map(\.size)).sorted().map(size)
        case .color: return Set(world.gems.map(\.color)).sorted().map(color)
        case .shape: return Set(world.gems.map(\.shape)).sorted().map(shape)
        case .pair: return Set(world.gems.map { "\($0.color) \($0.shape)" }).sorted().map(phrase)
        case .trio: return world.gems.map(\.phrase).sorted().map(phrase)
        case .number: return Set(world.countedGroups.map(\.count)).sorted().map(number)
        case .place: return Set(world.placedThings.map(\.how)).sorted().map(place)
        }
    }

    /// 守护者之门该不该出现。规则在 DoorRule。都学会了的，主角没涂完也出现。
    static func isDoorDue(in world: WorldPack, awake: Set<String>, book: LanguageBook) -> Bool {
        if isReadyForChallenge(world, book: book) { return true }
        return world.doorRule.opens == .heroesAwake && !world.heroIDs.isEmpty && world.heroIDs.allSatisfy(awake.contains)
    }

    /// 挑战要考的都学会了没有：名字有七成能独立听懂；门要考宝石的世界，大小、颜色、形状也都练过，三个一起听的也自己答对过一半。
    static func isReadyForChallenge(_ world: WorldPack, book: LanguageBook) -> Bool {
        guard book.shareIndependent(world.coreWords) >= 0.7 else { return false }
        guard world.doorRule.asks == .gems, !world.gems.isEmpty else { return true }
        let trios = keys(.trio, in: world)
        let tested = Set(world.gems.map { size($0.size) }).sorted() + keys(.color, in: world) + keys(.shape, in: world)
        return share(tested, of: .m3, book) >= 0.8 && trios.filter(book.didAlone).count * 2 >= trios.count
    }

    /// 小动物许愿这类短句（"I want an apple!"）能不能说整句。一次只加一个新东西：
    /// 句式还新时，里面的词要先会；句式听熟了，就可以带出新词（"I want a cake!"）。
    /// 这个世界不会拿来问的词（森林里的颜色、蛋糕）没有机会答对，在不同情境里听熟了就算。
    static func canHearSentence(with words: [String], frame: String, in world: WorldPack, book: LanguageBook) -> Bool {
        if knowsFrame(frame, book: book) { return true }
        let asked = Set(Rung.allCases.flatMap { keys($0, in: world) })
        return words.allSatisfy { book.level($0) >= (asked.contains($0) ? .m3 : .m2) }
    }

    /// 这个句式听过几遍了。
    static func knowsFrame(_ frame: String, book: LanguageBook) -> Bool { (book.words[frame]?.heard ?? 0) >= 3 }

    /// 家长页：每一级听懂了几个。
    static func report(_ world: WorldPack, book: LanguageBook) -> [(rung: Rung, done: Int, total: Int)] {
        Rung.allCases.compactMap { rung in
            // 只列这个世界教的
            let all = world.lesson.rungs.contains(rung) || rung == .word ? keys(rung, in: world) : []
            return all.isEmpty ? nil : (rung, all.filter { book.level($0) >= .m3 }.count, all.count)
        }
    }

    private static func share(_ keys: [String], of level: Mastery, _ book: LanguageBook) -> Double {
        keys.isEmpty ? 1 : Double(keys.filter { book.level($0) >= level }.count) / Double(keys.count)
    }

    // MARK: 出题

    /// 下一题，三种轮着来：最高一级里还没自己答对过的、大小颜色这些的复习、名字的复习。轮到的没有可问的就往下换。
    /// 往上走的要单独留位置：隔几天才玩一次的孩子，到期的复习永远排不完，会把新的一级一直挤掉。
    private static func every(in world: WorldPack) -> Int { world.lesson.rungs.contains(.trio) ? 4 : 2 }

    /// 这一题轮到玩的。
    static func isPlayTurn(_ variant: Int, in world: WorldPack) -> Bool {
        let cycle = every(in: world)
        return variant % cycle == cycle - 1 && (world.lesson.rungs.contains(.act) || world.lesson.rungs.contains(.give))
    }

    /// 有动物得空时，隔一题换成玩的：看谁在做动作、给谁喂吃的。「找一找」就不会一直问。
    /// 还要学宝石的世界四题里玩一题，不然要练的太多，门很久都开不了。
    static func next(in world: WorldPack, book: LanguageBook, painted: [String: Painted], here: Here = .nobody, variant: Int) -> Quest.Question? {
        guard here != .nobody else { return find(in: world, book: book, painted: painted, variant: variant) }
        let turn = variant / every(in: world)
        if isPlayTurn(variant, in: world) {
            // 有店的世界隔一次轮到店里：客人来买、帮忙找被风吹跑的，轮着来
            if world.shop != nil, turn % 2 == 0 {
                let buy = { buys(in: world, book: book, painted: painted, here: here) }, seek = { seeks(in: world, book: book, here: here) }
                if let play = turn % 4 == 0 ? buy() ?? seek() : seek() ?? buy() { return play }
            }
            // 喂食要听名字、听吃的，三次里占两次；看动作不练名字，占一次
            let act = { acts(in: world, book: book, here: here) }, give = { gives(in: world, book: book, here: here, turn: turn) }
            if let play = turn % 3 != 2 ? give() ?? act() : act() ?? give() { return play }
        }
        return find(in: world, book: book, painted: painted, variant: isPlayTurn(variant, in: world) ? variant : variant - turn)
    }

    private static func find(in world: WorldPack, book: LanguageBook, painted: [String: Painted], variant: Int) -> Quest.Question? {
        let words = pick(questions(.word, in: world, book: book, painted: painted, variant: variant), book)
        let open = Rung.allCases.filter { ![.word, .act, .give].contains($0) && isOpen($0, in: world, book: book) }
            .map { questions($0, in: world, book: book, painted: painted, variant: variant) }
        let review = pick(open.flatMap { $0 }, book)
        // 她自己涂的颜色先问一次：不然宝石的「红色爱心」先把颜色教完了，就轮不到问她涂的那只。
        // 问过没答对的不再抢先，交给复习，不然颜色老答错的孩子一直等不到宝石题
        let firstColors = open.joined().filter { $0.rung == .color && book.words[$0.word]?.trials.isEmpty ?? true }
        // 数字和方位也一样，先问一次；没答对的交给复习，不挡着宝石和别的
        let steps: [[Quest.Question]] = [firstColors] + open.reversed().map { list in
            list.filter { ![.number, .place].contains($0.rung) || book.words[$0.word]?.trials.isEmpty ?? true }
        }
        let fresh = steps.lazy.compactMap { list in pick(list.filter { !book.didAlone($0.word) }, book) }.first
        let next: Quest.Question?
        switch variant % 3 {
        case 0: next = fresh ?? review ?? words
        // 复习的位置三次里让一次给往上走的
        case 1: next = (variant / 3 % 3 == 0 ? fresh : nil) ?? review ?? words
        default: next = words ?? review
        }
        // 问名字的隔一次换成 "It can fly. What is it?"，题目总数不变
        guard next?.rung == .word, variant % 2 == 0 else { return next }
        return pick(riddles(in: world, book: book), book) ?? next
    }

    /// "It can fly. What is it?" 动作听熟了才问，点到哪只会的都算对。
    static func riddles(in world: WorldPack, book: LanguageBook) -> [Quest.Question] {
        CanPlan.riddles(in: world, commands: Command.all).filter { (book.words[$0.command.key]?.heard ?? 0) >= familiar }.map { c, targets in
            let verb = c.say.lowercased()
            return Quest.Question(word: c.key, prompt: "It can \(verb). What is it?", targets: targets, phrase: verb,
                                  chinese: "它会\(c.zh)。它是谁呀？", cheer: "It can \(verb)!")
        }
    }

    /// 一题里还不会的词越多越先问（"Find the big bird." 答对，big 和 bird 都算练过），题目不多也学得快；
    /// 一样多时先到期最久的，再看最不熟的，再从低的一级开始。今天答对过、还没到复习日子的不再问。
    private static func pick(_ list: [Quest.Question], _ book: LanguageBook) -> Quest.Question? {
        let ranked = list.shuffled().filter { book.isWorthAsking($0.word) }.map { q in
            (q: q, gain: Set([q.word] + q.skills).filter { !$0.hasPrefix(phrase("")) && book.level($0) < .m4 }.count,
             overdue: book.overdue(q.word), level: book.level(q.word).rawValue,
             rest: q.skills.map { book.level($0).rawValue }.reduce(0, +))
        }
        return ranked.min { a, b in
            if a.gain != b.gain { return a.gain > b.gain }
            if a.overdue != b.overdue { return a.overdue > b.overdue }
            if a.level != b.level { return a.level < b.level }
            if a.q.rung != b.q.rung { return a.q.rung.rawValue < b.q.rung.rawValue }
            return a.rest < b.rest
        }?.q
    }

    static func questions(_ rung: Rung, in world: WorldPack, book: LanguageBook, painted: [String: Painted],
                          variant: Int = 0) -> [Quest.Question] {
        func ask(_ phrase: String) -> String { Quest.prompt(for: phrase, variant: variant, from: world.lesson.prompts) }
        /// 只拿会了的名字来带新东西。
        func knows(_ noun: String) -> Bool { book.level(noun) >= .m3 }
        switch rung {
        case .act, .give: return []      // 要看世界里谁有空，见 acts、gives
        case .word:
            return world.coreWords.filter { book.level($0) >= .m2 }.map {
                let said = world.asking($0, variant: variant)
                return Quest.Question(word: $0, prompt: said.prompt, targets: world.elements(for: $0), phrase: said.phrase, chinese: chinese($0, in: world))
            }
        case .size:
            return sizePairs(in: world).filter { knows($0.noun) }.map { s in
                let phrase = "\(s.size) \(s.noun)"
                return Quest.Question(word: size(s.size), prompt: ask(phrase), targets: s.targets, phrase: phrase, skills: [s.noun], rung: .size,
                                      chinese: (sizeNames[s.size] ?? "") + chinese(s.noun, in: world))
            }
        case .color:
            return world.coreWords.filter(knows).flatMap { noun -> [Quest.Question] in
                let same = world.elements(for: noun)
                // 有一组一组的，"the red balloon" 说不清是哪个，不问
                guard !world.elements.contains(where: { same.contains($0.id) && $0.isMany }) else { return [] }
                // 没涂的是白的，所以不问白色
                return Set(same.compactMap { painted[$0]?.main }).subtracting(["white"]).sorted().compactMap { c in
                    let targets = same.filter { painted[$0]?.main == c }
                    let others = same.subtracting(targets)
                    // 要有别的同类可选，而且它们身上一点这种颜色都没有，不然点哪个都说得通
                    guard !others.isEmpty, others.allSatisfy({ painted[$0]?.used.contains(c) != true }) else { return nil }
                    let phrase = "\(c) \(noun)"
                    return Quest.Question(word: color(c), prompt: ask(phrase), targets: targets, phrase: phrase, skills: [noun], rung: .color,
                                          chinese: colorName(c) + "的" + chinese(noun, in: world))
                }
            }
        case .shape:
            return Dictionary(grouping: world.gems, by: \.shape).sorted { $0.key < $1.key }.map { s, gems in
                Quest.Question(word: shape(s), prompt: ask(s), targets: Set(gems.map(\.id)), phrase: s, rung: .shape, chinese: shapeNames[s])
            }
        case .pair:
            return Dictionary(grouping: world.gems) { "\($0.color) \($0.shape)" }.sorted { $0.key < $1.key }.map { phrase, gems in
                Quest.Question(word: Self.phrase(phrase), prompt: ask(phrase), targets: Set(gems.map(\.id)), phrase: phrase,
                               skills: [color(gems[0].color), shape(gems[0].shape)], rung: .pair,
                               chinese: colorName(gems[0].color) + "的" + (shapeNames[gems[0].shape] ?? ""))
            }
        case .trio:
            return world.gems.map { gem in
                Quest.Question(word: phrase(gem.phrase), prompt: ask(gem.phrase), targets: [gem.id], phrase: gem.phrase,
                               skills: [size(gem.size), color(gem.color), shape(gem.shape)], rung: .trio,
                               chinese: (sizeNames[gem.size] ?? "") + "的" + colorName(gem.color) + (shapeNames[gem.shape] ?? ""))
            }
        case .number:
            return world.countedGroups.filter { knows($0.noun) }.map { g in
                let phrase = Count.phrase(g.count, g.noun)
                return Quest.Question(word: number(g.count), prompt: "Find \(phrase).", targets: g.targets, phrase: phrase, skills: [g.noun], rung: .number,
                                      chinese: Count.phraseChinese(g.count, g.noun, name: chinese(g.noun, in: world)), cheer: "\(phrase.capitalizedFirst)!")
            }
        case .place:
            // 旁边那件东西的名字要先听熟；放着的是什么不用会，点对就行
            return world.placedThings.compactMap { p in
                guard let by = p.by.spoken, book.level(by) >= .m2 else { return nil }
                let phrase = "\(p.how) the \(by)"
                return Quest.Question(word: place(p.how), prompt: "What is \(phrase)?", targets: p.targets, phrase: phrase, rung: .place,
                                      chinese: Count.placeChinese(p.how, p.by.chinese) + "有什么？", cheer: "\(phrase.capitalizedFirst)!")
            }
        }
    }

    // MARK: 动作和喂食

    /// 听过几遍的动作才拿来问。平时点小动物，它一边做一边说（AppModel.act），所以不开麦克风也听得熟。
    static let familiar = 3

    /// "Who is jumping?" 一只在做，别的都站着，所以只有一个答案。
    private static func acts(in world: WorldPack, book: LanguageBook, here: Here) -> Quest.Question? {
        guard world.lesson.rungs.contains(.act), here.actors.count >= 2 else { return nil }
        let able = Command.shown.filter { c in (book.words[c.key]?.heard ?? 0) >= familiar && here.actors.values.contains { c.fits($0) } }
        guard let command = soonest(able, by: \.key, book), let doing = command.doing,
              let who = here.actors.filter({ command.fits($0.value) }).keys.sorted().randomElement(),
              let noun = world.element(who)?.word else { return nil }
        return Quest.Question(word: command.key, prompt: "Who is \(doing)?", targets: [who], phrase: doing, rung: .act,
                              chinese: "谁在\(command.during)？", play: .act(command: command.id, who: who), cheer: "The \(noun) is \(doing)!")
    }

    /// 喂食三步，一次只多听一样：它自己说想吃什么 → 给谁 → 给谁、给什么一起听。
    private static func gives(in world: WorldPack, book: LanguageBook, here: Here, turn: Int) -> Quest.Question? {
        guard world.lesson.rungs.contains(.give) else { return nil }
        let foods = here.foods.filter { book.level($0) >= .m2 }
        let nouns = Dictionary(grouping: here.actors.keys.sorted()) { world.element($0)?.word ?? "" }.filter { !$0.key.isEmpty }
        // 盘子里只有一样时，和「找一找」一样只听名字，所以听熟了就能问
        let heard = nouns.keys.filter { book.level($0) >= .m2 }.sorted()
        // 两样一起听时，名字要先会
        let known = heard.filter { book.level($0) >= .m3 }
        var open: [Give.Stage] = []
        if foods.count >= 2, !nouns.isEmpty { open.append(.what) }
        if !foods.isEmpty, !heard.isEmpty, nouns.count >= 2 { open.append(.who) }
        if open.count == 2, open.allSatisfy({ book.didAlone($0.key) }) { open = [.both, .who] }
        // 新开的一步先来，问过以后轮着来：老是答错的那步不会占着位置
        guard let stage = open.first(where: { book.words[$0.key]?.trials.isEmpty ?? true }) ?? (open.isEmpty ? nil : open[turn / 2 % open.count]),
              let food = soonest(foods, by: \.self, book),
              let noun = stage == .what ? nouns.keys.sorted().randomElement() : soonest(stage == .both && !known.isEmpty ? known : heard, by: \.self, book),
              let free = nouns[noun], let who = free.first else { return nil }
        let ids = Set(free).union(here.awake.filter { world.element($0)?.word == noun }).sorted()
        let others = stage == .who ? [] : Array(foods.filter { $0 != food }.shuffled().prefix(2))
        let give = Give(stage: stage, food: food, who: stage == .what ? [who] : ids, tray: ([food] + others).shuffled())
        let thing = Voice.article(food), zh = Food.find(food)?.zh ?? food
        let name = chinese(noun, in: world)
        switch stage {
        case .what:
            return Quest.Question(word: stage.key, prompt: "I want \(thing), please!", targets: give.answers, phrase: food, skills: [food], rung: .give,
                                  chinese: "我想吃\(zh)！", play: .give(give), cheer: "\(thing.capitalizedFirst)!")
        case .who, .both:
            return Quest.Question(word: stage.key, prompt: "Give the \(noun) \(thing).", targets: give.answers,
                                  phrase: stage == .who ? "the \(noun)" : "\(thing) for the \(noun)", skills: stage == .who ? [noun] : [food, noun], rung: .give,
                                  chinese: "把\(zh)给\(name)。", play: .give(give), cheer: "\(thing.capitalizedFirst) for the \(noun)!")
        }
    }

    // MARK: 店里的（Wear/）

    /// 谁来买：近的几只里随便挑，不让她干等着。
    private static func customer(of shop: Shop, _ here: Here) -> String? {
        let all = shop.guests.filter { here.actors[$0] != nil }
        guard !here.walks.isEmpty else { return all.randomElement() }
        return Nearby.order(here.walks.filter { all.contains($0.key) }).first
    }

    /// "Two blue socks, please!" 名字听熟了才来买；至少两种衣服，才要听是哪一种。颜色说的是她自己涂的。
    private static func buys(in world: WorldPack, book: LanguageBook, painted: [String: Painted], here: Here) -> Quest.Question? {
        let goods = world.garments.filter { book.level($0.word ?? "") >= .m2 }
        guard let shop = world.shop, Set(goods.compactMap(\.word)).count >= 2, let who = customer(of: shop, here),
              let thing = soonest(goods, by: { $0.word ?? "" }, book), let word = thing.word else { return nil }
        let color = painted[thing.id]?.main.flatMap { $0 == "white" ? nil : $0 }
        let same = world.garments.filter { $0.word == word }, order = Wear.order(thing, color: color)
        // 同一种有好几件时，说了颜色、数目就只有一样的算对
        let targets = same.filter { $0.count == thing.count && (color == nil || painted[$0.id]?.main == color) }.map(\.id)
        return Quest.Question(word: word, prompt: order.en, targets: Set(targets), phrase: order.thing.hasPrefix("a ") ? String(order.thing.dropFirst(2)) : order.thing,
                              skills: color.map { targets.count < same.count ? [Self.color($0)] : [] } ?? [], chinese: order.zh,
                              play: .buy(who: who), cheer: order.thing.capitalizedFirst + "!")
    }

    /// "Where is my hat?" 涂好了的才会被风吹跑，不然她找不出来。
    private static func seeks(in world: WorldPack, book: LanguageBook, here: Here) -> Quest.Question? {
        let light = world.elements.filter { $0.lost?.isEmpty == false && here.awake.contains($0.id) && book.level($0.word ?? "") >= .m2 }
        guard let shop = world.shop, let who = shop.guests.filter({ here.actors[$0] != nil }).randomElement(),
              let thing = soonest(light, by: { $0.word ?? "" }, book), let word = thing.word, let spot = thing.lost?.randomElement(),
              let by = world.element(spot.by), let near = by.spoken else { return nil }
        let isMany = thing.isMany || Count.isPair(word), name = isMany ? Count.plural(word) : word
        return Quest.Question(word: word, prompt: "Where \(isMany ? "are" : "is") my \(name)?", targets: [thing.id], phrase: name, chinese: "我的\(thing.chinese)在哪里？",
                              play: .seek(Seek(id: thing.id, who: who, spot: spot)), cheer: "\(isMany ? "They're" : "It's") \(spot.how) the \(near)!")
    }

    /// 玩的题不等复习日子：今天问得最少的先来，再是还不会的，再看到期多久、熟不熟。喂食、看动作的时候，名字和吃的也跟着复习了。
    private static func soonest<T>(_ list: [T], by key: (T) -> String, _ book: LanguageBook) -> T? {
        let day = book.today()
        return list.shuffled().map { one -> (one: T, asked: Int, overdue: Int, level: Int) in
            let k = key(one)
            return (one, book.words[k]?.trials.filter { $0.day == day }.count ?? 0, book.overdue(k), book.level(k).rawValue)
        }.min { a, b in
            if a.asked != b.asked { return a.asked < b.asked }
            if (a.level < Mastery.m4.rawValue) != (b.level < Mastery.m4.rawValue) { return a.level < b.level }
            if a.overdue != b.overdue { return a.overdue > b.overdue }
            return a.level < b.level
        }?.one
    }

    /// 同一种东西里一大一小（一长一短）的，才能拿来问大小。
    private static func sizePairs(in world: WorldPack) -> [(noun: String, size: String, targets: Set<String>)] {
        world.coreWords.flatMap { noun -> [(noun: String, size: String, targets: Set<String>)] in
            let same = world.elements.filter { $0.isA(noun) }
            let sizes = Set(same.compactMap(\.size))
            return sizes.sorted().compactMap { s in
                guard let other = opposites[s], sizes.contains(other) else { return nil }
                return (noun, s, Set(same.filter { $0.size == s }.map(\.id)))
            }
        }
    }

    private static func chinese(_ noun: String, in world: WorldPack) -> String {
        world.elements.first { $0.word == noun }?.chinese ?? ""
    }

    private static func colorName(_ en: String) -> String {
        PaintColor.all.last { $0.en == en }?.spokenName ?? ""
    }

    // MARK: 怎么说一个东西

    /// 平时念到一个东西时带不带大小、颜色，孩子先在玩里听熟，再拿来问。
    /// 名字还不熟时不带大小；大小没学会时一次只加一个，不和颜色挤在一起。waking：刚涂好，一定说她涂的颜色。
    static func naming(_ element: WorldPack.Element, color hex: String?, waking: Bool, book: LanguageBook) -> (size: String?, color: String?) {
        guard let s = element.size, element.also == nil, let word = element.word, book.level(word) >= .m2 else { return (nil, hex) }
        if book.level(size(s)) >= .m4 { return (s, hex) }
        return waking ? (nil, hex) : (s, nil)
    }

    /// 一组东西、放在别的东西旁边的东西，平时怎么念。普通的单个东西是 nil，照 naming 念。
    /// 名字熟了才带上数目或方位，一次只带一样，听得少的先来；刚涂好时说她涂的颜色。
    static func spotted(_ element: WorldPack.Element, color hex: String?, waking: Bool, in world: WorldPack, book: LanguageBook) -> Spotted? {
        guard let word = element.word, element.count != nil || element.spot != nil else { return nil }
        let many = element.isMany, name = element.chinese
        /// "Red balloons!"
        func plain(_ color: String?) -> Spotted {
            Spotted(en: [color, Count.plural(word)].compactMap { $0 }.joined(separator: " ").capitalizedFirst + "!",
                    zh: Voice.describeChinese(name: name, color: hex), heard: color.map { [Self.color($0)] } ?? [])
        }
        if !waking, book.level(word) >= .m2 {
            var lines: [Spotted] = []
            if let n = element.count, world.lesson.rungs.contains(.number) {
                lines.append(Spotted(en: Count.phrase(n, word).capitalizedFirst + "!", zh: Count.phraseChinese(n, word, name: name), heard: [number(n)], fresh: number(n)))
            }
            if let spot = element.spot, world.lesson.rungs.contains(.place), let by = world.element(spot.by), let thing = by.spoken, book.level(thing) >= .m1 {
                lines.append(Spotted(en: "The \(many ? Count.plural(word) + " are" : word + " is") \(spot.how) the \(thing)!",
                                     zh: name + "在" + Count.placeChinese(spot.how, by.chinese), heard: [place(spot.how), thing], fresh: place(spot.how)))
            }
            // 大小和她涂的颜色照样轮得到
            if !many {
                let said = naming(element, color: hex, waking: false, book: book)
                let heard = [said.size.map(size), Voice.english(said.color).map { Self.color($0) }].compactMap { $0 }
                if !heard.isEmpty, !lines.isEmpty {
                    lines.append(Spotted(en: Voice.describe(word: word, color: said.color, size: said.size),
                                         zh: Voice.describeChinese(name: name, color: said.color, size: said.size), heard: heard))
                }
            } else if let en = Voice.english(hex), !lines.isEmpty {
                lines.append(plain(en))
            }
            func times(_ line: Spotted) -> Int { book.words[line.heard[0]]?.heard ?? 0 }
            if let line = lines.min(by: { times($0) < times($1) }) { return line }
        }
        return many ? plain(Voice.english(hex)) : nil
    }

    /// 答题时点了别的东西，说出它是什么；问的是大小就说大小，问的是颜色就说颜色。
    static func tapped(_ element: WorldPack.Element, for question: Quest.Question?, painted: Painted?) -> String? {
        guard let word = element.word else { return element.spoken }
        if element.isMany || question?.rung == .number, let n = element.count { return Count.phrase(n, word) }
        if question?.rung == .size, element.also == nil, let s = element.size { return "\(s) \(word)" }
        if question?.rung == .color || question?.isBuying == true, let c = painted?.main { return "\(c) \(word)" }
        return word
    }
}

extension Ladder.Rung: Decodable {
    nonisolated init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer(), name = try c.decode(String.self)
        guard let rung = Self(name: name) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "语言阶梯没有这一级：\(name)") }
        self = rung
    }
}

/// 小任务的节奏：每玩 10 分钟最多 3 题。按时间算，不按打开 App 的次数算，App 一直留在后台也会恢复。
struct TaskPace {
    static let limit = 3
    static let window: TimeInterval = 600
    private var asked: [Date] = []

    func allows(_ now: Date) -> Bool {
        asked.filter { abs(now.timeIntervalSince($0)) < Self.window }.count < Self.limit
    }

    mutating func ask(_ now: Date) {
        asked = asked.filter { abs(now.timeIntervalSince($0)) < Self.window } + [now]
    }
}
