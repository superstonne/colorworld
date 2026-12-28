import XCTest
@testable import ColorWorld

/// 彩虹大游行：摊子上摆什么、要什么、怎么说。不加载模型，不用 GPU。
@MainActor
final class ParadeTests: XCTestCase {
    func testTheKingdomHasAParade() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.parade != nil }), parade = try XCTUnwrap(pack.parade)
        XCTAssertNil(parade.mistake)
        let bad = Parade(at: [0, 0], guest: [0, 0], size: 1, prop: parade.prop, way: [[0, 0]])
        XCTAssertNotNil(bad.mistake)
    }

    /// 先摆她用过的；两种蓝只摆一种，不然「蓝气球」有两个答案。
    func testShelfHasOneOfEachName() {
        let shelf = Balloons.shelf(used: ["#5ac8fa", "#0a84ff", "#ffffff", "#ff8fa3"])
        XCTAssertEqual(shelf.prefix(2), ["#5ac8fa", "#ff8fa3"])
        XCTAssertEqual(shelf.count, Balloons.choices)
        XCTAssertEqual(Set(shelf.compactMap { Voice.english($0) }).count, Balloons.choices)
        XCTAssertEqual(Balloons.shelf(used: []).count, Balloons.choices)
    }

    func testOrdersCanBeFilled() {
        let shelf = Balloons.shelf(used: [])
        var colors = Set<String>(), counts = Set<Int>()
        for round in 0..<12 {
            guard let order = Balloons.next(shelf, round: round) else { return XCTFail("摊子上有就能要") }
            XCTAssertTrue(shelf.contains { Voice.english($0) == order.color })
            XCTAssertTrue((1...Balloons.most).contains(order.count))
            colors.insert(order.color)
            counts.insert(order.count)
        }
        XCTAssertEqual(colors.count, shelf.count)
        XCTAssertEqual(counts, [1, 2, 3])
        XCTAssertNil(Balloons.next([], round: 0))
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Balloons.please(.init(color: "blue", count: 2)).en, "Two blue balloons, please!")
        XCTAssertEqual(Balloons.please(.init(color: "red", count: 1)).en, "One red balloon, please!")
        XCTAssertEqual(Balloons.thats("orange").en, "That's an orange balloon!")
        XCTAssertEqual(Balloons.counted(3).en, "Three!")
    }
}
