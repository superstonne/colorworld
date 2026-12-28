import XCTest
@testable import ColorWorld

/// 水果宴：座位走得到、够她挑、怎么说。不加载模型，不用 GPU。
@MainActor
final class FeastTests: XCTestCase {
    func testGuestsCanReachTheTable() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.feast != nil }), feast = try XCTUnwrap(pack.feast), land = try XCTUnwrap(pack.nav).land
        XCTAssertNil(feast.mistake)
        for who in pack.elements where who.kind == .actor && who.behavior == "walk" {
            let home = try XCTUnwrap(who.home)
            for p in feast.seats { XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(p)") }
        }
        for one in feast.fruits where one.by == nil { XCTAssertEqual(Food.find(one.word)?.parts.count, one.colors?.count, one.word) }
    }

    func testHerOwnFruitComesFirst() {
        for _ in 0..<10 {
            let menu = Feast.menu(["a", "b", "c", "d", "e"]) { $0 == "d" || $0 == "e" }
            XCTAssertEqual(menu.count, Feast.rounds)
            XCTAssertEqual(Set(menu.prefix(2)), ["d", "e"])
        }
    }

    func testWhatIsSaid() {
        let pear = Feast.Fruit(by: nil, word: "pear", isMany: nil, colors: nil), grapes = Feast.Fruit(by: nil, word: "grape", isMany: true, colors: nil)
        XCTAssertEqual(Tasting.one(pear, "梨").en, "It's a pear!")
        XCTAssertEqual(Tasting.one(grapes, "葡萄").en, "They are grapes!")
        XCTAssertEqual(Tasting.many(pear, "梨").en, "They are pears! Yummy!")
        XCTAssertNotNil(Feast(by: "a", seats: [[0, 0]], plates: ["b"], fruits: [pear]).mistake)
    }
}
