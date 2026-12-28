import XCTest
@testable import ColorWorld

/// 迎接客人：站的地方走得到、总有一位要逗开心、怎么说。不加载模型，不用 GPU。
@MainActor
final class WelcomeTests: XCTestCase {
    func testGuestsCanReachTheCastle() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.welcome != nil }), welcome = try XCTUnwrap(pack.welcome), land = try XCTUnwrap(pack.nav).land
        XCTAssertNil(welcome.mistake)
        for who in pack.elements where who.kind == .actor && who.behavior == "walk" {
            let home = try XCTUnwrap(who.home)
            for p in [welcome.at, welcome.greeter] + welcome.party {
                XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(p)")
            }
        }
        XCTAssertNotNil(Welcome(by: "a", host: nil, at: [0, 0], greeter: [0, 0], party: [[0, 0]], gifts: []).mistake)
    }

    func testSomeoneAlwaysNeedsCheeringUp() {
        for round in 0..<6 {
            XCTAssertEqual(Set(Feel.plan(3, round: round)).count, 3)
            XCTAssertTrue(Feel.plan(2, round: round).contains(.sad))
            XCTAssertEqual(Feel.plan(1, round: round).count, 1)
        }
    }

    func testWhatIsSaid() {
        XCTAssertEqual(Greeting.hello("unicorn", "独角兽").en, "Hello! I'm a unicorn!")
        XCTAssertEqual(Greeting.iAm(.sad).en, "I'm sad!")
        XCTAssertEqual(Greeting.iAm(.sad).told(by: "小龙"), "小龙说：我有点难过。")
        XCTAssertEqual(Greeting.face(.fine).en, "Fine!")
        // 点错了只说点的是什么，问她自己时每种回答都接得住
        for feel in Feel.allCases { XCTAssertTrue(Greeting.you(feel).en.hasPrefix("You're \(feel.rawValue)")) }
    }
}
