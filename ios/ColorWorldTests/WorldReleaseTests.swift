import RealityKit
import SwiftUI
import XCTest
@testable import ColorWorld

/// 去了别的世界，旧世界要整个放掉。放不掉的话，一路逛完八个世界会多占五百多兆。
@MainActor
final class WorldReleaseTests: XCTestCase {
    private weak var world: World3D?
    private weak var root: Entity?

    private func make() async throws -> World3D {
        try XCTSkipIf(World3D.unsupportedSimulator)
        let pack = try XCTUnwrap(WorldPack.bundled().first)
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
}
