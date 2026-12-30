import Foundation
import RealityKit
import SwiftUI

/// 试水视频的录像：协调的配色（lush-demo.json 的 nice）、镜头拉开、不演点错。只在 promo-rec 分支。
///   promo-cat      小猫走过来要苹果，她画，掉下来，跑过去吃
///   promo-board    涂独角兽，活过来，再绕一圈看全景
///   promo-home     首页，飞进城堡，回来，再飞进自由岛
///   promo-castle   骑士敲门问好
///   promo-balloon  兔子要两个黄气球
///   promo-island   空地搭到有房子，拉远，小狗上楼梯要东西，没人理就走开
extension Demo {
    static var promo: String? { screen?.hasPrefix("promo-") == true ? String((screen ?? "").dropFirst(6)) : nil }
    static var isPromo: Bool { promo != nil }
    /// 镜头比平时多退几成。
    static var pull: Float { promo == "cat" ? 0.85 : isPromo ? 1.3 : 1 }
    /// 拍全景时把按钮都收起来。
    @MainActor static var isBare = false
    @MainActor static var isClean: Bool { isShot || isBare }

    private struct Drop: Decodable {
        let at: [Double]
        let color: String
    }

    private static func nap(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }

    private static func nice(_ pack: WorldPack) -> [String: [Drop]] {
        guard let data = try? Data(contentsOf: pack.model("lush-demo.json", isFine: FineModels.isWanted())) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: [Drop]]].self, from: data))?["nice"] ?? [:]
    }

    /// 照协调的那套颜色涂好存起来。进世界之前涂，进去就是涂好的。
    @MainActor
    private static func dye(_ pack: WorldPack, in model: AppModel, where wanted: (WorldPack.Element) -> Bool = { _ in true }) async {
        let all = nice(pack)
        for element in pack.elements where wanted(element) {
            autoreleasepool { () -> Void in
                guard let list = all[element.id], let sheet = pack.sheet(for: element) else { return }
                let engine = model.store.open(world: pack.id, element: element.id, sheet: sheet)
                engine.tool = .fill
                for one in list where one.at.count == 2 {
                    engine.color = one.color
                    _ = engine.fill(at: CGPoint(x: one.at[0] * Paper.size.width, y: one.at[1] * Paper.size.height))
                }
                guard let image = engine.textureImage() else { return }
                model.store.save(world: pack.id, element: element.id, engine: engine, awake: true, texture: image)
            }
            await nap(0.01)
        }
    }

    /// 一块一块涂，看得清先后。
    @MainActor
    private static func dyeSlowly(_ engine: PaperEngine, _ list: [Drop], gap: Double) async {
        engine.tool = .fill
        for one in list where one.at.count == 2 {
            engine.color = one.color
            _ = engine.fill(at: CGPoint(x: one.at[0] * Paper.size.width, y: one.at[1] * Paper.size.height))
            await nap(gap)
        }
    }

    @MainActor
    private static func show(_ bare: Bool, _ model: AppModel) {
        isBare = bare
        model.objectWillChange.send()
        model.island?.objectWillChange.send()
    }

    /// 进世界，等花草长完。
    @MainActor
    private static func enter(_ id: String, _ model: AppModel) async -> World3D? {
        guard let pack = model.packs.first(where: { $0.id == id }) else { return nil }
        await model.enter(pack)
        while !model.worldVisible { await nap(0.2) }
        for _ in 0..<120 where model.world?.lush?.isGrown != true { await nap(0.5) }
        model.updateCreated()
        await nap(4)
        DemoLog.step("进来了，\(LushGate.shared.report ?? "")")
        return model.world
    }

    /// 慢慢绕着看：从 from 转到 to，两头缓。
    @MainActor
    private static func glide(_ world: World3D, from a: CameraPose, to b: CameraPose, seconds: Double) async {
        let start = Date()
        while true {
            let t = min(1, Date().timeIntervalSince(start) / seconds), k = Float(t * t * (3 - 2 * t))
            let p = a.mixed(b, k)
            world.setCamera(yaw: p.yaw, pitch: p.pitch, distance: p.distance, target: p.target)
            if t >= 1 { return }
            await nap(1.0 / 60)
        }
    }

    @MainActor
    static func promo(_ model: AppModel) async {
        DemoLog.setUp(packs: model.packs)
        model.unlockAll()
        for word in Food.all.map(\.word) { model.book.answered(word, correct: true, firstTry: true, hinted: true, picked: nil, inChallenge: false) }
        switch promo {
        case "cat": await promoCat(model)
        case "board": await promoBoard(model)
        case "home": await promoHome(model)
        case "castle": await promoCastle(model)
        case "balloon": await promoBalloon(model)
        case "island": await promoIsland(model)
        default: break
        }
        DemoLog.step("演示完了")
    }

    // MARK: 小猫要苹果

    @MainActor
    private static func promoCat(_ model: AppModel) async {
        guard let pack = model.packs.first(where: { $0.id == "forest" }) else { return }
        await dye(pack, in: model)
        guard await enter("forest", model) != nil else { return }
        // 演两遍，挑好的用
        for turn in 1...2 {
            model.wishes.add(Wish(world: pack.id, who: "cat", kind: .food, word: "apple"))
            for _ in 0..<60 { if model.offerWish(only: "cat") { break } else { await nap(0.5) } }
            DemoLog.step("第 \(turn) 遍：小猫走过来")
            for _ in 0..<300 where !model.wishShown { await nap(0.1) }
            await nap(4.5)
            model.acceptWish()
            DemoLog.step("画苹果")
            await nap(1.6)
            if let engine = model.board?.engine {
                let points = engine.sheet.points()
                engine.tool = .fill
                for (i, region) in engine.sheet.inside.sorted().enumerated() {
                    guard let p = points[region] else { continue }
                    engine.color = ["#ff3b30", "#a2845e", "#34c759"][min(i, 2)]
                    engine.fill(at: p)
                    await nap(0.9)
                }
            }
            await nap(1.2)
            model.finishBoard()
            DemoLog.step("画好了")
            for _ in 0..<500 where model.wish != nil { await nap(0.1) }
            await nap(6)
        }
    }

    // MARK: 涂一只，活过来

    @MainActor
    private static func promoBoard(_ model: AppModel) async {
        guard let pack = model.packs.first(where: { $0.id == "rainbow" }) else { return }
        await dye(pack, in: model) { $0.id != "unicorn" }
        guard let world = await enter("rainbow", model), let unicorn = pack.element("unicorn") else { return }
        model.open(unicorn)
        DemoLog.step("涂独角兽")
        await nap(2)
        if let engine = model.board?.engine { await dyeSlowly(engine, nice(pack)["unicorn"] ?? [], gap: 0.55) }
        await nap(1.5)
        model.finishBoard()
        DemoLog.step("活过来")
        while model.awakening { await nap(0.2) }
        await nap(6)
        if let entity = world.entities["unicorn"] { model.tapped(entity) }
        await nap(6)
        show(true, model)
        world.overview(around: nil, duration: 1.5)
        await nap(2.5)
        DemoLog.step("看全景")
        let home = world.destination
        await glide(world, from: home, to: CameraPose(target: home.target, distance: home.distance * 0.8, pitch: home.pitch + 0.08, yaw: home.yaw + 0.9), seconds: 9)
        await nap(2)
        // 森林也绕一圈
        show(false, model)
        guard let forest = model.packs.first(where: { $0.id == "forest" }) else { return }
        await dye(forest, in: model)
        model.travel(to: forest)
        while model.world?.pack.id != "forest" || !model.worldVisible { await nap(0.3) }
        for _ in 0..<120 where model.world?.lush?.isGrown != true { await nap(0.5) }
        await nap(5)
        guard let wood = model.world else { return }
        if let cat = wood.entities["cat"] { model.tapped(cat) }
        DemoLog.step("点小猫")
        await nap(7)
        show(true, model)
        wood.overview(around: nil, duration: 1.5)
        await nap(2.5)
        DemoLog.step("森林全景")
        let there = wood.destination
        await glide(wood, from: there, to: CameraPose(target: there.target, distance: there.distance * 0.8, pitch: there.pitch + 0.08, yaw: there.yaw - 0.9), seconds: 9)
        await nap(2)
    }

    // MARK: 首页，点进去

    @MainActor
    private static func promoHome(_ model: AppModel) async {
        guard let castle = model.packs.first(where: { $0.id == "castle" }) else { return }
        await dye(castle, in: model)
        for pack in model.packs { await dye(pack, in: model) { ["tree", "flower"].contains($0.word ?? "") || ["cat", "dog", "rabbit"].contains($0.id) } }
        model.showUniverse = true
        await nap(3)
        DemoLog.step("首页")
        await nap(9)
        DemoLog.step("点城堡")
        model.travel(to: castle, at: .center)
        while model.world?.pack.id != "castle" || !model.worldVisible { await nap(0.2) }
        DemoLog.step("进了城堡")
        await nap(14)
        model.openUniverse()
        DemoLog.step("回首页")
        await nap(7)
        DemoLog.step("点自由岛")
        model.openIsland(at: UnitPoint(x: 0.91, y: 0.44))
        await nap(12)
    }

    // MARK: 骑士敲门

    @MainActor
    private static func promoCastle(_ model: AppModel) async {
        guard let pack = model.packs.first(where: { $0.id == "castle" }) else { return }
        await dye(pack, in: model)
        guard let world = await enter("castle", model), let by = world.pack.welcome?.by, let castle = world.pack.element(by) else { return }
        for _ in 0..<40 { if model.welcome.tapped(castle) { break } else { await nap(0.5) } }
        DemoLog.step("点城堡：\(model.welcome.isBusy)")
        while model.welcome.isBusy {
            await nap(0.2)
            guard model.welcome.tray != nil else { continue }
            await nap(2.8)
            model.welcome.demoPick()
            await nap(1)
        }
    }

    // MARK: 兔子要气球

    @MainActor
    private static func promoBalloon(_ model: AppModel) async {
        guard let pack = model.packs.first(where: { $0.id == "rainbow" }) else { return }
        await dye(pack, in: model)
        guard await enter("rainbow", model) != nil else { return }
        for _ in 0..<40 where !model.parade.isBusy {
            model.parade.demoStart()
            await nap(0.5)
        }
        DemoLog.step("大游行：\(model.parade.isBusy)")
        while model.parade.isBusy {
            while model.parade.isBusy, !model.parade.shelf.isEmpty {
                await nap(3.2)
                model.parade.demoPick()
            }
            await nap(0.2)
        }
    }

    // MARK: 自由岛

    /// 一步放一样，照先后。things：词 → 编号。
    private static func village(_ grid: IslandGrid, skins: [IslandKind: String], things: [String: [String]]) -> [IslandGrid] {
        var g = grid, steps: [IslandGrid] = []
        func put(_ kind: IslandKind, _ x: Int, _ y: Int, _ z: Int, turn: Int = 0) {
            g.put(IslandPiece(kind: kind, turn: turn, skin: skins[kind]), at: IslandCell(x, y, z))
            steps.append(g)
        }
        func thing(_ word: String, _ x: Int, _ z: Int, y: Int = 0, pick: Int = 0) {
            guard let list = things[word], !list.isEmpty else { return }
            g.put(IslandPiece(kind: .thing, thing: list[pick % list.count]), at: IslandCell(x, y, z))
            steps.append(g)
        }
        func roof(_ c: IslandCell) {
            for one in g.roof(over: c) { g.put(IslandPiece(kind: .roof, skin: skins[.roof]), at: one) }
            steps.append(g)
        }
        /// 一圈墙，前面（z 大的那边）开门。
        func house(_ x0: Int, _ z0: Int, _ w: Int, _ d: Int, tall: Int, door: Int) {
            for y in 0..<tall {
                var ring: [(Int, Int)] = []
                for x in x0..<(x0 + w) { ring.append((x, z0)) }
                for z in (z0 + 1)..<(z0 + d) { ring.append((x0 + w - 1, z)) }
                for x in stride(from: x0 + w - 2, through: x0, by: -1) { ring.append((x, z0 + d - 1)) }
                for z in stride(from: z0 + d - 2, through: z0 + 1, by: -1) { ring.append((x0, z)) }
                for (x, z) in ring {
                    let isFront = z == z0 + d - 1, isSide = x == x0 || x == x0 + w - 1
                    let isCorner = (x == x0 || x == x0 + w - 1) && (z == z0 || z == z0 + d - 1)
                    if y == 0, isFront, x == door { put(.door, x, y, z, turn: 1); continue }
                    let isWindow = !isCorner && (isFront ? abs(x - door) == 2 || (y == 1 && x == door) : isSide ? (z - z0) % 2 == 0 && y == tall - 1 : false)
                    put(isWindow ? .window : .block, x, y, z, turn: isSide ? 0 : 1)
                }
            }
            roof(IslandCell(x0, tall, z0))
        }
        house(6, 7, 7, 5, tall: 2, door: 9)
        // 看台：两级楼梯上到两层高
        for (x, z) in [(17, 11), (18, 11), (17, 12), (18, 12)] { put(.block, x, 0, z) }
        for (x, z) in [(17, 11), (18, 11), (17, 12), (18, 12)] { put(.block, x, 1, z) }
        for x in [17, 18] {
            put(.block, x, 0, 13)
            put(.block, x, 0, 14)
            put(.stairs, x, 0, 15, turn: 3)
            put(.stairs, x, 1, 13, turn: 3)
        }
        house(15, 5, 4, 4, tall: 1, door: 16)
        for x in 5...19 where x != 9 && x != 10 { put(.fence, x, 0, 18) }
        for z in [17, 16, 15, 14, 13, 12] { put(.fence, 4, 0, z) }
        for (k, at) in [(4, 9), (5, 5), (13, 5), (20, 7), (21, 12), (14, 15), (6, 15), (21, 17), (3, 16)].enumerated() { thing("tree", at.0, at.1, pick: k) }
        for (k, at) in [(8, 13), (11, 13), (8, 15), (11, 15), (7, 12), (12, 12), (14, 10), (20, 10), (13, 17), (6, 17)].enumerated() { thing("flower", at.0, at.1, pick: k) }
        thing("ball", 12, 16)
        thing("car", 14, 13)
        thing("kite", 5, 13)
        return steps
    }

    @MainActor
    private static func promoIsland(_ model: AppModel) async {
        let wanted = ["forest": ["rabbit", "dog", "cat", "tree1"], "rainbow": ["tree_small", "flower1", "kite_short"], "castle": ["flower2", "tree1"], "toyroom": ["ball", "car", "flower2"], "park": ["flower4"], "ocean": [String]()]
        for pack in model.packs { if let ids = wanted[pack.id] { await dye(pack, in: model) { ids.contains($0.id) } } }
        for word in ["door", "window", "block", "stairs", "fence", "roof", "tree", "flower"] { model.book.heard(word, in: "demo") }
        model.showUniverse = true
        await nap(3)
        model.openIsland(at: UnitPoint(x: 0.91, y: 0.44))
        await nap(9)
        guard let play = model.island else { return DemoLog.step("小岛没打开") }
        let grid = play.content.grid
        DemoLog.step("空地，\(play.scene.walkers.map(\.word))")
        // 先画好花纹
        for (kind, colors) in [(IslandKind.block, ["#fff1d6"]), (.door, ["#5ac8fa", "#fff3a3", "#fff3a3", "#ffd60a"]), (.window, ["#ffffff", "#a8e1ff"]),
                               (.stairs, ["#ffd9a0", "#ffcba4"]), (.fence, ["#ffffff", "#ffe3ec"]), (.roof, ["#ff8fa3", "#ffb3c7"])] {
            play.paintNew(kind)
            await nap(1.4)
            if let engine = model.board?.engine {
                let points = engine.sheet.points()
                engine.tool = .fill
                for (i, region) in engine.sheet.inside.sorted().enumerated() {
                    guard let p = points[region] else { continue }
                    engine.color = kind == .window && i > 0 ? colors[1] : colors[i % colors.count]
                    engine.fill(at: p)
                    await nap(0.25)
                }
            }
            await nap(0.6)
            model.finishBoard()
            await nap(1.4)
        }
        let skins = play.held
        var things: [String: [String]] = [:]
        for one in play.things { things[one.word, default: []].append(one.id) }
        play.promoMolds()
        play.dropWish()
        let steps = village(grid, skins: skins, things: things)
        // 站在前面偏右、稍高的地方，看得到门和楼梯
        let middle = SIMD3<Float>(0, 0.8, 0)
        play.scene.look(at: CameraPose(target: middle, distance: 21, pitch: -0.52, yaw: 0.42), seconds: 2)
        await nap(4)
        DemoLog.step("开始搭，一共 \(steps.count) 步")
        for (k, step) in steps.enumerated() {
            play.demo(step)
            if k % 2 == 0 { model.sound.play("island-put\(k / 2 % 4 + 1)", volume: 0.5) }
            await nap(0.2)
        }
        DemoLog.step("搭好了：\(play.scene.grid.pieces.count) 块，屋子 \(play.scene.grid.rooms().count) 间")
        play.dropWish()
        await nap(4)
        show(true, model)
        await nap(1)
        DemoLog.step("慢慢绕着看")
        play.scene.look(at: CameraPose(target: middle, distance: 17, pitch: -0.42, yaw: -0.15), seconds: 3)
        await nap(4)
        play.scene.look(at: CameraPose(target: middle, distance: 19, pitch: -0.45, yaw: 0.95), seconds: 9)
        await nap(10)
        DemoLog.step("拉远看整座岛")
        play.scene.look(at: CameraPose(target: SIMD3(0, 0, 0.5), distance: 28, pitch: -0.55, yaw: 0.42), seconds: 5)
        await nap(7)
        // 小狗上楼梯，站在看台上要东西；没人理，过一会儿自己走开
        play.dropWish()
        guard let dog = play.scene.walkers.first(where: { $0.word == "dog" }) ?? play.scene.walkers.first else { return }
        for turn in 1...2 {
            let top = IslandCell(turn == 1 ? 17 : 18, 2, 12), foot = IslandCell(16, 0, 17)
            func send(_ goal: IslandCell, _ aim: IslandPlan.Aim) async {
                for _ in 0..<60 where dog.cell != goal {
                    dog.go(IslandPlan(aim: aim, goal: goal), grid: play.scene.grid)
                    for _ in 0..<20 where dog.cell != goal { await nap(0.25) }
                }
            }
            await send(foot, .stroll)
            let at = play.scene.grid.floor(top)
            play.scene.look(at: CameraPose(target: at + SIMD3(0, 0.1, 0.5), distance: 5.6, pitch: -0.26, yaw: 0.5), seconds: 2)
            await nap(2.5)
            DemoLog.step("第 \(turn) 遍：小狗上楼梯")
            await send(top, .look)
            await nap(0.8)
            play.makeWish(IslandWish(word: turn == 1 ? "door" : "window", zh: turn == 1 ? "门" : "窗户", isMany: false, color: turn == 1 ? "blue" : "yellow"), by: dog)
            DemoLog.step("小狗要：\(play.wish?.phrase ?? "没有要")")
            await nap(8)
            play.dropWish()
            DemoLog.step("没人理，走开")
            dog.go(IslandPlan(aim: .stroll, goal: foot), grid: play.scene.grid)
            await nap(9)
            show(true, model)
        }
    }
}
