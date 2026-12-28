import RealityKit
import SwiftUI
import XCTest
@testable import ColorWorld

/// 去了别的世界，旧世界要整个放掉。放不掉的话，一路逛完八个世界会多占五百多兆。
@MainActor
final class WorldReleaseTests: XCTestCase {
    private weak var world: World3D?
    private weak var root: Entity?

    private func make(_ wanted: (WorldPack) -> Bool = { _ in true }) async throws -> World3D {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let found = WorldPack.bundled().first(where: wanted), pack = try XCTUnwrap(found)
        let made = World3D(pack: pack, store: ArtStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        try await made.load()
        world = made
        root = made.root
        return made
    }

    private func waitUntilGone() async throws {
        for _ in 0..<40 where world != nil || root != nil { try await Task.sleep(nanoseconds: 250_000_000) }
    }

    func testAWorldNobodyUsesIsFreed() async throws {
        do { _ = try await make() }
        try await waitUntilGone()
        XCTAssertNil(world, "没人用了还在：里面有东西互相抓着")
        XCTAssertNil(root)
    }

    /// 正在池塘里游、正躲在帐篷里的时候换世界，也要放掉。
    func testAWorldLeftInTheMiddleOfAPlayIsFreed() async throws {
        do {
            let made = try await make { $0.doing != nil && $0.tent != nil }
            let doing = try XCTUnwrap(made.pack.doing), tent = try XCTUnwrap(made.pack.tent)
            let walkers = made.actors.values.filter { $0.medium == .land }, spot = try XCTUnwrap(doing.spots.first { !$0.act.isLap })
            XCTAssertGreaterThan(walkers.count, 1)
            for (k, actor) in walkers.prefix(2).enumerated() {
                let role = Role(actor: actor, stories: made.stories, haste: 2)
                actor.enterStage(role)
                role.then(k == 0 ? Outing(spot, actor: actor).step : Hiding(tent, actor: actor, place: 0).step)
            }
            for _ in 0..<5 { made.update(dt: 0.05) }
        }
        try await waitUntilGone()
        XCTAssertNil(world, "演到一半的步骤抓着小动物，小动物抓着步骤")
        XCTAssertNil(root)
    }

    /// 和孩子玩时一样，由 AppModel 打开、接上各种回调，再去另一个世界。
    func testTravelingFreesTheWorldBehind() async throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = Demo.makeModel()
        model.unlockAll()
        await model.enter(try XCTUnwrap(model.packs.first))
        do {
            let shown = try XCTUnwrap(model.world, model.loadError ?? "没有打开")
            world = shown
            root = shown.root
            window.rootViewController = UIHostingController(rootView: WorldView(world: shown, onTap: { _, _ in }))
            window.isHidden = false
        }
        for _ in 0..<80 where !model.worldVisible { try await Task.sleep(nanoseconds: 250_000_000) }
        XCTAssertTrue(model.worldVisible, "世界没有揭开")
        model.travel(to: model.packs[1])
        window.rootViewController = UIViewController()
        try await waitUntilGone()
        XCTAssertNil(world, "去了别的世界，旧的还在：AppModel 接上的回调里有的抓着它")
        XCTAssertNil(root)
        window.isHidden = true
    }

    /// 在画面上摆过、再撤下来，也要放掉。
    func testAWorldTakenOffScreenIsFreed() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        do {
            let shown = try await make()
            window.rootViewController = UIHostingController(rootView: WorldView(world: shown, onTap: { _, _ in }))
            window.isHidden = false
            for _ in 0..<40 where !shown.hasRendered { try await Task.sleep(nanoseconds: 250_000_000) }
            XCTAssertTrue(shown.hasRendered, "世界没有画出来")
        }
        window.rootViewController = UIViewController()
        try await waitUntilGone()
        XCTAssertNil(world, "撤下来以后还在：画面那边有东西抓着旧世界")
        XCTAssertNil(root)
        window.isHidden = true
    }

    /// 朝着镜头的光片：正面对着镜头，头朝上；从正上方看也算得出来。
    func testSheetsFaceTheCamera() {
        for eye in [SIMD3<Float>(3, 4, 5), [-6, 1, -2], [0, 9, 0], [0, -9, 0]] {
            let spot = SIMD3<Float>(0, 0, 0), turn = Facing.turn(from: spot, to: eye)
            XCTAssertLessThan(simd_distance(turn.act([0, 0, 1]), simd_normalize(eye - spot)), 0.001)
            if abs(eye.x) > 0 { XCTAssertGreaterThan(turn.act([0, 1, 0]).y, 0) }
        }
    }

    /// 旧世界放掉时，系统的 BillboardComponent 会让 App 退出，所以一片都不许用。
    func testNoSystemBillboards() async throws {
        let made = try await make()
        for _ in 0..<5 { made.update(dt: 0.05) }
        var todo: [Entity] = [made.root]
        while let e = todo.popLast() {
            XCTAssertNil(e.components[BillboardComponent.self], e.name)
            todo += Array(e.children)
        }
    }

    /// 一口气把每个世界都逛一遍，中途不能退出。
    func testTravelingThroughEveryWorld() async throws {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = Demo.makeModel()
        model.unlockAll()
        await model.enter(try XCTUnwrap(model.packs.first))
        window.isHidden = false
        for (k, pack) in model.packs.enumerated() {
            if k > 0 { model.travel(to: pack) }
            for _ in 0..<80 where model.world?.pack.id != pack.id { try await Task.sleep(nanoseconds: 250_000_000) }
            do {
                let shown = try XCTUnwrap(model.world, model.loadError ?? "没有打开")
                XCTAssertEqual(shown.pack.id, pack.id)
                window.rootViewController = UIHostingController(rootView: WorldView(world: shown, onTap: { _, _ in }))
            }
            for _ in 0..<80 where !model.worldVisible { try await Task.sleep(nanoseconds: 250_000_000) }
            XCTAssertTrue(model.worldVisible, "\(pack.id) 没有揭开")
        }
        window.rootViewController = UIViewController()
        window.isHidden = true
    }
}
