import XCTest
@testable import ColorWorld

/// 动物脾气的计算部分：不加载模型，不用 GPU。怎么走、怎么打盹在 playground/test/behave.js 里逐步查。
final class ActorTests: XCTestCase {
    /// 和试玩版 playground/src/actor.js 的 trait 算出来一样。
    func testTraitsMatchThePlayground() {
        let expected: [(String, Float, Float, Float, Float)] = [
            ("rabbit", 0.9417, 0.8048, 1.1636, 0.9146),
            ("cat", 1.0788, 0.7527, 0.8888, 0.8785),
            ("bird_big", 1.0084, 0.8300, 1.0949, 0.6613),
        ]
        for (id, tempo, patience, curious, sleepy) in expected {
            XCTAssertEqual(Actor.trait(.tempo, of: id), tempo, accuracy: 0.0002, id)
            XCTAssertEqual(Actor.trait(.patience, of: id), patience, accuracy: 0.0002, id)
            XCTAssertEqual(Actor.trait(.curious, of: id), curious, accuracy: 0.0002, id)
            XCTAssertEqual(Actor.trait(.sleepy, of: id), sleepy, accuracy: 0.0002, id)
        }
    }

    func testNoTwoAnimalsShareATempo() {
        let ids = ["rabbit", "cat", "dog", "bird", "fish", "duck", "frog", "butterfly"]
        let tempos = ids.map { Actor.trait(.tempo, of: $0) }
        XCTAssertEqual(Set(tempos).count, ids.count)
        XCTAssertTrue(tempos.allSatisfy { $0 >= 0.92 && $0 <= 1.08 })
    }

    /// 没涂色的也会走，只是比涂好的慢、近、歇得久。
    func testUnpaintedAnimalsAreCalmerButAlive() {
        let calm = Actor.Temper.calm, happy = Actor.Temper.happy
        XCTAssertGreaterThan(calm.pace, 0)
        XCTAssertLessThan(calm.pace, happy.pace)
        XCTAssertLessThan(calm.trip.upperBound, happy.trip.lowerBound)
        XCTAssertGreaterThan(calm.rest.lowerBound, happy.rest.lowerBound)
    }
}
