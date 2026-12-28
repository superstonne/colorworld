import XCTest
@testable import ColorWorld

/// 写进内容的每个词都有地方念到；搁久了的词会自己回来。
@MainActor
final class WordBankTests: XCTestCase {
    // MARK: 许愿带复习

    func testWishesBringBackFoodsNotHeardForDays() throws {
        func food(_ rested: @escaping (String) -> Int) throws -> String? {
            try XCTUnwrap(Wish.next(in: "rainbow", words: [], walkers: ["cat"], past: [], rested: rested) { _ in nil }).word
        }
        let usual = try food { _ in 0 }
        XCTAssertEqual(try food { $0 == "banana" ? 2 : 0 }, usual, "前天刚听过，不急")
        XCTAssertEqual(try food { $0 == "banana" ? 9 : $0 == "cake" ? 4 : 0 }, "banana", "搁得最久的先来")
    }

    // MARK: 每个词都有地方念到

    /// 东西的名字：点它就念。吃的：许愿和喂食。新朋友：自己报名字。动作：边做边说。颜色大小形状：Ladder 会问。
    func testEveryContentWordIsSpokenSomewhere() throws {
        let book = LanguageBook(file: nil), packs = WorldPack.bundled(), daily = try XCTUnwrap(DayContent.bundled), commands = try XCTUnwrap(TalkContent.bundled).commands
        var spoken = Set<String>()
        for pack in packs {
            for e in pack.elements { if let w = e.spoken { spoken.insert(w) } }
            for e in pack.elements { if let s = Ladder.naming(e, color: nil, waking: false, book: knowing(e)).size { spoken.insert(Ladder.size(s)) } }
            for e in pack.elements {
                // 一组几个、放在哪：平时点它，几样轮着念
                let book = knowing(e)
                if let by = e.spot.flatMap({ pack.element($0.by)?.spoken }) { book.heard(by, in: "tap") }
                for _ in 0..<4 {
                    guard let line = Ladder.spotted(e, color: nil, waking: false, in: pack, book: book) else { break }
                    for one in line.heard { book.heard(one, in: "tap") }
                    spoken.formUnion(line.heard)
                }
            }
            for rung in Ladder.Rung.allCases where pack.lesson.rungs.contains(rung) {
                for q in Ladder.questions(rung, in: pack, book: book, painted: [:]) { spoken.formUnion([q.word] + q.skills) }
            }
        }
        for c in PaintColor.all { if let en = c.en { spoken.insert(Ladder.color(en)) } }      // 选颜色时念
        for f in Food.all {
            let wish = Wish(world: "forest", who: "rabbit", kind: .food, word: f.word)
            for knows in [false, true] { if says(wish.asking(knows: knows).en, f.word) { spoken.insert(f.word) } }
        }
        for shape in daily.hatchlings + daily.friends {
            XCTAssertTrue(says(DayGift.greeting(shape, knows: false).en, shape.word), "\(shape.id) 第一次见面就报名字")
            XCTAssertTrue(says(DayGift.greeting(shape, knows: true).en, shape.word))
            XCTAssertEqual(DayGift.greeting(shape, knows: false).key, shape.word, "记在它的名字上，不然永远到不了整句")
            spoken.insert(shape.word)
        }
        for shape in [daily.egg, daily.letter] + daily.flowers + daily.friends where says(DayGift.answer(shape).en, shape.word) { spoken.insert(shape.word) }
        for part in packs.flatMap(\.elements).flatMap({ $0.body ?? [] }) { spoken.insert(PaintChat.key(part.word)) }      // 涂色时陪聊
        for c in commands { spoken.insert(c.key) }      // 请她对小动物说："Say: Jump!"
        let groups = WordBank.groups(packs, foods: Food.all, daily: daily, commands: commands)
        for group in groups { for w in group.words { XCTAssertTrue(spoken.contains(w.key), "「\(group.title)」里的 \(w.en) 没有地方会念") } }
        let all = groups.flatMap(\.words)
        XCTAssertEqual(Set(all.map(\.key)).count, all.count, "一个词只数一次")
        XCTAssertGreaterThanOrEqual(all.count, 75)
    }

    private func says(_ line: String, _ word: String) -> Bool { line.lowercased().contains(word.lowercased()) }

    /// 名字已经会了的孩子：这时平常点它会带上大小。
    private func knowing(_ element: WorldPack.Element) -> LanguageBook {
        let book = LanguageBook(file: nil)
        guard let word = element.word else { return book }
        book.answered(word, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        return book
    }

    // MARK: 别的世界里的

    func testMemoryFromAnotherWorld() {
        let duck = DayMemory(who: "cat", deed: .faraway(word: "duck", zh: "鸭子"), color: nil, day: 3, picture: "duck", world: "forest")
        XCTAssertEqual(duck.line(today: 10, knows: false).en, "A duck!")
        XCTAssertEqual(duck.line(today: 10, knows: true).en, "I like your duck!")
        XCTAssertEqual(duck.line(today: 10, knows: false).key, "duck")
        XCTAssertEqual(duck.words, ["duck"])
    }
}
