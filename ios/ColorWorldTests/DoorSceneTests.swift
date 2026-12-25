import RealityKit
import XCTest
@testable import ColorWorld

/// 门的摆法：星星不挤在一起，回家的动物不挡着门。
@MainActor
final class DoorSceneTests: XCTestCase {
    func testStarsAndAnimalsHaveRoom() {
        for count in 1...10 {
            let stars = DoorScene.slots(count), places = (0..<count).map { DoorScene.waiting($0, of: count) }
            XCTAssertEqual(stars.count, count)
            for (a, b) in zip(stars, stars.dropFirst()) { XCTAssertGreaterThan(simd_distance(a, b), 0.4) }
            for (a, b) in zip(places, places.dropFirst()) { XCTAssertGreaterThan(simd_distance(a, b), 0.35) }
            for p in places { XCTAssertGreaterThan(p.z, 0.3, "站在门前面，不在门里") }
        }
        XCTAssertTrue(DoorScene.slots(0).isEmpty)
    }

    func testDoorGrowsToItsFullSize() {
        XCTAssertLessThan(DoorScene.growth(0), 0.05)
        XCTAssertGreaterThan(DoorScene.growth(DoorScene.growTime * 0.7), 1, "先冲过头一点")
        XCTAssertEqual(DoorScene.growth(DoorScene.growTime), 1, accuracy: 0.001)
        XCTAssertEqual(DoorScene.growth(9), 1, accuracy: 0.001)
    }
}
