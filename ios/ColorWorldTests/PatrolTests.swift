import simd
import XCTest
@testable import ColorWorld

/// 潜水艇巡游：停在哪、问谁、怎么说。不加载模型，不用 GPU。
@MainActor
final class PatrolTests: XCTestCase {
    func testEveryAnimalHasANearbyStop() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.patrol != nil }), patrol = try XCTUnwrap(pack.patrol)
        XCTAssertNil(patrol.mistake)
        XCTAssertEqual(pack.element(patrol.by)?.motion, "drift")
        let home = SIMD3<Float>(-3.5, 2, -2.1)
        for actor in pack.elements where actor.kind == .actor {
            let at = try XCTUnwrap(actor.home).vec3, stop = patrol.stop(near: at, home: home)
            // 不停在它身上
            XCTAssertGreaterThan(simd_distance(stop, at), 1, "\(actor.id)")
            XCTAssertLessThan(simd_distance(stop, at), 5, "\(actor.id)")
        }
        XCTAssertNotNil(Patrol(by: "a", stops: [[0, 1]]).mistake)
        XCTAssertEqual(Patrol(by: "a", stops: []).stop(near: .zero, home: home), home)
    }

    func testAsksEachNameOnce() {
        let all = [("a", "turtle"), ("b", "turtle"), ("c", "shark"), ("d", "whale"), ("e", "octopus")].map { (id: $0.0, word: $0.1) }
        XCTAssertEqual(Patrol.pick(all).map { $0.id }, ["a", "c", "d"])
        XCTAssertTrue(Patrol.matches(asked: "turtle", tapped: "turtle"))
        XCTAssertFalse(Patrol.matches(asked: "turtle", tapped: "shark"))
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Lookout.find("shark", "鲨鱼").en, "Where is the shark?")
        XCTAssertEqual(Lookout.other("octopus", "章鱼").en, "It's an octopus!")
        // 每个动作都有「正在做」的说法，各不相同
        let ings = Command.shown.compactMap { $0.doing }
        XCTAssertGreaterThanOrEqual(ings.count, Patrol.most)
        XCTAssertEqual(Set(ings).count, ings.count)
    }
}
