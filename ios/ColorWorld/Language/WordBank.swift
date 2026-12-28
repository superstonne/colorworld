import Foundation

/// App 里会教到的所有词，按种类分好。家长页数的、列的都是这里；测试用它保证每个词都真的有地方念到。
@MainActor
enum WordBank {
    struct Word: Identifiable, Equatable {
        /// 掌握度里的名字。
        let key: String
        let en: String
        let zh: String
        var id: String { key }
    }

    struct Group: Identifiable {
        let title: String
        let words: [Word]
        var id: String { title }
    }

    static func groups(_ packs: [WorldPack], foods: [Food], daily: DayContent?, commands: [Command]) -> [Group] {
        var seen = Set<String>()
        func group(_ title: String, _ words: [Word]) -> Group { Group(title: title, words: words.filter { seen.insert($0.key).inserted }) }
        let elements = packs.flatMap(\.elements)
        let colors = PaintColor.all.reduce(into: [(en: String, zh: String)]()) { list, c in
            if let en = c.en, !list.contains(where: { $0.en == en }) { list.append((en, PaintColor.all.last { $0.en == en }?.spokenName ?? "")) }
        }
        let gems = packs.flatMap(\.gems)
        let sizes: [String] = Set(elements.compactMap(\.size) + gems.map(\.size)).sorted()
        let shapes: [String] = Set(gems.map(\.shape)).sorted()
        let measures: [Word] = sizes.map { Word(key: Ladder.size($0), en: $0, zh: "") } + shapes.map { Word(key: Ladder.shape($0), en: $0, zh: "") }
        let counts: [Int] = Set(packs.filter { $0.lesson.rungs.contains(.number) }.flatMap(\.countedGroups).map(\.count)).sorted()
        let numbers: [Word] = counts.map { Word(key: Ladder.number($0), en: Count.word($0) ?? "", zh: $0 == 2 ? "二" : Count.chinese($0)) }
        let spots: [String] = Count.places.filter { how in packs.contains { $0.lesson.rungs.contains(.place) && $0.placedThings.contains { $0.how == how } } }
        let places: [Word] = spots.map { Word(key: Ladder.place($0), en: $0, zh: "在" + Count.placeChinese($0, "")) }
        var guests: [DayShape] = []
        if let daily { guests = [daily.egg, daily.letter] + daily.hatchlings + daily.flowers + daily.friends }
        return [
            group("东西和小动物", elements.compactMap { e in e.word.map { Word(key: $0, en: $0, zh: e.chinese) } }),
            group("吃的", foods.map { Word(key: $0.word, en: $0.word, zh: $0.zh) }),
            group("来做客的新朋友", guests.map { Word(key: $0.word, en: $0.word, zh: $0.zh) }),
            group("动作", commands.map { Word(key: $0.key, en: $0.say.lowercased(), zh: $0.zh) }),
            group("身体", elements.flatMap { $0.body ?? [] }.map { Word(key: PaintChat.key($0.word), en: $0.word, zh: $0.name) }),
            group("颜色", colors.map { Word(key: Ladder.color($0.en), en: $0.en, zh: $0.zh) }),
            group("大小和形状", measures),
            group("数字", numbers),
            group("在哪里", places),
            group("只听不问的", elements.compactMap { e in e.word == nil ? e.say.map { Word(key: $0, en: $0, zh: e.chinese) } : nil }),
        ].filter { !$0.words.isEmpty }
    }
}
