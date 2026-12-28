import RealityKit
import SwiftUI

extension Demo {
    /// 录像用：打开兔子的画板一块块慢慢填，看陪聊隔多久说一句；画好后全涂上，挨个问「它会不会」。
    @MainActor
    static func animals(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            guard let world = model.world, let pack = model.pack, let first = pack.elements.first(where: { $0.body != nil }) else { return }
            model.open(first)
            if let engine = model.board?.engine {
                let points = engine.sheet.points()
                engine.tool = .fill
                for region in engine.sheet.inside.sorted().prefix(6) {
                    guard let p = points[region] else { continue }
                    engine.color = "#007aff"
                    engine.fill(at: p)
                    await wait(7)
                }
            }
            model.finishBoard()
            await wait(6)
            paintAll(model)
            await wait(6)
            // 会飞的先问，它们最不容易正好闲着
            let all = pack.elements.filter { $0.can != nil }
            let animals = all.filter { $0.behavior == "fly" } + all.filter { $0.behavior != "fly" }
            // 同一只先跑再走，比一比分不分得出
            if let one = animals.first(where: { $0.can?.contains("walk") == true && $0.can?.contains("run") == true }), let actor = world.actors[one.id] {
                for id in ["run", "walk"] {
                    guard let command = Command.all.first(where: { $0.id == id }) else { continue }
                    for _ in 0..<10 where !actor.canPlay() { await wait(1) }
                    let places = command.move.places(for: actor, in: world)
                    guard PlayScene.show(command, by: one.id, in: world) else { continue }
                    world.isHushed = true
                    world.watch(one.id, over: places)
                    DemoLog.step("比一比：\(one.id) \(id)")
                    await wait(9)
                    world.isHushed = false
                }
            }
            while !Task.isCancelled {
                for one in animals {
                    // 正忙着就等一等，等不到换下一只
                    for _ in 0..<15 {
                        if model.askCan(one, in: world) {
                            DemoLog.step("问 \(one.id)")
                            break
                        }
                        await wait(1)
                    }
                    for _ in 0..<60 where model.isAskingCan { await wait(0.5) }
                    await wait(2)
                }
            }
        }
    }

    /// 录像用：会聊天的兔子。先在关着时点它，和平常一样；再当成打开了但连不上，它睡一会儿就收场；
    /// 接着点小猫、重新涂小猫，都要照常。反复演。
    @MainActor
    static func rabbitOff(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            paintAll(model)
            await wait(6)
            guard let world = model.world, let pack = model.pack,
                  let rabbit = world.entities["rabbit"], let cat = pack.element("cat"), let catBody = world.entities[cat.id] else { return }
            model.tapped(rabbit)
            await wait(12)
            model.buddy.pretendOffline()
            while !Task.isCancelled {
                // 正问着小猫「它会不会」时点兔子：问的收场，改成聊天；聊着的时候不来问
                let isAsked = model.askCan(cat, in: world)
                DemoLog.step("问小猫：\(isAsked)")
                await wait(4)
                // 兔子正忙、别的事占着台时点不开，隔一会儿再点
                for _ in 0..<15 {
                    if !model.buddy.isActive, !model.buddy.isComing { model.tapped(rabbit) }
                    await wait(2)
                    if model.buddy.isActive { break }
                }
                DemoLog.step("在聊天：\(model.buddy.isActive)，还在问：\(model.isAskingCan)")
                await wait(3)
                DemoLog.step("聊着时问小猫：\(model.askCan(cat, in: world))，还在聊：\(model.buddy.isActive)")
                model.buddy.press()
                await wait(2.5)
                model.buddy.release()
                await wait(14)
                model.tapped(catBody)
                await wait(8)
                model.open(cat)
                await wait(4)
                if let engine = model.board?.engine {
                    let points = engine.sheet.points()
                    engine.tool = .fill
                    engine.color = "#ff9500"
                    for region in engine.sheet.inside.sorted() {
                        if let p = points[region] { engine.fill(at: p) }
                        await wait(0.8)
                    }
                }
                await wait(2)
                model.finishBoard()
                await wait(14)
            }
        }
    }

    /// 录像用：八只小动物挨个聊，一只换到下一只不先点返回；它先开口，等她久了指一样东西；每只说两次，边说边做动作，说完第二次自己收场。聊完点几处空地，最近的走过去。
    @MainActor
    static func chats(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            paintAll(model)
            await wait(6)
            guard let world = model.world, let pack = model.pack else { return }
            model.buddy.pretendChat()
            for (n, one) in pack.elements.filter({ $0.kind == .actor }).enumerated() {
                guard let body = world.entities[one.id] else { continue }
                for _ in 0..<12 {
                    if model.buddy.who != one.id, !model.buddy.isComing { model.tapped(body) }
                    await wait(1.5)
                    if model.buddy.who == one.id { break }
                }
                DemoLog.step("点了\(one.chinese)，在聊的是 \(model.buddy.who ?? "没有")")
                guard model.buddy.who == one.id else { continue }
                // 开场白 3 秒，等 2 秒，它指一样东西给她看。前两只等完，后面的早点开口
                await wait(n < 2 ? 10 : 4)
                for _ in 0..<2 {
                    model.buddy.press()
                    await wait(1)
                    model.buddy.release()
                    await wait(8)
                }
                DemoLog.step("说完以后还在聊：\(model.buddy.isActive)")
            }
            model.buddy.leave()
            await wait(3)
            for spot in [SIMD2<Float>(-2.5, 1.2), SIMD2(0.2, 1.2), SIMD2(4.6, 0.2)] {
                let who = PlayScene.call(to: spot, in: world) { id in
                    DemoLog.step("\(id) 过不去，走到头了，说一句")
                    model.cameClose(id)
                }
                DemoLog.step("叫到 \(spot)：\(who ?? "都忙着")")
                await wait(10)
            }
        }
    }

    /// 一段没有声音的录音，演示聊天时当成它在说话。
    static func silence(seconds: Int) -> Data {
        let rate = 8000, count = rate * seconds
        func bytes(_ v: Int, _ size: Int) -> Data { Data((0..<size).map { UInt8((v >> (8 * $0)) & 255) }) }
        let parts: [Data] = [Data("RIFF".utf8), bytes(36 + count * 2, 4), Data("WAVEfmt ".utf8), bytes(16, 4), bytes(1, 2), bytes(1, 2),
                             bytes(rate, 4), bytes(rate * 2, 4), bytes(2, 2), bytes(16, 2), Data("data".utf8), bytes(count * 2, 4), Data(count: count * 2)]
        return parts.reduce(into: Data()) { $0.append($1) }
    }

    /// 截图用：feedwhat 它自己说想吃什么，feedwho 听给谁，feed 两样一起听，whojump 看谁在跳。
    /// 每次先停 12 秒，再替孩子答：先喂错一次，再喂对。
    @MainActor
    static func play(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            paintAll(model)
            await wait(3)
            guard let world = model.world, let pack = model.pack else { return }
            while !Task.isCancelled {
                let who = "rabbit", thing = "apple", tray = ["banana", "apple", "orange"]
                func give(_ stage: Give.Stage) -> Quest.Question {
                    let give = Give(stage: stage, food: thing, who: [who], tray: stage == .who ? [thing] : tray)
                    return Quest.Question(word: stage.key, prompt: stage == .what ? "I want an apple, please!" : "Give the rabbit an apple.", targets: give.answers,
                                          phrase: "apple", rung: .give, chinese: stage == .what ? "我想吃苹果！" : "把苹果给兔子。", play: .give(give), cheer: "An apple for the rabbit!")
                }
                let question: Quest.Question
                switch screen {
                case "feedwhat": question = give(.what)
                case "feedwho": question = give(.who)
                case "feed": question = give(.both)
                default:
                    question = Quest.Question(word: "say:jump", prompt: "Who is jumping?", targets: [who], phrase: "jumping", rung: .act,
                                              chinese: "谁在跳？", play: .act(command: "jump", who: who), cheer: "The rabbit is jumping!")
                }
                model.demoTask(question)
                guard model.quest != nil else {
                    await wait(1)
                    continue
                }
                await wait(12)
                @MainActor func drop(_ food: String, _ id: String) { if let p = world.circle(around: id)?.center { _ = model.dropFood(food, at: p) } }
                if question.give != nil {
                    drop(screen == "feedwho" ? thing : "banana", screen == "feedwho" ? "cat" : who)
                    await wait(8)
                    drop(thing, who)
                } else {
                    for id in ["cat", who] {
                        if let e = pack.element(id).flatMap({ world.entities[$0.id] }) { model.tapped(e) }
                        await wait(6)
                    }
                }
                await wait(8)
                model.leaveQuest()
                await wait(4)
            }
        }
    }

    /// 录像用：试穿。衣架上的都涂好，兔子一套一套地换：短袖短裤、毛衣短裙、连衣裙、长裤。
    @MainActor
    static func wear(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let pack = model.pack else { return }
            let sets = [["tshirt", "shorts", "socks", "shoes", "cap"], ["sweater", "skirt"], ["dress"], ["tshirt", "pants"]]
            while !Task.isCancelled {
                for set in sets {
                    for id in set {
                        guard let thing = pack.element(id), thing.wear != nil else { continue }
                        // 台上空了再点，点了自己会来穿
                        for _ in 0..<60 where !Turns.Busy.stage.isDisjoint(with: model.busy) || model.voice.isBusy { await wait(0.5) }
                        model.wardrobe.close()
                        model.wardrobe.tapped(thing)
                        await wait(2)
                        for _ in 0..<60 where model.wardrobe.isBusy { await wait(0.5) }
                        DemoLog.step("换上 \(id)，穿着：\(world.actors.keys.sorted().flatMap { model.wardrobe.wears($0).map(\.en) })")
                    }
                    model.wardrobe.close()
                    // 让它自己走一走，看走路和转身时有没有穿出来
                    await wait(8)
                }
            }
        }
    }

    /// 录像用：它在做什么。一处处点，问是谁时先点错一次。散场后歇一会儿，从下一处开始再来。
    @MainActor
    static func doing(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let spots = world.pack.doing?.spots else { return }
            var next = 0
            while !Task.isCancelled {
                repeat {
                    if let element = world.pack.element(spots[next % spots.count].by) { DemoLog.step("去 \(element.id)：\(model.doing.tapped(element))") }
                    next += 1
                    await wait(3)
                    while model.doing.isBusy, !model.doing.isSettled { await wait(0.5) }
                    // 说完了，看看要不要找是谁
                    await wait(5)
                    if model.doing.isAsking {
                        _ = model.doing.demoAnswer(wrong: true)
                        await wait(4)
                        _ = model.doing.demoAnswer()
                        await wait(3)
                    }
                } while model.doing.isBusy
                await wait(8)
            }
        }
    }

    /// 录像用：画什么就能玩什么。小车、乱画一团、几个散开的点、很细的一圈，轮着吃和坐；坐完停下，再点它一次。
    @MainActor
    static func draw(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            let play = model.draws
            /// 等它问，点一样；问不到就算了。
            @MainActor func choose(_ use: DrawnShape.Use) async -> Bool {
                for _ in 0..<40 where play.choices.isEmpty { await wait(0.5) }
                await wait(1.2)
                play.pick(use)
                // 选完按钮过一下才收起来：先等它收，不然会当成又在问，坐还没开始就停了
                for _ in 0..<20 where !play.choices.isEmpty { await wait(0.1) }
                for _ in 0..<120 where play.choices.isEmpty && play.isBusy { await wait(0.5) }
                return play.isBusy
            }
            var round = 0
            while !Task.isCancelled {
                let name = scribbles[round % scribbles.count].name
                model.drawAnything()
                await wait(2.5)
                guard let engine = model.board?.engine else {
                    DemoLog.step("白纸没打开")
                    await wait(5)
                    continue
                }
                scribble(round, on: engine)
                await wait(1.5)
                model.finishBoard()
                let isEating = round % 2 == 1
                DemoLog.step("画了\(name)，\(isEating ? "吃" : "坐")")
                let isAsking = await choose(isEating ? .eat : .ride)
                DemoLog.step("演完，又在问：\(isAsking)")
                if isAsking {
                    // 坐完一圈：先不玩了，停到一边，再点它，这次吃掉
                    play.stop()
                    await wait(4)
                    DemoLog.step("点停着的：\(play.demoTap())")
                    _ = await choose(.eat)
                }
                for _ in 0..<40 where play.isBusy { await wait(0.5) }
                await wait(4)
                round += 1
            }
        }
    }

    /// 录像和测试用的几种画：纸面坐标占整张纸的几成，一笔一串点。
    static let scribbles: [(name: String, strokes: [(color: String, size: CGFloat, points: [CGPoint])])] = {
        func ring(_ x: Double, _ y: Double, _ r: Double) -> [CGPoint] {
            (0...28).map { k in
                let a = Double(k) / 28 * 2 * Double.pi
                return CGPoint(x: x + cos(a) * r * 0.75, y: y + sin(a) * r)
            }
        }
        func path(_ points: [(Double, Double)]) -> [CGPoint] { points.map { CGPoint(x: $0.0, y: $0.1) } }
        let car = [(color: "#ff3b30", size: CGFloat(30), points: path([(0.2, 0.6), (0.2, 0.45), (0.35, 0.44), (0.42, 0.3), (0.6, 0.3), (0.67, 0.44), (0.82, 0.46), (0.82, 0.6), (0.2, 0.6)])),
                   (color: "#0a84ff", size: CGFloat(30), points: ring(0.35, 0.64, 0.08)), (color: "#0a84ff", size: CGFloat(30), points: ring(0.68, 0.64, 0.08))]
        let mess = [(color: "#34c759", size: CGFloat(40), points: (0...60).map { k in CGPoint(x: 0.5 + 0.22 * sin(Double(k) * 1.7), y: 0.5 + 0.26 * cos(Double(k) * 2.3)) })]
        let dots = [(0.15, 0.2), (0.8, 0.25), (0.5, 0.55), (0.25, 0.8), (0.85, 0.8)].map { p in (color: "#ffd60a", size: CGFloat(40), points: path([(p.0, p.1), (p.0 + 0.01, p.1)])) }
        let thin = [(color: "#af52de", size: CGFloat(8), points: ring(0.5, 0.5, 0.3))]
        return [(name: "小车", strokes: car), (name: "乱画一团", strokes: mess), (name: "散开的点", strokes: dots), (name: "细细一圈", strokes: thin)]
    }()

    /// 用画笔一笔一笔画上去。
    @MainActor
    static func scribble(_ k: Int, on engine: PaperEngine) {
        engine.tool = .pen
        for stroke in scribbles[k % scribbles.count].strokes {
            engine.color = stroke.color
            engine.size = stroke.size
            let points = stroke.points.map { CGPoint(x: $0.x * Paper.size.width, y: $0.y * Paper.size.height) }
            guard let first = points.first else { continue }
            engine.begin(at: first)
            for p in points.dropFirst() { engine.move(to: p) }
            engine.end()
        }
    }

    /// 录像用：星空电影。放电影挑前三张；记起来第二问先答反一次。
    @MainActor
    static func movie(_ model: AppModel, isMovie: Bool, speaks: Bool = false) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            // 别的世界也有她的画：每个世界挑几样会动的、能穿的和东西涂好
            for pack in model.packs where pack.id != model.pack?.id {
                let some = pack.elements.filter { $0.kind == .actor }.prefix(1) + pack.elements.filter { $0.wear != nil && !$0.isMany }.prefix(2)
                for element in some {
                    guard let sheet = pack.sheet(for: element) else { continue }
                    let engine = model.store.open(world: pack.id, element: element.id, sheet: sheet)
                    paint(engine, colors: ["#5ac8fa", "#ff3b30", "#ffd60a"].shuffled(), scribble: true)
                    if let image = engine.textureImage() { model.store.save(world: pack.id, element: element.id, engine: engine, awake: true, texture: image) }
                    await wait(0.05)
                }
            }
            // 先换上假耳朵，不碰麦克风
            if speaks { model.talk.use(PretendEars([], after: 1)) }
            await wait(8)
            guard let world = model.world, let movie = world.pack.movie, let start = world.pack.element(isMovie ? movie.by : movie.forget) else { return }
            while !Task.isCancelled {
                DemoLog.step("点\(start.name)：\(model.movie.tapped(start))")
                var asked = 0
                while model.movie.isBusy {
                    await wait(1.6)
                    if speaks {
                        model.movie.demoSpeak()
                        continue
                    }
                    guard model.movie.isAsking || !model.movie.cards.isEmpty else { continue }
                    model.movie.demoStep(wrong: asked == 1)
                    asked += 1
                }
                await wait(8)
            }
        }
    }

    /// 录像用：玩具房。每次先点错一次再点对。
    @MainActor
    static func toys(_ model: AppModel, _ name: String) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let toys = world.pack.toys else { return }
            let all = ["show": toys.show?.by, "cup": toys.cup?.by, "bear": toys.gift?.by, "puzzle": toys.puzzle?.by]
            guard let by = all[name] ?? nil, let start = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点\(start.name)：\(model.toys.tapped(start))")
                var steps = 0
                while model.toys.isBusy {
                    await wait(1.6)
                    model.toys.demoStep(wrong: steps == 3)
                    steps += 1
                }
                await wait(8)
            }
        }
    }

    /// 录像用：一起收拾。头两问先点错再点对，后面的直接点对。
    @MainActor
    static func tidy(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.tidy?.by, let table = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点桌子：\(model.tidy.tapped(table))")
                var asked = 0
                while model.tidy.isBusy {
                    await wait(0.3)
                    guard model.tidy.demoTarget(wrong: false) != nil else { continue }
                    await wait(3)
                    if asked < 2, let other = model.tidy.demoTarget(wrong: true) {
                        _ = model.tidy.tapped(other)
                        await wait(3)
                    }
                    asked += 1
                    if let right = model.tidy.demoTarget(wrong: false) { _ = model.tidy.tapped(right) }
                }
                await wait(8)
            }
        }
    }

    /// 录像用：要她帮忙的小故事。每次先点错再点对。
    @MainActor
    static func tale(_ model: AppModel, skills: Bool = false) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let tale = world.pack.tale else { return }
            // 一个世界里有几个故事的轮着演
            let doors = skills ? [tale.skills?.by].compactMap { $0 } : [tale.by] + (tale.more ?? []).map { $0.by }
            var turn = 0
            while !Task.isCancelled, !doors.isEmpty {
                guard let start = world.pack.element(doors[turn % doors.count]) else { return }
                turn += 1
                DemoLog.step("点开始：\(model.tale.tapped(start))")
                while model.tale.isBusy {
                    await wait(0.3)
                    if !model.tale.choices.isEmpty {
                        await wait(2.5)
                        model.tale.demoPick(wrong: true)
                        await wait(3)
                        model.tale.demoPick(wrong: false)
                    } else if !model.tale.skills.isEmpty {
                        await wait(2)
                        if model.tale.demoSkill() { DemoLog.step("点动作：\(model.tale.asked?.id ?? "")") }
                    } else if !model.tale.goals.isEmpty {
                        await wait(3)
                        if let id = model.tale.demoFind() { DemoLog.step("点到：\(id)") }
                    } else if model.tale.demoTarget(wrong: false) != nil {
                        await wait(3)
                        if let other = model.tale.demoTarget(wrong: true) { _ = model.tale.tapped(other) }
                        await wait(3)
                        if let right = model.tale.demoTarget(wrong: false) { _ = model.tale.tapped(right) }
                    }
                }
                await wait(8)
            }
        }
    }

    /// 录像用：水果宴。第一样先猜错一次再猜对，后面的直接猜对。
    @MainActor
    static func feast(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.feast?.by, let table = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点宴会桌：\(model.feast.tapped(table))")
                var isFirst = true
                while model.feast.isBusy {
                    await wait(0.3)
                    guard !model.feast.choices.isEmpty else { continue }
                    await wait(3)
                    if isFirst {
                        model.feast.demoPick(wrong: true)
                        await wait(3)
                    }
                    isFirst = false
                    model.feast.demoPick()
                }
                await wait(8)
            }
        }
    }

    /// 录像用：潜水艇巡游。每问一次先点错一只再点对。
    @MainActor
    static func patrol(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.patrol?.by, let boat = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点潜水艇：\(model.patrol.tapped(boat))")
                while model.patrol.isBusy {
                    await wait(0.3)
                    guard model.patrol.demoTarget(wrong: false) != nil else { continue }
                    await wait(2.5)
                    if let other = model.patrol.demoTarget(wrong: true) { _ = model.patrol.tapped(other) }
                    await wait(3)
                    if let right = model.patrol.demoTarget(wrong: false) { _ = model.patrol.tapped(right) }
                }
                await wait(8)
            }
        }
    }

    /// 录像用：迎接客人。每位客人的心情先点错一次再点对，难过的随便送一样，问到她自己时点开心。
    @MainActor
    static func welcome(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.welcome?.by, let castle = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点城堡：\(model.welcome.tapped(castle))")
                while model.welcome.isBusy {
                    await wait(0.3)
                    guard model.welcome.tray != nil else { continue }
                    await wait(2.5)
                    if model.welcome.isListening {
                        model.welcome.demoPick(wrong: true)
                        await wait(2.5)
                    }
                    model.welcome.demoPick()
                    await wait(1.5)
                }
                await wait(8)
            }
        }
    }

    /// 录像用：帐篷里是谁。每只先猜错一次再猜对，最后一只自己跳出来。
    @MainActor
    static func tent(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.tent?.by, let tent = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点帐篷：\(model.tent.tapped(tent))")
                while model.tent.isBusy {
                    await wait(0.3)
                    guard !model.tent.choices.isEmpty else { continue }
                    await wait(5)
                    model.tent.demoPick(wrong: true)
                    await wait(4)
                    model.tent.demoPick()
                    await wait(2)
                }
                await wait(8)
            }
        }
    }

    /// 录像用：彩虹大游行。要什么发什么，每只先拿错一次颜色。走完歇一会儿再来。
    @MainActor
    static func parade(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            while !Task.isCancelled {
                model.parade.demoStart()
                DemoLog.step("大游行：\(model.parade.isBusy)")
                while model.parade.isBusy {
                    var isWrong = true
                    while model.parade.isBusy, !model.parade.shelf.isEmpty {
                        await wait(2.4)
                        model.parade.demoPick(wrong: isWrong)
                        isWrong = false
                    }
                    await wait(0.3)
                }
                await wait(8)
            }
        }
    }

    /// 录像用：照镜子。随便点几处，问了就点着数，第一次故意点错。照完歇一会儿换一只再来。
    @MainActor
    static func mirror(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            while !Task.isCancelled {
                model.mirror.demoStart()
                DemoLog.step("照镜子：\(model.mirror.isBusy)")
                var step = 0
                while model.mirror.isBusy {
                    await wait(2.6)
                    model.mirror.demoTouch(step, wrong: step == 4)
                    step += 1
                }
                await wait(5)
            }
        }
    }

    /// 录像用：颜色喷泉。点喷泉，问到哪个点哪个，要颜色时先点错一次。喷完歇一会儿再来一遍。
    @MainActor
    static func spring(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let by = world.pack.spring?.by, let fountain = world.pack.element(by) else { return }
            while !Task.isCancelled {
                DemoLog.step("点喷泉：\(model.spring.tapped(fountain))")
                var isWrong = true
                while model.spring.isBusy {
                    await wait(3)
                    if model.spring.demoTap(wrong: isWrong) { isWrong.toggle() }
                }
                await wait(6)
            }
        }
    }

    /// 录像用：菜地。一样样地画、长出来、摘下来数，小动物来要时先拿错一次再拿对。反复演。
    @MainActor
    static func garden(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let garden = model.pack?.garden else { return }
            let farmer = model.gardener, colors = ["#ff3b30", "#0a84ff", "#ffd60a", "#34c759"]
            var round = 0
            while !Task.isCancelled {
                let word = garden.crops[round % garden.crops.count]
                farmer.choose(word)
                await wait(3)
                if let engine = model.board?.engine { paint(engine, colors: [colors[round % colors.count]], scribble: true) }
                await wait(1.5)
                model.finishBoard()
                // 长完、问完再摘
                await wait(9)
                var picked = 0
                while farmer.demoPick() {
                    picked += 1
                    await wait(1.6)
                }
                DemoLog.step("种了 \(word)，摘了 \(picked) 个")
                for _ in 0..<40 where !farmer.isAsked && farmer.isBusy { await wait(0.5) }
                DemoLog.step("小动物来要：\(farmer.isAsked)")
                await wait(4)
                if farmer.demoHand(wrong: true) { await wait(3.5) }
                while farmer.demoHand() { await wait(1.8) }
                for _ in 0..<40 where farmer.isBusy { await wait(0.5) }
                await wait(4)
                round += 1
            }
        }
    }

    /// 录像用：服装店。先画好一件看小动物来不来穿，再客人来买（点错一次再点对）、找被风吹跑的，最后点衣服换一版。反复演。
    @MainActor
    static func shop(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            await wait(3)
            paintAll(model)
            await wait(8)
            guard let world = model.world, let pack = model.pack, let shop = pack.shop else { return }
            /// 等台上空了，最多 30 秒。
            @MainActor func quiet() async { for _ in 0..<60 where model.quest != nil || model.awakening || model.wardrobe.isBusy { await wait(0.5) } }
            @MainActor func tap(_ id: String) { if let entity = world.entities[id] { model.tapped(entity) } }
            let colors = ["#ff3b30", "#0a84ff", "#ffd60a", "#34c759"]
            var round = 0
            while !Task.isCancelled {
                for (k, thing) in pack.garments.enumerated() {
                    let color = colors[(round + k) % colors.count]
                    model.open(thing)
                    await wait(3)
                    if let engine = model.board?.engine { paint(engine, colors: [color], scribble: true) }
                    await wait(1.5)
                    model.finishBoard()
                    await wait(4)
                    await quiet()
                    DemoLog.step("画好 \(thing.id)，穿着：\(world.actors.keys.sorted().flatMap { model.wardrobe.wears($0).map(\.en) })")
                    // 有模型的，多等一会儿，看它走过去、转圈、说话
                    let canWear = world.actors.keys.contains { pack.wearFile(thing.id, by: $0) != nil }
                    if canWear {
                        await wait(14)
                        await quiet()
                        tap(thing.id)
                        await wait(3)
                        if let old = model.wardrobe.rack?.items.last { model.wardrobe.choose(old.id) }
                        await wait(14)
                        await quiet()
                    }
                    // 客人来买
                    let main = Voice.english(color), order = Wear.order(thing, color: main), who = shop.guests[(round + k) % shop.guests.count]
                    model.demoTask(Quest.Question(word: thing.word ?? thing.id, prompt: order.en, targets: [thing.id], phrase: order.thing, chinese: order.zh,
                                                  play: .buy(who: who), cheer: order.thing.capitalizedFirst + "!"))
                    DemoLog.step("\(who) 来买 \(thing.id)：\(model.quest != nil)")
                    if model.quest != nil {
                        for _ in 0..<24 where !model.isAsking { await wait(0.5) }
                        await wait(5)
                        if let wrong = pack.garments.first(where: { $0.id != thing.id }) { tap(wrong.id) }
                        await wait(6)
                        tap(thing.id)
                        await wait(8)
                        model.leaveQuest()
                        await wait(3)
                    }
                    // 风把它吹跑
                    if let spot = thing.lost.flatMap({ $0.isEmpty ? nil : $0[round % $0.count] }), let by = pack.element(spot.by)?.spoken {
                        let name = thing.isMany ? Count.plural(thing.word ?? "") : thing.word ?? ""
                        model.demoTask(Quest.Question(word: thing.word ?? thing.id, prompt: "Where \(thing.isMany ? "are" : "is") my \(name)?", targets: [thing.id], phrase: name,
                                                      chinese: "我的\(thing.chinese)在哪里？", play: .seek(Seek(id: thing.id, who: who, spot: spot)),
                                                      cheer: "\(thing.isMany ? "They're" : "It's") \(spot.how) the \(by)!"))
                        DemoLog.step("吹跑 \(thing.id)：\(model.quest != nil)")
                        if model.quest != nil {
                            await wait(7)
                            tap(thing.id)
                            await wait(8)
                            model.leaveQuest()
                            await wait(4)
                        }
                    }
                }
                round += 1
            }
        }
    }

    /// 录像用：从第一个世界起一个个走过去，每个都涂好、长完、绕一小圈，看门都通、默认都是实景。
    @MainActor
    static func everyWorld(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.3) }
        model.unlockAll()
        for (k, pack) in model.packs.enumerated() {
            if k > 0 {
                model.travel(to: pack)
                while model.world?.pack.id != pack.id || !model.worldVisible { await wait(0.3) }
            }
            await wait(3)
            paintAll(model)
            await wait(16)
            await orbit(model, seconds: 14)
        }
    }

    /// 录像用：凑近一只动物，镜头一直跟着它，慢慢转过去看另一面。它走开了也拍得到。
    @MainActor
    private static func closeUp(_ id: String, in world: World3D, seconds: Double) async {
        guard let actor = world.actors[id] else { return DemoLog.step("\(id) 不在世界里，没拍") }
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        actor.stay(for: Float(seconds) + 4)
        world.ceremonyView(id)
        await wait(1.3)
        var yaw = world.yaw, seen = actor.center
        let pitch = min(world.pitch, -0.3), distance = world.distance, steps = Int(seconds * 30)
        DemoLog.step("近看 \(id)")
        for k in 0..<steps {
            // 走远了：从新地方重新挑一个没东西挡着的角度
            if simd_distance(actor.center, seen) > 1.5 {
                world.ceremonyView(id, duration: 0.4)
                await wait(0.5)
                (yaw, seen) = (world.yaw, actor.center)
            }
            let turn = Float(k) / Float(max(steps - 1, 1)) * 1.2 - 0.3
            world.setCamera(yaw: yaw + turn, pitch: pitch, distance: distance, target: actor.center)
            await wait(1.0 / 30)
        }
    }

    /// 录像用，例如 pets-farm：没涂的先凑近看一眼，全涂好后每只动物看两个角度，最后开一次画板看小预览。
    @MainActor
    static func pets(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.3) }
        guard let world = model.world, let pack = model.pack else { return }
        let animals = pack.elements.filter { $0.kind == .actor && pack.furry($0) != nil }
        await wait(6)
        for one in animals.prefix(2) { await closeUp(one.id, in: world, seconds: 5) }
        paintAll(model)
        await wait(12)
        for one in animals { await closeUp(one.id, in: world, seconds: 9) }
        // 毛改用半透明那一路再看两只，和上面比：只有上面还漏底色时才需要换成这一种
        for one in animals.prefix(2) {
            if let entity = world.model(of: one.id) {
                Lush.change(entity) { m in if Toon.coat(of: m) == .fur { m.blending = .transparent(opacity: .init(scale: 1, texture: nil)) } }
            }
            DemoLog.step("\(one.id) 的毛换成半透明那一路")
            await closeUp(one.id, in: world, seconds: 6)
        }
        guard let first = animals.first else { return }
        model.open(first)
        await wait(8)
        model.finishBoard()
    }

    /// 录像用，例如 visit-farm：没涂的样子，一下子全涂好，绕岛看一圈；会转的点开画板、重涂、回来接着转；
    /// 动物重涂一次；有数字和方位的各问一题；最后去下一个世界。
    @MainActor
    static func visit(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        while !model.worldVisible { await wait(0.3) }
        guard let world = model.world, let pack = model.pack else { return }
        await wait(8)
        paintAll(model)
        model.unlockAll()
        await wait(18)      // 等花草长完
        await orbit(model, seconds: 36)
        world.overview(around: nil, duration: 1)
        await wait(4)
        var again: [WorldPack.Element] = pack.elements.filter { $0.motion == "spin" || $0.motion == "whirl" }
        if let animal = pack.elements.first(where: { $0.kind == .actor }) { again.append(animal) }
        for element in again {
            model.open(element)
            await wait(5)
            if let engine = model.board?.engine { paint(engine, colors: ["#ff3b30", "#ffd60a", "#007aff"]) }
            await wait(2)
            model.finishBoard()
            while model.awakening { await wait(0.3) }
            await wait(8)
        }
        var questions: [Quest.Question] = []
        if let group = pack.countedGroups.last {
            let phrase = Count.phrase(group.count, group.noun)
            questions.append(Quest.Question(word: Ladder.number(group.count), prompt: "Find \(phrase).", targets: group.targets, phrase: phrase, rung: .number))
        }
        if let spot = pack.placedThings.last, let by = spot.by.spoken {
            let phrase = "\(spot.how) the \(by)"
            questions.append(Quest.Question(word: Ladder.place(spot.how), prompt: "What is \(phrase)?", targets: spot.targets, phrase: phrase, rung: .place))
        }
        for question in questions {
            model.demoTask(question)
            await wait(6)
            if let id = question.targets.first, let entity = world.entities[id] { model.tapped(entity) }
            await wait(6)
            model.leaveQuest()
            await wait(3)
        }
        guard let here = model.packs.firstIndex(where: { $0.id == pack.id }) else { return }
        let next = model.packs[(here + 1) % model.packs.count]
        model.travel(to: next)
        while model.world?.pack.id != next.id || !model.worldVisible { await wait(0.3) }
        await wait(10)
    }
}
