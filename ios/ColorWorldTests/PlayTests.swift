import XCTest
@testable import ColorWorld

/// 喂食、看谁在做动作。
@MainActor
final class PlayTests: XCTestCase {
    private var book: LanguageBook!
    private var day = 100
    private let actors = ["rabbit": "hop", "cat": "walk", "dog": "walk", "bird": "fly"]

    override func setUp() async throws {
        book = LanguageBook(file: nil)
        day = 100
        book.today = { [unowned self] in self.day }
    }

    private func pack(_ id: String) throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == id }) }

    private func hear(_ words: [String]) {
        for w in words { for c in ["tap", "paint", "wake"] { book.heard(w, in: c) } }
    }

    private func learn(_ words: [String]) {
        hear(words)
        day += 1
        for w in words { book.answered(w, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false) }
    }

    /// 接连出 count 题里要演的那些。
    private func plays(in world: WorldPack, _ here: Ladder.Here, count: Int = 40) -> [Quest.Question] {
        (0..<count).compactMap { Ladder.next(in: world, book: book, painted: [:], here: here, variant: $0) }.filter { $0.play != nil }
    }

    private func gives(_ questions: [Quest.Question]) -> [Give] { questions.compactMap(\.give) }

    // MARK: 动作

    func testActionsWaitUntilTheyAreFamiliar() throws {
        let forest = try pack("forest"), here = Ladder.Here(actors: actors)
        hear(["rabbit", "cat", "dog", "bird"])
        XCTAssertTrue(plays(in: forest, here).isEmpty, "动作词没听熟，不问")
        for _ in 0..<Ladder.familiar { book.heard("say:jump", in: "tap") }
        let asked = plays(in: forest, here)
        XCTAssertFalse(asked.isEmpty)
        for q in asked {
            guard case .act(let command, let who) = q.play else { return XCTFail("只有动作可以问") }
            XCTAssertEqual(command, "jump")
            XCTAssertEqual(q.prompt, "Who is jumping?")
            XCTAssertEqual(q.targets, [who], "只有一只在做")
            XCTAssertEqual(q.lights, [who])
        }
        XCTAssertTrue(plays(in: forest, .init(actors: ["rabbit": "hop"])).isEmpty, "只有一只，不用问是谁")
        XCTAssertTrue(plays(in: forest, .nobody).isEmpty)
    }

    /// 跑、飞、游平时也在做，一眼分不清，不拿来问。
    func testOnlyClearActionsAreAsked() throws {
        XCTAssertEqual(Set(Command.shown.map(\.id)), ["jump", "sleep", "dance", "spin"])
        let commands = try XCTUnwrap(TalkContent.bundled).commands
        for c in commands where c.doing != nil {
            XCTAssertEqual(c.telling(heard: 0).en, c.say + "!", "先只说动作")
            XCTAssertEqual(c.telling(heard: Ladder.familiar).en, "I'm \(c.doing ?? "")!")
        }
    }

    /// 放出它的画就等于告诉她答案。
    func testActionHelpDoesNotGiveItAway() throws {
        for _ in 0..<Ladder.familiar { book.heard("say:jump", in: "tap") }
        let question = try XCTUnwrap(plays(in: try pack("forest"), .init(actors: actors)).first)
        let q = Quest(kind: .task, world: "forest", questions: [question], book: book)
        XCTAssertFalse(q.helpPlan(chinese: .needed).contains { $0.help == .picture })
        XCTAssertEqual(q.helpPlan(chinese: .needed).last?.help, .finger, "最后总能找到")
    }

    // MARK: 喂食

    /// 一步比一步多听一样；前面两步自己会了，才两样一起听。
    func testFeedingAddsOneThingAtATime() throws {
        let forest = try pack("forest"), here = Ladder.Here(actors: actors, foods: Food.all.map(\.word))
        XCTAssertTrue(plays(in: forest, here).isEmpty, "吃的一样都没听熟")
        hear(["apple", "banana"])
        XCTAssertEqual(Set(gives(plays(in: forest, here)).map(\.stage)), [.what], "动物的名字还不会，不问给谁")
        learn(["rabbit", "cat"])
        XCTAssertEqual(Set(gives(plays(in: forest, here)).map(\.stage)), [.what], "先问给什么")
        book.answered(Give.Stage.what.key, correct: false, firstTry: true, hinted: false, picked: "banana", inChallenge: false)
        XCTAssertEqual(Set(gives(plays(in: forest, here)).map(\.stage)), [.who], "问过了再问给谁，答错也不卡住")
        book.answered(Give.Stage.who.key, correct: false, firstTry: true, hinted: false, picked: "apple", inChallenge: false)
        XCTAssertEqual(Set(gives(plays(in: forest, here)).map(\.stage)), [.what, .who], "之后轮着来")
        learn([Give.Stage.what.key, Give.Stage.who.key])
        let asked = plays(in: forest, here)
        XCTAssertEqual(gives(asked).first?.stage, .both, "新开的先来")
        XCTAssertTrue(plays(in: forest, here).contains { $0.give?.stage == .both })
        for q in asked {
            guard let give = q.give else { continue }
            XCTAssertTrue(give.tray.contains(give.food))
            XCTAssertEqual(Set(give.tray).count, give.tray.count)
            XCTAssertTrue(give.tray.allSatisfy { ["apple", "banana"].contains($0) }, "没听熟的不摆出来")
            XCTAssertEqual(give.tray.count == 1, give.stage == .who)
            XCTAssertTrue(give.who.allSatisfy { actors[$0] != nil })
        }
    }

    func testGivingItToSomeoneElseIsNotRight() {
        let give = Give(stage: .both, food: "apple", who: ["rabbit"], tray: ["apple", "banana"])
        let question = Quest.Question(word: Give.Stage.both.key, prompt: "Give the rabbit an apple.", targets: give.answers, skills: ["apple", "rabbit"], rung: .give, play: .give(give))
        let q = Quest(kind: .task, world: "forest", questions: [question], book: book)
        XCTAssertEqual(q.answer(element: give.answer("banana", to: "rabbit"), word: "banana"), .other(word: "banana"))
        XCTAssertEqual(q.answer(element: give.answer("apple", to: "cat"), word: "apple"), .other(word: "apple"))
        guard case .correct = q.answer(element: give.answer("apple", to: "rabbit"), word: "apple") else { return XCTFail("给对了") }
        XCTAssertTrue(q.isOver)
    }

    /// 两只鸟都叫 bird，给哪只都对。
    func testEitherBirdWillDo() throws {
        let rainbow = try pack("rainbow")
        hear(["apple", "banana"])
        learn(["bird"])
        book.answered(Give.Stage.what.key, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        let here = Ladder.Here(actors: ["bird_big": "fly", "bird_small": "fly", "unicorn": "walk"], foods: ["apple", "banana"])
        let who = try XCTUnwrap(gives(plays(in: rainbow, here)).first { $0.stage == .who })
        XCTAssertEqual(Set(who.who), ["bird_big", "bird_small"])
        XCTAssertEqual(who.answers.count, 2)
        // 小鸟正飞着，请不来站好，喂它也算对；没涂好的不算
        let busy = Ladder.Here(actors: ["bird_big": "fly", "unicorn": "walk"], foods: ["apple", "banana"], awake: ["bird_big", "bird_small", "unicorn"])
        XCTAssertEqual(try XCTUnwrap(gives(plays(in: rainbow, busy)).first { $0.stage == .who }).who, ["bird_big", "bird_small"])
        let blank = Ladder.Here(actors: ["bird_big": "fly", "unicorn": "walk"], foods: ["apple", "banana"], awake: ["bird_big", "unicorn"])
        XCTAssertEqual(try XCTUnwrap(gives(plays(in: rainbow, blank)).first { $0.stage == .who }).who, ["bird_big"])
    }

    /// 听懂一句，里面的名字和吃的都算练过；没听熟的名字也能靠喂食往上走。
    func testFeedingTeachesTheNames() throws {
        hear(["apple", "banana", "rabbit", "cat"])
        book.answered(Give.Stage.what.key, correct: true, firstTry: true, hinted: false, picked: nil, inChallenge: false)
        day += 1
        let here = Ladder.Here(actors: actors, foods: ["apple", "banana"])
        let question = try XCTUnwrap(plays(in: try pack("forest"), here).first { $0.give?.stage == .who })
        let noun = try XCTUnwrap(question.skills.first)
        XCTAssertEqual(book.level(noun), .m2)
        let q = Quest(kind: .task, world: "forest", questions: [question], book: book)
        _ = q.answer(element: try XCTUnwrap(question.targets.first), word: nil)
        XCTAssertGreaterThanOrEqual(book.level(noun), .m4)
    }

    /// 都会了的旧题不挡路：一题里还不会的词多的先问。
    func testQuestionsThatTeachMoreComeFirst() throws {
        let rainbow = try pack("rainbow")
        learn(["bird"])
        hear(["tree"])
        day += 20      // bird 早就到期了
        XCTAssertEqual(Ladder.next(in: rainbow, book: book, painted: [:], variant: 2)?.word, "tree")
    }

    /// 「找一找」只占一半左右，彩虹王国的宝石照样往上走。
    func testHalfOfTheTasksArePlay() throws {
        let forest = try pack("forest")
        learn(["rabbit", "cat", "dog", "bird"])
        hear(["apple", "banana", "say:jump", "say:sleep"])
        let here = Ladder.Here(actors: actors, foods: Food.all.map(\.word))
        XCTAssertEqual(plays(in: forest, here, count: 40).count, 20)
        let rainbow = try pack("rainbow")
        XCTAssertEqual(plays(in: rainbow, .init(actors: ["unicorn": "walk", "bird_big": "fly"], foods: ["apple", "banana"]), count: 40).count, 10, "还要学宝石，玩的少一点")
        XCTAssertTrue(plays(in: forest, here, count: 8).contains { $0.rung == .act })
        XCTAssertTrue(plays(in: forest, here, count: 8).contains { $0.rung == .give })
    }
}
