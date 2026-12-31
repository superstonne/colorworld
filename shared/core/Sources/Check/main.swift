import Foundation
import RealityKit
import simd
@testable import Core

typealias Bundle = Core.Bundle

// 在 Linux 和安卓上真的跑一遍：打开每个世界的内容包，走一条路，认一笔颜色。
// 用法：Check <Resources 文件夹> [把要念的每一句写到这个文件]

/// 错了几处。查完全部才报，一轮云端能看到所有的错。
nonisolated(unsafe) var wrong = 0
func need(_ ok: Bool, _ what: String) {
    print((ok ? "对  " : "错  ") + what)
    if !ok { wrong += 1 }
}

let turn = simd_float4x4([0, 0, -2, 0], [0, 2, 0, 0], [2, 0, 0, 0], [3, 4, 5, 1])
let there = turn * SIMD4<Float>(1, 2, 3, 1), back = turn.inverse * there
need(simd_distance(back, [1, 2, 3, 1]) < 0.0001, "矩阵求逆")
need(simd_cross([1, 0, 0], [0, 1, 0]) == [0, 0, 1], "叉乘")

Bundle.main = Bundle(root: URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Resources", isDirectory: true))
let folder = Bundle.main.root.appendingPathComponent("worlds", isDirectory: true)
let names = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
let packs = WorldPack.bundled(drafts: true)      // 读不出来的那个会自己打印原因
for pack in packs {
    print("对  世界 \(pack.name)（\(pack.en)）：\(pack.elements.count) 样东西，\(Set(pack.elements.compactMap(\.word)).count) 个词")
}
need(!names.isEmpty && packs.count == names.count, "\(names.count) 个世界都读得出来")

// 点东西、涂好、挑颜色该念什么
@MainActor func speech() throws {
    let teacher = Teacher(content: Bundle.main.root, book: nil)
    need(teacher.all().count == packs.filter { !$0.isDraft }.count, "说话那边也读得出每个世界")
    let first = teacher.name("rabbit", in: "forest", color: nil, waking: false, again: false)
    need(first == .init(en: "Rabbit!", zh: "兔子"), "第一次点兔子：\(String(describing: first))")
    let awake = teacher.name("rabbit", in: "forest", color: "#ff8fa3", waking: true, again: false)
    need(awake?.en == "A pink rabbit!", "涂成粉色：\(String(describing: awake))")
    need(teacher.name(color: "#ff3b30", again: false) == .init(en: "red", zh: "红色"), "挑红色")
    need(teacher.book.words["rabbit"]?.heard == 2, "听过几次记下了")
    let lines = teacher.everyLine(), known = Set(lines)
    // 每样东西点很多遍、各种颜色都涂过，念到的都在单子里，打包才不会漏
    for pack in teacher.all() {
        for one in pack.elements {
            for (i, c) in ColorBox.all.flatMap(\.colors).enumerated() {
                for waking in [false, true] {
                    guard let said = teacher.name(one.id, in: pack.id, color: waking ? c.hex : nil, waking: waking, again: i % 3 == 0) else { continue }
                    if let en = said.en, !known.contains("en-US|normal|" + en) { need(false, "单子里没有：\(en)") }
                    if let zh = said.zh, !known.contains("zh-CN|normal|" + zh) { need(false, "单子里没有：\(zh)") }
                }
            }
        }
    }
    need(true, "可能念到的 \(lines.count) 句都在单子里")
    if CommandLine.arguments.count > 2 { try (lines.joined(separator: "\n") + "\n").write(toFile: CommandLine.arguments[2], atomically: true, encoding: .utf8) }
}
try MainActor.assumeIsolated { try speech() }

// 每个世界过 3 分钟日子：不乱飞、不出格，涂好的走得开，活过来的仪式做得完，镜头不出圈
@MainActor func living() {
    for pack in packs where !pack.isDraft {
        let animals = pack.elements.filter { $0.kind == .actor }
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0.id, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let rests = Dictionary(uniqueKeysWithValues: pack.elements.filter { $0.kind == .scenery && $0.motion != nil }.map { ($0.id, [Float](arrayLiteral: 1, 0, 1)) })
        let life = Life(pack, .init(bodies: bodies, rests: rests, awake: animals.dropFirst().map(\.id), isGentle: false))
        life.resize(width: 850, height: 390)
        var far = [Float](repeating: 0, count: animals.count), clips = Set<Int>(), worst: Float = 0
        for frame in 0..<(180 * 30) {
            if frame == 900, let first = animals.first { life.awaken(first.id) }
            if frame % 700 == 0, let one = animals.randomElement() { life.tapped(one.id) }
            if frame == 2000 {
                _ = life.touch(.down, finger: 1, at: [400, 200], time: 0)
                for k in 1...20 { _ = life.touch(.move, finger: 1, at: [400 + Float(k) * 12, 200], time: Double(k) / 60) }
                _ = life.touch(.up, finger: 1, at: [640, 200], time: 0.35)
            }
            let all = life.step(dt: 1.0 / 30)
            need1(all.count == 6 + life.names.count * Life.width + StoryBits.width + Hours.width + GiftStage.width + FarmStage.width + Door.width + WishStage.width && all.allSatisfy(\.isFinite), "\(pack.id) 第 \(frame) 帧的数不对")
            for i in animals.indices {
                let k = 6 + i * Life.width, home = animals[i].home?.vec3 ?? .zero, at = SIMD3(all[k], all[k + 1], all[k + 2])
                far[i] = max(far[i], simd_distance(at, home))
                worst = max(worst, abs(at.x), abs(at.z))
                clips.insert(Int(all[k + 8]))
            }
        }
        need(worst < 14, "\(pack.name)：最远走到 \(worst) 米，\(far.filter { $0 > 0.3 }.count)/\(animals.count) 只离开过家，用到 \(clips.count) 秒不同的动作")
        need(far.filter { $0 > 0.3 }.count * 2 >= animals.count, "多数都走动了")
    }
}
func need1(_ ok: Bool, _ what: @autoclosure () -> String) { if !ok { need(false, what()) } }
MainActor.assumeIsolated { living() }

// 小任务：每个世界都出得了题；点错了说出她点的、再念一遍题；点对了收起来；没人理自己收起来
@MainActor func asking() {
    for pack in packs where !pack.isDraft {
        let rests = Dictionary(uniqueKeysWithValues: pack.elements.filter { $0.kind == .scenery }.map { ($0.id, [Float](arrayLiteral: 1, 0, 1)) })
        let bodies = Dictionary(uniqueKeysWithValues: pack.elements.filter { $0.kind == .actor }.map { ($0.id, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: rests, awake: [], isGentle: false))
        let play = Play(pack, teacher: Teacher(content: Bundle.main.root, book: nil), life: life)
        func run(_ seconds: Int) -> [Play.Show] {
            for _ in 0..<(seconds * 30) { play.step(1.0 / 30) }
            var all: [Play.Show] = []
            while let one = play.next() { all.append(one) }
            return all
        }
        need1(!play.tapped(pack.elements[0].id), "没在问的时候不该算回答")
        play.tryNow()
        guard let q = play.quest?.current else { need(false, "\(pack.name) 出不了题"); continue }
        let first = run(1)
        need1(first.contains { $0.kind == .say && $0.en == q.prompt && $0.isAsk }, "\(pack.name) 没念题")
        if let wrong = pack.elements.first(where: { !q.targets.contains($0.id) && $0.word != nil }) {
            need1(play.tapped(wrong.id), "正问着，点到的该算回答")
            let said = run(2)
            need1(said.first?.en?.hasPrefix("Th") == true && said.contains { $0.en == q.prompt } && said.contains { $0.kind == .glow }, "\(pack.name) 点错以后不对：\(said)")
        }
        need1(play.tapped(q.targets.first!), "点对的也算回答")
        let end = run(4)
        need(end.first?.kind == .right && end.last?.kind == .over && play.quest == nil, "\(pack.name)：\(q.prompt) → \(end.compactMap(\.en).joined(separator: " "))")
        play.tryNow()
        let left = run(40).map(\.kind)
        need1(left.last == .over && left.contains(.finger), "\(pack.name) 没人理时不对：\(left)")
    }
}
MainActor.assumeIsolated { asking() }

// 看谁在做动作：只有要找的那只在动，别的都站着；点对了大家接着过日子。平时点三下，有一下它做动作
@MainActor func acting() {
    var asked = 0
    for pack in packs where !pack.isDraft {
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: [:], awake: animals, isGentle: false))
        let play = Play(pack, teacher: Teacher(content: Bundle.main.root, book: nil), life: life)
        func pass(_ seconds: Double) { for _ in 0..<Int(seconds * 30) { _ = life.step(dt: 1.0 / 30) } }
        for _ in 0..<40 where play.quest == nil {
            play.tryAct()
            if play.quest == nil { pass(1) }
        }
        if case .act(let command, let who) = play.quest?.current?.play {
            asked += 1
            pass(5)      // 都转过来站好
            let others = life.acting.cast.filter { $0 != who }
            let before = others.compactMap { life.place(of: $0) }
            var ys: [Float] = []
            for _ in 0..<120 { _ = life.step(dt: 1.0 / 30); ys.append(life.place(of: who)!.y) }
            let high = ys.max()! - ys.min()!
            let moved = zip(before, others.compactMap { life.place(of: $0) }).map { simd_distance($0, $1) }.max() ?? 0
            need(moved < 0.05 && (command != "jump" || high > 0.2), "\(pack.name)：\(play.quest!.current!.prompt) \(who)，别的最多动了 \(moved)，它跳起 \(high)")
            need1(play.tapped(who) && play.quest?.current == nil, "点了在做动作的那只，该算对")
            for _ in 0..<90 { play.step(1.0 / 30) }
            pass(1)
            need1(!life.acting.free.isEmpty, "\(pack.name) 演完没放大家走")
        } else { print("     \(pack.name) 没有看动作的题") }
        while play.next() != nil {}
        pass(20)
        var told = false
        for _ in 0..<30 where !told {
            for id in animals where !told { told = play.acts(id) }
            pass(1)
        }
        need1(told && play.next()?.kind == .add, "\(pack.name) 点了很多下，谁都没做动作")
    }
    need(asked >= 6, "\(asked) 个世界问得出「谁在做动作」")
}
MainActor.assumeIsolated { acting() }

// 守护者的门：主角都活了就长出来；一个个找回来；走完下一个世界就开了；开过的不收回
@MainActor func doors() {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cw-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let book = folder.appendingPathComponent("language.json")
    var teacher = Teacher(content: Bundle.main.root, book: book)
    let order = teacher.all()
    need(teacher.progress.progress.unlocked == [order[0].id], "新装的只开第一个世界：\(order[0].name)")
    for (k, pack) in order.enumerated() {
        need1(teacher.progress.isUnlocked(pack.id), "走到 \(pack.name) 时它还没开")
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.heroes.map(\.id), isGentle: false))
        let play = Play(pack, teacher: teacher, life: life)
        play.gifts?.isOn = false // 惊喜比门、小任务先来，这里不看它
        play.talking.isOn = false
        var kinds: [Play.Show.Kind] = [], said: [String] = [], passed: [String] = []
        func pass(_ seconds: Double) {
            for _ in 0..<Int(seconds * 30) {
                need1(life.step(dt: 1.0 / 30).count == 6 + life.names.count * Life.width + StoryBits.width + Hours.width + GiftStage.width + FarmStage.width + Door.width + WishStage.width, "\(pack.name) 每帧的数不对")
                play.step(1.0 / 30)
                while let one = play.next() {
                    kinds.append(one.kind)
                    if let en = one.en { said.append(en) }
                    if one.kind == .pass { passed = one.ids }
                }
            }
        }
        pass(12)
        need1(life.door?.isShown == true && kinds.contains(.door), "\(pack.name) 的门没长出来")
        play.enterDoor()
        pass(7)
        var count = 0
        while let q = play.quest?.current, count < 20 {
            if count == 1, let wrong = pack.elements.first(where: { !q.targets.contains($0.id) && $0.word != nil }) {
                _ = play.tapped(wrong.id)
                pass(2)
            }
            need1(play.tapped(q.targets.sorted()[0]), "找对了没算")
            count += 1
            pass(3)
        }
        need1(life.door!.lit == count, "\(pack.name) 亮了 \(life.door!.lit) 颗，该有 \(count) 颗")
        pass(12)
        let next = k + 1 < order.count ? order[k + 1] : nil
        need(passed == [next?.id].compactMap { $0 }, "\(pack.name) 找回 \(count) 个，门开了，去 \(next?.name ?? "（最后一个，留在这里）")")
        need1(teacher.progress.progress.isDone(pack.id), "\(pack.name) 的门没记下来")
    }
    teacher = Teacher(content: Bundle.main.root, book: book)
    need(teacher.progress.progress.unlocked.count == order.count, "关掉重开，九个世界都还开着")
    try? FileManager.default.removeItem(at: folder.appendingPathComponent("progress.json"))
    try? Data("{}".utf8).write(to: book)
    teacher = Teacher(content: Bundle.main.root, book: book)
    need(teacher.progress.progress.unlocked.count == order.count, "早先九个全开着的，更新以后一个也不收回")
    try? FileManager.default.removeItem(at: folder)
}
MainActor.assumeIsolated { doors() }

// 许愿：开口、去画、没画完回来接着等、画好了送来、跑过去吃掉、道谢；换颜色的也道谢；许过的记得住
@MainActor func wishing() {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cw-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let teacher = Teacher(content: Bundle.main.root, book: folder.appendingPathComponent("language.json"))
    for pack in teacher.all() {
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
        let play = Play(pack, teacher: teacher, life: life)
        play.gifts?.isOn = false // 惊喜比门、小任务先来，这里不看它
        play.talking.isOn = false
        play.hidesDoor = true
        var shows: [Play.Show] = [], isServed = false, least: Float = .infinity
        func pass(_ seconds: Double, until kind: Play.Show.Kind? = nil) -> Bool {
            for _ in 0..<Int(seconds * 30) {
                let all = life.step(dt: 1.0 / 30)
                need1(all.allSatisfy(\.isFinite), "\(pack.name) 许愿时的数不对")
                if life.wishes.phase == .eat, let who = life.wishes.who, let at = life.place(of: who) {
                    let toy = all.suffix(WishStage.width).dropFirst(6).prefix(3).map { $0 }
                    least = min(least, simd_distance(SIMD2(at.x, at.z), SIMD2(toy[0], toy[2])))
                }
                play.step(1.0 / 30)
                var isDone = false
                while let one = play.next() {
                    shows.append(one)
                    if one.kind == kind { isDone = true }
                }
                if isDone { return true }
            }
            return kind == nil
        }
        if life.walkers.isEmpty { // 海底的都不上岸，和 iPad 一样没有谁许愿
            need(!pass(60, until: .wish), "\(pack.name) 没有能走过去吃的，不许愿")
            continue
        }
        guard pass(60, until: .wish) else {
            need(false, "\(pack.name) 一分钟里没有谁许愿，走得到的有 \(life.walkers)")
            continue
        }
        var kinds: [String] = [], words: [String] = []
        for round in 0..<3 { // 想吃的、换颜色、惊喜
            if round > 0 { need1(pass(90, until: .wish), "\(pack.name) 第 \(round + 1) 个愿没来") }
            guard let ticket = shows.last(where: { $0.kind == .wish })?.ticket, let who = life.wishes.who else { continue }
            kinds.append(ticket.kind)
            words.append(ticket.word ?? "-")
            need1(play.tapped(who), "点它自己不算数")
            _ = pass(0.2)
            need1(shows.last?.kind == .paint, "点了没去画")
            play.keepWish()
            need1(pass(1, until: .wish), "没画完回来，泡泡没了")
            play.acceptWish()
            isServed = true
            play.serve(color: "#ff3b30")
            let from = shows.count
            need1(pass(60, until: .over), "\(pack.name) 送来以后没收尾")
            let bites = shows[from...].filter { $0.kind == .bite }.count
            need1(ticket.kind == "color" ? bites == 0 : bites == 4, "\(pack.name) 咬了 \(bites) 口")
            need1(shows[from...].contains { $0.en == (ticket.kind == "color" ? "I love it! Thank you!" : "Yummy! Thank you!") }, "没道谢")
        }
        need1(isServed && least < 1.5, "\(pack.name) 吃的时候离吃的 \(least) 米")
        need(kinds == ["food", "color", "surprise"], "\(pack.name) 许了 \(zip(kinds, words).map { $0 + " " + $1 }.joined(separator: "、"))，都实现了，吃的时候离 \((least * 100).rounded() / 100) 米")
        need1(WishBook(works: folder.appendingPathComponent("worlds")).all(in: pack.id).filter { $0.granted != nil }.count == 3, "愿望没存下来")
    }
    try? FileManager.default.removeItem(at: folder)
}
MainActor.assumeIsolated { wishing() }

// 喂食、点空地、家长页
@MainActor func feeding() {
    var stages = Set<String>(), came = 0
    let lines = Set(Teacher(content: Bundle.main.root, book: nil).everyLine())
    for pack in packs where !pack.isDraft {
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: [:], awake: animals, isGentle: false))
        life.resize(width: 850, height: 390)
        let teacher = Teacher(content: Bundle.main.root, book: nil), play = Play(pack, teacher: teacher, life: life)
        play.gifts?.isOn = false
        play.talking.isOn = false
        play.hidesDoor = true
        var shows: [Play.Show] = []
        func pass(_ seconds: Double) {
            for _ in 0..<Int(seconds * 30) {
                _ = life.step(dt: 1.0 / 30)
                play.step(1.0 / 30)
                while let one = play.next() {
                    shows.append(one)
                    if one.kind == .say || one.kind == .add, let en = one.en { need1(lines.contains("en-US|normal|" + en), "单子里没有：\(en)") }
                    if let zh = one.zh { need1(lines.contains("zh-CN|normal|" + zh), "单子里没有：\(zh)") }
                    if one.kind == .slowly, let en = one.en { need1(lines.contains("en-US|slow|" + en), "单子里没有慢的：\(en)") }
                }
            }
        }
        // 点空地：四处点一点，有谁走得过去
        var isAnyone = false
        for x in stride(from: 100, through: 750, by: 130) {
            if play.call(to: [Float(x), 230]) { isAnyone = true }
            pass(2)
        }
        came += isAnyone ? 1 : 0
        pass(15)
        for _ in 0..<40 where play.quest == nil {
            play.tryFeed()
            if play.quest == nil { pass(1) }
        }
        guard let q = play.quest, let give = q.current?.give else {
            print("     \(pack.name) 没有喂食的题，点空地\(isAnyone ? "有" : "没有")谁过来")
            continue
        }
        stages.insert(give.stage.rawValue)
        pass(20)
        need1(shows.contains { $0.kind == .tray && $0.ids == give.tray }, "\(pack.name) 没摆盘子")
        // 先给错一样：照样高兴，再说一遍要什么
        if let wrong = give.tray.first(where: { $0 != give.food }) {
            shows = []
            play.drop(wrong, on: give.who[0])
            pass(5)
            need1(shows.contains { $0.en?.hasSuffix("for me! Yummy!") == true } && shows.contains { $0.isAsk && $0.zh != nil }, "\(pack.name) 给了别的以后不对")
        }
        shows = []
        play.pick(give.food)
        pass(0.2)
        if give.stage != .what { _ = play.tapped(give.who[0]) }
        pass(6)
        need(shows.contains { $0.kind == .right } && shows.last?.kind == .over && play.quest == nil, "\(pack.name)：\(give.stage) \(give.food) → \(give.who[0])，点空地\(isAnyone ? "有" : "没有")谁过来")
    }
    need(!stages.isEmpty && came >= 6, "喂食问过 \(stages.sorted())，\(came) 个世界点空地有谁过来")

    let teacher = Teacher(content: Bundle.main.root, book: nil), page = teacher.report(awake: 3)
    need(page.parts[0].rows[0].value == "3 个" && page.pages.count == 3 && !page.pages[2].groups.isEmpty, "家长页：\(page.parts[0].rows.map { $0.title + " " + $0.value }.joined(separator: "，"))")
    teacher.unlockAll()
    need(teacher.progress.progress.unlocked.count == teacher.all().count, "解锁所有世界")
    _ = teacher.name("rabbit", in: "forest", color: nil, waking: false, again: false)
    teacher.forget()
    need(teacher.progress.progress.unlocked.count == 1 && teacher.book.words.isEmpty, "从头再来，留着第一个世界")
}
MainActor.assumeIsolated { feeding() }

// 小故事：每个世界的每个故事都从头演到尾；放着不管，故事和许愿轮着来
@MainActor func storytelling() {
    var told = 0
    for pack in Teacher(content: Bundle.main.root, book: nil).all() {      // 和 App 里走同一条读法
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        func open() -> (Life, Play) {
            let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
            life.resize(width: 850, height: 390)
            let play = Play(pack, teacher: Teacher(content: Bundle.main.root, book: nil), life: life)
            play.gifts?.isOn = false // 惊喜比门、小任务先来，这里不看它
            play.talking.isOn = false
            play.hidesDoor = true
            return (life, play)
        }
        var lines: [String] = []
        for kind in open().0.stories.kinds {
            let (life, play) = open()
            play.isRehearsing = true
            var tries = 0, seconds: Float = 0, bits = Set<Int>(), greets = 0
            while !life.stories.start(kind), tries < 600 { // 游着飞着的正忙，过一会儿再请
                _ = life.step(dt: 1.0 / 30)
                tries += 1
            }
            guard life.stories.isPlaying else {
                need(false, "\(pack.name) 的 \(kind) 二十秒里凑不齐人")
                continue
            }
            let count = life.stories.roles.count
            while life.stories.isPlaying, seconds < 170 {
                let all = life.step(dt: 1.0 / 30)
                need1(all.allSatisfy(\.isFinite), "\(pack.name) \(kind) 的数不对")
                for k in stride(from: 0, to: StoryBits.width, by: 6) { bits.insert(Int(life.stories.bits.numbers[k])) }
                play.step(1.0 / 30)
                while let one = play.next() { if one.kind == .greet { greets += 1 } }
                seconds += 1.0 / 30
            }
            need1(seconds < 150, "\(pack.name) 的 \(kind) 演了 \(Int(seconds)) 秒，是到点散场的")
            told += 1
            need1(kind != .bridge && kind != .water || bits.contains(3), "\(pack.name) 的 \(kind) 小鱼没跳")
            need1(kind == .nap || greets > 0, "\(pack.name) 的 \(kind) 没有谁叫一声")
            lines.append("\(kind) \(count) 只 \(Int(seconds)) 秒 叫 \(greets) 声 小东西 \(bits.subtracting([0]).sorted())")
        }
        // 放着不管三分钟
        let (life, play) = open()
        play.tellsStories(true)
        var stories: [String] = [], wishes = 0
        for _ in 0..<(180 * 30) {
            _ = life.step(dt: 1.0 / 30)
            play.step(1.0 / 30)
            while let one = play.next() {
                if one.kind == .story, let id = one.ids.first { stories.append(id) }
                if one.kind == .wish { wishes += 1 }
            }
        }
        need1(!stories.isEmpty, "\(pack.name) 三分钟没有一个小故事")
        need1(wishes > 0 || life.walkers.isEmpty, "\(pack.name) 小故事把许愿挤没了")
        print("     \(pack.name)：\(lines.joined(separator: "；"))。放着三分钟：\(stories.joined(separator: "、"))，许愿 \(wishes) 次")
    }
    need(told >= 15, "小故事演完了 \(told) 个")
}
MainActor.assumeIsolated { storytelling() }

// 晚上：到点先让她玩完 6 分钟，再一只只睡着，说晚安；睡着时不许愿、不出题、不演故事；点一下会醒；天亮都起来
@MainActor func nightfall() {
    defer { (Hours.hour, Hours.isDay, Hours.bed, Hours.preview) = (12, false, -1, .now) }
    for (hour, night, glow) in [(12.0, 0.0, 0.0), (18.2, 0.3, 0.9), (22, 1, 0), (3, 1, 0)] {
        Hours.hour = hour
        let look = Hours().look
        need(abs(look.night - night) < 0.15 && abs(look.glow - glow) < 0.15, "\(hour) 点：夜 \(look.night)，霞 \(look.glow)")
    }
    for pack in Teacher(content: Bundle.main.root, book: nil).all() {
        Hours.hour = 20.5
        let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
        life.resize(width: 850, height: 390)
        let play = Play(pack, teacher: Teacher(content: Bundle.main.root, book: nil), life: life)
        play.gifts?.isOn = false // 惊喜比门、小任务先来，这里不看它
        play.talking.isOn = false
        play.hidesDoor = true
        play.tellsStories(true)
        var says: [String] = [], late = 0
        func pass(_ seconds: Int, _ body: (Play.Show) -> Void) {
            for _ in 0..<(seconds * 30) {
                _ = life.step(dt: 1.0 / 30)
                play.step(1.0 / 30)
                while let one = play.next() { body(one) }
            }
        }
        pass(340) { if $0.en == "I'm sleepy!" { late += 1 } }
        need1(late == 0, "\(pack.name) 还没玩够就困了")
        pass(300) { one in
            if let en = one.en { says.append(en) }
            if !says.isEmpty, says.contains("I'm sleepy!"), one.kind == .wish || one.isAsk || one.kind == .story && !one.ids.isEmpty { late += 1 }
        }
        let count = says.filter { $0 == "I'm sleepy!" }.count, nights = says.filter { $0 == "Good night!" }.count
        need1((1...2).contains(count) && nights == 1, "\(pack.name) 说困 \(count) 次，晚安 \(nights) 次")
        need1(late == 0, "\(pack.name) 睡着了还来打扰 \(late) 次")
        let still = life.acting.free.count
        Hours.hour = 9
        var isUp = false        // 起来以后马上又去忙别的，数那一刻闲着的不一定更多，一秒看一次
        for _ in 0..<40 where !isUp {
            pass(1) { _ in }
            isUp = life.acting.free.count > still || life.stories.isPlaying
        }
        need1(isUp, "\(pack.name) 天亮了没起来")
        print("     \(pack.name)：说困 \(count) 次，睡着时还闲着 \(still) 只，天亮后 \(life.acting.free.count) 只")
    }
}
MainActor.assumeIsolated { nightfall() }

/// 每天的惊喜：小动物想起昨天、门口来蛋、画好孵出来；再来小花、客人、信；第二天花长大。
@MainActor func surprises() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("gifts-\(UUID().uuidString)"), works = home.appendingPathComponent("worlds")
    let yesterday = Date().addingTimeInterval(-86400)
    func write(_ text: String, _ path: String) {
        let url = works.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }
    write("{\"isAwake\":true,\"mainColor\":\"#ff3b30\",\"updated\":\(yesterday.timeIntervalSinceReferenceDate)}", "forest/rabbit/art.json")
    var teacher = Teacher(content: Bundle.main.root, book: home.appendingPathComponent("language.json"))
    let pack = teacher.pack("forest")!
    let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
    let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
    var life: Life!, play: Play!, said: [String] = [], kinds: [Play.Show.Kind] = [], paint: Play.Ticket?
    func open() {
        life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
        life.resize(width: 850, height: 390)
        play = Play(pack, teacher: teacher, life: life)
        play.hidesDoor = true
        play.talking.isOn = false
        play.wishesCome = false
        play.tellsStories(true)
        (said, kinds) = ([], [])
    }
    func pass(_ seconds: Int, until text: String? = nil) {
        for _ in 0..<(seconds * 30) {
            _ = life.step(dt: 1.0 / 30)
            play.step(1.0 / 30)
            while let one = play.next() {
                kinds.append(one.kind)
                if let en = one.en { said.append(en) }
                if one.kind == .toy, let slot = one.ids.first.flatMap({ Int($0) }) { play.gifts?.isMade(slot) }
                if one.kind == .paint { paint = one.ticket }
            }
            if let text, said.contains(where: { $0.hasPrefix(text) }) { return }
        }
        if let text { need(false, "惊喜：\(seconds) 秒没等到 \(text)，说了 \(said.suffix(6))") }
    }
    open()
    pass(60, until: "Red")
    need(kinds.contains(.think), "惊喜：小动物想起昨天把它涂成红的")
    for (k, kind) in [DayGift.Kind.egg, .flower, .guest, .letter].enumerated() {
        // 第一个是说完「我记得」自己来的，十秒不到就到了；后面的要叫一声，她没理的愿望先收起
        if k > 0 {
            pass(12)
            play.rehearseGift()
        }
        (said, kinds) = ([], [])
        pass(90, until: "Look! What's this?")
        need(teacher.gifts.waiting?.kind == kind, "惊喜：第 \(k + 1) 个来的是 \(kind)")
        let slot = play.gifts!.stage.waiting.flatMap { play.gifts!.stage.slot(of: $0) }!
        need(play.tappedGift(slot), "惊喜：点得开")
        pass(1)
        need(paint?.kind == kind.rawValue && kinds.contains(.paint), "惊喜：拿出画纸")
        play.gifts?.painted(paint!.id)
        pass(3)
        if kind == .letter { need(kinds.contains(.card), "惊喜：信打开了") }
        pass(12)
        need(!play.gifts!.isBusy && teacher.gifts.waiting == nil, "惊喜：\(kind) 演完了，说了 \(said.suffix(3))")
        if kind != .letter { need(teacher.gifts.gifts.last?.at != nil, "惊喜：记住了住在 \(teacher.gifts.gifts.last!.at!)") }
    }
    let hung = teacher.works(in: teacher.pack("forest")!)
    need(hung.count == 4 && hung.allSatisfy { $0.kind == "gift" && $0.word != nil && $0.name != "surprise" } && hung.contains { $0.form != nil }, "惊喜：「我的创作」里有 \(hung.map(\.name))")
    need(play.gifts!.stage.things.count == 3, "惊喜：住下来 \(play.gifts!.stage.things.count) 件")
    // 她正看着，忽然去涂别的：东西照样住下
    var flower = teacher.gifts.gifts.first { $0.kind == .flower }!
    flower.opened = yesterday
    teacher.gifts.keep(flower)
    teacher = Teacher(content: Bundle.main.root, book: home.appendingPathComponent("language.json"))
    open()
    pass(60, until: "Look! Your flower is growing!")
    need(teacher.gifts.gifts.first { $0.kind == .flower }?.seen == 1, "惊喜：第二天花长大了，没有丢")
    pass(10)
    play.rehearseGift()
    pass(60, until: "Look! What's this?")
    let slot = play.gifts!.stage.waiting.flatMap { play.gifts!.stage.slot(of: $0) }!
    _ = play.tappedGift(slot)
    pass(1)
    play.gifts?.painted(paint!.id)
    pass(2)
    play.dropWish()
    let last = teacher.gifts.gifts.last!
    need(last.opened != nil && last.at != nil && !play.gifts!.isBusy, "惊喜：演到一半去做别的，\(last.kind) 也住下了")
    try? FileManager.default.removeItem(at: home)
}
MainActor.assumeIsolated { surprises() }

/// 开口说和教小熊：没开麦克风点一下就做、等着它自己做；开着麦克风说哪个做哪个；二选一、猜包裹、教颜色都能走完；中间去做别的马上收场。
@MainActor func speaking() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("talk-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let teacher = Teacher(content: Bundle.main.root, book: home.appendingPathComponent("language.json")), pack = teacher.pack("forest")!
    let animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
    let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
    let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
    life.resize(width: 850, height: 390)
    let play = Play(pack, teacher: teacher, life: life)
    for e in pack.elements { play.paint(e.id, main: "#ff3b30", used: ["#ff3b30"]) }
    play.hidesDoor = true
    play.gifts?.isOn = false
    play.wishesCome = false
    play.tellsStories(false)
    var said: [String] = [], scenes: [Talking.Scene?] = [], kinds: [Play.Show.Kind] = []
    /// 走到 stop 为止，最多几秒。
    func pass(_ seconds: Float, until stop: () -> Bool = { false }) {
        var t: Float = 0
        while t < seconds {
            t += 1 / 30
            _ = life.step(dt: 1 / 30)
            play.step(1 / 30)
            while let one = play.next() {
                kinds.append(one.kind)
                if let en = one.en { said.append(en) }
                if one.kind == .talk { scenes.append(one.scene) }
            }
            if stop() { return }
        }
    }
    func start(_ what: String) {
        (said, scenes, kinds) = ([], [], [])
        for _ in 0..<30 where !play.talking.isActive { // 都在忙就等一会儿
            play.tryTalk(what)
            pass(1)
        }
        need(play.talking.isActive, "开口：\(what) 开始了")
    }
    pass(2)
    start("jump")
    pass(20) { play.talking.scene?.phase == .waiting }
    need(play.talking.scene?.phase == .waiting && said.first?.hasPrefix("Say: Jump") == true, "开口：请她说了 \(said)")
    play.talking.skip()
    pass(20) { !play.talking.isActive }
    need(!play.talking.isActive && said.last == "Jump! Jump!" && scenes.last! == nil && teacher.talk.record.turns["jump"] == 1, "开口：点一下它就跳，说了 \(said)")
    // 开着麦克风：请她说跳，她说了跳舞，就跳舞
    play.talking.canListen = true
    for id in ["hello", "jump", "sleep", "dance", "run", "fly", "swim"] { teacher.talk.change { $0.turns[id] = 2 } }
    start("jump")
    pass(20) { play.talking.scene?.phase == .listening }
    need(kinds.contains(.listen), "开口：开了麦克风")
    play.talking.hear([], loud: 0.2, seconds: 0.5)
    play.talking.hear(["dance"], loud: 0.2, seconds: 0.1)
    pass(20) { !play.talking.isActive }
    need(said.last == "Dance! Dance!" && kinds.contains(.unlisten) && teacher.talk.record.said?["say:dance"] != nil, "开口：说了跳舞就跳舞，说了 \(said.suffix(1))")
    play.talking.canListen = false
    start("call")
    pass(40) { !play.talking.isActive }
    need(said.last == "Here I am!" && !play.talking.isActive, "开口：没人说，叫名字也演完了 \(said)")
    start("choose")
    pass(20) { play.talking.scene?.isOpen == true }
    let word = play.talking.scene!.options[1].word
    play.talking.choose(word)
    pass(20) { !play.talking.isActive }
    need(said.last == word.capitalizedFirst + "! Yummy!", "开口：二选一选了 \(word)，说了 \(said)")
    start("guess")
    pass(40) { !play.talking.isActive }
    need(said.first == "Look! What is it?" && said.last?.hasSuffix("Thank you!") == true, "开口：猜包裹 \(said)")
    start("teach")
    pass(30) { play.talking.scene?.isOpen == true }
    let options = play.talking.scene!.options
    play.talking.choose(options.first { $0.word != "red" }!.word)
    pass(20) { play.talking.scene?.hint == "red" }
    need(play.talking.scene?.hint == "red" && said.last?.contains("look again") == true, "教小熊：点了别的，它再看一看 \(said.suffix(1))")
    play.talking.choose("red")
    pass(30) { !play.talking.isActive }
    need(said.last == "Thank you, teacher!" && teacher.talk.record.lessons["red"] == 1, "教小熊：教会了 \(said)")
    start("teach")
    pass(3)
    play.dropWish()
    need(!play.talking.isActive && kinds.count > 0, "教小熊：去涂别的就收场")
    // 都空下来：右下角有两个按钮
    kinds = []
    pass(5)
    need(kinds.contains(.offer), "开口：按钮又摆出来了")
    let lines = Talking.everyLine(pack)
    need(lines.en.contains("Say: Jump, rabbit!") && lines.en.contains("Is it a blue rabbit?"), "开口：录音单子有 \(lines.en.count) 句英文")
    try? FileManager.default.removeItem(at: home)
}
MainActor.assumeIsolated { speaking() }

/// 穿衣服：画好一件，兔子走过去转一圈穿上，说自己穿着什么；换一版、脱下来；套装和上衣不能一起穿；关掉重开还穿着；中途去做别的也换好。
@MainActor func dressing() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("wear-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let file = home.appendingPathComponent("language.json")
    var teacher = Teacher(content: Bundle.main.root, book: file)
    let pack = teacher.pack("seaside")!, animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
    need(pack.garments.count >= 8, "穿衣：有 \(pack.garments.count) 件")
    let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
    var life: Life!, play: Play!, shows: [Play.Show] = []
    func open() {
        life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
        life.resize(width: 850, height: 390)
        play = Play(pack, teacher: teacher, life: life)
        play.hidesDoor = true
        play.gifts?.isOn = false
        play.wishesCome = false
        play.talking.isOn = false
        play.tellsStories(false)
        shows = []
        play.wearing.enter(Set(pack.garments.map { "rabbit/\($0.id)" }))
    }
    func pass(_ seconds: Float, until stop: () -> Bool = { false }) {
        var t: Float = 0
        while t < seconds, !stop() {
            t += 1 / 30
            _ = life.step(dt: 1 / 30)
            play.step(1 / 30)
            while let one = play.next() { shows.append(one) }
        }
    }
    func worn() -> [String] { Array((shows.last { $0.kind == .wear }?.ids ?? []).dropFirst()) }
    open()
    pass(2)
    need(play.wearing.painted("tshirt", print: "one", color: "#ff3b30", isNew: true), "穿衣：新画的收进衣柜")
    pass(60) { shows.contains { $0.kind == .over } }
    let said = shows.compactMap(\.en)
    need(worn() == ["tshirt:one"] && said.contains("What are you wearing?") && said.contains("I'm wearing a red t-shirt!"), "穿衣：穿上了 \(worn())，说了 \(said)")
    need(!play.wearing.painted("tshirt", print: "two", color: "#ff3b30", isNew: false), "穿衣：没改过的不多存一版")
    pass(60) { !play.wearing.isWaiting && !play.wearing.isBusy }
    play.wearing.edited("tshirt")
    shows = []
    need(play.wearing.painted("tshirt", print: "two", color: "#007aff", isNew: false), "穿衣：改过的又是一版")
    pass(1.5)
    play.dropWish()
    pass(0.1)
    need(worn() == ["tshirt:two"], "穿衣：半路去做别的，也换好了 \(worn())")
    shows = []
    _ = play.wearing.painted("shoes", print: "s", color: nil, isNew: true)
    pass(80) { shows.contains { $0.kind == .over } }
    need(shows.contains { $0.en == "Yes, I can!" } && worn() == ["shoes:s", "tshirt:two"], "穿衣：新鞋子跳了一跳 \(worn())")
    _ = play.wearing.painted("dress", print: "d", color: nil, isNew: true)
    pass(80) { !play.wearing.isWaiting && !play.wearing.isBusy }
    need(worn() == ["dress:d", "shoes:s"], "穿衣：穿连衣裙先脱上衣 \(worn())")
    shows = []
    need(!play.wearing.tapped("tshirt", print: "x", isFree: true), "穿衣：衣柜里已经有了，不再收")
    pass(0.1)
    need(shows.first { $0.kind == .rack }?.ids == ["tshirt", "", "two", "one"], "穿衣：衣柜打开，摆着两版")
    play.wearing.choose("one")
    pass(80) { !play.wearing.isWaiting && !play.wearing.isBusy }
    need(worn() == ["shoes:s", "tshirt:one"], "穿衣：换回第一版 \(worn())")
    _ = play.wearing.tapped("tshirt", print: "x", isFree: true)
    play.wearing.choose("")
    pass(12)
    need(worn() == ["shoes:s"] && shows.last { $0.kind == .rack }?.ids == [], "穿衣：脱下来，衣柜自己收起来")
    teacher = Teacher(content: Bundle.main.root, book: file)
    open()
    pass(0.2)
    need(worn() == ["shoes:s"], "穿衣：关掉重开还穿着 \(worn())")
    let lines = Wearing.everyLine(pack)
    for en in said where en.contains("wearing") { need1(lines.en.contains(en), "录音单子里没有：\(en)") }
    try? FileManager.default.removeItem(at: home)
}
MainActor.assumeIsolated { dressing() }

/// 种菜：点小芽，挑胡萝卜，画好长出一排，一个个摘、数对；动物走过来要，给错的只说出那是什么，给够了吃掉；关掉重开，篮子里的还在。
@MainActor func farming() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("farm-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    let file = home.appendingPathComponent("language.json")
    var teacher = Teacher(content: Bundle.main.root, book: file)
    let pack = teacher.pack("farm")!, animals = pack.elements.filter { $0.kind == .actor }.map(\.id)
    let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0, [Float](arrayLiteral: -0.3, 0, -0.2, 0.3, 0.6, 0.2)) })
    var life: Life!, play: Play!, shows: [Play.Show] = [], toys: [Int: Play.Ticket] = [:]
    func open() {
        life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
        life.resize(width: 850, height: 390)
        play = Play(pack, teacher: teacher, life: life)
        play.hidesDoor = true
        play.gifts?.isOn = false
        play.wishesCome = false
        play.talking.isOn = false
        play.tellsStories(false)
        (shows, toys) = ([], [:])
    }
    func pass(_ seconds: Float, until stop: () -> Bool = { false }) {
        var t: Float = 0
        while t < seconds, !stop() {
            t += 1 / 30
            _ = life.step(dt: 1 / 30)
            play.step(1 / 30)
            while let one = play.next() {
                shows.append(one)
                if one.kind == .toy, let slot = Int(one.ids[0]) {
                    toys[slot] = one.ticket
                    play.farm?.isMade(slot - GiftStage.room)
                }
                if one.kind == .untoy { toys[Int(one.ids[0])!] = nil }
            }
        }
    }
    func slot(_ id: String) -> Int { toys.first { $0.value.id == id }.map { $0.key - GiftStage.room } ?? -1 }
    func said(_ en: String) -> Bool { shows.contains { $0.en == en } }
    /// 种一样；返回长出几个。
    func plant(_ word: String, _ color: String) -> Int {
        need(play.tappedFarm(slot("sprout")), "种菜：点到小芽")
        pass(0.1)
        need(shows.last { $0.kind == .seeds }?.ids == pack.garden?.crops, "种菜：盘子里有 \(shows.last { $0.kind == .seeds }?.ids ?? [])")
        play.farm?.choose(word)
        pass(0.1)
        guard let ticket = shows.last(where: { $0.kind == .paint })?.ticket, ticket.kind == "crop", ticket.word == word else {
            need(false, "种菜：打开 \(word) 的画纸")
            return 0
        }
        shows = []
        play.farm?.painted(ticket.id, color: color)
        pass(20) { shows.contains { $0.en?.hasPrefix("How many") ?? false } }
        need(said("They are \(Count.plural(word))!") && said("How many \(Count.plural(word)) are there?"), "种菜：长出来了，问有几个")
        return play.farm?.stage.ripe.count ?? 0
    }
    /// 一个个摘完。
    func pick() -> Int {
        var n = 0
        while !(play.farm?.stage.ripe.isEmpty ?? true), let one = play.farm?.demoSlot(), n < 9 {
            _ = play.tappedFarm(one)
            n += 1
            pass(1)
        }
        return n
    }
    open()
    pass(1.5)
    need(shows.first { $0.kind == .till }?.ids.count == 6 * (1 + (pack.garden?.beds.count ?? 0)) && Set(toys.values.map(\.id)) == ["crate", "sprout"], "种菜：有土、篮子、小芽")
    let first = plant("carrot", "#ff9500")
    need(first == 3 && pick() == 3 && said("Three!"), "种菜：长出 \(first) 个，摘完了")
    pass(90) { play.farm?.isAsked ?? false }
    pass(0.2)
    need(shows.contains { $0.en?.hasSuffix(", please!") ?? false } && said("There are three carrots!"), "种菜：小动物来要 \(shows.last { $0.en?.hasSuffix(", please!") ?? false }?.en ?? "没有来")")
    while let one = play.farm?.demoSlot(), play.farm?.isAsked == true {
        _ = play.tappedFarm(one)
        pass(1)
    }
    pass(30) { !(play.farm?.isBusy ?? true) }
    need(said("It's eating!") && shows.contains { $0.kind == .over }, "种菜：吃完散场，说了 \(shows.compactMap(\.en))")
    pass(3)
    let second = plant("onion", "#af52de")
    need(second == 2 && pick() == 2, "种菜：第二次长出 \(second) 个")
    pass(90) { play.farm?.isAsked ?? false }
    shows = []
    if let one = play.farm?.demoSlot(wrong: true) {
        _ = play.tappedFarm(one)
        pass(0.2)
        need(shows.contains { $0.en?.hasPrefix("That's") ?? false }, "种菜：拿了别的，只说 \(shows.compactMap(\.en))")
    }
    play.dropWish()
    pass(1)
    need(play.farm?.isBusy == false, "种菜：她去做别的，马上让开")
    let left = play.farm?.stage.stored.count ?? 0
    teacher = Teacher(content: Bundle.main.root, book: file)
    open()
    pass(1)
    need(left > 0 && play.farm?.stage.stored.count == left, "种菜：关掉重开，篮子里还有 \(left) 个")
    need(teacher.works(in: pack).filter { $0.kind == "crop" }.count == 2, "种菜：「我的创作」里有两张")
    try? FileManager.default.removeItem(at: home)
}
MainActor.assumeIsolated { farming() }

/// 我的小岛：一整套新操作，照孩子那样用手指来。
@MainActor func island() {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("isle-\(UUID().uuidString)")
    let folder = home.appendingPathComponent("worlds/_island"), teacher = Teacher(content: Bundle.main.root, book: nil)
    let tree = teacher.pack("forest")!.elements.first { $0.word == "tree" && $0.kind == .scenery && !$0.isMany }?.id ?? "tree"
    let painted = ["forest/" + tree: "#34c759", "forest/rabbit": "#ff9500"]
    var isle: Isle!, shows: [Isle.Show] = [], alive: [Int: String] = [:], state: Isle.State?, now = 100.0, blank = 0, empty = Set<Int>()
    func open() {
        isle = Isle(teacher: teacher, folder: folder, painted: painted, taught: 3)
        for guest in isle.opening.guests {
            need(isle.welcome(guest.world + "/" + guest.id, box: BoundingBox(min: [-0.3, 0, -0.2], max: [0.3, 0.7, 0.2])), "小岛：\(guest.id) 住下")
        }
        isle.scene.resize(800, 360)
        (shows, alive, state) = ([], [:], nil)
    }
    func pass(_ seconds: Double, until stop: () -> Bool = { false }) {
        var t = 0.0
        while t < seconds, !stop() {
            t += 1 / 30
            now += 1 / 30
            let all = isle.step(1 / 30)
            if all.count > Isle.count || all.contains(where: { !$0.isFinite }) { blank += 1 }
            while let one = isle.next() {
                switch one.kind {
                case .put:
                    alive[one.id!] = one.look
                    if !one.look!.hasPrefix("thing:"), isle.scene.shape(one.id!) == nil { empty.insert(one.id!) }
                case .drop: if alive.removeValue(forKey: one.id!) == nil { blank += 1 }
                case .state: state = one.state
                default: shows.append(one)
                }
            }
            blank += empty.filter { alive[$0] != nil }.count // 刚添上、同一帧又拿走的没有网格，不算错
            empty = []
        }
    }
    func screen(_ c: IslandCell, up: Float = 0) -> SIMD2<Float> { isle.scene.screen(isle.grid.floor(c) + SIMD3<Float>(0, up, 0))! }
    func tap(_ p: SIMD2<Float>) {
        isle.tapped(at: p, time: now)
        pass(0.5)
    }
    func drag(_ a: SIMD2<Float>, _ b: SIMD2<Float>, holding: Bool = false) {
        isle.touch(.down, finger: 0, at: a, time: now)
        pass(holding ? 0.45 : 0.05)
        if holding { isle.touch(.hold, finger: 0, at: a, time: now) }
        for k in 1...12 {
            isle.touch(.move, finger: 0, at: a + (b - a) * (Float(k) / 12), time: now)
            pass(0.03)
        }
        isle.touch(.up, finger: 0, at: b, time: now)
        pass(0.5)
    }
    func said(_ en: String) -> Bool { shows.contains { $0.kind == .say && $0.en == en } }
    open()
    pass(1)
    need(said("Let's build a house!") && state?.kind == "block" && isle.scene.walkers.count == 3 && !(state?.canUndo ?? true), "小岛：打开了，\(isle.scene.walkers.count) 只小动物")
    let m = isle.grid.margin, a = IslandCell(m + 3, 0, m + 3), b = IslandCell(m + 6, 0, m + 3)
    tap(screen(a))
    need(isle.grid[a]?.kind == .block && shows.contains { $0.name == "island-put1" } && state?.canUndo == true, "小岛：点一下放一块")
    drag(screen(IslandCell(m + 3, 0, m + 5)), screen(IslandCell(m + 6, 0, m + 5)))
    need(isle.grid.pieces.count == 5, "小岛：拖出一排，现在 \(isle.grid.pieces.count) 块")
    drag(screen(a, up: 0.5), screen(b), holding: true)
    need(isle.grid[a] == nil && isle.grid.pieces.count == 5, "小岛：按住拿起来挪走，还是 \(isle.grid.pieces.count) 块")
    isle.hammer()
    let row = isle.grid
    drag(screen(IslandCell(m + 3, 0, m + 5), up: 0.5), screen(IslandCell(m + 6, 0, m + 5), up: 0.5))
    need(isle.grid.pieces.count <= 2, "小岛：锤子划过去，剩 \(isle.grid.pieces.count) 块")
    isle.undo()
    pass(0.5)
    need(isle.grid == row, "小岛：撤销一次全回来")
    isle.hammer()
    isle.toggleWide()
    pass(1.2)
    need(state?.isWide == true, "小岛：看整座岛")
    isle.toggleWide()
    pass(1.2)
    need(state?.isWide == false, "小岛：回到刚才的地方")
    // 画一张红花纹，拿在手里
    isle.choose("block")
    isle.paintNew()
    pass(0.1)
    let paint = shows.last { $0.kind == .paint }
    isle.drew()
    isle.painted(color: "#ff3b30", isBlank: false)
    pass(0.1)
    need(paint?.look == "block" && state?.held["block"] == paint?.skin && state?.skins["block"]?.count == 1, "小岛：画好一张花纹")
    need(shows.last { $0.kind == .say }?.en == "A red block!", "小岛：念 \(shows.last { $0.kind == .say }?.en ?? "没念")")
    // 它要一块红积木
    shows = []
    isle.makeWish(IslandWish(word: "block", zh: "积木", isMany: false, color: "red"))
    pass(0.2)
    need(said("I want a red block, please!") && state?.ask?.picture == "block" && state?.ask?.hex != nil, "小岛：来要 \(shows.compactMap(\.en))")
    let near = isle.scene.walkers.map(\.cell)
    let free = [IslandCell(m + 1, 0, m + 1), IslandCell(m + 8, 0, m + 2), IslandCell(m + 2, 0, m + 7)].first { !near.contains($0) }!
    tap(screen(free))
    need(said("Wow, a red block! Thank you!") && state?.ask == nil && alive.values.contains("block:" + (paint?.skin ?? "")), "小岛：给了它，说 \(shows.compactMap(\.en))")
    // 带来的树
    isle.choose("thing")
    pass(0.1)
    need(state?.thing == "forest/" + tree && state?.isPicking == true, "小岛：带来的有 \(isle.things.map(\.word))")
    // 盖一间房子：墙和门摆好，屋顶用手点上去
    var house = isle.scene.grid
    house = IslandGrid(size: house.size, height: house.height, most: house.most, mostThings: house.mostThings)
    for x in 0..<4 {
        for z in 0..<4 where x == 0 || z == 0 || x == 3 || z == 3 {
            let isDoor = x == 1 && z == 3
            house.put(IslandPiece(kind: isDoor ? .door : .block, turn: 1, skin: isDoor ? nil : paint?.skin), at: IslandCell(m + 3 + x, 0, m + 3 + z))
        }
    }
    isle.demo(house)
    isle.choose("roof")
    pass(0.6)
    shows = []
    tap(screen(IslandCell(m + 6, 0, m + 3), up: 1))
    need(isle.grid.rooms().count == 1 && shows.contains { $0.en?.hasPrefix("Wow, a") ?? false && ($0.en?.hasSuffix("house!") ?? false) }, "小岛：盖好房子，说 \(shows.compactMap(\.en))")
    pass(60) { isle.scene.walkers.contains { $0.isAsleep } }
    need(isle.scene.walkers.contains { $0.isAsleep }, "小岛：进屋睡觉")
    isle.peek()
    pass(0.2)
    need(state?.isPeeking == true, "小岛：掀开屋顶")
    pass(120)
    need(blank == 0, "小岛：画面上的东西对得上，错了 \(blank) 次")
    let kept = isle.grid
    isle.close()
    open()
    pass(0.5)
    need(isle.grid == kept && state?.skins["block"]?.count == 1, "小岛：关掉重开，\(isle.grid.pieces.count) 块都在")
    let dots = [UInt8](repeating: 255, count: IslandIcon.grain * IslandIcon.grain * 4)
    need(isle.content.kinds.allSatisfy { (IslandIcon.paint($0, dots, side: 192) ?? []).count == 192 * 192 * 4 }, "小岛：托盘里的小图")
    isle.close()
    try? FileManager.default.removeItem(at: home)
}
MainActor.assumeIsolated { island() }

// 小玩法：每个世界里能玩的每一样，从头玩到散场，先故意错一次；念到的句子记下来，给 android/tools/voices.py 对
@MainActor func gaming() {
    var heard = Set<String>()
    for pack in packs where !pack.isDraft {
        let animals = pack.elements.filter { $0.kind == .actor }, things = pack.elements.filter { $0.kind != .actor && !$0.isBackdrop }
        let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0.id, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
        var rests: [String: [Float]] = [:], boxes: [String: [Float]] = [:]
        for (i, one) in things.enumerated() {
            let turn = Float(i) / Float(things.count) * 2 * .pi, x = 1.6 * sin(turn), z = 1.2 * cos(turn)
            rests[one.id] = [x, 0, z]
            boxes[one.id] = [x - 0.25, 0, z - 0.2, x + 0.25, 0.6, z + 0.2]
        }
        let doors = Play(pack, teacher: Teacher(content: Bundle.main.root, book: nil), life: Life(pack, .init(bodies: bodies, rests: rests, awake: [], isGentle: false))).games.doors
        for door in doors {
            let teacher = Teacher(content: Bundle.main.root, book: nil)
            for other in packs { for one in other.elements { teacher.painted[other.id + "/" + one.id] = "#ff3b30" } }
            let life = Life(pack, .init(bodies: bodies, rests: rests, awake: pack.elements.map(\.id), isGentle: false, boxes: boxes))
            life.resize(width: 850, height: 390)
            let play = Play(pack, teacher: teacher, life: life), stage = Stage()
            play.gifts?.isOn = false
            play.talking.isOn = false
            play.wishesCome = false
            play.hidesDoor = true
            for one in pack.elements { play.paint(one.id, main: "#ff3b30", used: ["#ff3b30"]) }
            var said: [String] = [], trays = Set<String>(), pieces = 0, isSolid = true, isClean = true
            func pass(_ seconds: Double) {
                for _ in 0..<Int(seconds * 30) {
                    let all = life.step(dt: 1.0 / 30)
                    if all.contains(where: { !$0.isFinite }) { isSolid = false }
                    if door.what == "draw" { Thread.sleep(forTimeInterval: 0.0015) }     // 鼓起来是真的在后台算，等等它
                    play.step(1.0 / 30)
                    let now = stage.frame(life.acting.world.root)
                    if now.contains(where: { !$0.isFinite }) { isSolid = false }
                    pieces = max(pieces, now.count / Stage.width)
                    for i in stride(from: 1, to: now.count, by: Stage.width) where stage.shape(Int(now[i])) == nil { isSolid = false }
                    while let one = play.next() {
                        if let tray = one.tray { trays.insert(tray.kind) }
                        guard one.kind == .say || one.kind == .add else { continue }
                        if let en = one.en { said.append(en); heard.insert("en-US|normal|" + en) }
                        if let zh = one.zh { heard.insert("zh-CN|normal|" + zh) }
                    }
                }
            }
            pass(3)
            let isOpen = play.games.demoStart(door.what)
            var seconds = 0.0
            while play.games.isPlaying, seconds < 400 {
                pass(4)
                seconds += 4
                play.games.demoStep(wrong: seconds == 12)
            }
            pass(3)
            isClean = stage.frame(life.acting.world.root).isEmpty
            let isOver = !play.games.isPlaying || ["spring", "doing", "movie"].contains(door.what)     // 这几样她不走就一直开着
            need(isOpen && isOver && isSolid, "\(pack.name) \(door.what)：\(isOpen ? "玩了 \(Int(seconds)) 秒" : "没开始")\(isOver ? "" : "，没散场")\(isSolid ? "" : "，台上有不对的数")\(isClean ? "" : "，台上还有东西")，最多 \(pieces) 件，下面摆过 \(trays.sorted())，说了 \(said.count) 句：\(said.prefix(5).joined(separator: " "))")
            // 中途走开：马上收得干净
            if play.games.demoStart(door.what) {
                pass(6)
                play.games.stop()
                pass(6)
                need1(!play.games.isPlaying, "\(pack.name) \(door.what)：叫停了还在玩")
            }
            play.games.leave()
        }
    }
    if CommandLine.arguments.count > 2 {
        let out = URL(fileURLWithPath: CommandLine.arguments[2]).deletingLastPathComponent().appendingPathComponent("heard.txt")
        try? (heard.sorted().joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
    }
}
MainActor.assumeIsolated { gaming() }

/// 和小动物聊天：没打开时点它不聊；打开后它先开口，她说两句，做两个动作，自己收场；联网、断网、停用都接得住。
@MainActor func chatting() {
    guard let pack = packs.first else { return }
    let animals = pack.elements.filter { $0.kind == .actor }
    let bodies = Dictionary(uniqueKeysWithValues: animals.map { ($0.id, [Float](arrayLiteral: -0.2, 0, -0.15, 0.2, 0.5, 0.15)) })
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    UserDefaults.standard.open(folder.appendingPathComponent("choices.json"))
    ChatDesk.folder = folder
    let teacher = Teacher(content: Bundle.main.root, book: nil), desk = ChatDesk.shared
    let life = Life(pack, .init(bodies: bodies, rests: [:], awake: pack.elements.map(\.id), isGentle: false))
    life.resize(width: 850, height: 390)
    let play = Play(pack, teacher: teacher, life: life)
    play.gifts?.isOn = false
    play.talking.isOn = false
    play.wishesCome = false
    play.hidesDoor = true
    play.tellsStories(false)
    for one in pack.elements { play.paint(one.id, main: "#ff3b30", used: ["#ff3b30"]) }

    var orders: [ChatOrder] = [], stages: [String] = [], isOnline = true, playing = 0.0, isFinite = true
    func told(_ text: String) -> ChatDesk.Told { try! JSONDecoder().decode(ChatDesk.Told.self, from: Data(text.utf8)) }
    func reply(_ order: ChatOrder) {
        guard let id = order.id else { return }
        var status = 200, body = "{\\\"ok\\\":true}"
        if !isOnline { status = 0 } else if order.path == "pair" { body = "{\\\"isKept\\\":true}" }
        desk.tell("reply", told("{\"id\":\(id),\"status\":\(status),\"body\":\"\(body)\"}"))
    }
    func pass(_ seconds: Double, until stop: () -> Bool = { false }) {
        for _ in 0..<Int(seconds * 30) {
            if life.step(dt: 1.0 / 30).contains(where: { !$0.isFinite }) { isFinite = false }
            play.step(1.0 / 30)
            while play.next() != nil {}
            if playing > 0 {
                playing -= 1.0 / 30
                desk.tell("sound", told("{\"loud\":0.2}"))
                if playing <= 0 { desk.tell("played", told("{}")) }
            }
            let news = desk.news()
            if stages.last != news.look.stage { stages.append(news.look.stage) }
            for one in news.orders {
                orders.append(one)
                switch one.what {
                case "ask": reply(one)
                case "mic": desk.tell("mic", told("{\"isOn\":true}"))
                case "play", "say": playing = 1.5
                case "stop": playing = 0
                default: break
                }
            }
            if stop() { return }
        }
    }
    guard let hero = animals.first(where: { $0.word != nil })?.id else { return }
    pass(3)
    _ = play.acts(hero)
    need(!desk.buddy.isActive, "聊天：没打开时点小动物，不聊")

    desk.tell("able", told("{\"missing\":[\"中文\"],\"isOn\":false}"))
    desk.tell("on", told("{\"isOn\":true}"))
    need(desk.page().isAsking && !desk.page().isOn, "聊天：第一次打开，先请家长看说明")
    desk.tell("agree", told("{}"))
    need(!desk.page().isOn && desk.page().trouble != nil, "聊天：不能离线听写就打不开：\(desk.page().trouble ?? "没说为什么")")
    desk.tell("able", told("{\"missing\":[],\"isOn\":false}"))
    desk.tell("on", told("{\"isOn\":true}"))
    pass(1)
    need(desk.page().isOn, "聊天：问过麦克风就打开了")
    isOnline = false
    desk.tell("pair", told("{\"address\":\"relay.example.com\",\"text\":\"abcd1234\"}"))
    pass(1)
    need(!desk.page().isPaired && desk.page().trouble != nil, "聊天：没网配不上：\(desk.page().trouble ?? "")")
    isOnline = true
    desk.tell("pair", told("{\"address\":\"relay.example.com\",\"text\":\"abcd1234\"}"))
    pass(1)
    let pairing = orders.last { $0.path == "pair" }?.body ?? ""
    need(desk.page().isPaired && pairing.contains("ABCD1234") && pairing.contains("agreed"), "聊天：配对了，码变成大写，带着同意的是哪一版")

    // 中转说不出话来：睡着，自己收场
    _ = play.acts(hero)
    need(desk.buddy.isActive, "聊天：打开以后点 \(hero) 就开始")
    pass(12) { !desk.buddy.isActive }
    need(!desk.buddy.isActive && stages.contains("asleep"), "聊天：回答不对就睡着，再收场：\(stages)")

    // 演示的一整轮
    stages = []
    orders = []
    desk.tell("pretend", told("{}"))
    pass(3)
    _ = play.acts(hero)
    pass(6) { desk.buddy.stage == .ready }
    for _ in 0..<2 {
        pass(8) { desk.buddy.stage == .ready }
        desk.tell("press", told("{}"))
        pass(1)
        desk.tell("release", told("{}"))
        pass(1)
    }
    pass(30) { !desk.buddy.isActive }
    need(!desk.buddy.isActive && stages.contains("hearing") && stages.filter { $0 == "speaking" }.count >= 3, "聊天：它先开口，她说两句，它自己收场：\(stages)")
    need(desk.page().rounds.count >= 2, "聊天：家长看得到最近聊的 \(desk.page().rounds.count) 轮")
    need(isFinite, "聊天：动作的数都对")

    // 聊到一半她去点别的、离开世界
    pass(3)
    _ = play.acts(hero)
    pass(2)
    play.dropWish()
    need(!desk.buddy.isActive, "聊天：她去做别的，马上让开")
    pass(3)
    _ = play.acts(hero)
    pass(2)
    play.games.leave()
    need(!desk.buddy.isActive && desk.buddy.model == nil, "聊天：离开世界就收场")
    desk.tell("unpair", told("{}"))
    need(!desk.page().isPaired && desk.news().orders.contains { $0.what == "forget" }, "聊天：取消配对，凭证也扔掉")
    Demo.isOn = false
}
MainActor.assumeIsolated { chatting() }

print(wrong == 0 ? "都对" : "错了 \(wrong) 处")
if wrong > 0 { exit(1) }
