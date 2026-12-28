import simd
import XCTest
@testable import ColorWorld

/// 玩具房：站的地方走得到、笔插在筒里、拼图、怎么说，还有它已经放进地图。不加载模型，不用 GPU。
@MainActor
final class ToysTests: XCTestCase {
    private func room() throws -> WorldPack { try XCTUnwrap(WorldPack.bundled(drafts: true).first { $0.toys != nil }) }

    /// 做好了就放进地图；还写着 draft 的，孩子那边看不到。
    func testRoomIsOnTheMap() throws {
        let pack = try room()
        XCTAssertFalse(pack.isDraft)
        XCTAssertTrue(WorldPack.bundled().contains { $0.id == pack.id })
        XCTAssertFalse(WorldPack.bundled().contains { $0.isDraft })
    }

    func testEverySpotCanBeReached() throws {
        let pack = try room(), toys = try XCTUnwrap(pack.toys), land = try XCTUnwrap(pack.nav).land, home = try XCTUnwrap(pack.element("rabbit")?.home)
        XCTAssertNil(toys.mistake)
        let spots = (toys.show?.spots ?? []) + [toys.cup?.asker, toys.gift?.at, toys.puzzle?.at].compactMap { $0 } + (toys.gift?.friends ?? []) + (pack.feast?.seats ?? [])
        XCTAssertGreaterThan(spots.count, 8)
        for at in spots { XCTAssertNotNil(land.path(from: SIMD2(home[0], home[2]), to: SIMD2(at[0], at[1]), radius: 0.3), "\(at)") }
    }

    func testPensStandInTheCup() {
        for a in 0..<Toys.most {
            let one = Toys.slot(a)
            XCTAssertLessThan(simd_length(one.at), 0.2)
            for b in 0..<a { XCTAssertGreaterThan(simd_distance(one.lean, Toys.slot(b).lean), 0.5) }
        }
        XCTAssertTrue((0..<8).allSatisfy { (2...Toys.most).contains(Toys.count(round: $0)) })
    }

    func testJigsaw() {
        var game = Jigsaw(order: [2, 0, 3, 1])
        XCTAssertEqual(Set((0..<4).map { game.start($0).x * 10 + game.start($0).y }).count, 4)
        XCTAssertFalse(game.drop(0, at: Jigsaw.home(3)))
        XCTAssertFalse(game.drop(0, at: game.start(0)))
        for k in 0..<4 {
            XCTAssertFalse(game.isDone)
            XCTAssertTrue(game.drop(k, at: Jigsaw.home(k) + SIMD2(0.1, -0.1)))
            XCTAssertFalse(game.drop(k, at: Jigsaw.home(k)))
        }
        XCTAssertTrue(game.isDone)
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Playroom.have("car", "小汽车").en, "I have a car!")
        XCTAssertEqual(Playroom.please(4, "pencil", "铅笔").en, "Four pencils, please!")
        XCTAssertEqual(Playroom.please(2, "pencil", "铅笔").zh, "请给我两支铅笔！")
        XCTAssertEqual(Playroom.howMany("crayon", "蜡笔").en, "How many crayons are there?")
        XCTAssertEqual(Playroom.total(3, "ruler", "尺子").en, "I have three rulers!")
    }
}
