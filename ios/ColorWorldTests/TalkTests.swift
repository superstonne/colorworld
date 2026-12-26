import XCTest
@testable import ColorWorld

/// 开口说和教小熊的规则：说哪句、听到算哪句、小熊问什么。不开麦克风，不加载模型。
@MainActor
final class TalkTests: XCTestCase {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 31)
        }
    }

    private func content() throws -> TalkContent { try XCTUnwrap(TalkContent.bundled) }

    // MARK: 说哪一句

    func testContentIsComplete() throws {
        let content = try content()
        XCTAssertEqual(Set(content.commands.map(\.id)).count, content.commands.count)
        for c in content.commands {
            XCTAssertFalse(c.zh.isEmpty)
            XCTAssertEqual(c.hears.first, c.say.lowercased(), "第一个是标准的说法")
        }
        for behavior in ["walk", "hop", "fly", "swim", "float", "dive"] {
            XCTAssertGreaterThanOrEqual(content.commands.filter { $0.fits(behavior) }.count, 3, behavior)
        }
        for color in Set(PaintColor.all.compactMap(\.en)) { XCTAssertEqual(content.colors[color]?.first, color) }
    }

    func testOneNewCommandAtATime() throws {
        let all = try content().commands
        XCTAssertEqual(TalkPlan.open(all, turns: [:]).map(\.id), ["hello"])
        XCTAssertEqual(TalkPlan.open(all, turns: ["hello": 1]).map(\.id), ["hello"])
        XCTAssertEqual(TalkPlan.open(all, turns: ["hello": 2]).map(\.id), ["hello", "jump"])
        XCTAssertEqual(TalkPlan.open(all, turns: Dictionary(uniqueKeysWithValues: all.map { ($0.id, 2) })).count, all.count)
    }

    func testAnimalIsAskedOnlyWhatItCanDo() throws {
        let all = try content().commands
        let turns = Dictionary(uniqueKeysWithValues: all.map { ($0.id, 5) }).merging(["fly": 0, "run": 0, "swim": 0]) { $1 }
        XCTAssertEqual(TalkPlan.next(for: "fly", open: all, turns: turns, last: nil)?.id, "fly")
        XCTAssertEqual(TalkPlan.next(for: "walk", open: all, turns: turns, last: nil)?.id, "run")
        XCTAssertEqual(TalkPlan.next(for: "swim", open: all, turns: turns, last: nil)?.id, "swim")
        XCTAssertEqual(TalkPlan.next(for: "dive", open: all, turns: turns, last: nil)?.id, "swim", "海底的动物说游泳，不说飞")
        XCTAssertNotEqual(TalkPlan.next(for: "walk", open: all, turns: turns, last: "run")?.id, "run", "不连着说同一句")
        XCTAssertEqual(TalkPlan.next(for: "walk", open: [all[0]], turns: [:], last: all[0].id)?.id, all[0].id, "只有一句时还是它")
    }

    func testSentenceGrowsWithTheLadder() throws {
        let jump = try XCTUnwrap(try content().commands.first { $0.id == "jump" })
        func line(_ turns: Int, _ known: Set<String>) -> String {
            TalkPlan.line(jump, noun: "bird", size: "big", turns: turns, knows: known.contains)
        }
        XCTAssertEqual(line(0, ["bird", "size:big"]), "Jump!", "新口令不带别的")
        XCTAssertEqual(line(9, []), "Jump!", "名字还不会就不带")
        XCTAssertEqual(line(3, ["bird", "size:big"]), "Jump, bird!")
        XCTAssertEqual(line(6, ["bird", "size:big"]), "Jump, big bird!")
        XCTAssertEqual(line(6, ["bird"]), "Jump, bird!")
    }

    // MARK: 听到什么

    func testHearsChildren() throws {
        let sayings = try content().commands.map { (key: $0.id, hears: $0.hears) }
        func hear(_ lines: String..., wanted: String? = nil) -> String? { TalkPlan.match(lines, among: sayings, wanted: wanted) }
        XCTAssertEqual(hear("Jump"), "jump")
        XCTAssertEqual(hear("Jump, rabbit!"), "jump")
        XCTAssertEqual(hear("Dump"), "jump")
        XCTAssertEqual(hear("um", "junk"), "jump", "几种听写结果都看")
        XCTAssertEqual(hear("Turn around."), "spin")
        XCTAssertEqual(hear("Sleep", wanted: "jump"), "sleep", "说了别的口令就做那个")
        XCTAssertEqual(hear("jomp"), "jump", "差一个字母也算")
        XCTAssertNil(hear("banana"))
        XCTAssertNil(hear(""))
    }

    func testExactColorBeatsSoundAlike() throws {
        let colors = try content().colors.map { (key: $0.key, hears: $0.value) }
        XCTAssertEqual(TalkPlan.match(["yellow"], among: colors, wanted: "red"), "yellow")
        XCTAssertEqual(TalkPlan.match(["think"], among: colors, wanted: "pink"), "pink")
        XCTAssertEqual(TalkPlan.match(["a blue rabbit"], among: colors, wanted: "pink"), "blue")
    }

    func testVoiceGate() {
        func run(_ parts: [(Float, Double)]) -> VoiceGate {
            var gate = VoiceGate()
            for (level, seconds) in parts { for _ in 0..<Int(seconds / 0.02) { gate.hear(level, seconds: 0.02) } }
            return gate
        }
        XCTAssertFalse(run([(0.003, 5)]).spoke, "安静")
        XCTAssertFalse(run([(0.018, 0.1), (0.003, 1), (0.05, 0.1), (0.003, 1)]).spoke, "碰一下不算")
        XCTAssertTrue(run([(0.003, 1), (0.05, 0.4)]).spoke)
        XCTAssertFalse(run([(0.003, 1), (0.05, 0.4)]).isDone, "刚说完先等一等")
        XCTAssertTrue(run([(0.003, 1), (0.05, 0.4), (0.003, 1.2)]).isDone)
        XCTAssertTrue(run([(0.08, 0.5)]).spoke, "一开始就在说")
        XCTAssertFalse(run([(0.011, 6)]).spoke, "屋里一直有点吵")
    }

    // MARK: 教小熊

    private let palette = [("red", "#ff3b30"), ("blue", "#0a84ff"), ("pink", "#ff8fa3"), ("green", "#34c759"), ("white", "#ffffff")]
        .map { BearLesson.Choice(en: $0.0, hex: $0.1) }

    private func item(_ id: String, _ color: String, used: Set<String> = []) -> BearLesson.Item {
        BearLesson.Item(id: id, noun: id, color: color, hex: "#111111", used: used.union([color]))
    }

    private func next(_ items: [BearLesson.Item], heard: Set<String> = ["red", "blue", "pink", "green"], lessons: [String: Int] = [:],
                      visit: Int = 0, last: String? = nil, seed: UInt64) -> BearLesson? {
        var dice = Dice(state: seed)
        return BearLesson.next(items, palette: palette, heard: heard.contains, lessons: lessons, visit: visit, last: last, using: &dice)
    }

    func testBearIsReallyWrong() throws {
        for seed in 0..<200 as Range<UInt64> {
            let lesson = try XCTUnwrap(next([item("rabbit", "pink", used: ["red"]), item("cat", "blue")], last: "cat", seed: seed))
            XCTAssertEqual(lesson.item.id, "rabbit", "不连着问同一个")
            let mistake = try XCTUnwrap(lesson.mistake)
            XCTAssertFalse(["pink", "red", "white"].contains(mistake), "身上有的颜色不能算认错")
            XCTAssertEqual(lesson.choices.count, 2)
            XCTAssertEqual(lesson.choices.first { $0.en == "pink" }?.hex, "#111111", "用她真正涂的那种")
        }
    }

    func testOnlyColorsSheHasHeard() {
        XCTAssertNil(next([item("rabbit", "pink")], heard: [], seed: 1))
        XCTAssertNil(next([item("rabbit", "white")], heard: ["white"], seed: 1), "白的和没涂一样")
        XCTAssertNil(next([], seed: 1))
        for seed in 0..<50 as Range<UInt64> {
            XCTAssertEqual(next([item("rabbit", "pink")], heard: ["pink", "green"], seed: seed)?.mistake, "green", "先用听熟的来认错")
        }
    }

    func testBearRemembersWhatSheTaught() throws {
        let items = [item("rabbit", "pink"), item("cat", "blue")]
        XCTAssertTrue(try XCTUnwrap(next(items, lessons: ["pink": 2], visit: 2, seed: 3)).remembers)
        XCTAssertEqual(next(items, lessons: ["pink": 2], visit: 0, seed: 3)?.item.id, "cat", "还没学会的先问")
        XCTAssertTrue(try XCTUnwrap(next(items, lessons: ["pink": 2, "blue": 3], visit: 0, seed: 3)).remembers, "都学会了就来报喜")
        XCTAssertEqual(next(items, lessons: ["pink": 2, "blue": 1], visit: 0, seed: 3)?.choices.count, 3, "教过几次就多一种来挑")
    }

    func testRecordHasNoScores() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("talk-\(UUID().uuidString).json")
        let store = TalkStore(file: file)
        store.change { $0.turns["jump"] = 2; $0.spoken["jump"] = 1; $0.lessons["pink"] = 2 }
        XCTAssertEqual(TalkStore(file: file).record, store.record)
        let saved = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(Set(saved.keys), ["turns", "spoken", "lessons", "visits"], "只记次数，不存录音、听写和对错")
        store.reset()
        XCTAssertEqual(TalkStore(file: file).record, TalkRecord())
    }

    // MARK: 说话人

    func testBearIsRegisteredForEveryWorld() throws {
        let bear = try XCTUnwrap(Cast.bundled.look(of: Bear.speaker), "小熊要登记在 host.json")
        XCTAssertEqual(bear.face?.count, 3)
        XCTAssertEqual(bear.mouth?.count, 4)
        for pack in WorldPack.bundled() {
            XCTAssertNil(pack.element(Bear.id), "世界里的东西不能也叫 bear，不然头像会认错")
            let cast = Cast.bundled.adding(Cast.load(pack.url("cast.json")))
            XCTAssertEqual(cast.sound(of: Bear.speaker), bear.voice)
            for role in cast.roles.keys where role != Bear.id { XCTAssertNotEqual(cast.sound(of: .role(role)), bear.voice, "小熊的声音和 \(role) 一样") }
        }
        XCTAssertNotNil(Bear.picture, "头像画得出来")
    }

    // MARK: 家长没打开麦克风

    func testMicIsOffByDefault() {
        guard UserDefaults.standard.object(forKey: "talkMic") == nil else { return }
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [], progressFile: nil)
        XCTAssertFalse(model.talk.isMicOn)
        XCTAssertFalse(model.talk.canListen)
        XCTAssertFalse(model.talk.talk(), "没有世界就不邀请她说话")
        XCTAssertFalse(model.talking)
    }
}
