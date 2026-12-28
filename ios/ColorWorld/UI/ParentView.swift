import SwiftUI

/// 家长中心（SPEC 第 7 节）：Apple 原生的列表风格，中文。所有数字都从存档里的真实记录算，不编数据。
struct ParentView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var book: LanguageBook
    @ObservedObject var progress: ProgressStore
    @State private var confirmReset = false

    var body: some View {
        NavigationStack {
            List {
                Section("成长报告") {
                    row("已经唤醒的东西", "\(awakeCount) 个")
                    row("已解锁的世界", "\(progress.progress.unlocked.count) / \(model.packs.count)")
                    row("听过的英语词", "\(count(.m1)) / \(allWords.count) 个")
                    row("独立理解的词", "\(count(.m4)) 个")
                    row("稳定理解的词", "\(count(.m5)) 个")
                    row("这周新认识的词", "\(newThisWeek.count) 个")
                    if !nextFocus.isEmpty { row("接下来多练", nextFocus.map(\.en).joined(separator: "、")) }
                }
                WeekSection(week: Week(words: book.words, said: model.talk.store.record.said ?? [:], known: Set(allWords.map(\.key)), today: book.today()), words: allWords)
                Section {
                    NavigationLink("每个词的情况") { WordList(book: book, groups: groups) }
                } footer: {
                    Text("「独立理解」是没有提示、第一下就点对，而且不是第一次听到的那天；「稳定理解」是在两个不同的日子都做到，或在守护者挑战里做到。")
                }
                ForEach(model.packs.filter { progress.isUnlocked($0.id) }, id: \.id) { pack in
                    Section {
                        ForEach(Ladder.report(pack, book: book), id: \.rung) { step in
                            row(step.rung.title, "\(step.done) / \(step.total)")
                        }
                    } header: {
                        Text("\(pack.name)：听力走到哪了")
                    } footer: {
                        Text("数的是在小任务里点对过的，从上到下越来越难；上面的听懂得差不多了，下面的才会出现。")
                    }
                }
                Section {
                    Picker("学到第几单元", selection: $model.unit) {
                        Text("没填").tag(Int?.none)
                        ForEach(1...16, id: \.self) { Text("第 \($0) 单元").tag(Int?.some($0)) }
                    }
                    Toggle("音效", isOn: $model.soundOn)
                    Toggle("朗读", isOn: $model.voiceOn)
                    Picker("中文帮助", selection: $model.chineseHelp) {
                        Text("不说中文").tag(ChineseHelp.off)
                        Text("需要时说").tag(ChineseHelp.needed)
                        Text("每次都说").tag(ChineseHelp.always)
                    }
                    Toggle("涂色时陪她说英语", isOn: $model.paintTalk)
                    Toggle("涂色不出线", isOn: $model.stayInside)
                    Toggle("动物小故事", isOn: $model.storiesOn)
                    LushToggle(world: model.world)
                    FineToggle()
                    Picker("休息提醒", selection: $model.restMinutes) {
                        Text("关").tag(0)
                        Text("10 分钟").tag(10)
                        Text("20 分钟").tag(20)
                        Text("30 分钟").tag(30)
                    }
                    Picker("外观", selection: $model.appearance) {
                        Text("自动").tag("auto")
                        Text("白天").tag("light")
                        Text("夜间").tag("dark")
                    }
                } header: {
                    Text("设置")
                } footer: {
                    Text("学到第几单元：小动物陪她聊天时，多用课堂上学过的词。打开聊天后，这个数字会跟着发出去。\(WorldOrder.starts.isEmpty ? "" : "关上这一页，到这个单元为止的世界都会打开，改小了也不会收回。")\n中文帮助：英文总是先说。「需要时说」是新词头两次跟着说中文，之后孩子没反应、点错或再点一下时才说。守护者挑战的题目里不说中文。\n涂色时陪她说英语：涂有些小动物时，隔十几秒说一句她正在涂的，例如 “Two blue ears!”。她动笔时不说，不等说完就接着涂的话会越说越少。\n动物小故事：涂好的动物会自己排队过桥、玩水、打盹、互相问好。")
                }
                DaySection(days: model.days, light: model.days.light) { model.showParent = false }
                Section {
                    Button("试玩守护者挑战") { model.rehearse(.challenge) }
                    Button("看进入新世界的过场") { model.rehearse(.passage) }
                } header: {
                    Text("先看一遍")
                } footer: {
                    Text("孩子把主角都涂好以后，这扇门会自己出现。在这里可以马上看，不用等；试玩不记学习记录，走完会打开下一个世界。")
                }
                KidSettings(kids: model.kids)
                TalkSettings(talk: model.talk)
                BuddySettings(buddy: model.buddy, store: model.buddy.store)
                Section("测试和重置") {
                    Button("解锁所有世界") { model.unlockAll() }
                    Button("清空全部作品和学习记录", role: .destructive) { confirmReset = true }
                }
                Section {
                    Text("作品和学习记录只存在这台 iPad 里。只有打开「和兔子聊天」，说的话才会变成文字发出去，别的都不上传。语音朗读用的是系统声音。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("家长中心")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { model.showParent = false }
                }
            }
            .confirmationDialog("清空后，孩子画的所有东西和英语记录都会消失，不能恢复。", isPresented: $confirmReset,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    model.resetEverything()
                    model.showParent = false
                }
            }
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title, value: value)
    }

    private var groups: [WordBank.Group] {
        WordBank.groups(model.packs, foods: Food.all, daily: model.days.content, commands: model.talk.content?.commands ?? [])
    }
    private var allWords: [WordBank.Word] { groups.flatMap(\.words) }

    private func count(_ atLeast: Mastery) -> Int { allWords.filter { book.level($0.key) >= atLeast }.count }

    private var newThisWeek: [WordBank.Word] {
        let today = book.today()
        return allWords.filter { (book.words[$0.key]?.firstDay).map { today - $0 < 7 } ?? false }
    }

    /// 听过但还没独立理解、最近错得多的词。
    private var nextFocus: [WordBank.Word] {
        func misses(_ word: WordBank.Word) -> Int { book.words[word.key]?.trials.filter { !$0.correct }.count ?? 0 }
        return Array(allWords.filter { (.m1 ..< .m4).contains(book.level($0.key)) }.sorted { misses($0) > misses($1) }.prefix(4))
    }

    private var awakeCount: Int {
        model.packs.reduce(0) { sum, pack in
            sum + pack.elements.filter { model.store.art(world: pack.id, element: $0.id)?.isAwake == true }.count
        }
    }
}

/// 这一周：听懂了什么、说过什么、隔久了还记得几个。每个数字点开是哪天、怎么来的。
private struct WeekSection: View {
    let week: Week
    let words: [WordBank.Word]

    var body: some View {
        Section {
            link("新听懂的", "\(week.understood.count) 个", week.understood, note: "没有提示、第一下就点对，而且不是第一次听到的那天。")
            link("说过的", "\(week.said.count) 个", week.said, note: "开着麦克风时听清的词，听着像、拿不准的不算。只说明说过，不说明发音准不准；没开麦克风时不听，也不记。")
            link("隔了一周还记得", "\(week.remembered.count) 个", week.remembered, note: "两次小任务隔了 7 天以上，再碰到时不给提示就点对的词。")
        } header: {
            Text("这一周")
        } footer: {
            Text("最近 7 天，点开能看到是哪天。还没有记录的就是 0。")
        }
    }

    private func link(_ title: String, _ value: String, _ items: [Week.Item], note: String) -> some View {
        NavigationLink {
            WeekList(title: title, items: items, note: note, words: words)
        } label: {
            LabeledContent(title, value: value)
        }
    }
}

private struct WeekList: View {
    let title: String
    let items: [Week.Item]
    let note: String
    let words: [WordBank.Word]

    var body: some View {
        List {
            Section {
                if items.isEmpty { Text("这周还没有").foregroundStyle(.secondary) }
                ForEach(items) { item in
                    let word = words.first { $0.key == item.key }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(word?.en ?? item.key).font(.headline)
                            Text(word?.zh ?? "").foregroundStyle(.secondary)
                            Spacer()
                            Text(LanguageBook.date(of: item.day), format: .dateTime.month().day().weekday()).foregroundStyle(.secondary)
                        }
                        Text(item.detail).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(note)
            }
        }
        .environment(\.locale, Locale(identifier: "zh_CN"))
        .navigationTitle(title)
    }
}

/// 每个词：掌握到哪一级、最近几次怎么答的。
private struct WordList: View {
    @ObservedObject var book: LanguageBook
    let groups: [WordBank.Group]

    var body: some View {
        List(groups) { group in
            Section(group.title) { ForEach(group.words) { row($0) } }
        }
        .navigationTitle("每个词的情况")
    }

    private func row(_ word: WordBank.Word) -> some View {
        let r = book.words[word.key], level = book.level(word.key)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(word.en).font(.headline)
                Text(word.zh).foregroundStyle(.secondary)
                Spacer()
                Text(level.title).foregroundStyle(color(level))
            }
            if let r, !r.trials.isEmpty {
                Text(r.trials.suffix(6).map { t in
                    t.correct ? (t.hinted ? "提示后对" : "对") : t.picked.map { "点了 \($0)" } ?? "没点对"
                }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
            } else if let r {
                Text("听过 \(r.heard) 次").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func color(_ m: Mastery) -> Color {
        switch m {
        case .m0: return .secondary
        case .m1, .m2: return .orange
        case .m3: return .yellow
        case .m4: return .green
        case .m5: return .blue
        }
    }
}
