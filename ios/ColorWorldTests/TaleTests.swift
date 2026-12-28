import XCTest
@testable import ColorWorld

/// 要她帮忙的小故事：站的地方走得到、停在旁边不撞上、怎么说。不加载模型，不用 GPU。
@MainActor
final class TaleTests: XCTestCase {
    func testPlacesCanBeReached() throws {
        let packs = WorldPack.bundled().filter { $0.tale != nil }
        XCTAssertFalse(packs.isEmpty)
        for pack in packs {
            let tale = try XCTUnwrap(pack.tale)
            XCTAssertNil(tale.mistake, pack.id)
            guard let cheer = tale.cheer else { continue }
            let land = try XCTUnwrap(pack.nav).land
            for who in pack.elements where who.kind == .actor && who.behavior == "walk" {
                let home = try XCTUnwrap(who.home), spots = who.id == tale.who ? [cheer.hide, cheer.front] : cheer.friends
                for p in spots { XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(p)") }
            }
        }
    }

    func testStopsBesideNotInside() {
        let spot = Tale.beside([1, 2, 3], from: [5, 0, 3], gap: 1.5)
        XCTAssertEqual(spot.x, 2.5, accuracy: 0.001)
        XCTAssertEqual(spot.y, 2, accuracy: 0.001)
        XCTAssertEqual(spot.z, 3, accuracy: 0.001)
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Telling.whereIs("mommy", "妈妈").en, "Where is my mommy?")
        XCTAssertEqual(Telling.found("mommy", "妈妈").en, "Mommy! I'm happy!")
        XCTAssertEqual(Telling.likes("strawberry", "草莓").en, "I like strawberries!")
        XCTAssertNotNil(Tale(by: "a", who: "b", seek: nil, cheer: nil, plot: nil).mistake)
    }
}
