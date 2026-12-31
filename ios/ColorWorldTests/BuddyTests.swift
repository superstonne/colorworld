import AVFoundation
import RealityKit
import simd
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

    /// 装包时放进来的地址：认得出就用，写坏了就当没有，家长还能自己填。
    func testBuiltInAddress() {
        XCTAssertEqual(BuddyLink.packed(Data(#"{"address":"https://relay.example.com"}"#.utf8))?.address.absoluteString, "https://relay.example.com")
        XCTAssertNil(BuddyLink.packed(Data(#"{"address":"https://relay.example.com"}"#.utf8))?.code)
        XCTAssertEqual(BuddyLink.packed(Data(#"{"address":"https://relay.example.com","code":"abcd ef23"}"#.utf8))?.code, "ABCDEF23")
        let short = BuddyLink.packed(Data(#"{"address":"https://relay.example.com","code":"ABC"}"#.utf8))
        XCTAssertNotNil(short, "码写坏了，地址照样用")
        XCTAssertNil(short?.code)
        for bad in ["", "{}", #"{"address":""}"#, #"{"address":"http://relay.example.com"}"#] {
            XCTAssertNil(BuddyLink.packed(Data(bad.utf8)), bad)
        }
        XCTAssertNil(BuddyLink.packed(nil))
    }

    func testCodeIsTidied() {
        XCTAssertEqual(BuddyLink.tidy(code: " abcd-ef 23\n"), "ABCDEF23")
        XCTAssertEqual(BuddyLink.tidy(code: "ＡＢｃｄ２３"), "ABCD23")
        XCTAssertEqual(BuddyLink.tidy(code: "ABCDEF234"), "ABCDEF234", "多打的不悄悄截掉")
    }

    /// 以前配对时存下的凭证，升级后还读得出来。
    func testOldPassStillOpens() throws {
        let old = Data(#"{"address":"https:\/\/relay.example.com","token":"t"}"#.utf8)
        let pass = try JSONDecoder().decode(BuddyLink.Pass.self, from: old)
        XCTAssertEqual(pass.address.absoluteString, "https://relay.example.com")
        XCTAssertEqual(pass.token, "t")
    }

    /// 没配上：说出原因，返回 false，家长页就不清掉填好的码。
    func testFailedPairingSaysSo() async {
        let buddy = Buddy(model: AppModel(), store: BuddyStore(file: nil), link: BuddyLink(keychain: false))
        let isDone = await buddy.pair(address: "", code: "ABCDEF23")
        XCTAssertFalse(isDone)
        XCTAssertNotNil(buddy.trouble)
        XCTAssertFalse(buddy.isPaired)
    }

    /// 包里带着配对码：没网不算用掉；中转说不对就只试这一次；换了新码再试，配上就不再试。
    func testPackedCodePairsByItself() async throws {
        let keys = ["buddyOn", "buddyUsedCode", BuddyNotice.key, BuddyRest.key], kept = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, old) in zip(keys, kept) { UserDefaults.standard.set(old, forKey: key) } }
        UserDefaults.standard.removeObject(forKey: "buddyUsedCode")
        let place = try XCTUnwrap(URL(string: "https://relay.example.com"))
        let first = BuddyLink.Packed(address: place, code: "ABCDEF23"), second = BuddyLink.Packed(address: place, code: "HJKMNP45")
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PretendRelay.self]
        func make(isOn: Bool = true) -> Buddy {
            UserDefaults.standard.set(isOn, forKey: "buddyOn")
            return Buddy(model: AppModel(), store: BuddyStore(file: nil), link: BuddyLink(keychain: false, session: URLSession(configuration: config)))
        }
        PretendRelay.asked = 0

        UserDefaults.standard.set(0, forKey: BuddyNotice.key)
        let early = make()
        await early.join(first)
        XCTAssertEqual(PretendRelay.asked, 0, "家长还没同意说明，不许自己连")
        early.setOn(true)
        XCTAssertTrue(early.isAsking, "先请家长看说明")
        UserDefaults.standard.set(try XCTUnwrap(BuddyNotice.bundled).version, forKey: BuddyNotice.key)

        let off = make(isOn: false)
        await off.join(first)
        XCTAssertEqual(PretendRelay.asked, 0, "开关没打开，不许自己连")

        let buddy = make()
        await buddy.join(BuddyLink.Packed(address: place, code: nil))
        XCTAssertEqual(PretendRelay.asked, 0, "没带码")

        PretendRelay.status = nil
        await buddy.join(first)
        XCTAssertEqual(PretendRelay.asked, 1)
        XCTAssertNotNil(buddy.trouble)
        XCTAssertTrue(buddy.canJoin(first), "没网不算用掉")

        PretendRelay.status = 403
        await buddy.join(first)
        XCTAssertFalse(buddy.isPaired)
        XCTAssertFalse(buddy.canJoin(first))
        await buddy.join(first)
        XCTAssertEqual(PretendRelay.asked, 2, "不对的码只试一次")

        PretendRelay.status = 200
        await buddy.join(second)
        XCTAssertTrue(buddy.isPaired)
        XCTAssertTrue(buddy.hasJoined)
        XCTAssertNil(buddy.trouble)
        await buddy.join(second)
        XCTAssertEqual(PretendRelay.asked, 3, "配上了就不再试")

        // 这一家被停用：凭证扔掉，不再当成配过对
        PretendRelay.status = 401
        PretendRelay.body = #"{"error":"stopped"}"#
        defer { PretendRelay.body = #"{"token":"t"}"# }
        let said = await buddy.check()
        XCTAssertEqual(said, Buddy.explain(.stopped))
        XCTAssertFalse(buddy.isPaired)
    }

    /// 说明读得出来、每一段都有字；版本变了要重新同意。
    func testNoticeNeedsAgreeing() throws {
        let notice = try XCTUnwrap(BuddyNotice.bundled), name = UUID().uuidString, box = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { box.removePersistentDomain(forName: name) }
        XCTAssertFalse(notice.parts.isEmpty)
        for part in notice.parts {
            XCTAssertFalse(part.title.isEmpty || part.text.isEmpty)
            XCTAssertNotNil(UIImage(systemName: part.symbol), part.symbol)
        }
        XCTAssertFalse(BuddyNotice.isAgreed(notice, in: box))
        box.set(notice.version, forKey: BuddyNotice.key)
        XCTAssertTrue(BuddyNotice.isAgreed(notice, in: box))
        box.set(notice.version - 1, forKey: BuddyNotice.key)
        XCTAssertFalse(BuddyNotice.isAgreed(notice, in: box))
        XCTAssertFalse(BuddyNotice.isAgreed(nil, in: box), "说明没带进包里，就不能聊")
    }

    /// 聊够了只管当天，存得下、清得掉；回答里没有就是没到。
    func testRestLastsADay() throws {
        let name = UUID().uuidString, box = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { box.removePersistentDomain(forName: name) }
        let rest = BuddyRest(day: "2026-12-31", why: "day")
        XCTAssertFalse(rest.isOver(on: "2026-12-31"))
        XCTAssertTrue(rest.isOver(on: "2027-01-01"))
        BuddyRest.write(rest, box)
        XCTAssertEqual(BuddyRest.read(box), rest)
        BuddyRest.write(nil, box)
        XCTAssertNil(BuddyRest.read(box))
        let done = try JSONDecoder().decode(BuddyWire.Answer.self, from: Data(#"{"say":[{"zh":"困啦"}],"memory":{},"over":true,"rest":"day"}"#.utf8))
        XCTAssertEqual(done.rest, "day")
        XCTAssertNil(try JSONDecoder().decode(BuddyWire.Answer.self, from: Data(#"{"say":[],"memory":{}}"#.utf8)).rest)
        XCTAssertEqual(BuddyLink.trouble(401, why: "stopped"), .stopped)
        XCTAssertEqual(BuddyLink.trouble(401, why: "device"), .revoked)
        XCTAssertEqual(BuddyLink.trouble(403, why: "agree"), .agree)
        XCTAssertEqual(BuddyLink.trouble(403), .code)
    }

    /// 叫醒中转：只发一次 hello，不成也不出声；没配对就不发。
    func testWakingTheRelay() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PretendRelay.self]
        let link = BuddyLink(keychain: false, session: URLSession(configuration: config))
        PretendRelay.asked = 0
        XCTAssertNil(link.wake())
        PretendRelay.status = 200
        try await link.pair(address: "https://relay.example.com", code: "ABCDEF23")
        for (n, status) in [200, 429, 500, nil].enumerated() {
            PretendRelay.status = status
            await link.wake()?.value
            XCTAssertEqual(PretendRelay.asked, n + 2)
            XCTAssertEqual(PretendRelay.path, "/hello")
        }
        XCTAssertNotNil(link.pass, "没叫醒，配对还在")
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

    // MARK: 英语陪练

    private static let answer = #"{"say":[{"en":"Fly or jump?"}],"memory":{"turns":[],"game":{"name":"moves","step":3,"done":[true,null,1.5],"new":{"a":"b"}}},"record":{"fly":{"2026-12-28":{"free":1}},"_later":[1,"x"]},"action":null,"ready":"fly","reveal":"fish","show":"swim","wait":8,"over":true}"#

    /// 没见过的字段也原样存、原样带回，以后加单元不用改 App。
    func testGameAndRecordGoRoundUntouched() throws {
        let answer = try JSONDecoder().decode(BuddyWire.Answer.self, from: Data(Self.answer.utf8))
        XCTAssertEqual(answer.ready, "fly")
        XCTAssertEqual(answer.reveal, "fish")
        XCTAssertEqual(answer.show, "swim")
        XCTAssertEqual(answer.wait, 8)
        XCTAssertTrue(answer.over)
        XCTAssertNil(answer.action)
        XCTAssertFalse(answer.gentle)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: file) }
        BuddyStore(file: file).change { $0.learned = answer.record }
        let ask = BuddyWire.Ask(heard: "", style: "lively", scene: .init(place: "", time: "", things: [], just: ""), memory: answer.memory,
                                who: .init(en: "bird", zh: "小鸟", color: "红色", can: [], cannot: [], places: []),
                                event: .silence, day: "2026-12-28", record: try XCTUnwrap(BuddyStore(file: file).record.learned))
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ask)) as? NSDictionary)
        let came = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(Self.answer.utf8)) as? NSDictionary)
        XCTAssertEqual(sent["record"] as? NSDictionary, came["record"] as? NSDictionary)
        XCTAssertEqual((sent["memory"] as? NSDictionary)?["game"] as? NSDictionary, (came["memory"] as? NSDictionary)?["game"] as? NSDictionary)
        XCTAssertEqual(sent["event"] as? String, "silence")
        XCTAssertEqual(sent["day"] as? String, "2026-12-28")
    }

    /// 存档里有一条坏了，别的都还在。
    func testOneBadLineDoesNotLoseTheRecord() throws {
        let json = #"{"notes":"?","rounds":[{"she":1},{"she":"你好","rabbit":[]}],"tab":"9.x","learned":{"fly":{}}}"#
        let record = try JSONDecoder().decode(BuddyRecord.self, from: Data(json.utf8))
        XCTAssertEqual(record.rounds.map(\.she), ["你好"])
        XCTAssertEqual(record.tab, "9.x")
        XCTAssertEqual(record.learned, .object(["fly": .object([:])]))
    }

    func testDay() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        XCTAssertEqual(BuddyWire.day(Date(timeIntervalSince1970: 1_798_473_600), in: zone), "2026-12-29", "过了半夜就是新的一天")
        XCTAssertEqual(BuddyWire.day(Date(timeIntervalSince1970: 1_798_473_599), in: zone), "2026-12-28")
    }

    func testParentsSeeWhatSheSaid() throws {
        let json = #"{"fly":{"2026-12-25":{"echo":2},"2026-12-28":{"free":1,"choice":2,"zh":4}},"jump":{"2026-12-27":{"own":1},"2026-12-28":{"own":1}},"swim":{"2026-12-28":{"tap":3}},"odd":7,"none":{"x":{"free":1}}}"#
        let all = BuddyLearned.read(try JSONDecoder().decode(JSON.self, from: Data(json.utf8)), today: "2026-12-28")
        XCTAssertEqual(all.map(\.word), ["fly", "jump", "swim"])
        XCTAssertEqual(all[0].said, 5)
        XCTAssertEqual(all[0].own, 1)
        XCTAssertEqual(all[0].today, 3)
        XCTAssertTrue(all[0].isKept, "隔了三天自己说出来")
        XCTAssertFalse(all[1].isKept, "昨天刚练过不算")
        XCTAssertEqual(all[2].said, 0)
        XCTAssertEqual(BuddyLearned.read(nil, today: "2026-12-28"), [])
    }

    func testPace() {
        let start = Date()
        func after(_ s: Double) -> Date { start.addingTimeInterval(s) }
        var pace = BuddyPace()
        pace.touch(start)
        pace.answered(wait: 8, over: false)
        XCTAssertFalse(pace.isDue(after(20)), "还没说完不计时")
        pace.settle(start)
        XCTAssertFalse(pace.isDue(after(7.9)))
        XCTAssertTrue(pace.isDue(after(8)))
        XCTAssertFalse(pace.isDue(after(9)), "只逗一次")
        pace.settle(start)
        pace.hold()
        XCTAssertFalse(pace.isDue(after(9)), "按着说话不计时")
        pace.settle(after(40))
        XCTAssertFalse(pace.isDue(after(48)), "快收场了不再逗")
        XCTAssertFalse(pace.isTired(after(59)))
        XCTAssertTrue(pace.isTired(after(61)))
        pace.answered(wait: nil, over: false)
        pace.settle(start)
        XCTAssertFalse(pace.isDue(after(30)), "没说要等就安静等她")
    }

    /// 中转真的回过的话，一条条读。Fixtures/buddy 里一个文件是一次聊天：
    /// {"world":"forest","rounds":[{"event":"open","heard":"","answer":{…}}]}，answer 原样是中转回的，只去掉了声音和花费签名。
    func testReadsRealAnswers() throws {
        let folder = Bundle(for: BuddyTests.self).url(forResource: "buddy", withExtension: nil, subdirectory: "Fixtures")
        let files = try folder.map { try FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil) }?.filter { $0.pathExtension == "json" } ?? []
        XCTAssertFalse(files.isEmpty, "录下来的回答没带进来")
        var hasEnded = false
        for file in files {
            let chat = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary), name = file.lastPathComponent
            let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == chat["world"] as? String }, name)
            let words = Set(pack.elements.compactMap { $0.word?.lowercased() })
            for (n, round) in try XCTUnwrap(chat["rounds"] as? [NSDictionary], name).enumerated() {
                let raw = try XCTUnwrap(round["answer"] as? NSDictionary, name), at = "\(name) 第 \(n + 1) 句"
                let answer = try JSONDecoder().decode(BuddyWire.Answer.self, from: JSONSerialization.data(withJSONObject: raw))
                XCTAssertFalse(answer.say.map(\.text).joined().isEmpty, "\(at)：没说话")
                XCTAssertEqual(answer.say.count, (raw["say"] as? [Any])?.count, at)
                // 认不出的动作会被悄悄丢掉，这里要叫出来
                for move in [answer.action?.move, answer.ready, answer.show].compactMap({ $0 }) { XCTAssertNotNil(Command.Move(rawValue: move), "\(at)：不认识的动作 \(move)") }
                for key in ["action", "ready", "reveal", "show", "wait", "record"] where raw[key] != nil && !(raw[key] is NSNull) {
                    let isRead = ["action": answer.action != nil, "ready": answer.ready != nil, "reveal": answer.reveal != nil, "show": answer.show != nil,
                                  "wait": answer.wait != nil, "record": answer.record != nil][key] == true
                    XCTAssertTrue(isRead, "\(at)：\(key) 没读出来")
                }
                if let word = answer.reveal { XCTAssertTrue(words.contains(word.lowercased()), "\(at)：世界里没有 \(word)") }
                // 记忆原样带回去：中转写的每一项都还在
                let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(answer.memory)) as? NSDictionary)
                for (key, value) in try XCTUnwrap(raw["memory"] as? [String: Any], at) where !(value is NSNull) {
                    XCTAssertEqual(sent[key] as? NSObject, value as? NSObject, "\(at)：memory.\(key) 带回去不一样")
                }
                hasEnded = hasEnded || answer.over
            }
        }
        XCTAssertTrue(hasEnded, "没有一次聊到收场")
    }

    /// 真的和一只小动物聊：它先开口；没人理只逗一次；连着点只算一次；睡着等下一句才醒；说完就收场。
    func testCoachRunsAChat() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let keys = [LushSwitch.key, "voiceOn", "buddyOn"], kept = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, old) in zip(keys, kept) { UserDefaults.standard.set(old, forKey: key) } }
        UserDefaults.standard.set(false, forKey: LushSwitch.key)
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" })
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [pack], progressFile: nil)
        model.voiceOn = true
        await model.enter(pack)
        let world = try XCTUnwrap(model.world), buddy = model.buddy
        func pass(_ seconds: Double, until isDone: () -> Bool = { false }) async {
            let start = Date()
            while Date().timeIntervalSince(start) < seconds, !isDone() {
                world.update(dt: 1.0 / 30)
                try? await Task.sleep(nanoseconds: 15_000_000)
            }
        }
        await pass(60) { model.worldVisible }
        XCTAssertTrue(model.worldVisible)
        model.days.leave()
        Demo.paintAll(model) { id, _ in ["rabbit", "tree1", "cat"].contains(id) }
        let rabbit = try XCTUnwrap(pack.element("rabbit"))
        var asks: [BuddyWire.Ask] = [], next = BuddyWire.Answer(say: [], gentle: false, care: [], memory: .init())
        buddy.pretend { ask in
            asks.append(ask)
            var answer = next
            answer.say = [.init(en: "Hi!")]
            answer.audio = Demo.silence(seconds: 1).base64EncodedString()
            answer.memory = ask.memory
            answer.memory.game = .object(["n": .int(asks.count)])
            answer.record = .object(["fly": .object(["2026-12-28": .object(["free": .int(asks.count)])])])
            return answer
        }
        func events() -> [BuddyWire.Event] { asks.map(\.event) }
        next.wait = 1
        // 刚进来可能正在开心、正说着别的，等它有空
        for _ in 0..<20 where !buddy.isActive {
            if !buddy.isComing { _ = buddy.start(rabbit, in: world) }
            await pass(1) { buddy.isActive }
        }
        XCTAssertTrue(buddy.isActive, "开始不了")
        await pass(5) { asks.count >= 1 }
        XCTAssertEqual(events(), [.open], "它先开口")
        XCTAssertEqual(asks.first?.memory.game, .object([:]), "第一次也要带上空的")
        next.wait = nil
        next.action = .init(move: "sleep")
        await pass(6) { asks.count >= 2 }
        await pass(4)
        XCTAssertEqual(events(), [.open, .silence], "没让再等就不再问")
        XCTAssertEqual(asks.last?.heard, "")
        XCTAssertEqual(asks.last?.memory.game, .object(["n": .int(1)]))
        XCTAssertEqual(asks.last?.record, .object(["fly": .object(["2026-12-28": .object(["free": .int(1)])])]))
        XCTAssertTrue(buddy.isNapping, "一直睡到她下一句")
        next.action = nil
        next.reveal = "tree"
        next.ready = "jump"
        XCTAssertTrue(buddy.tapped("rabbit"))
        XCTAssertTrue(buddy.tapped("rabbit"))
        await pass(0.5) { asks.count >= 3 }
        XCTAssertTrue(buddy.tapped("rabbit"))
        await pass(3) { buddy.stage == .ready }
        XCTAssertEqual(events(), [.open, .silence, .tap], "连着点只算一次")
        XCTAssertFalse(buddy.isNapping)
        await pass(5)
        // 叫小猫做动作：会跑就真的去跑，做完放它走；不会飞就只跳一下
        let cat = try XCTUnwrap(world.actors["cat"])
        for (show, isDone) in [("run", true), ("fly", false)] {
            await pass(30) { world.canCome("cat", flying: true) && buddy.stage == .ready }
            next.ready = nil
            next.reveal = "cat"
            next.show = show
            let from = cat.entity.position
            var far: Float = 0, isCalled = false
            XCTAssertTrue(buddy.tapped("rabbit"))
            await pass(1.5) {
                isCalled = isCalled || cat.script != nil
                return isCalled
            }
            XCTAssertEqual(isCalled, isDone, show)
            guard isDone else { continue }
            await pass(12) {
                far = max(far, simd_distance(cat.entity.position, from))
                return cat.script == nil
            }
            XCTAssertGreaterThan(far, 0.1, "小猫没动")
            XCTAssertNil(cat.script, "做完没放它走")
        }
        // 它正说着，她按下去插话：她这句要听进去。先卡一下，让它那边正好醒着
        next = BuddyWire.Answer(say: [], gentle: false, care: [], memory: .init())
        await pass(5) { buddy.stage == .ready }
        XCTAssertTrue(buddy.tapped("rabbit"))
        await pass(3) { buddy.stage == .speaking }
        XCTAssertEqual(buddy.stage, .speaking)
        usleep(120_000)
        buddy.press()
        await pass(0.6)
        XCTAssertEqual(buddy.stage, .hearing, "按着说话，被它说完的那一下打断了")
        buddy.release()
        await pass(5) { asks.last?.event == .say && buddy.stage == .ready }
        // 没听出字：头一次自己请她再说一次，接连第二次才告诉中转
        buddy.pretendEars()
        for count in [asks.count, asks.count + 1] {
            buddy.press()
            await pass(0.6)
            buddy.release()
            await pass(1) { buddy.stage == .speaking }
            await pass(8) { buddy.stage == .ready }
            XCTAssertEqual(buddy.stage, .ready)
            XCTAssertEqual(asks.count, count)
        }
        // 不用按：听到她开口、停下来，就自己去问；没听出字，请她再说一次
        let talk = Array(repeating: Float(0.001), count: 5) + Array(repeating: Float(0.05), count: 8) + Array(repeating: Float(0.001), count: 30)
        let asked = asks.count
        XCTAssertTrue(buddy.isOpen, "轮到她说了，没自己开始听")
        buddy.pretendEars(hearing: "小猫", levels: talk)
        await pass(5) { asks.count > asked }
        XCTAssertEqual(asks.last?.heard, "小猫")
        XCTAssertFalse(buddy.isOpen, "它想的时候、说的时候不收音")
        await pass(5) { buddy.stage == .ready }
        buddy.pretendEars(levels: talk)
        await pass(3) { buddy.stage == .speaking }
        await pass(8) { buddy.stage == .ready }
        XCTAssertEqual(asks.count, asked + 1)
        XCTAssertTrue(buddy.isOpen)
        // 自动听到一半按住了：停多久都等她松手，只问一次
        buddy.pretendEars(hearing: "小狗", levels: talk + Array(repeating: Float(0.001), count: 60))
        await pass(3) { buddy.stage == .hearing }
        buddy.press()
        await pass(2)
        XCTAssertEqual(buddy.stage, .hearing, "按着的时候，停顿不能算说完")
        XCTAssertEqual(asks.count, asked + 1)
        buddy.release()
        await pass(3) { asks.count > asked + 1 }
        await pass(5) { buddy.stage == .ready }
        XCTAssertEqual(asks.count, asked + 2)
        XCTAssertEqual(asks.last?.heard, "小狗")
        buddy.pretendEars(hearing: "我们来玩吧")
        next.over = true
        buddy.press()
        await pass(0.6)
        buddy.release()
        await pass(5) { !buddy.isActive }
        XCTAssertEqual(events(), [.open, .silence, .tap, .tap, .tap, .tap, .say, .silence, .say, .say, .say])
        XCTAssertEqual(asks.last?.heard, "我们来玩吧")
        XCTAssertFalse(buddy.isActive, "聊完了没收场")
        XCTAssertFalse(buddy.isOpen, "收场了麦克风还开着")
        XCTAssertNotNil(buddy.store.record.learned)
        buddy.forget()
        XCTAssertNil(buddy.store.record.learned, "清空时练习记录也清掉")
        // 系统的听写坏了：不当成她没说话，去睡觉，告诉家长开哪里
        next = BuddyWire.Answer(say: [], gentle: false, care: [], memory: .init())
        for _ in 0..<20 where !buddy.isActive {
            if !buddy.isComing { _ = buddy.start(rabbit, in: world) }
            await pass(1) { buddy.isActive }
        }
        await pass(10) { buddy.stage == .ready }
        XCTAssertEqual(buddy.stage, .ready)
        let count = asks.count
        buddy.pretendEars(fault: .init(domain: "kLSRErrorDomain", code: 201))
        buddy.press()
        await pass(0.6)
        buddy.release()
        await pass(3) { buddy.stage == .asleep }
        XCTAssertEqual(buddy.stage, .asleep)
        XCTAssertEqual(asks.count, count, "不能当成她没说话去问中转")
        XCTAssertTrue(buddy.deaf?.contains("启用听写") == true)
        buddy.heard("cat")
        XCTAssertNil(buddy.deaf, "听到了就不再提醒")
    }

    /// 只看响度，判断她开口、说完。
    func testGate() {
        /// 一段段放：(响度, 几秒)。返回第几秒开口、第几秒算说完。
        func play(_ parts: [(Float, Double)], _ gate: inout BuddyGate) -> (began: Double?, ended: Double?) {
            var time = 0.0, began: Double?
            for (loud, seconds) in parts {
                for _ in 0..<Int((seconds / 0.02).rounded()) {
                    time += 0.02
                    switch gate.hear(loud, 0.02) {
                    case .none, .paused, .resumed: break
                    case .began: began = time
                    case .ended: return (began, time)
                    }
                }
            }
            return (began, nil)
        }
        var gate = BuddyGate()
        XCTAssertNil(play([(0.001, 30)], &gate).began, "没人说话")
        gate = BuddyGate()
        XCTAssertNil(play([(0.001, 1), (0.3, 0.1), (0.001, 3)], &gate).began, "关门声不算")
        gate = BuddyGate()
        let slow = play([(0.001, 1), (0.03, 0.8), (0.001, 1.3), (0.03, 0.8), (0.001, 5)], &gate)
        XCTAssertEqual(slow.began ?? 0, 1.2, accuracy: 0.1)
        XCTAssertEqual(slow.ended ?? 0, 3.9 + BuddyGate.pause, accuracy: 0.15, "句子中间停一下，不能抢话")
        gate = BuddyGate()
        let short = play([(0.001, 1), (0.03, 0.3), (0.001, 5)], &gate)
        XCTAssertEqual(short.ended ?? 0, 1.3 + BuddyGate.longPause, accuracy: 0.15, "才说了一点点，多等一会儿")
        gate = BuddyGate()
        XCTAssertNotNil(play([(0.001, 1), (0.008, 0.6), (0.001, 5)], &gate).ended, "小声说也听得到")
        gate = BuddyGate()
        let fan = play([(0.05, 30)], &gate)
        XCTAssertNotNil(fan.began)
        XCTAssertLessThan(fan.ended ?? 99, BuddyGate.longest + 1, "一直吵也会停")
        gate = BuddyGate(floor: gate.floor)
        XCTAssertNil(play([(0.05, 20)], &gate).began, "吵惯了就不再乱接")
        gate = BuddyGate()
        var chatter: [(Float, Double)] = [(0.001, 1)]
        for _ in 0..<60 { chatter += [(0.05, 0.5), (0.001, 0.3)] }
        XCTAssertEqual(play(chatter, &gate).ended ?? 0, 1 + BuddyGate.longest, accuracy: 0.3, "说个不停，到时间就先答")
        XCTAssertTrue(gate.isTooLong)
        // 停一下就先认；又接着说，先认的要作废，不能算说完
        gate = BuddyGate()
        var events: [BuddyGate.Event] = []
        for (loud, count) in [(Float(0.001), 50), (Float(0.03), 40), (Float(0.001), 50), (Float(0.03), 40), (Float(0.001), 100)] {
            for _ in 0..<count where events.last != .ended {
                let event = gate.hear(loud, 0.02)
                if event != .none { events.append(event) }
            }
        }
        XCTAssertEqual(events, [.began, .paused, .resumed, .paused, .ended])
    }

    /// 录音一段段接起来，换成听写要的格式，长短不变、声音还在。
    func testTapeIsJoined() throws {
        let from = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1))
        let to = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true))
        var tape: [AVAudioPCMBuffer] = []
        for n in 0..<50 {
            let one = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 960)), samples = try XCTUnwrap(one.floatChannelData?[0])
            one.frameLength = 960
            for i in 0..<960 {
                let turn: Float = Float(n * 960 + i) * 440 / 48000
                samples[i] = 0.5 * sin(turn * 2 * Float.pi)
            }
            tape.append(one)
        }
        let whole = try XCTUnwrap(BuddyDictation.join(tape, as: to)), samples = try XCTUnwrap(whole.int16ChannelData?[0])
        XCTAssertEqual(Double(whole.frameLength), 16000, accuracy: 200)
        XCTAssertGreaterThan((0..<Int(whole.frameLength)).map { abs(Int(samples[$0])) }.max() ?? 0, 12000)
        XCTAssertNil(BuddyDictation.join([], as: to))
    }

    /// 没说话和听写坏了要分得开；听出一种语言就能用；记录里不写她说的话。
    func testHearingFaults() {
        let closed = HearingFault(domain: "kLSRErrorDomain", code: 201), silent = HearingFault(domain: "kAFAssistantErrorDomain", code: 1110)
        let broken = HearingFault(domain: "kLSRErrorDomain", code: 300)
        let cat = BuddyEars.Outcome(heard: .init(text: "小猫", sure: 0.9))
        XCTAssertEqual(BuddyEars.fault(zh: .init(fault: closed), en: .init(fault: closed)), closed)
        XCTAssertEqual(BuddyEars.fault(zh: .init(fault: broken), en: .init(fault: closed)), closed)
        XCTAssertEqual(BuddyEars.fault(zh: .init(fault: silent), en: .init(fault: broken)), broken)
        XCTAssertNil(BuddyEars.fault(zh: .init(fault: silent), en: .init(fault: silent)), "只是没说话")
        XCTAssertNil(BuddyEars.fault(zh: cat, en: .init(fault: broken)), "听出一种就能用")
        XCTAssertTrue(broken.advice.contains("300"))
        XCTAssertFalse(cat.brief.contains("小猫"))
        XCTAssertEqual(BuddyEars.swell(0), 0)
        XCTAssertGreaterThan(BuddyEars.swell(0.01), 0.3, "小声说话也看得出在动")
        XCTAssertEqual(BuddyEars.swell(1), 1)
    }
}

/// 假的中转：不联网。status 是 nil 时当成没有网。
private final class PretendRelay: URLProtocol {
    static var status: Int?
    static var asked = 0
    static var path: String?
    static var body = #"{"token":"t"}"#

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.asked += 1
        Self.path = request.url?.path
        guard let status = Self.status, let url = request.url,
              let reply = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        client?.urlProtocol(self, didReceive: reply, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
