import RealityKit
import XCTest
@testable import ColorWorld

/// 点了要有反应、演完要放得掉：别人检查代码时找出来的几处。
@MainActor
final class QuietTapTests: XCTestCase {
    private static let step: Float = 1.0 / 30
    private var lush: Any?
    private var voice: Any?

    override func setUp() async throws {
        lush = UserDefaults.standard.object(forKey: LushSwitch.key)
        voice = UserDefaults.standard.object(forKey: "voiceOn")
        UserDefaults.standard.set(false, forKey: LushSwitch.key)
    }

    override func tearDown() async throws {
        UserDefaults.standard.set(lush, forKey: LushSwitch.key)
        UserDefaults.standard.set(voice, forKey: "voiceOn")
    }

    /// 朗读关着时，听不到找谁：挑战和小任务马上给图。
    func testSilentQuestsShowThePictureAtOnce() {
        let q = Quest.Question(word: "duck", prompt: "Find the duck!", targets: ["duck"])
        for kind in [Quest.Kind.task, .challenge] {
            let plan = Quest(kind: kind, world: "forest", questions: [q], book: LanguageBook(file: nil)).helpPlan(chinese: .off, isSilent: true)
            XCTAssertEqual(plan.first?.help, .picture)
            XCTAssertEqual(plan.first?.after, 0)
        }
    }

    /// 转圈、摇摆、跳到一半换别的动作：先落稳，不会一直算「还在半空」，之后还请得动。
    func testCuttingAMoveShortLetsTheActorGo() async throws {
        let (model, world) = try await enter("park") { _ in true }
        let actor = try XCTUnwrap(world.actors.values.filter { $0.medium == .land }.min { $0.element.id < $1.element.id }), id = actor.element.id
        for (name, move) in [("转圈", Step.whirl(2, seconds: 1.4)), ("摇摆", Step.sway(2.7)), ("跳", Step.bounce(3, high: 0.5))] {
            let role = Role(actor: actor, stories: world.stories, haste: 1)
            actor.enterStage(role)
            let floor = actor.entity.position.y
            role.then(move, .until(always: true) { _ in false })
            // 刚涂好时可能还在高兴，等它开始
            for _ in 0..<60 where !role.isLeaping { await run(world, 0.1) }
            await run(world, 0.2)
            XCTAssertTrue(role.isLeaping, name)
            role.restart()
            role.then(.until(always: true) { _ in false })
            await run(world, 2.5)
            XCTAssertFalse(role.isLeaping, "\(name)：一直在半空")
            XCTAssertEqual(actor.entity.position.y, floor, accuracy: 0.02, "\(name)：没落地")
            role.dismiss()
            XCTAssertNil(actor.script, "\(name)：放不掉")
            await run(world, 0.2)
            XCTAssertTrue(world.canCome(id), "\(name)：再也请不动")
        }
        withExtendedLifetime(model) {}
    }

    /// 只涂了喷泉：问的就是喷泉，点它是回答，不是退出。
    func testTheFountainCanAnswerForItself() async throws {
        let (model, world) = try await enter("rainbow") { $0 == "fountain" }
        let fountain = try XCTUnwrap(world.pack.element("fountain"))
        // 涂成叫得出名字的颜色
        let sheet = try XCTUnwrap(world.pack.sheet(for: fountain)), blue = try XCTUnwrap(PaintColor.all.first { $0.en == "blue" }).hex
        let engine = PaperEngine(artID: "fountain", sheet: sheet, fills: Dictionary(uniqueKeysWithValues: sheet.inside.map { (String($0), blue) }))
        model.store.save(world: "rainbow", element: "fountain", engine: engine, awake: true, texture: engine.textureImage())
        XCTAssertTrue(model.spring.tapped(fountain))
        // 刚开始那两秒半里多点的不算，等过了再点
        await pass(world, 3.5)
        XCTAssertTrue(model.spring.isBusy)
        XCTAssertTrue(model.spring.tapped(fountain))
        XCTAssertTrue(model.spring.isBusy, "点了喷泉就退出了")
        model.spring.stop()
    }

    /// 公园里只涂了小鱼和池塘，也能请它去游泳。
    func testTheFishAloneCanSwim() async throws {
        let (model, world) = try await enter("park") { ["fish", "pond"].contains($0) }
        XCTAssertTrue(model.doing.tapped(try XCTUnwrap(world.pack.element("pond"))), "点了池塘没反应")
        XCTAssertTrue(model.doing.isBusy)
        model.doing.stop()
    }

    // MARK: 准备

    private func enter(_ id: String, painted: @escaping (String) -> Bool) async throws -> (AppModel, World3D) {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let pack = try XCTUnwrap(WorldPack.bundled().first { $0.id == id })
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [pack], progressFile: nil)
        model.voiceOn = false
        await model.enter(pack)
        let world = try XCTUnwrap(model.world, id)
        for _ in 0..<1200 where !model.worldVisible {
            world.update(dt: Self.step)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(model.worldVisible, id)
        model.days.leave()
        Demo.paintAll(model) { one, _ in painted(one) }
        await run(world, 3)
        return (model, world)
    }

    /// 世界走 seconds 秒，比真的快几倍。
    private func run(_ world: World3D, _ seconds: Float) async {
        for _ in 0..<Int(seconds / Self.step) {
            world.update(dt: Self.step)
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
    }

    /// 真的过 seconds 秒。
    private func pass(_ world: World3D, _ seconds: Double) async {
        let start = Date()
        while Date().timeIntervalSince(start) < seconds { await run(world, 0.1) }
    }
}
