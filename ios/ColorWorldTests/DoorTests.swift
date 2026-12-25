import XCTest
@testable import ColorWorld

/// 守护者之门：什么时候出现、考什么、走完能不能进下一个世界。只有规则，不加载模型。
@MainActor
final class DoorTests: XCTestCase {
    private var book: LanguageBook!
    private var day = 100

    override func setUp() async throws {
        book = LanguageBook(file: nil)
        day = 100
        book.today = { [unowned self] in self.day }
    }

    private func pack(_ id: String) throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == id }) }

    /// 一个词都不会，主角涂完门当天就出现；差一个都不出现。
    func testPaintingTheHeroesIsEnough() throws {
        let forest = try pack("forest"), heroes = Set(forest.heroIDs)
        XCTAssertTrue(Ladder.isDoorDue(in: forest, awake: heroes, book: book))
        for id in heroes { XCTAssertFalse(Ladder.isDoorDue(in: forest, awake: heroes.subtracting([id]), book: book), id) }
        XCTAssertFalse(Ladder.isDoorDue(in: forest, awake: [], book: book))
    }

    /// 单词早就会了的，主角没涂完也能去，和以前一样。
    func testKnowingTheWordsIsAlsoEnough() throws {
        let forest = try pack("forest")
        for w in forest.coreWords { book.heard(w, in: "tap") }
        day += 1
        for w in forest.coreWords { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
        XCTAssertTrue(Ladder.isDoorDue(in: forest, awake: [], book: book))
    }

    /// 考宝石的世界：没练过的听不懂，光涂完不开。
    func testGemWorldsStillPractiseFirst() throws {
        let rainbow = try pack("rainbow")
        XCTAssertFalse(Ladder.isDoorDue(in: rainbow, awake: Set(rainbow.elements.map(\.id)), book: book))
    }

    /// 开门规则在内容文件里选：同一个森林换成「先学会」，光涂完就不开，学会八成才开。
    func testTheRuleComesFromThePack() throws {
        let url = try pack("forest").folder.appendingPathComponent("world.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        json["lesson"] = ["rungs": ["word"], "prompts": ["Touch the {}."],
                          "door": ["opens": "mastered", "asks": "heroNames", "questions": 3]] as [String: Any]
        let strict = try JSONDecoder().decode(WorldPack.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertFalse(Ladder.isDoorDue(in: strict, awake: Set(strict.heroIDs), book: book))
        for w in strict.coreWords { book.heard(w, in: "tap") }
        day += 1
        for w in strict.coreWords { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
        XCTAssertTrue(Ladder.isDoorDue(in: strict, awake: [], book: book))
        let asked = Quest.challenge(world: strict, book: book).questions
        XCTAssertEqual(asked.count, 3)
        for one in asked { XCTAssertEqual(one.prompt, "Touch the \(one.word).") }
    }

    /// 彩虹王国换成「涂完就开」也行，而且只考名字时不必先练宝石。
    func testAGemWorldCanOpenEarlyToo() throws {
        let url = try pack("rainbow").folder.appendingPathComponent("world.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var lesson = try XCTUnwrap(json["lesson"] as? [String: Any])
        lesson["door"] = ["opens": "heroesAwake", "asks": "heroNames", "questions": 10] as [String: Any]
        json["lesson"] = lesson
        let early = try JSONDecoder().decode(WorldPack.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(Ladder.isDoorDue(in: early, awake: Set(early.heroIDs), book: book))
        XCTAssertFalse(Quest.challenge(world: early, book: book).questions.isEmpty)
        for w in early.coreWords { book.heard(w, in: "tap") }
        day += 1
        for w in early.coreWords { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
        XCTAssertTrue(Ladder.isReadyForChallenge(early, book: book))
    }

    /// 森林考的就是她涂活的八只，一只一题，每只都回得了家；最熟的打头，接着最不熟的。
    func testForestAsksEachHeroOnce() throws {
        let forest = try pack("forest")
        book.heard("duck", in: "tap")
        day += 1
        book.answered("duck", correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        book.heard("cat", in: "tap")
        let q = Quest.challenge(world: forest, book: book), words = q.questions.map(\.word)
        XCTAssertEqual(words.count, 8)
        XCTAssertEqual(Set(words), Set(forest.heroes.compactMap(\.word)))
        XCTAssertEqual(words.first, "duck")
        XCTAssertEqual(words.last, "cat")
        XCTAssertTrue(q.questions.allSatisfy { $0.targets.isSubset(of: Set(forest.heroIDs)) })
    }

    /// 每题都先点错的孩子也走得完。错的照实记下来，不会因为进了门就算会了。
    func testGettingEverythingWrongStillReachesTheEnd() throws {
        let q = Quest.challenge(world: try pack("forest"), book: book)
        while let now = q.current {
            XCTAssertEqual(q.answer(element: "x", word: nil), .other(word: nil))
            _ = q.answer(element: try XCTUnwrap(now.targets.first), word: nil)
        }
        XCTAssertTrue(q.isOver)
        XCTAssertFalse(q.passed, "没到八成不记成通过，但不影响开门")
        for one in q.questions { XCTAssertEqual(book.level(one.word), .m3, "靠提示点对的只算有提示能认") }
        XCTAssertFalse(Ladder.isReadyForChallenge(try pack("forest"), book: book))
    }

    /// 刚进彩虹王国、什么词都不会的孩子：后面几级都还没开，也有题可问，不会一下子变难。
    func testArrivingEarlyDoesNotSkipTheLadder() throws {
        let rainbow = try pack("rainbow")
        for rung in [Ladder.Rung.color, .shape, .pair, .trio] { XCTAssertFalse(Ladder.isOpen(rung, in: rainbow, book: book), "\(rung)") }
        for w in rainbow.coreWords { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        XCTAssertEqual(Quest.task(world: rainbow, book: book, variant: 0)?.current?.rung, .word)
    }
}
