import XCTest
@testable import ColorWorld

/// 会聊天的小伙伴：不开麦克风、不联网也能查的规则。
@MainActor
final class BuddyTests: XCTestCase {
    typealias Heard = BuddyWire.Heard

    // MARK: 听写

    func testPicksTheLanguageSheSpoke() {
        XCTAssertEqual(BuddyWire.pick(zh: Heard(), en: Heard(text: "red bird")), "red bird")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(text: "我去公园了", sure: 0.8), en: Heard(text: "what you going", sure: 0.3)), "我去公园了")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(text: "我喜欢 bird", sure: 0.5), en: Heard(text: "watch bird", sure: 0.9)), "我喜欢 bird", "混着说的用中文那份")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(text: "累的", sure: 0.3), en: Heard(text: "red", sure: 0.9)), "red")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(text: "累的"), en: Heard(text: "red")), "累的", "都没有把握时用中文")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(text: "it can fly", sure: 0.9), en: Heard(text: "It can fly", sure: 0.5)), "It can fly")
        XCTAssertEqual(BuddyWire.pick(zh: Heard(), en: Heard()), "")
    }

    // MARK: 世界状态

    func testTellsWhatIsPaintedFirst() throws {
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let things = BuddyWire.things(pack.elements) { $0 == "rabbit" ? "粉色" : nil }
        XCTAssertEqual(things.first?.color, "粉色")
        XCTAssertEqual(things.filter { !$0.color.isEmpty }.count, 1)
        XCTAssertLessThanOrEqual(things.count, 14)
        XCTAssertEqual(Set(things.map(\.en)).count, things.count, "同一个词只说一次")
    }

    func testColorNames() {
        XCTAssertEqual(BuddyWire.colorName("#ff3b30"), "红色")
        XCTAssertEqual(BuddyWire.colorName(nil), "彩色")
    }

    func testMoves() {
        func move(_ name: String, to: String? = nil, gentle: Bool = false) -> (move: Command.Move, to: String?)? {
            BuddyWire.move(.init(move: name, to: to), gentle: gentle, able: ["jump", "run"], places: ["tree": "tree1"])
        }
        XCTAssertEqual(move("jump")?.move, .jump)
        XCTAssertNil(move("fly"), "它不会的不做")
        XCTAssertNil(move("explode"), "不认识的不做")
        XCTAssertNil(move("jump", gentle: true), "她难过时不蹦")
        XCTAssertEqual(move("go", to: "tree")?.to, "tree1")
        XCTAssertNil(move("go", to: "moon"), "走不到的地方不去")
        XCTAssertNil(BuddyWire.move(nil, gentle: false, able: ["jump"], places: [:]))
    }

    // MARK: 我是谁

    /// 每个世界里会动的都有卡片，至少会三样，没有又会又不会的；走去的地方真的在世界里。
    func testEveryoneCanChat() throws {
        let friends = try XCTUnwrap(Friends.bundled), packs = WorldPack.bundled()
        XCTAssertGreaterThanOrEqual(packs.count, 8)
        for pack in packs {
            for one in pack.elements where one.kind == .actor {
                let word = try XCTUnwrap(one.word, one.id), card = try XCTUnwrap(Buddy.card(one, color: "粉色", places: [], wears: []))
                XCTAssertNotNil(friends.cards[word], "\(pack.id) \(word)")
                XCTAssertGreaterThanOrEqual(card.can.count, 3, one.id)
                XCTAssertTrue(Set(card.can).isDisjoint(with: card.cannot), one.id)
                XCTAssertLessThanOrEqual(card.note?.count ?? 0, 40, "中转只收 40 个字")
                for id in one.can ?? [] where Friends.acts.contains(id) { XCTAssertTrue(card.can.contains(id), "\(one.id) \(id)") }
            }
            for goal in friends.goals(in: pack.id) { XCTAssertNotNil(pack.element(try XCTUnwrap(goal.to)), "\(pack.id) \(goal.id)") }
        }
        for id in friends.goals.keys { XCTAssertTrue(packs.contains { $0.id == id }, id) }
        let forest = try XCTUnwrap(packs.first { $0.id == "forest" })
        let fish = try XCTUnwrap(Buddy.card(try XCTUnwrap(forest.element("fish")), color: "橙色", places: [], wears: []))
        XCTAssertTrue(fish.can.contains("swim"))
        XCTAssertTrue(fish.cannot.contains("run"))
        let park = try XCTUnwrap(packs.first { $0.id == "park" })
        let snake = try XCTUnwrap(Buddy.card(try XCTUnwrap(park.element("snake")), color: "绿色", places: [], wears: []))
        XCTAssertTrue(Set(snake.can).isDisjoint(with: ["run", "walk"]), "小蛇没有脚")
        XCTAssertTrue(snake.cannot.contains("run"))
        let rabbit = try XCTUnwrap(Buddy.card(try XCTUnwrap(forest.element("rabbit")), color: "粉色", places: ["tree"], wears: [.init(en: "dress", zh: "裙子", color: "红色")]))
        XCTAssertEqual(rabbit.name, "Bunny")
        XCTAssertTrue(rabbit.can.contains("go"))
        XCTAssertEqual(rabbit.wears.first?.en, "dress")
    }

    /// 发出去的格式要和 relay/shape.mjs 对得上。
    func testAskCarriesWhoIsTalking() throws {
        let who = BuddyWire.Who(en: "cat", zh: "小猫", color: "绿色", can: ["run"], cannot: ["fly"], places: [])
        let ask = BuddyWire.Ask(heard: "你好", style: "lively", scene: .init(place: "生命森林", time: "白天", things: [], just: ""), memory: .init(), who: who)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? [String: Any]), sent = try XCTUnwrap(json["who"] as? [String: Any])
        XCTAssertEqual(sent["en"] as? String, "cat")
        XCTAssertEqual(sent["can"] as? [String], ["run"])
        XCTAssertNil(json["unit"], "没填就不发")
    }

    /// 旧存档：没有 who、act、step。
    func testOldChatsStillOpen() throws {
        let old = #"{"notes":["喜欢小鸟"],"rounds":[{"she":"你好","rabbit":[{"en":"Hi!"}]}],"cares":[{"day":20812,"kind":"hurt"}]}"#
        let record = try JSONDecoder().decode(BuddyRecord.self, from: Data(old.utf8))
        XCTAssertEqual(record.rounds.first?.rabbit.first?.en, "Hi!")
        XCTAssertNil(record.rounds.first?.who)
        XCTAssertNil(record.step)
    }

    func testKidStaysAway() {
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [], progressFile: nil)
        XCTAssertFalse(model.kids.isOn)
    }

    // MARK: 中转

    /// 和中转约好的格式。中转那边改了格式，这里和 relay/core.mjs 要一起改。
    func testReadsTheAnswer() throws {
        let json = #"{"say":[{"en":"I see a red bird!"},{"zh":"我看到一只红色的小鸟！"}],"audio":null,"gentle":false,"care":[],"memory":{"turns":[{"she":"小鸟","rabbit":[{"en":"I see a red bird!"}],"who":"小猫","act":"go tree"}],"summary":"","missed":[],"step":2,"misses":0,"hits":1,"doubt":0,"unclear":0,"soft":0,"turn":1},"action":{"move":"go","to":"tree"}}"#
        let answer = try JSONDecoder().decode(BuddyWire.Answer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.say.map(\.text), ["I see a red bird!", "我看到一只红色的小鸟！"])
        XCTAssertEqual(answer.memory.turns.first?.she, "小鸟")
        XCTAssertNil(answer.memory.notes)
        XCTAssertEqual(answer.memory.turns.first?.who, "小猫")
        XCTAssertEqual(answer.action, .init(move: "go", to: "tree"))
    }

    func testOnlyTalksToHttps() {
        XCTAssertEqual(BuddyLink.address(" rabbit.example.com/abc?x=1 ")?.absoluteString, "https://rabbit.example.com")
        XCTAssertNil(BuddyLink.address("http://rabbit.example.com"))
        XCTAssertNil(BuddyLink.address("https://me:pass@rabbit.example.com"))
        XCTAssertNil(BuddyLink.address(""))
    }

    func testNothingIsSentBeforePairing() async {
        let link = BuddyLink(keychain: false)
        do {
            try await link.hello()
            XCTFail("没配对不该连")
        } catch { XCTAssertEqual(error as? BuddyLink.Trouble, .notPaired) }
        XCTAssertEqual(BuddyLink.trouble(401), .revoked)
        XCTAssertEqual(BuddyLink.trouble(402), .money)
        XCTAssertEqual(BuddyLink.trouble(502), .server)
        XCTAssertNil(BuddyLink.trouble(200))
    }

    // MARK: 记录和开关

    func testRecordStaysSmall() {
        var record = BuddyRecord()
        record.add(notes: (0..<40).map { "事\($0)" } + ["事39", ""])
        XCTAssertEqual(record.notes.count, BuddyRecord.mostNotes)
        XCTAssertEqual(record.notes.last, "事39")
        for i in 0..<80 { record.add(.init(she: "\(i)", rabbit: [])) }
        XCTAssertEqual(record.rounds.count, BuddyRecord.mostRounds)
        record.add(cares: ["urgent", "urgent"], on: 3)
        XCTAssertEqual(record.cares.count, 1)
    }

    func testStoreRemembersAndForgets() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        BuddyStore(file: file).change { $0.add(notes: ["喜欢小鸟"]) }
        let again = BuddyStore(file: file)
        XCTAssertEqual(again.record.notes, ["喜欢小鸟"])
        // 清空时中转的账留着，不然能白白多花
        again.change { $0.tab = "12.ab" }
        again.change { $0 = BuddyRecord(tab: $0.tab) }
        XCTAssertEqual(BuddyStore(file: file).record, BuddyRecord(tab: "12.ab"))
        again.change { $0 = BuddyRecord() }
        XCTAssertEqual(BuddyStore(file: file).record, BuddyRecord())
    }

    func testOffByDefault() {
        guard UserDefaults.standard.object(forKey: "buddyOn") == nil else { return }
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [], progressFile: nil)
        XCTAssertFalse(model.buddy.isOn)
        XCTAssertFalse(model.buddy.isActive)
        XCTAssertFalse(model.buddy.tapped("rabbit"), "没在聊天时，点东西照平常那样")
    }
}
