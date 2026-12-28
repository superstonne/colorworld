import XCTest
@testable import ColorWorld

/// 有几幕的小故事：剧本写得对、站的地方走得到、少了谁跳过哪几幕、颜色怎么说进去。不加载模型，不用 GPU。
@MainActor
final class PlotTests: XCTestCase {
    private func plots() -> [(pack: WorldPack, who: String, plot: Plot)] {
        WorldPack.bundled().flatMap { pack in (pack.tale?.plots ?? []).map { (pack: pack, who: $0.who, plot: $0.plot) } }
    }

    func testEveryPlotIsWellWritten() {
        XCTAssertEqual(Set(plots().map { $0.pack.id }), ["rainbow", "park", "farm", "forest", "seaside", "stars"])
        for one in plots() {
            XCTAssertNil(one.plot.mistake, one.pack.id)
            // 每个故事都要她帮忙，也都有好结果：最后一幕不等她点
            XCTAssertTrue(one.plot.shots.contains { $0.tap != nil }, one.pack.id)
            XCTAssertNil(one.plot.shots.last?.tap, one.pack.id)
        }
    }

    func testPlacesCanBeReached() throws {
        for one in plots() {
            let land = try XCTUnwrap(one.pack.nav).land
            let walks = one.plot.cast.map { (id: $0.key, spot: $0.value) } + one.plot.shots.flatMap { shot in (shot.go ?? [:]).map { (id: $0.key, spot: $0.value) } }
            for walk in walks where walk.spot.count == 2 {
                let home = try XCTUnwrap(one.pack.element(walk.id)?.home)
                XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [walk.spot[0], walk.spot[1]], radius: 0.35), "\(one.pack.id) 的 \(walk.id) 走不到 \(walk.spot)")
            }
        }
    }

    /// 只有主角来了也演得完：台上的东西没断，也不会等她点一只没来的。
    func testStillWorksWithOnlyTheMainOnes() {
        for one in plots() {
            let who = one.who, helper = one.plot.cast["fish"] == nil ? [] : ["fish"]
            let shots = one.plot.playable(by: Set([who] + helper))
            XCTAssertGreaterThan(shots.count, 3, one.pack.id)
            XCTAssertTrue(shots.allSatisfy { $0.who == nil || $0.who == who || $0.who == Plot.chosen }, one.pack.id)
            var isOut = false
            for shot in shots {
                if let thing = shot.thing { isOut = thing.gone != true && (isOut || thing.of != nil || thing.food != nil) }
                if shot.tap?.contains(Plot.prop) == true { XCTAssertTrue(isOut, one.pack.id) }
            }
        }
    }

    /// 本领大集合：每个动作都有会的，也有不会的好比一比；图标不重样。
    func testSkills() throws {
        let packs = WorldPack.bundled().filter { $0.tale?.skills != nil }
        XCTAssertFalse(packs.isEmpty)
        for pack in packs {
            let animals = pack.elements.filter { $0.kind == .actor && $0.can != nil }, all = TalePlay.skills(of: animals, among: Command.all)
            XCTAssertGreaterThanOrEqual(all.count, 3)
            XCTAssertEqual(Set(all.map { SkillTray.symbol($0) }).count, all.count)
            XCTAssertTrue(TalePlay.skills(of: [], among: Command.all).isEmpty)
        }
        let swim = try XCTUnwrap(Command.all.first { $0.id == "swim" })
        XCTAssertEqual(TalePlay.can(swim).en, "I can swim!")
        XCTAssertEqual(TalePlay.cannot(swim).en, "I can't swim!")
        XCTAssertEqual(TalePlay.who(swim).en, "Who can swim?")
    }

    func testColorIsSaidOnlyWhenPainted() {
        XCTAssertEqual(Plot.colored("My {color} balloon!", "red"), "My red balloon!")
        XCTAssertEqual(Plot.colored("My {color} balloon!", nil), "My balloon!")
        XCTAssertEqual(Plot.colored("我的{color}气球！", "红色的"), "我的红色的气球！")
        XCTAssertEqual(Plot.colored("我的{color}气球！", nil), "我的气球！")
    }

    func testMistakesAreFound() {
        func shot(_ who: String?, en: String? = nil, tap: [String]? = nil) -> Plot.Shot {
            Plot.Shot(who: who, en: en, zh: nil, key: nil, with: nil, go: nil, act: nil, thing: nil, tap: tap, sees: nil)
        }
        XCTAssertNotNil(Plot(cast: [:], needs: [], shots: []).mistake)
        XCTAssertNotNil(Plot(cast: ["a": [0, 0]], needs: [], shots: [shot("b")]).mistake)
        XCTAssertNotNil(Plot(cast: ["a": [0, 0]], needs: [], shots: [shot("a", en: "Hi!")]).mistake)
        XCTAssertNotNil(Plot(cast: ["a": [0, 0]], needs: [], shots: [shot("a", tap: [])]).mistake)
        XCTAssertNil(Plot(cast: ["a": [0, 0]], needs: [], shots: [shot("a")]).mistake)
    }
}
