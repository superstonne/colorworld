import simd
import XCTest
@testable import ColorWorld

/// 它在做什么：每处写对了没有、水里的圈多大、怎么说。不加载模型，不用 GPU。
@MainActor
final class DoingTests: XCTestCase {
    func testTheParkHasSevenThingsToDo() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.doing != nil }), doing = try XCTUnwrap(pack.doing), land = try XCTUnwrap(pack.nav).land
        XCTAssertNil(doing.mistake)
        XCTAssertEqual(Set(doing.spots.map(\.act)), Set(Doing.Act.allCases))
        let walkers = pack.elements.filter { $0.kind == .actor && $0.behavior == "walk" }
        for spot in doing.spots {
            XCTAssertEqual(pack.element(spot.by)?.kind, .scenery)
            // 哪只都走得到，绕圈的每一处也走得到
            for who in walkers {
                let home = try XCTUnwrap(who.home)
                for p in [spot.from] + (spot.way ?? []) {
                    XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(spot.by)")
                }
            }
        }
    }

    func testMistakesAreFound() {
        let swim = Doing.Spot(by: "a", act: .swim, from: [0, 0], at: [1, 0, 1], loop: [1, 1])
        XCTAssertNil(swim.mistake)
        XCTAssertNotNil(Doing.Spot(by: "a", act: .swim, from: [0, 0]).mistake)
        XCTAssertNotNil(Doing.Spot(by: "a", act: .run, from: [0, 0]).mistake)
        XCTAssertNotNil(Doing.Spot(by: "a", act: .eat, from: [0, 0]).mistake)
        XCTAssertNotNil(Doing.Spot(by: "a", act: .jump, from: [0]).mistake)
        XCTAssertNotNil(Doing(spots: [swim]).mistake)
        XCTAssertNotNil(Doing(spots: [swim, Doing.Spot(by: "b", act: .swim, from: [0, 0], at: [1, 0, 1], loop: [1, 1])]).mistake, "两处都游泳，听一句就有两个答案")
    }

    /// 大的上不去小火车，就在旁边睡。
    func testOnlySmallOnesClimbUp() {
        let train = Doing.Spot(by: "a", act: .sleep, from: [0, 0], at: [0, 1, 0], fits: 0.3)
        XCTAssertTrue(train.holds(0.2))
        XCTAssertFalse(train.holds(0.35))
        XCTAssertFalse(Doing.Spot(by: "a", act: .jump, from: [0, 0]).holds(0.1))
    }

    /// 水里的圈从跳进去的那边开始，不出池子，大的转得小。
    func testRingStaysInThePond() throws {
        let center = SIMD3<Float>(3, -0.1, 2)
        let small = Doing.ring(center, [0.8, 0.4], body: 0.15, start: [2, 2]), big = Doing.ring(center, [0.8, 0.4], body: 0.35, start: [2, 2])
        for p in small + big {
            XCTAssertLessThanOrEqual(abs(p.x - 3), 0.801)
            XCTAssertLessThanOrEqual(abs(p.z - 2), 0.401)
            XCTAssertEqual(p.y, -0.1)
        }
        XCTAssertLessThan(try XCTUnwrap(small.first).x, 2.3)
        XCTAssertLessThan(big.map { abs($0.x - 3) }.max() ?? 1, small.map { abs($0.x - 3) }.max() ?? 0)
    }

    /// 小鸟绕的圈在旁边的空中，头一回请本来就会的，第二回换别的。
    func testBirdsCircleInTheAir() {
        let ring = Doing.circle(over: [1, 2], floor: 0.01)
        XCTAssertEqual(ring.count, 8)
        for p in ring {
            XCTAssertEqual(simd_distance(SIMD2(p.x, p.z), [1, 2]), 0.6, accuracy: 0.001)
            XCTAssertGreaterThan(p.y, 1.5)
        }
        XCTAssertTrue(Doing.isOwnTurn(0))
        XCTAssertFalse(Doing.isOwnTurn(1))
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Playtime.what.en, "What is it doing?")
        XCTAssertEqual(Playtime.answer(.sleep).en, "It's sleeping!")
        XCTAssertEqual(Playtime.who(.swim).en, "It's swimming. What is it?")
        XCTAssertEqual(Playtime.found("elephant", "小象").en, "It's an elephant!")
        XCTAssertEqual(Playtime.all([.swim, .sleep]), "Swimming, sleeping!")
        // 和口令记在同一个名字上
        for command in Command.all where Doing.Act(rawValue: command.id) != nil { XCTAssertEqual(Doing.Act(rawValue: command.id)?.key, command.key) }
    }
}
