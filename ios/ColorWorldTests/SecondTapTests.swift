import RealityKit
import XCTest
@testable import ColorWorld

/// 小故事演完马上再点，第一下就要开始；小动物正招手、正站在桥上时点也一样，不会点了没反应。
@MainActor
final class SecondTapTests: XCTestCase {
    private static let step: Float = 1.0 / 30

    func testEveryStoryStartsOnTheFirstTap() async throws {
        try XCTSkipIf(MTLCreateSystemDefaultDevice() == nil || World3D.unsupportedSimulator, "没有 GPU")
        let lush = UserDefaults.standard.object(forKey: LushSwitch.key), voice = UserDefaults.standard.object(forKey: "voiceOn")
        UserDefaults.standard.set(false, forKey: LushSwitch.key)
        defer {
            UserDefaults.standard.set(lush, forKey: LushSwitch.key)
            UserDefaults.standard.set(voice, forKey: "voiceOn")
        }
        var count = 0
        for pack in WorldPack.bundled() where pack.tale != nil {
            let tried = try await visit(pack)
            count += tried
        }
        XCTAssertGreaterThanOrEqual(count, 11, "有故事没试到")
    }

    /// 一个世界里的每个故事都试一遍，返回试了几个。
    private func visit(_ pack: WorldPack) async throws -> Int {
        let model = AppModel(store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
                             book: LanguageBook(file: nil), packs: [pack], progressFile: nil)
        // 不念出来，演得快
        model.voiceOn = false
        await model.enter(pack)
        let world = try XCTUnwrap(model.world, pack.id), tale = try XCTUnwrap(pack.tale)
        for _ in 0..<1200 where !model.worldVisible {
            world.update(dt: Self.step)
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertTrue(model.worldVisible, pack.id)
        // 每天的惊喜会抢先上台，这里只看故事
        model.days.leave()
        Demo.paintAll(model)
        await run(world, 6)
        let doors = [tale.by] + (tale.more ?? []).map { $0.by }
        for by in doors {
            let door = try XCTUnwrap(pack.element(by)), who = tale.plots.first { $0.by == by }?.who ?? tale.who, name = "\(pack.id) 的 \(who)"
            XCTAssertTrue(model.tale.tapped(door), "\(name)：第一次就点不开，\(model.busy)")
            try await play(model, world, name)
            // 演完马上再点，隔几秒再点，都是第一下就开始
            for wait in [Float(0), 2, 5, 8, 9] {
                await run(world, wait)
                XCTAssertTrue(model.tale.tapped(door), "\(name)：演完 \(wait) 秒后点不开，\(model.busy)")
                let isHere = await comes(who, model, world)
                XCTAssertTrue(isHere, "\(name)：点开了，它没上台")
                model.tale.stop()
            }
            let actor = try XCTUnwrap(world.actors[who], name)
            // 正招手
            await run(world, 3)
            actor.wave()
            world.update(dt: Self.step)
            XCTAssertTrue(world.canCome(who, flying: true), "\(name)：正招手，请不动")
            XCTAssertTrue(model.tale.tapped(door), "\(name)：正招手时点不开")
            let isBack = await comes(who, model, world)
            XCTAssertTrue(isBack, "\(name)：正招手，没上台")
            model.tale.stop()
            // 正站在桥上：先应一声，等它下来再演
            let away = Role(actor: actor, stories: world.stories, haste: 1)
            actor.enterStage(away)
            away.isAway = true
            away.then(.until(always: true) { _ in false })
            XCTAssertFalse(world.canCome(who, flying: true), name)
            XCTAssertTrue(model.tale.tapped(door), "\(name)：在桥上时点了没反应")
            await run(world, 1)
            XCTAssertTrue(model.tale.isBusy, "\(name)：在桥上时没等它")
            XCTAssertFalse(away.isGone, "\(name)：从桥上被硬拉走了")
            away.isAway = false
            away.leave()
            let isDown = await comes(who, model, world)
            XCTAssertTrue(isDown, "\(name)：从桥上下来了，还不来")
            model.tale.stop()
        }
        return doors.count
    }

    /// 世界走 seconds 秒，比真的快几倍；玩法里等的是真的时间，也给它们机会跑。
    private func run(_ world: World3D, _ seconds: Float) async {
        for _ in 0..<Int(seconds / Self.step) {
            world.update(dt: Self.step)
            try? await Task.sleep(nanoseconds: 4_000_000)
        }
    }

    private func comes(_ who: String, _ model: AppModel, _ world: World3D) async -> Bool {
        for _ in 0..<100 {
            if model.tale.role(who) != nil { return true }
            await run(world, 0.2)
        }
        return false
    }

    /// 替她点，从头演到完。
    private func play(_ model: AppModel, _ world: World3D, _ name: String) async throws {
        let start = Date()
        while model.tale.isBusy, Date().timeIntervalSince(start) < 120 {
            await run(world, 0.5)
            if !model.tale.choices.isEmpty {
                model.tale.demoPick(wrong: false)
            } else if !model.tale.goals.isEmpty {
                _ = model.tale.demoFind()
            } else if let right = model.tale.demoTarget(wrong: false) {
                _ = model.tale.tapped(right)
            }
        }
        XCTAssertFalse(model.tale.isBusy, "\(name)：两分钟还没演完")
    }
}
