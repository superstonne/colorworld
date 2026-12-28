import XCTest
@testable import ColorWorld

/// 数字和方位：什么时候问、怎么说、平时怎么念。用森林改几个字段当成新世界，不改森林本身。
@MainActor
final class NumberTests: XCTestCase {
    private var book: LanguageBook!
    private var day = 100

    override func setUp() async throws {
        book = LanguageBook(file: nil)
        day = 100
        book.today = { [unowned self] in self.day }
    }

    private func park(_ change: [String: [String: Any]], rungs: [String] = ["word", "number", "place"], from id: String = "forest", asks: String = "heroNames") throws -> WorldPack {
        let forest = try XCTUnwrap(WorldPack.bundled().first { $0.id == id })
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: forest.folder.appendingPathComponent("world.json"))) as? [String: Any])
        let elements = try XCTUnwrap(json["elements"] as? [[String: Any]])
        json["elements"] = elements.map { e in e.merging(change[e["id"] as? String ?? ""] ?? [:]) { $1 } }
        json["lesson"] = ["rungs": rungs, "prompts": ["Find the {}.", "Where is the {}?"],
                          "door": ["opens": "heroesAwake", "asks": asks, "questions": 3]] as [String: Any]
        return try JSONDecoder().decode(WorldPack.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func usual() throws -> WorldPack {
        try park(["apple": ["count": 3], "banana": ["word": "apple", "count": 2],
                  "flower1": ["where": ["on": "bridge"]], "leaves": ["where": ["under": "bridge"]]])
    }

    private func learn(_ words: [String]) {
        for w in words { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        day += 1
        for w in words { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
    }

    /// 没登记数量和位置的老世界，不多问也不多一道门。
    func testOldWorldsAreNotTouched() throws {
        for pack in WorldPack.bundled() where ["forest", "rainbow"].contains(pack.id) {
            XCTAssertTrue(pack.elements.allSatisfy { $0.count == nil && $0.where == nil })
            for rung in [Ladder.Rung.number, .place] {
                XCTAssertTrue(Ladder.keys(rung, in: pack).isEmpty)
                XCTAssertFalse(Ladder.isOpen(rung, in: pack, book: book))
            }
        }
    }

    func testNumbersNeedTwoGroupsAndAKnownName() throws {
        let world = try usual()
        XCTAssertTrue(Ladder.questions(.number, in: world, book: book, painted: [:]).isEmpty, "名字还不会，不问数字")
        learn(["apple"])
        let asked = Ladder.questions(.number, in: world, book: book, painted: [:])
        XCTAssertEqual(asked.map(\.prompt), ["Find two apples.", "Find three apples."])
        XCTAssertEqual(asked.map(\.targets), [["banana"], ["apple"]])
        XCTAssertEqual(asked.last?.word, "number:three")
        XCTAssertEqual(asked.last?.skills, ["apple"])
        XCTAssertEqual(asked.last?.chinese, "三个\(world.element("apple")?.chinese ?? "?")")
        let single = try park(["apple": ["count": 3]])
        XCTAssertTrue(Ladder.questions(.number, in: single, book: book, painted: [:]).isEmpty, "只有一组，听到 apple 就猜得对，不算听懂数字")
    }

    /// 三个里面也有一个，问 one 时点哪组都说得通，所以只念不问。
    func testOneIsOnlyHeard() throws {
        learn(["flower"])
        let world = try park(["flower1": ["count": 3], "flower2": ["count": 1]])
        XCTAssertEqual(Ladder.questions(.number, in: world, book: book, painted: [:]).map(\.prompt), ["Find three flowers."])
        XCTAssertEqual(Ladder.spotted(try XCTUnwrap(world.element("flower2")), color: nil, waking: false, in: world, book: book)?.en, "One flower!")
    }

    /// 两棵树都叫 tree，听不出是哪棵，放在哪棵上都算对。
    func testSameNameCountsAsOnePlace() throws {
        for c in ["tap", "paint", "wake"] { book.heard("tree", in: c) }
        let world = try park(["flower1": ["where": ["on": "tree1"]], "flower2": ["where": ["under": "tree1"]], "flower3": ["where": ["on": "tree2"]]])
        XCTAssertEqual(Ladder.questions(.place, in: world, book: book, painted: [:]).map(\.targets), [["flower1", "flower3"], ["flower2"]])
    }

    /// 老是答错也不能把宝石挡在后面。
    func testMissedNumbersDoNotHoldBackGems() throws {
        let rainbow = try XCTUnwrap(WorldPack.bundled().first { $0.id == "rainbow" })
        let world = try park(["garden1": ["count": 3, "where": ["on": "gate"]], "garden2": ["count": 2, "where": ["under": "gate"]]],
                             rungs: rainbow.lesson.rungs.map { "\($0)" } + ["number", "place"], from: "rainbow", asks: "gems")
        for w in world.coreWords + ["gate"] { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
        // 花先会了，大小一会就轮到数字；不然花碰巧一直没问到，门开了也没问过数字
        learn(["flower"])
        var days = 0, variant = 0, missed = 0
        while !Ladder.isReadyForChallenge(world, book: book), days < 60 {
            for _ in 0..<9 {
                guard let quest = Quest.task(world: world, book: book, variant: variant), let now = quest.current else { break }
                variant += 1
                if [.number, .place].contains(now.rung) {
                    missed += 1
                    _ = quest.answer(element: "x", word: "x")
                }
                _ = quest.answer(element: try XCTUnwrap(now.targets.first), word: nil)
            }
            day += 1
            days += 1
        }
        XCTAssertGreaterThan(missed, 0)
        XCTAssertLessThan(days, 20)
    }

    func testSizeAndColorAreStillHeard() throws {
        learn(["tree"])
        let world = try park(["tree1": ["size": "big", "where": ["on": "bridge"]]]), tree = try XCTUnwrap(world.element("tree1"))
        book.heard("bridge", in: "tap")
        var said = Set<String>()
        for _ in 0..<4 {
            let line = try XCTUnwrap(Ladder.spotted(tree, color: nil, waking: false, in: world, book: book))
            said.insert(line.en)
            for one in line.heard { book.heard(one, in: "tap") }
        }
        XCTAssertEqual(said, ["The tree is on the bridge!", "A big tree!"])
    }

    func testPlacesNeedTwoWaysAroundOneThing() throws {
        let world = try usual()
        XCTAssertTrue(Ladder.questions(.place, in: world, book: book, painted: [:]).isEmpty, "bridge 还没听过")
        for c in ["tap", "paint", "wake"] { book.heard("bridge", in: c) }
        let asked = Ladder.questions(.place, in: world, book: book, painted: [:])
        XCTAssertEqual(asked.map(\.prompt), ["What is on the bridge?", "What is under the bridge?"])
        XCTAssertEqual(asked.map(\.targets), [["flower1"], ["leaves"]])
        XCTAssertEqual(asked.last?.cheer, "Under the bridge!")
        let one = try park(["flower1": ["where": ["on": "bridge"]], "leaves": ["where": ["on": "bridge"]]])
        XCTAssertTrue(Ladder.questions(.place, in: one, book: book, painted: [:]).isEmpty)
    }

    func testPlacesWaitForNumbers() throws {
        let world = try usual()
        XCTAssertTrue(Ladder.isOpen(.number, in: world, book: book))
        XCTAssertFalse(Ladder.isOpen(.place, in: world, book: book))
        learn(["number:two"])
        XCTAssertTrue(Ladder.isOpen(.place, in: world, book: book), "数字会了一半")
    }

    /// 真的会轮到，不只是列得出来。
    func testTheyComeUpInPlay() throws {
        let world = try usual()
        learn(world.coreWords)
        for c in ["tap", "paint", "wake"] { book.heard("bridge", in: c) }
        var seen = Set<String>()
        for k in 0..<60 {
            guard let q = Ladder.next(in: world, book: book, painted: [:], variant: k) else { day += 1; continue }
            seen.insert(q.word)
            for w in [q.word] + q.skills { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
            if k % 5 == 4 { day += 1 }
        }
        XCTAssertTrue(seen.isSuperset(of: ["number:two", "number:three", "place:on", "place:under"]), "\(seen)")
        XCTAssertEqual(Ladder.report(world, book: book).filter { [.number, .place].contains($0.rung) }.map(\.total), [2, 2])
    }

    func testGroupsAreNamedInThePlural() throws {
        let world = try usual(), apples = try XCTUnwrap(world.element("apple")), flower = try XCTUnwrap(world.element("flower1"))
        func say(_ e: WorldPack.Element, _ color: String? = nil, waking: Bool = false) -> String? {
            Ladder.spotted(e, color: color, waking: waking, in: world, book: book)?.en
        }
        XCTAssertEqual(say(apples), "Apples!")
        XCTAssertEqual(say(apples, "#ff3b30", waking: true), "Red apples!")
        XCTAssertNil(say(flower), "名字还不熟，先只念名字")
        learn(["apple", "flower"])
        XCTAssertEqual(say(apples), "Three apples!")
        XCTAssertNil(say(flower), "桥还没听过")
        book.heard("bridge", in: "tap")
        XCTAssertEqual(say(flower), "The flower is on the bridge!")
        XCTAssertEqual(world.asking("apple", variant: 1).prompt, "Where are the apples?")
        XCTAssertEqual(world.asking("flower", variant: 1).prompt, "Where is the flower?")
    }

    func testWords() {
        XCTAssertEqual(["balloon", "leaf", "fish", "butterfly", "boy", "box", "ice cream"].map(Count.plural),
                       ["balloons", "leaves", "fish", "butterflies", "boys", "boxes", "ice creams"])
        XCTAssertEqual(Count.phrase(10, "star"), "ten stars")
        XCTAssertEqual(Count.phraseChinese(2, "flower", name: "花"), "两朵花")
        XCTAssertEqual(Count.thats("three balloons"), "Those are three balloons!")
        XCTAssertEqual(Count.thats("one balloon"), "That's one balloon!")
        XCTAssertEqual(Count.thats("blue milk"), "That's blue milk!")
        XCTAssertEqual(["ball", "apple", "milk", "sun", "blocks"].map { Voice.itIs($0) }, ["It's a ball", "It's an apple", "It's milk", "It's the sun", "They're blocks"])
        XCTAssertEqual(Voice.itIs("fish", isMany: true), "They're fish")
        XCTAssertEqual(Voice.itIs("balloon", isMany: true), "They're balloons")
        XCTAssertEqual(Count.thats("apple"), "That's an apple!")
    }
}
