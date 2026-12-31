import SwiftUI

extension IslandGrid {
    /// 样板房：四面墙、一扇门、三扇窗、整片屋顶，外面有栅栏、楼梯和一座能上去的平台。录像和测试用。
    static func sample(_ empty: IslandGrid, skins: [IslandKind: String] = [:]) -> IslandGrid {
        var g = empty
        func put(_ kind: IslandKind, _ x: Int, _ y: Int, _ z: Int, turn: Int = 0) {
            g.put(IslandPiece(kind: kind, turn: turn, skin: skins[kind]), at: IslandCell(x, y, z))
        }
        for x in 1...5 {
            for z in 1...5 where x == 1 || x == 5 || z == 1 || z == 5 {
                let isDoor = x == 3 && z == 5, isWindow = (x == 3 && z == 1) || (z == 3 && x != 3)
                put(isDoor ? .door : isWindow ? .window : .block, x, 0, z, turn: 1)
            }
        }
        for c in g.roof(over: IslandCell(1, 1, 1)) { g.put(IslandPiece(kind: .roof, skin: skins[.roof]), at: c) }
        // 两级楼梯上到两层高的平台
        put(.stairs, 7, 0, 6, turn: 3)
        put(.block, 7, 0, 5)
        put(.block, 7, 0, 4)
        put(.stairs, 7, 1, 4, turn: 3)
        put(.block, 7, 0, 3)
        put(.block, 7, 1, 3)
        put(.block, 8, 0, 3)
        put(.block, 8, 1, 3)
        for x in 0...6 where x != 3 { put(.fence, x, 0, 8) }
        return g
    }

    /// 放满：量快慢用。一间样板房，剩下的一层层铺上去。
    static func full(_ empty: IslandGrid, skins: [IslandKind: String] = [:]) -> IslandGrid {
        var g = sample(empty, skins: skins)
        let kinds: [IslandKind] = [.block, .window, .block, .stairs, .fence, .roof, .door]
        var k = 0
        for y in 0..<g.height {
            for z in 0..<g.size {
                for x in 0..<g.size where g.room(for: .block) > 0 {
                    k += 1
                    // 留几条路，也别全是一样的
                    guard (x + z + y) % 3 != 0 else { continue }
                    let kind = kinds[k % kinds.count]
                    g.put(IslandPiece(kind: kind, turn: k % 4, skin: k % 2 == 0 ? skins[kind] : nil), at: IslandCell(x, y, z))
                }
            }
        }
        return g
    }
}

extension Demo {
    /// 录像用：我的小岛。盖、拿走、涂花纹、小动物进屋睡觉和上楼梯、开口要东西、关掉再打开、放满量快慢。
    @MainActor
    static func island(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func log(_ text: String) { DemoLog.step(text) }
        // 别的世界有她的画，才有东西可以带来
        for pack in model.packs {
            let words: Set<String> = ["tree", "flower", "apple", "star"]
            let some = pack.elements.filter { $0.kind == .scenery && words.contains($0.word ?? "") }.prefix(2) + pack.elements.filter { $0.id == "rabbit" }
            for element in some {
                guard let sheet = pack.sheet(for: element) else { continue }
                let engine = model.store.open(world: pack.id, element: element.id, sheet: sheet)
                paint(engine, colors: ["#34c759", "#ff8fa3", "#ffd60a"], scribble: true)
                if let image = engine.textureImage() { model.store.save(world: pack.id, element: element.id, engine: engine, awake: true, texture: image) }
                await wait(0.03)
            }
        }
        for word in ["door", "window", "block", "fence", "tree", Ladder.color("blue"), Ladder.color("red"), Ladder.number(2), Ladder.size("big")] { model.book.heard(word, in: "demo") }
        model.showUniverse = true
        await wait(5)
        log("首页：最右边是我的小岛，内存 \(LushGate.megabytes()) 兆")
        model.openIsland(at: UnitPoint(x: 0.91, y: 0.44))
        // 第一次来的事单独放一个函数：做完就不再拿着那座岛，才看得出放没放掉
        weak var oldPlay = model.island
        weak var oldScene = model.island?.scene
        func firstVisit() async -> (before: IslandGrid, skins: [IslandKind: String])? {
            guard let play = model.island else {
                log("小岛没打开")
                return nil
            }
            await wait(6)
            // 下面的格子照中间那块 10×10 数
            let m = play.content.grid.margin
            func cell(_ x: Int, _ y: Int, _ z: Int) -> IslandCell { IslandCell(x + m, y, z + m) }
            log("空的小岛，\(play.scene.walkers.count) 只小动物，内存 \(LushGate.megabytes()) 兆")

            /// 照着孩子那样点：算出那一格在屏幕哪里，真的点下去。
            func tap(_ c: IslandCell, top: Bool = false) async {
                let at = play.scene.grid.floor(c) + SIMD3(0, top ? 1 : 0, 0)
                guard let p = play.scene.screen(at) else { return }
                play.tapped(at: p)
                await wait(0.7)
            }
            log("小手示范拖一排")
            await play.hint.show(play)
            log("示范完了，没有真的放：\(play.scene.grid.pieces.isEmpty)")
            play.choose(.window)
            play.choose(.block)
            await wait(1.5)
            for c in [cell(2, 0, 6), cell(3, 0, 6), cell(4, 0, 6)] { await tap(c) }
            await tap(cell(3, 0, 6), top: true)
            log("点了四下，放了 \(play.scene.grid.pieces.count) 块")
            play.toggle(.take)
            await wait(1)
            await tap(cell(3, 1, 6), top: true)
            play.toggle(.take)
            log("锤子敲掉一块，剩 \(play.scene.grid.pieces.count) 块")
            play.undo()
            await wait(1)
            log("撤销，回到 \(play.scene.grid.pieces.count) 块")

            /// 一点一点拖过去，录像里看得见半透明的那一排。
            func drag(_ from: IslandCell, _ to: IslandCell, holding: Bool = false, up: Float = 0) async {
                let floor = play.scene.grid
                guard let a = play.scene.screen(floor.floor(from) + SIMD3(0, up, 0)), let b = play.scene.screen(floor.floor(to)) else { return }
                play.press(at: a)
                await wait(0.5)
                if holding {
                    play.hold()
                    await wait(0.6)
                }
                // 拿起来的比手指高 44 点
                let end = b + SIMD2<Float>(0, holding ? 44 : 0), step = (end - a) / 20
                for k in 1...20 {
                    play.slide(to: a + step * Float(k))
                    await wait(0.05)
                }
                await wait(0.5)
                play.drop()
                await wait(1.2)
            }
            play.choose(.block)
            await wait(1)
            await drag(cell(0, 0, 2), cell(5, 0, 2))
            log("拖出一排，共 \(play.scene.grid.pieces.count) 块")
            await drag(cell(5, 0, 2), cell(7, 0, 1), holding: true, up: 0.8)
            log("按住挪走一块，还是 \(play.scene.grid.pieces.count) 块，浮出按钮：\(play.ring != nil)")
            await wait(1.5)
            play.choose(.block)
            await wait(2)
            log("再点一次，花纹冒出来：\(play.isPicking)")
            play.toggle(.take)
            await wait(1.2)
            await drag(cell(0, 0, 2), cell(5, 0, 2), up: 0.4)
            log("锤子划过去，剩 \(play.scene.grid.pieces.count) 块")
            play.undo()
            await wait(1.2)
            log("撤销一次，回到 \(play.scene.grid.pieces.count) 块")
            play.toggleWide()
            await wait(2.5)
            let before = play.scene.grid.pieces.count
            await tap(cell(5, 0, 5))
            await wait(1.5)
            log("看整座岛时点一下：走近了 \(!play.scene.isWide)，没有乱放 \(play.scene.grid.pieces.count == before)")

            // 楼梯自己朝着旁边那块；再点一下、点浮着的按钮，各转一格，按四下回到原来
            play.choose(.stairs)
            await wait(1)
            let step = cell(5, 0, 6)
            await tap(step)
            let first = play.scene.grid[step]?.turn
            await wait(0.8)
            await tap(step)
            let second = play.scene.grid[step]?.turn
            for _ in 0..<3 {
                play.turn(step)
                await wait(0.6)
            }
            log("楼梯先朝 \(first ?? -1)，点一下朝 \(second ?? -1)，再点三下朝 \(play.scene.grid[step]?.turn ?? -1)，按钮亮着：\(play.ring == step)")

            // 画花纹
            for (kind, colors) in [(IslandKind.block, ["#ff3b30"]), (.door, ["#0a84ff", "#ffd60a", "#ffd60a", "#ff3b30"]), (.roof, ["#a259e6", "#ff8fa3"]),
                                   (.window, ["#ffd60a", "#5ac8fa"]), (.fence, ["#34c759", "#ffd60a"]), (.stairs, ["#ff9f0a", "#8fd14f"])] {
                play.paintNew(kind)
                await wait(kind == .block ? 2.5 : 1.2)
                if let engine = model.board?.engine { paint(engine, colors: colors, scribble: true) }
                await wait(1)
                model.finishBoard()
                await wait(1.6)
            }
            play.paintGround()
            await wait(1.5)
            if let engine = model.board?.engine { paint(engine, colors: ["#bfe58a"], scribble: false) }
            await wait(1)
            model.finishBoard()
            await wait(1.6)
            log("画了 \(play.skins.count) 张花纹，内存 \(LushGate.megabytes()) 兆")

            let skins = play.held
            play.demo(IslandGrid.sample(play.content.grid, skins: skins).moved(by: m))
            await wait(3)
            log("盖好房子：屋子 \(play.scene.grid.rooms().count) 间")
            // 缩到头看整座岛，绕到另一边，再凑到很近
            play.scene.look(at: play.scene.overview, seconds: 1.5)
            await wait(3)
            log("缩到头：离 \(Int(play.scene.driver.pose.distance)) 米，岛一边 \(play.scene.grid.size) 格")
            play.scene.walkAround()
            await wait(2)
            play.scene.look(at: CameraPose(target: SIMD3(-1.5, 0.6, 1), distance: 2.5, pitch: -0.35, yaw: 0.2), seconds: 1.5)
            await wait(3)
            play.scene.look(at: CameraPose(target: SIMD3(-1.5, 0.6, 1), distance: 10, pitch: -0.55, yaw: 0.2), seconds: 2)
            await wait(2)
            if let room = play.scene.grid.rooms().first, let first = play.scene.walkers.first { log("请\(first.word)进屋：\(play.send(first, to: room))") }
            if play.scene.walkers.count > 1 { play.scene.walkers[1].go(IslandPlan(aim: .look, goal: cell(8, 2, 3)), grid: play.scene.grid) }
            // 等到真的睡着了再掀屋顶，云端慢，最多等一分半
            var waited = 0
            while waited < 90, !play.scene.walkers.contains(where: \.isAsleep) {
                await wait(1)
                waited += 1
            }
            log("等了 \(waited) 秒")
            play.peek()
            log("掀开屋顶，屋里睡着的：\(play.scene.walkers.filter(\.isAsleep).map(\.word))，站得最高的在第 \(play.scene.walkers.map(\.cell.y).max() ?? 0) 层")
            await wait(6)
            play.peek()
            play.dropWish()
            if let first = play.things.first {
                // 要两样：放了一样还差一样，要接着提醒；拿走一样又变回还差两样；够了才谢谢她
                play.makeWish(IslandWish(word: first.word, zh: first.zh, isMany: false, count: 2))
                log("小动物开口要：\(play.wish?.phrase ?? "没有要")")
                await wait(5)
                play.hold(thing: first.id)
                await wait(2)
                await tap(cell(8, 0, 8))
                log("放了一个，还差 \(play.wish.map { "\($0.left)" } ?? "（已经算完成了，不对）")")
                await wait(5)
                await tap(cell(7, 0, 8))
                log("放了两个，\(play.wish == nil ? "谢谢她了" : "还没算完成，不对")，岛上有 \(play.scene.grid.pieces.values.filter { $0.kind == .thing }.count) 个")
                await wait(5)
            }
            return (play.scene.grid, skins)
        }
        guard let (before, skins) = await firstVisit() else { return }

        // 回首页，等它放掉，再打开：一块不少
        model.openUniverse()
        await wait(4)
        log("回首页，内存 \(LushGate.megabytes()) 兆，小岛放掉了：\(oldPlay == nil && oldScene == nil)")
        model.openIsland(at: UnitPoint(x: 0.91, y: 0.44))
        await wait(7)
        guard let again = model.island else { return log("第二次没打开") }
        log("再打开，和刚才一样：\(again.scene.grid == before)，花纹 \(again.skins.count) 张，手里拿着画过的 \(again.held.count) 种，内存 \(LushGate.megabytes()) 兆")

        for (name, grid) in [("样板房", again.scene.grid), ("放满", IslandGrid.full(again.content.grid, skins: skins))] {
            again.demo(grid)
            await wait(3)
            again.resetPace()
            for yaw in [Float(1.6), 3.2, 4.8, 6.6] {
                again.scene.look(at: CameraPose(target: SIMD3(0, 0.6, 0), distance: 14, pitch: -0.6, yaw: yaw), seconds: 3)
                await wait(3.2)
            }
            again.scene.look(at: again.scene.overview, seconds: 1.5)
            await wait(4)
            log("\(name) \(grid.pieces.count) 块：\(again.pace)，内存 \(LushGate.megabytes()) 兆")
        }
        again.lower(to: .bare)
        await wait(2)
        again.resetPace()
        await wait(8)
        log("放满再降到最低一档：\(again.pace)")
        log("演示完了")
    }
}
