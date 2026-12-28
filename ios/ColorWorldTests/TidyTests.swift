import XCTest
@testable import ColorWorld

/// 一起收拾：各飞各的、收到别处、怎么说。不加载模型，不用 GPU。
@MainActor
final class TidyTests: XCTestCase {
    private func ocean() throws -> Tidy { try XCTUnwrap(WorldPack.bundled().compactMap { $0.tidy }.first) }

    func testThingsLandApart() throws {
        let tidy = try ocean()
        XCTAssertNil(tidy.mistake)
        for _ in 0..<30 {
            let plan = tidy.scatter(Array(tidy.things.shuffled().prefix(Tidy.rounds)), busy: [])
            XCTAssertEqual(plan.count, Tidy.rounds)
            XCTAssertEqual(Set(plan.map { $0.spot.how + $0.spot.by }).count, plan.count)
            for one in plan {
                for round in 0..<4 {
                    let home = try XCTUnwrap(tidy.home(for: one.spot, round: round))
                    XCTAssertFalse(home.by == one.spot.by && home.how == one.spot.how)
                }
            }
        }
    }

    func testDoesNotLandOnWhatIsStillThere() throws {
        let tidy = try ocean(), taken = tidy.spots[0]
        for _ in 0..<20 { XCTAssertFalse(tidy.scatter(tidy.things, busy: [taken.at.vec3]).contains { $0.spot == taken }) }
        for home in tidy.homes {
            let first = home.at[0].vec3
            XCTAssertEqual(tidy.seat(in: home, slot: 0, busy: []), first)
            XCTAssertNotEqual(tidy.seat(in: home, slot: 0, busy: [first]), first)
            for (a, p) in home.at.enumerated() { for q in home.at[(a + 1)...] { XCTAssertGreaterThan(abs(p[0] - q[0]), 0.25) } }
        }
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Classroom.place("under", "chair", "椅子").en, "It's under the chair!")
        XCTAssertEqual(Classroom.put("in", "bag", "书包").en, "Put it in the bag, please!")
        XCTAssertEqual(Classroom.put("in", "bag", "书包").zh, "请把它放到书包里面！")
    }
}
