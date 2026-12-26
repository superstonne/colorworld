import XCTest
@testable import ColorWorld

/// 有理由开口的三种玩法：挑哪种、挑哪个词，说过的词什么时候再来。
@MainActor
final class ChatTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    private let here = ChatPlan.Here(animals: [("rabbit", "rabbit"), ("bird", "bird")], foods: ["apple", "banana", "cake"],
                                     things: [("tree", "tree"), ("rabbit", "rabbit")])

    private func next(_ here: ChatPlan.Here, said: [String: Said] = [:], today: Int = 20, last: Chat.Kind? = nil, only: Chat.Kind? = nil, seed: UInt64) -> Chat? {
        var dice = Dice(state: seed)
        return ChatPlan.next(here, said: said, today: today, last: last, only: only, using: &dice)
    }

    func testAllThreeKindsComeUpAndNeverTwiceInARow() throws {
        var seen = Set<Chat.Kind>()
        for last in Chat.Kind.allCases {
            for seed in 0..<100 as Range<UInt64> {
                let chat = try XCTUnwrap(next(here, last: last, seed: seed))
                XCTAssertNotEqual(chat.kind, last)
                seen.insert(chat.kind)
            }
        }
        XCTAssertEqual(seen, Set(Chat.Kind.allCases))
        XCTAssertEqual(next(ChatPlan.Here(animals: [("bird", "bird")]), last: .call, seed: 1)?.kind, .call, "没有别的就还玩这种")
    }

    func testChoiceHasTwoDifferentThings() throws {
        for seed in 0..<100 as Range<UInt64> {
            let chat = try XCTUnwrap(next(here, only: .choose, seed: seed))
            XCTAssertEqual(Set(chat.options).count, 2)
            XCTAssertTrue(chat.options.contains(chat.word))
        }
        XCTAssertNil(next(ChatPlan.Here(foods: ["apple"]), seed: 1), "只会一样就不问")
        XCTAssertNil(next(ChatPlan.Here(), seed: 1))
    }

    func testSaidWordsComeBackLaterSomewhereElse() throws {
        var record = TalkRecord()
        record.note("rabbit", at: Chat.Kind.call.rawValue, on: 20)
        let said = try XCTUnwrap(record.said)
        XCTAssertFalse(ChatPlan.isDue(said["rabbit"], today: 20), "当天不再来")
        XCTAssertTrue(ChatPlan.isDue(said["rabbit"], today: 21))
        for seed in 0..<50 as Range<UInt64> {
            XCTAssertNotEqual(next(here, said: said, today: 20, seed: seed)?.word, "rabbit", "还有别的词就先说别的")
            let chat = next(here, said: said, today: 21, seed: seed)
            XCTAssertEqual(chat?.word, "rabbit")
            XCTAssertEqual(chat?.kind, .guess, "上次是叫名字，这次换一种")
        }
        record.note("rabbit", at: Chat.Kind.guess.rawValue, on: 21)
        XCTAssertFalse(ChatPlan.isDue(record.said?["rabbit"], today: 23))
        XCTAssertTrue(ChatPlan.isDue(record.said?["rabbit"], today: 24))
    }

    func testWordWithOnePlayStillComesBack() {
        var record = TalkRecord()
        for _ in 0..<2 { record.note("cake", at: Chat.Kind.choose.rawValue, on: 20) }
        for seed in 0..<50 as Range<UInt64> {
            XCTAssertEqual(next(here, said: record.said ?? [:], today: 21, seed: seed)?.word, "cake", "只能二选一的词，隔一天也先来；一天说两次只算一天")
        }
    }

    func testOnlyTheWordItselfCountsAsSaid() {
        XCTAssertTrue(TalkPlan.isClear(["Two apples!"], hears: ChatPlan.hears("apple")))
        XCTAssertFalse(TalkPlan.isClear(["one"], hears: ["run", "one"]), "听着像的照做，但不记说过")
    }

    func testOldRecordsStillOpen() throws {
        let old = #"{"turns":{"jump":2},"spoken":{"jump":1},"lessons":{},"visits":3}"#
        let record = try JSONDecoder().decode(TalkRecord.self, from: Data(old.utf8))
        XCTAssertEqual(record.turns["jump"], 2)
        XCTAssertNil(record.said)
    }

    func testDaysAreKeptOnceAndShort() {
        var record = TalkRecord()
        for day in 0..<30 { for _ in 0..<2 { record.note("apple", at: "choose", on: day) } }
        XCTAssertEqual(record.said?["apple"]?.times, 60)
        XCTAssertEqual(record.said?["apple"]?.days, Array(20..<30))
    }

    /// "Apple" 和 "banana" 都听得出来，复数也算。
    func testHearsNames() {
        let sayings = ["apple", "banana"].map { (key: $0, hears: ChatPlan.hears($0)) }
        XCTAssertEqual(TalkPlan.match(["Bananas"], among: sayings, wanted: nil), "banana")
        XCTAssertEqual(TalkPlan.match(["an apple please"], among: sayings, wanted: nil), "apple")
        XCTAssertNil(TalkPlan.match(["um"], among: sayings, wanted: nil))
    }
}
