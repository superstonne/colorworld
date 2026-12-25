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

    /// 门里射出来的光到边上全淡掉，看不到剪断的边；相邻两点也不会突然变。
    func testShineFadesOut() {
        XCTAssertGreaterThan(DoorScene.shine(x: 0, y: 0.1), 0.5)
        for k in 0..<720 {
            let a = Float(k) / 720 * 2 * .pi
            XCTAssertLessThan(DoorScene.shine(x: sin(a) * 0.99, y: cos(a) * 0.99), 0.02)
            let one = DoorScene.shine(x: sin(a) * 0.5, y: cos(a) * 0.5)
            let next = DoorScene.shine(x: sin(a + 0.0087) * 0.5, y: cos(a + 0.0087) * 0.5)
            XCTAssertLessThan(abs(one - next), 0.05)
        }
    }
}
