import XCTest
@testable import ColorWorld

/// 会聊天的兔子：不开麦克风、不联网也能查的规则。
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
        let place = try XCTUnwrap(BuddyPlace.bundled)
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == place.world })
        XCTAssertNotNil(pack.element(place.element), "会聊天的那只在世界里")
        let things = BuddyWire.things(pack.elements) { $0 == place.element ? "粉色" : nil }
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
        XCTAssertEqual(BuddyWire.move(for: [.init(en: "I can jump!")], gentle: false), .jump)
        XCTAssertEqual(BuddyWire.move(for: [.init(zh: "真好玩！")], gentle: false), .hop)
        XCTAssertNil(BuddyWire.move(for: [.init(en: "I can jump!")], gentle: true), "她难过时不蹦")
    }

    // MARK: 中转

    /// 和中转约好的格式。中转那边改了格式，这里和 relay/core.mjs 要一起改。
    func testReadsTheAnswer() throws {
        let json = #"{"say":[{"en":"I see a red bird!"},{"zh":"我看到一只红色的小鸟！"}],"audio":null,"gentle":false,"care":[],"memory":{"turns":[{"she":"小鸟","rabbit":[{"en":"I see a red bird!"}]}],"summary":"","missed":[],"step":2,"misses":0,"hits":1,"doubt":0,"unclear":0,"soft":0,"turn":1}}"#
        let answer = try JSONDecoder().decode(BuddyWire.Answer.self, from: Data(json.utf8))
        XCTAssertEqual(answer.say.map(\.text), ["I see a red bird!", "我看到一只红色的小鸟！"])
        XCTAssertEqual(answer.memory.turns.first?.she, "小鸟")
        XCTAssertNil(answer.memory.notes)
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
