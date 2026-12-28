import XCTest
@testable import ColorWorld

/// 颜色喷泉：水珠怎么走、轮到问什么、怎么说。不加载模型，不用 GPU。
@MainActor
final class SpringTests: XCTestCase {
    private func thing(_ id: String, _ word: String, _ hex: String) -> Colors.Thing { Colors.Thing(id: id, word: word, zh: "东西", hex: hex) }
    private let red = "#ff3b30", blue = "#0a84ff", yellow = "#ffd60a"

    func testTheKingdomHasASpring() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.spring != nil }), spring = try XCTUnwrap(pack.spring)
        XCTAssertNil(spring.mistake)
        XCTAssertNotNil(pack.element(spring.by))
        XCTAssertNotNil(Spring(by: "a", top: [0, 1], pool: 1, low: 0, guest: [0, 0]).mistake)
        XCTAssertNotNil(Spring(by: "a", top: [0, 1, 0], pool: 1, low: 2, guest: [0, 0]).mistake)
    }

    /// 水从喷口出来，落在水面上，不穿过池子边；出来和落下时都很小，看不出突然冒出来。
    func testWaterStaysInThePool() {
        let spring = Spring(by: "a", top: [1, 1.6, 2], pool: 0.6, low: 0.3, guest: [0, 0])
        var highest: Float = 0
        for step in 0..<400 {
            for k in 0..<Spring.drops {
                let (at, size) = spring.drop(k, jet: step % 5, of: 5, time: Float(step) * 0.013)
                XCTAssertLessThanOrEqual(hypot(at.x - 1, at.z - 2), 0.601)
                XCTAssertGreaterThanOrEqual(at.y, 0.299)
                XCTAssertTrue((0...1).contains(size))
                if at.y < 0.4 { XCTAssertLessThan(size, 0.5) }
                highest = max(highest, at.y)
            }
        }
        XCTAssertGreaterThan(highest, 1.9, "先冲上去再落下")
    }

    func testAsksOnlyForColorsSheUsed() {
        let all = [thing("a", "sun", red), thing("b", "tree", blue), thing("c", "flag", red), thing("d", "kite", "#ffffff")]
        var shown: [String] = [], kinds = Set<String>()
        for round in 0..<10 {
            guard let ask = Colors.next(all, shown: shown, round: round) else { break }
            switch ask {
            case .what(let one):
                kinds.insert("what")
                XCTAssertTrue(all.contains(one))
                shown.append(one.en ?? "")
            case .want(let en):
                kinds.insert("want")
                XCTAssertTrue(all.contains { $0.en == en })
                shown.append(en)
            }
            XCTAssertEqual(Set(shown).count, shown.count, "喷过的不再问")
        }
        XCTAssertEqual(kinds, ["what", "want"])
        XCTAssertNil(Colors.next(all, shown: ["red", "blue"], round: 0))
        XCTAssertNil(Colors.next([], shown: [], round: 0))
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Colors.question(nil).en, "What colour is it?")
        XCTAssertEqual(Colors.question(thing("a", "sun", red)).en, "What colour is the sun?")
        XCTAssertEqual(Colors.question(Colors.Thing(id: "a", word: "balloons", zh: "气球", hex: red, isMany: true)).en, "What colour are the balloons?")
        XCTAssertEqual(Colors.answer(blue)?.en, "It's blue!")
        XCTAssertEqual(Colors.answer(yellow)?.key, "color:yellow")
        XCTAssertNil(Colors.answer("#ffffff"))
        XCTAssertEqual(Colors.please("red").en, "Red, please!")
        XCTAssertEqual(Colors.all(["red", "yellow", "blue"]), "Red, yellow, blue!")
    }
}
