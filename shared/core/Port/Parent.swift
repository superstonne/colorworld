import Foundation

/// 安卓家长中心要的数字和设置。算法照着 iPad 的 ParentView，全从存档里的真实记录算，不编数据。
extension Teacher {
    /// 「我的创作」里一件不在世界上的画：kind 是 food、surprise、keepsake（在 _wishes/<世界>/<id>）、gift（在 _days/gifts/<id>）或者 crop（在 _garden/<世界>/<id>）。
    /// word 是照着涂的那张线稿，form 是蛋里出来的小家伙，who 是旧样子的主人；name 是点它时念的。
    struct Work: Encodable { let kind: String, id: String, name: String, word: String?, form: String?, who: String? }

    /// 一个世界里许愿画的、换颜色前的旧样子、每天的惊喜，新的在前。
    func works(in pack: WorldPack) -> [Work] {
        let content = DayContent.bundled
        return wishes.all(in: pack.id).filter { $0.granted != nil && $0.kind != .color }.map {
            Work(kind: $0.kind.rawValue, id: $0.id, name: $0.word ?? ($0.kind == .keepsake ? pack.element($0.who)?.spoken : nil) ?? "surprise", word: $0.word, form: nil, who: $0.who)
        } + gifts.gallery(in: pack.id).map {
            Work(kind: "gift", id: $0.id, name: content?.shape($0.form)?.word ?? "surprise", word: $0.shape, form: $0.form == $0.shape ? nil : $0.form, who: nil)
        } + crops.planted(in: pack.id).map {
            Work(kind: "crop", id: $0.id, name: $0.word, word: $0.word, form: nil, who: nil)
        } + DrawStore(root: drawings).gallery(in: pack.id).map {
            Work(kind: "drawn", id: $0.id, name: "drawing", word: nil, form: nil, who: nil)
        }
    }
    struct Report: Encodable {
        struct Row: Encodable { let title: String, value: String }
        /// 一段：标题、几行、下面的小字。
        struct Part: Encodable { let title: String, rows: [Row], note: String? }
        /// 点开才看的一页：每条有英文、中文、右边的字、下面的小字。
        struct Page: Encodable {
            struct Item: Encodable { let en: String, zh: String, right: String, detail: String? }
            struct Group: Encodable { let title: String, items: [Item] }
            let title: String, value: String, note: String, groups: [Group]
        }
        let parts: [Part], pages: [Page]
        /// 「开口说英语」那一段的数。
        let talk: [Row]
    }

    /// awake 是涂好、活过来了几样；画存在安卓那边，由它来数。
    func report(awake: Int) -> Report {
        let packs = all()
        let groups = WordBank.groups(packs, foods: Food.all, daily: nil, commands: Command.all)
        let words = groups.flatMap(\.words), names = Dictionary(words.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        let today = book.today()
        func count(_ least: Mastery) -> Int { words.filter { book.level($0.key) >= least }.count }
        func misses(_ key: String) -> Int { book.words[key]?.trials.filter { !$0.correct }.count ?? 0 }
        let fresh = words.filter { (book.words[$0.key]?.firstDay).map { today - $0 < 7 } ?? false }.count
        // 听过但还没独立理解、最近错得多的
        let next = words.filter { (.m1 ..< .m4).contains(book.level($0.key)) }.sorted { misses($0.key) > misses($1.key) }.prefix(4)

        var grown = [Report.Row(title: "已经唤醒的东西", value: "\(awake) 个"),
                     Report.Row(title: "已解锁的世界", value: "\(progress.progress.unlocked.count) / \(packs.count)"),
                     Report.Row(title: "听过的英语词", value: "\(count(.m1)) / \(words.count) 个"),
                     Report.Row(title: "独立理解的词", value: "\(count(.m4)) 个"),
                     Report.Row(title: "稳定理解的词", value: "\(count(.m5)) 个"),
                     Report.Row(title: "这周新认识的词", value: "\(fresh) 个")]
        if !next.isEmpty { grown.append(Report.Row(title: "接下来多练", value: next.map(\.en).joined(separator: "、"))) }
        var parts = [Report.Part(title: "成长报告", rows: grown, note: nil)]
        for pack in packs where progress.isUnlocked(pack.id) {
            let steps = Ladder.report(pack, book: book)
            if steps.isEmpty { continue }
            parts.append(Report.Part(title: "\(pack.name)：听力走到哪了", rows: steps.map { Report.Row(title: $0.rung.title, value: "\($0.done) / \($0.total)") }, note: nil))
        }

        let week = Week(words: book.words, said: [:], known: Set(words.map(\.key)), today: today)
        func page(_ title: String, _ items: [Week.Item], _ note: String) -> Report.Page {
            let list = items.map { one in
                Report.Page.Item(en: names[one.key]?.en ?? one.key, zh: names[one.key]?.zh ?? "", right: Self.date(one.day), detail: one.detail)
            }
            return Report.Page(title: title, value: "\(items.count) 个", note: note, groups: list.isEmpty ? [] : [.init(title: "", items: list)])
        }
        let each = groups.map { group in
            Report.Page.Group(title: group.title, items: group.words.map { word in
                Report.Page.Item(en: word.en, zh: word.zh, right: book.level(word.key).title, detail: trials(word.key))
            })
        }
        return Report(parts: parts, pages: [
            page("这周新听懂的", week.understood, "没有提示、第一下就点对，而且不是第一次听到的那天。"),
            page("隔了一周还记得", week.remembered, "两次小任务隔了 7 天以上，再碰到时不给提示就点对的词。"),
            Report.Page(title: "每个词的情况", value: "", note: "「独立理解」是没有提示、第一下就点对，而且不是第一次听到的那天；「稳定理解」是在两个不同的日子都做到。", groups: each),
        ], talk: spoken())
    }

    /// 最近几次怎么答的。
    private func trials(_ key: String) -> String? {
        guard let record = book.words[key] else { return nil }
        if record.trials.isEmpty { return "听过 \(record.heard) 次" }
        return record.trials.suffix(6).map { t in
            t.correct ? (t.hinted ? "提示后对" : "对") : t.picked.map { "点了 \($0)" } ?? "没点对"
        }.joined(separator: " · ")
    }

    private static func date(_ day: Int) -> String {
        let date = Calendar.current.dateComponents([.month, .day], from: LanguageBook.date(of: day))
        return "\(date.month ?? 1)月\(date.day ?? 1)日"
    }

    private func spoken() -> [Report.Row] {
        let record = talk.record, said = Command.all.filter { record.spoken[$0.id, default: 0] > 0 }.map(\.say)
        return [Report.Row(title: "对小动物开口说过", value: "\(record.spoken.values.reduce(0, +)) 次")]
            + (said.isEmpty ? [] : [Report.Row(title: "说过的口令", value: said.joined(separator: "、"))])
            + [Report.Row(title: "教会小熊的颜色", value: "\(record.lessons.values.filter { $0 >= BearLesson.learned }.count) 种")]
    }

    func unlockAll() { for pack in all() { progress.unlock(pack.id) } }

    /// 清空学习记录和进度，留第一个世界。画由安卓那边删。
    func forget() {
        book.reset()
        progress.reset(first: all().first?.id)
        wishes.forget()
        gifts.forget()
        crops.forget()
        talk.reset()
    }
}
