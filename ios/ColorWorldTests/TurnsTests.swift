import RealityKit
import XCTest
@testable import ColorWorld

/// 各种玩法不打架：台上一次只有一件事，孩子自己的动作最大，没人理的会自己收场。
@MainActor
final class TurnsTests: XCTestCase {
    typealias Busy = Turns.Busy

    // MARK: 规则表

    private let stage: [(name: String, busy: Busy)] = [
        ("看不到世界", .covered), ("门", .passage), ("画板", .board), ("活过来", .awakening), ("题目", .quest),
        ("开口说", .talk), ("许愿", .wish), ("惊喜", .day), ("小人换装", .kid), ("小动物穿衣服", .wear), ("种菜", .garden), ("喷泉", .spring), ("照镜子", .mirror), ("大游行", .parade), ("它在做什么", .doing), ("帐篷里是谁", .tent), ("迎接客人", .welcome), ("潜水艇巡游", .patrol), ("水果宴", .feast), ("帮忙的小故事", .tale), ("一起收拾", .tidy), ("玩具房", .toys), ("星空电影", .movie), ("画出来玩", .draw),
    ]

    func testNothingStartsWhileTheStageIsTaken() {
        for play in Turns.Play.allCases {
            XCTAssertTrue(Turns.may(play, []), "没事的时候 \(play) 可以来")
            for one in stage { XCTAssertFalse(Turns.may(play, one.busy), "\(one.name)的时候 \(play) 不能来") }
        }
    }

    /// 会自己找上孩子的，都等她手上忙完、别人说完。
    func testPlaysThatComeToHerWaitForHer() {
        for play in [Turns.Play.day, .door, .task, .wish, .invitation, .kid] {
            for busy in [Busy.pen, .brush, .opening, .held, .speech, .relay, .pointing] {
                XCTAssertFalse(Turns.may(play, busy), "\(play) 要等 \(busy.rawValue)")
            }
        }
    }

    /// 几样一起到点：谁先问到谁上台，后面的都得等。
    func testOnlyOneStartsWhenAllAreDue() {
        let mine: [(play: Turns.Play, busy: Busy)] = [(.day, .day), (.door, .passage), (.task, .quest), (.wish, .wish), (.invitation, .talk), (.kid, .kid), (.wear, .wear)]
        for first in mine.indices {
            var now: Busy = [], started: [Turns.Play] = []
            for one in mine[first...] + mine[..<first] where Turns.may(one.play, now) {
                now.insert(one.busy)
                started.append(one.play)
            }
            XCTAssertEqual(started, [mine[first].play])
        }
    }

    /// 惊喜等着来的时候别的都让它，它自己不会被自己拦住。
    func testTheDailySurpriseGoesFirst() {
        XCTAssertTrue(Turns.may(.day, .dayNext))
        for play in Turns.Play.allCases where ![.day, .sleep, .invite].contains(play) { XCTAssertFalse(Turns.may(play, .dayNext), "\(play)") }
        XCTAssertTrue(Turns.may(.sleep, .bedtime), "已经开始困了，还要接着一只只睡")
    }

    /// 她自己点按钮时，不因为有人正说着话就不理她。
    func testHerOwnButtonDoesNotWaitForSpeech() {
        XCTAssertTrue(Turns.may(.talk, [.speech, .relay]))
        XCTAssertFalse(Turns.may(.invitation, .speech))
    }

    func testWhatIsOnStageStopsForOthersButNotItself() {
        for one in stage {
            XCTAssertFalse(Turns.mustStop(one.busy, one.busy), one.name)
            for other in stage where other.busy != one.busy { XCTAssertTrue(Turns.mustStop(one.busy, [one.busy, other.busy]), "\(one.name)要让\(other.name)") }
        }
        XCTAssertTrue(Turns.mustStop(.day, [.day, .opening]), "马上要进画板了")
        XCTAssertFalse(Turns.mustStop(.day, [.day, .speech, .pen, .story]))
    }

    /// 小任务没有返回按钮：答过一次就走开的，也要自己收起来。
    func testTasksEndByThemselves() {
        XCTAssertFalse(Turns.isIgnored(isPlay: false, quiet: 20))
        XCTAssertTrue(Turns.isIgnored(isPlay: false, quiet: 26))
        XCTAssertFalse(Turns.isIgnored(isPlay: true, quiet: 26))
        XCTAssertTrue(Turns.isIgnored(isPlay: true, quiet: 31))
    }

    // MARK: 声音

    private func makeModel(_ packs: [WorldPack] = []) -> AppModel {
        AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                 book: LanguageBook(file: nil), packs: packs, progressFile: nil)
    }

    /// 听她说话、休息，谁先结束都不会把声音错开。
    func testSoundComesBackOnlyWhenEverythingIsOver() {
        let model = makeModel()
        model.isListening = true
        XCTAssertFalse(model.sound.enabled)
        XCTAssertFalse(model.voice.enabled)
        model.beginRest()
        model.isListening = false
        XCTAssertFalse(model.sound.enabled, "还在休息")
        XCTAssertEqual(model.voice.enabled, model.voiceOn, "「让眼睛休息一下吧」这句要能说")
        model.say("Hello!")
        XCTAssertFalse(model.voice.isBusy, "休息时别的话不说")
        model.endRest()
        XCTAssertEqual(model.sound.enabled, model.soundOn)
    }

    // MARK: 真的进一个世界

    private func forest() throws -> WorldPack { try XCTUnwrap(WorldPack.bundled().first { $0.id == "forest" }) }

    func testHerOwnActionsWin() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        // 只看先后，不用等实景画面
        let was = UserDefaults.standard.object(forKey: LushSwitch.key)
        UserDefaults.standard.set(false, forKey: LushSwitch.key)
        defer { UserDefaults.standard.set(was, forKey: LushSwitch.key) }
        let model = makeModel(WorldPack.bundled())
        await model.enter(try forest())
        let world = try XCTUnwrap(model.world), tree = try XCTUnwrap(world.pack.element("tree1"))
        for _ in 0..<1200 where !model.worldVisible {
            world.update(dt: 1.0 / 30)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(model.worldVisible)

        // 答题的时候：别的都不来；去涂色，题目就收起来
        model.demoTask(word: "rabbit")
        XCTAssertNotNil(model.quest)
        for play in Turns.Play.allCases { XCTAssertFalse(model.may(play), "答题时 \(play)") }
        XCTAssertFalse(model.offerWish())
        XCTAssertFalse(model.talk.talk())
        XCTAssertEqual(world.relay.isStageTaken?(), true)
        model.open(tree)
        XCTAssertNotNil(model.board)
        XCTAssertNil(model.quest, "画板下面不留着题目")
        model.closeBoard()

        // 点了没涂的主角，马上要进画板：这时不出题；她拖开了就不进了
        model.tapped(try XCTUnwrap(world.entities["rabbit"]))
        XCTAssertTrue(model.isOpening)
        XCTAssertFalse(model.may(.task))
        XCTAssertFalse(model.may(.door))
        model.worldTouched()
        XCTAssertFalse(model.isOpening)

        // 挑战里不会突然进画板，小故事马上散
        model.startChallenge()
        XCTAssertEqual(model.quest?.kind, .challenge)
        model.open(tree)
        XCTAssertNil(model.board)
        XCTAssertFalse(model.may(.story))
        if case .now = try XCTUnwrap(world.stories.isSomeoneWaiting)() {} else { XCTFail("挑战开始，小故事要马上散") }
        model.leaveQuest()

        // 休息回来，题目还在，再念一遍
        model.demoTask(word: "rabbit")
        model.beginRest()
        XCTAssertFalse(model.voice.isBusy)
        model.endRest()
        XCTAssertNotNil(model.quest)
        XCTAssertEqual(model.voice.isBusy, model.voiceOn, "再念一遍题目")

        // 打开「我的创作」：题目不留在下面
        model.openCreations(from: .center)
        XCTAssertNil(model.quest)
        XCTAssertFalse(model.may(.story))
        model.closeCreations()
    }

    // MARK: 动物

    private static let step: Float = 1.0 / 60

    private func run(_ world: World3D, _ seconds: Float) { for _ in 0..<Int(seconds / Self.step) { world.update(dt: Self.step) } }

    private func awakeForest() async throws -> World3D {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try forest(), world = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        for id in world.actors.keys {
            let sheet = try XCTUnwrap(pack.element(id).flatMap { pack.sheet(for: $0) })
            world.wakeNow(id, image: try XCTUnwrap(PaperEngine(artID: id, sheet: sheet).textureImage()))
        }
        run(world, 5)
        return world
    }

    /// 有东西正在活过来：别的动物站住，不走到镜头前面；完了接着走。
    func testNobodyWalksIntoTheAwakening() async throws {
        let world = try await awakeForest()
        let walkers = world.actors.values.filter { $0.medium == .land && $0.element.spots == nil }
        XCTAssertFalse(walkers.isEmpty)
        world.keepsClear = true
        run(world, 1.5)      // 正跳着的先落地
        let old = walkers.map(\.spot)
        run(world, 4)
        for (actor, spot) in zip(walkers, old) { XCTAssertLessThan(Geo.distance(actor.spot, spot), 0.05, "\(actor.element.id) 走开了") }
        world.keepsClear = false
        var far: Float = 0
        for _ in 0..<60 where far < 0.2 {
            run(world, 1)
            far = zip(walkers, old).map { Geo.distance($0.spot, $1) }.max() ?? 0
        }
        XCTAssertGreaterThan(far, 0.2, "仪式完了要接着过日子")
    }

    /// 同一只被两边叫：前一边正式退出，不会一直等它。
    func testAnActorLeavesItsOldRoleFirst() async throws {
        let world = try await awakeForest()
        var found: Actor?
        for _ in 0..<60 where found == nil {
            found = world.actors.values.first { $0.medium == .land && $0.canPlay() }
            run(world, 0.5)
        }
        let actor = try XCTUnwrap(found)
        let first = Role(actor: actor, stories: world.stories, haste: 1), second = Role(actor: actor, stories: world.stories, haste: 1)
        actor.enterStage(first)
        actor.enterStage(second)
        XCTAssertTrue(first.isOver)
        XCTAssertFalse(second.isOver)
        XCTAssertTrue(actor.script === second)
    }

    /// 要开始挑战了：正演着的小故事马上散场。
    func testStoryMakesRoomForTheChallenge() async throws {
        let world = try await awakeForest()
        let kind = try XCTUnwrap(world.stories.kinds.last)
        var isStarted = false
        for _ in 0..<3600 where !isStarted {
            isStarted = world.stories.start(kind)
            if !isStarted { world.update(dt: Self.step) }
        }
        XCTAssertTrue(isStarted)
        run(world, 2)
        world.stories.isSomeoneWaiting = { .now }
        world.update(dt: Self.step)
        XCTAssertTrue(world.stories.isClosing || !world.stories.isPlaying)
        var time: Float = 0
        while world.stories.isPlaying, time < 60 {
            run(world, 0.5)
            time += 0.5
        }
        XCTAssertFalse(world.stories.isPlaying)
    }

    /// 台上有别的事：不伸小手催她涂下一个。
    func testRelayStaysQuietWhileTheStageIsTaken() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let world = World3D(pack: try forest(), store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await world.load()
        var isTaken = true
        world.relay.isStageTaken = { isTaken }
        run(world, 15)
        XCTAssertNil(world.hint)
        isTaken = false
        run(world, 12)
        XCTAssertEqual(world.hint, "rabbit")
    }

    /// 开场时手快多点了一下、小动物还没走到又点，都不算不玩了；演起来以后再点才算。
    func testImpatientTapsDoNotEndTheShow() {
        XCTAssertTrue(StageShow.isImpatient(after: 0.3, isWaiting: false))
        XCTAssertTrue(StageShow.isImpatient(after: 9, isWaiting: true))
        XCTAssertFalse(StageShow.isImpatient(after: 5, isWaiting: false))
    }
}
