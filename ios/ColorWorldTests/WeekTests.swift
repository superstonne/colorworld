import XCTest
@testable import ColorWorld

/// 家长中心「这一周」：每个数字都要对得上记录。
@MainActor
final class WeekTests: XCTestCase {
    private let known: Set<String> = ["cat", "dog", "sun", "bee", "cow", "pig", "apple", "say:jump"]

    private func trial(_ day: Int, _ correct: Bool = true, hinted: Bool = false) -> Trial {
        Trial(day: day, hinted: hinted, correct: correct, picked: nil, inChallenge: false)
    }

    func testUnderstoodIsTheFirstTimeOnly() {
        var new = WordRecord(), old = WordRecord(), edge = WordRecord()
        new.independentDays = [95, 98]
        old.independentDays = [80, 99]
        edge.independentDays = [93]
        let week = Week(words: ["cat": new, "dog": old, "sun": edge, "bee": WordRecord(), "give:what": new], said: [:], known: known, today: 100)
        XCTAssertEqual(week.understood.map(\.key), ["cat"], "以前就会的不算这周的；第 8 天前的不算")
        XCTAssertEqual(week.understood.first?.day, 95)
    }

    func testRememberedNeedsAWeekApartAndNoHint() {
        func record(_ trials: Trial...) -> WordRecord {
            var r = WordRecord()
            r.trials = trials
            return r
        }
        let week = Week(words: [
            "cat": record(trial(90), trial(98)), "dog": record(trial(90), trial(98, hinted: true)), "sun": record(trial(90), trial(98, false)),
            "bee": record(trial(93), trial(98)), "cow": record(trial(70), trial(80)), "pig": record(trial(99)),
        ], said: [:], known: known, today: 100)
        XCTAssertEqual(week.remembered.map(\.key), ["cat"])
        XCTAssertEqual(week.remembered.first?.detail, "隔了 8 天，不用提示就点对")
    }

    func testSaidShowsTheLatestDay() {
        let said = ["apple": Said(times: 3, days: [90, 99], place: "choose"), "cat": Said(times: 1, days: [80], place: "call"),
                    "say:jump": Said(times: 1, days: [97], place: "say")]
        let week = Week(words: [:], said: said, known: known, today: 100)
        XCTAssertEqual(week.said, [Week.Item(key: "apple", day: 99, detail: "二选一的时候"), Week.Item(key: "say:jump", day: 97, detail: "让小动物照着做")])
    }

    func testDaysTurnBackIntoDates() {
        for day in [0, 90, 359, 400] { XCTAssertEqual(LanguageBook.dayNumber(LanguageBook.date(of: day)), day) }
    }
}
