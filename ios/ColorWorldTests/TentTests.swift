import XCTest
import simd
@testable import ColorWorld

/// 帐篷里是谁：藏得住、露得出、提示怎么说。不加载模型，不用 GPU。
@MainActor
final class TentTests: XCTestCase {
    private func park() throws -> (pack: WorldPack, tent: Tent) {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.tent != nil })
        return (pack, try XCTUnwrap(pack.tent))
    }

    func testEveryoneCanGetToTheTent() throws {
        let (pack, tent) = try park(), land = try XCTUnwrap(pack.nav).land
        XCTAssertNil(tent.mistake)
        for who in pack.elements where who.kind == .actor && who.behavior == "walk" {
            let home = try XCTUnwrap(who.home)
            for p in [tent.front] + tent.line { XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(p)") }
        }
        XCTAssertNotNil(Tent(by: "a", door: [0, 0, 0], size: [1, 1], front: [0, 0.1], line: [[0, 1], [0, 2]]).mistake)
        XCTAssertNotNil(Tent(by: "a", door: [0, 0, 0], size: [1, 1], front: [0, 1], line: [[0, 1]]).mistake)
    }

    /// 藏着时鼻尖也在帘子后面；露的时候一次比一次多，可是从不整个出来。
    func testHidesAndPeeks() throws {
        let tent = try park().tent, door = SIMD3<Float>(tent.door[0], tent.door[1], tent.door[2])
        for long: Float in [0.3, 0.7, 1.2, 1.54] {
            func nose(_ share: Float) -> Float { simd_dot(tent.spot(share: share, long: long) - door, tent.out) + long / 2 }
            XCTAssertLessThan(nose(0), 0)
            var last: Float = 0
            for share in Tent.peeks {
                XCTAssertGreaterThan(nose(share), last)
                XCTAssertLessThan(nose(share), long * 0.6)
                last = nose(share)
            }
        }
    }

    func testBigOnesShrinkToFitTheDoor() throws {
        let tent = try park().tent
        XCTAssertEqual(tent.shrink(tall: 0.4, wide: 0.3), 1)
        XCTAssertLessThanOrEqual(1.5 * tent.shrink(tall: 1.5, wide: 0.6), tent.size[1])
        XCTAssertLessThanOrEqual(1.4 * tent.shrink(tall: 0.5, wide: 1.4), tent.size[0])
    }

    func testHintsStartWithHerColor() throws {
        let body = try XCTUnwrap(try park().pack.element("dog")?.body)
        XCTAssertEqual(Guess.hints(hex: "#0a84ff", body: body).map(\.en), ["It's blue!", "It has two ears!", "It has four legs!"])
        XCTAssertEqual(Guess.hints(hex: nil, body: []), [])
        XCTAssertEqual(Guess.found("elephant", "小象").en, "It's an elephant!")
        XCTAssertEqual(Guess.thats("cat", "小猫").en, "That's a cat!")
    }
}
