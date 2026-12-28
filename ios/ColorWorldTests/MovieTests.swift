import simd
import XCTest
@testable import ColorWorld

/// 我的星空电影：谁当主角、剧本怎么说、站得到、摆哪几张。不加载模型，不用 GPU。
@MainActor
final class MovieTests: XCTestCase {
    private let rabbit = Movie.Star(world: "a", id: "r", word: "rabbit", zh: "兔子", color: "blue", tone: "蓝色", isAlive: true, can: ["jump", "run"])
    private let cap = Movie.Star(world: "b", id: "c", word: "cap", zh: "帽子", color: "red", tone: "红色", slot: .head)
    private let carrot = Movie.Star(world: "c", id: "k", word: "carrot", zh: "胡萝卜")

    func testSeatsCanBeReached() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.movie != nil }), movie = try XCTUnwrap(pack.movie), land = try XCTUnwrap(pack.nav).land
        XCTAssertNil(movie.mistake)
        for who in pack.elements where who.kind == .actor && who.behavior == "walk" {
            let home = try XCTUnwrap(who.home)
            for p in movie.seats { XCTAssertNotNil(land.path(from: [home[0], home[2]], to: [p[0], p[1]], radius: 0.35), "\(who.id) 走不到 \(p)") }
        }
    }

    /// 听她说是不是：听不清、两边都有就不猜。
    func testYesOrNo() {
        XCTAssertEqual(YesNo.heard(["Yes it is"]), true)
        XCTAssertEqual(YesNo.heard(["Yeah"]), true)
        XCTAssertEqual(YesNo.heard(["No, it isn\u{2019}t"]), false)
        XCTAssertEqual(YesNo.heard(["it isn't"]), false)
        XCTAssertEqual(YesNo.heard(["Know", "No"]), false)
        XCTAssertNil(YesNo.heard(["It is a rabbit"]))
        XCTAssertNil(YesNo.heard(["yes no"]))
        XCTAssertNil(YesNo.heard([]))
    }

    /// 借耳朵：听得到，还了就把声音放回来；没还之前不再借。
    func testEarsAreLentAndGivenBack() async throws {
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [], progressFile: nil)
        model.talk.use(PretendEars(["Yes it is"], after: 0.1))
        var heard: [String] = []
        let isOpen = await model.talk.lend(YesNo.words) { heard = $0 }
        XCTAssertTrue(isOpen)
        XCTAssertTrue(model.isListening)
        let again = await model.talk.lend(YesNo.words) { _ in }
        XCTAssertFalse(again)
        for _ in 0..<60 where heard.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(YesNo.heard(heard), true)
        model.talk.giveBack()
        XCTAssertFalse(model.isListening)
    }

    func testAnimalLeadsAndClothesComeSecond() {
        XCTAssertEqual(Movie.ordered([carrot, cap, rabbit]), [rabbit, cap, carrot])
        XCTAssertEqual(Movie.ordered([carrot, rabbit]), [rabbit, carrot])
        XCTAssertEqual(Movie.ordered([]), [])
    }

    func testScript() {
        let film = Movie.script([rabbit, cap, carrot], round: 0)
        XCTAssertEqual(film.map { $0.line.en }, ["Look! A blue rabbit!", "It can jump!", "It's wearing a red cap!", "Where is the carrot?", "It's on the rabbit!", "Jump, rabbit, jump!"])
        XCTAssertEqual(film[2].line.zh, "它戴着红色的帽子！")
        XCTAssertEqual(film[4].move, .place(2, on: 0, isUnder: false))
        let other = Movie.script([rabbit, carrot, cap], round: 1).map { $0.line.en }
        XCTAssertEqual(other, ["Look! A blue rabbit!", "It can run!", "It has a carrot!", "Where is the cap?", "It's under the carrot!", "Run, rabbit, run!"])
        XCTAssertTrue(Movie.script([rabbit], round: 0).isEmpty)
    }

    func testShelfHasDifferentWords() {
        let many = (0..<20).map { Movie.Star(world: "w", id: "\($0)", word: "word\($0 % 12)", zh: "", isAlive: $0 % 12 < 6) }
        let hand = Movie.shelf(many + [cap])
        XCTAssertEqual(hand.count, Movie.choices)
        XCTAssertEqual(Set(hand.map { $0.word }).count, hand.count)
        XCTAssertTrue(hand.contains(cap))
    }

    func testMovesEndWhereTheyBegan() {
        for act in Movie.Act.allCases {
            for k in [Float(0), 1] { XCTAssertLessThan(simd_length(MovieScene.pose(act, k).move), 0.01, act.rawValue) }
        }
    }
}
