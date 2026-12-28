import RealityKit
import SwiftUI

/// 要她帮忙的小故事。小海龟找妈妈："Where is my mommy?" 她点一只，不是的自己说是谁，是的就游过去。
/// 小龙难过：先在喷泉后面找到它，问它怎么了，再给它最爱吃的。没有对错，点错了只说那是什么。
@MainActor
final class TalePlay: ObservableObject {
    private static let walk = 14.0, nudge = 8.0
    /// 提醒几次还没人理就散场。
    private static let patience = 4

    /// 下面摆着的几样吃的；空的就是收起来了。
    @Published private(set) var choices: [FeastPlay.Dish] = []
    @Published private(set) var hinted: String?
    /// 本领大集合（SkillShow.swift）：下面摆着哪几个动作；她点了哪个；等久了哪个跳一下。
    @Published var skills: [Command] = []
    @Published var asked: Command?
    @Published private(set) var nudged: String?

    unowned let model: AppModel
    lazy var show = StageShow(.tale, model: model)
    private weak var world: World3D?
    /// 正等她点哪只、挑哪样。
    private var target: String?, wanted: String?
    /// 几幕的小故事（PlotShow.swift）：等她点哪几个；刚才点到的是哪个；台上那样东西是照着哪个元素做的。
    private(set) var goals: Set<String> = []
    private(set) var chosen: String?
    var subject: String?
    /// 正演着的小故事的主角。
    var hero: String?
    /// 点哪样东西开始的；再点它是不玩了。
    private var door: String?
    private var isFound = false, hasMissed = false
    private var idle = 0.0, nudges = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.tale != nil else { return }
        self.world = world
        if world.pack.tale?.plot != nil { world.tale = TaleScene(world: world) }
        show.onEnd = { [weak self] in
            self?.world?.tale?.rest()
            self?.goals = []
            self?.skills = []
            self?.asked = nil
            self?.nudged = nil
            self?.chosen = nil
            self?.subject = nil
            self?.hero = nil
            self?.choices = []
            self?.hinted = nil
            self?.target = nil
            self?.wanted = nil
        }
    }

    func leave() {
        show.stop()
        world?.tale?.clear()
        world?.tale = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了那个元素就开始，再点一次是不玩了。演的时候点一只动物，就是说「是它」。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let tale = world.pack.tale else { return false }
        if show.isOn, let target {
            // 躲着的那只被挡住了大半：点到前面的东西也算找到它
            let isIt = element.id == target || tale.cheer != nil && element.id == tale.by
            guard isIt || world.actors[element.id] != nil else { return false }
            return answer(element, isIt: isIt, in: world)
        }
        if show.isOn, !goals.isEmpty {
            if goals.contains(element.id) { return found(element.id) }
            // 点了开始的那样东西是不玩了；点到别的，只说那是什么
            if element.id != door { return passed(element, in: world) }
        }
        let isSkills = element.id == tale.skills?.by
        let extra = tale.plots.first { $0.by == element.id }
        guard element.id == tale.by || isSkills || extra != nil else { return false }
        // 正演着的时候点了别的故事的门：先演完这个
        if show.isOn { return element.id == door ? show.quit() : false }
        guard show.isFree else { return refuse("台上有别的事 \(model.busy)") }
        guard model.quest == nil, model.passage == nil else { return refuse("正在答题或者进门") }
        guard model.awakeIDs.contains(element.id) else { return refuse("\(element.id) 还没涂") }
        door = element.id
        if isSkills { return startSkills(in: world) }
        // 正问着「它会不会」的那只也要腾出来
        model.stopAskingCan()
        if let extra {
            let plot = extra.plot, who = extra.who
            guard ready(for: plot, in: world, isLater: true) != nil else { return refuse(missing(Array(plot.cast.keys), flying: true, in: world)) }
            return begin(who, in: world) { [weak self] in
                guard let self, let here = self.ready(for: plot, in: world) else { return nil }
                return { now in await self.perform(plot, who, here, now, in: world) }
            }
        }
        let who = tale.who
        guard model.awakeIDs.contains(who) else { return refuse(missing([who], flying: true, in: world)) }
        if let seek = tale.seek {
            let awake = world.actors.keys.filter { model.awakeIDs.contains($0) }
            guard awake.contains(seek.goal), awake.count >= 3 else { return refuse("涂好的只有 \(awake.sorted())") }
            return begin(who, in: world) { [weak self] in
                guard let self else { return nil }
                let all = awake.filter { world.canCome($0, flying: true) }.sorted()
                guard all.contains(who), all.contains(seek.goal), all.count >= 3 else { return nil }
                return { now in await self.search(who, seek, all, now, in: world) }
            }
        }
        guard let cheer = tale.cheer else { return false }
        guard world.wishes.walkers.contains(where: { $0 != who }) else { return refuse("没有朋友能来") }
        return begin(who, in: world) { [weak self] in
            guard let self else { return nil }
            let free = self.show.free(in: world), friends = self.show.nearest(free.filter { $0 != who }, to: cheer.front, in: world)
            guard free.contains(who), !friends.isEmpty else { return nil }
            return { now in await self.comfort(who, cheer, Array(friends.prefix(cheer.friends.count)), now, in: world) }
        }
    }

    private typealias Act = @MainActor (Int) async -> Void

    /// 她点了，就一定开始：能来的马上演；要紧的正走不开（在桥上），先应一声，等它下来再演。
    private func begin(_ who: String, in world: World3D, _ prepare: @escaping @MainActor () -> Act?) -> Bool {
        model.worldTouched()
        if let act = prepare() {
            show.begin(in: world, act)
            return true
        }
        if DemoLog.on { DemoLog.step("先应一声：\(who) 他们正走不开") }
        show.begin(in: world) { [weak self] now in
            var act: Act?
            guard await self?.show.hold(for: who, now, until: {
                act = prepare()
                return act != nil
            }) == true, let act else { return }
            await act(now)
        }
        return true
    }

    /// 这一下演不成：录像的记录里写明为什么。她那边照平常点它那样，亮一下、响一声、念名字。
    private func refuse(_ why: @autoclosure () -> String) -> Bool {
        if DemoLog.on { DemoLog.step("没开始：\(why())") }
        return false
    }

    /// 这几只各为什么来不了。
    private func missing(_ ids: [String], flying: Bool, in world: World3D) -> String {
        let all = ids.sorted().compactMap { id -> String? in
            if !model.awakeIDs.contains(id) { return "\(id) 还没涂" }
            return world.canCome(id, flying: flying) ? nil : "\(id) 腾不出身"
        }
        return all.isEmpty ? "要点的东西不在" : all.joined(separator: "，")
    }

    private func answer(_ element: WorldPack.Element, isIt: Bool, in world: World3D) -> Bool {
        guard !isFound else { return true }
        idle = 0
        nudges = 0
        if isIt {
            isFound = true
            model.sound.tone(784, 0.15, volume: 0.12)
        } else if let word = element.spoken {
            say(Telling.iAm(word, element.chinese), as: element.id)
        }
        return true
    }

    /// 几幕的小故事里，点中了台上那样东西。
    func tapped(at point: CGPoint?) -> Bool {
        guard show.isOn, goals.contains(Plot.prop), let point, let world, model.world === world, world.tale?.isTouched(at: point) == true else { return false }
        return found(Plot.prop)
    }

    private func found(_ id: String) -> Bool {
        idle = 0
        nudges = 0
        isFound = true
        chosen = id
        goals = []
        model.sound.tone(784, 0.15, volume: 0.12)
        return true
    }

    /// 点到的是别的：动物自己说是谁，东西说是什么。
    private func passed(_ element: WorldPack.Element, in world: World3D) -> Bool {
        guard let word = element.spoken else { return false }
        idle = 0
        nudges = 0
        if world.actors[element.id] != nil, model.awakeIDs.contains(element.id) {
            say(Telling.iAm(word, element.chinese), as: element.id)
        } else {
            // 大的小的分得开："It's a small planet."
            let size = element.also == nil ? element.size : nil, zh = size.flatMap { Telling.sizes[$0] }
            say(Telling.itIs(zh == nil ? word : "\(size ?? "") \(word)", (zh ?? "") + element.chinese, key: word, isMany: element.isMany))
        }
        return true
    }

    func pick(_ dish: FeastPlay.Dish) {
        guard show.isOn, let wanted, !isFound, choices.contains(dish) else { return }
        idle = 0
        nudges = 0
        let isRight = dish.id == wanted
        if isRight || !hasMissed {
            model.book.answered(wanted, correct: isRight, firstTry: !hasMissed, hinted: hinted != nil, picked: isRight ? nil : dish.id, inChallenge: false)
        }
        guard isRight else {
            hasMissed = true
            return say(Tasting.one(dish.fruit, dish.zh), picture: dish.picture)
        }
        isFound = true
        choices = []
    }

    // MARK: 找妈妈

    private func search(_ who: String, _ seek: Tale.Seek, _ all: [String], _ now: Int, in world: World3D) async {
        // 大家先停在自己家里，问的时候不会游走
        for id in all {
            guard let role = show.call(id, in: world, haste: 1.6, flying: true) else { continue }
            if role.actor.medium == .air, !role.actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
            role.then(.face(nil), .until(always: true) { _ in false })
        }
        guard let small = role(who), let big = role(seek.goal) else { return }
        look(at: small.actor)
        say(Telling.sad, as: who)
        guard await show.calm(0.5, now) else { return }
        let ask = Telling.whereIs(seek.call, seek.zh)
        say(ask, as: who, symbols: ["questionmark"])
        guard await show.calm(0.3, now) else { return }
        show.look(at: all.compactMap { world.actors[$0]?.home })
        guard await waitForTap(on: seek.goal, now, in: world, again: { [weak self] in self?.say(ask, as: who, symbols: ["questionmark"]) }) else { return }
        say(Telling.imHere, as: seek.goal, symbols: ["hand.wave.fill"])
        look(at: big.actor)
        guard await show.calm(0.2, now), !small.isGone, !big.isGone else { return }
        let gap = (small.actor.size + big.actor.size) / 2 + 0.2
        let spot = Tale.beside(big.actor.home, from: small.actor.home, gap: gap), there = TalkCue()
        small.restart()
        small.then(small.actor.medium == .air ? .fly { _ in spot } : .go(SIMD2(spot.x, spot.z), within: StageShow.walk))
        small.then(.face(SIMD2(big.actor.home.x, big.actor.home.z)), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        big.restart()
        big.then(.face(SIMD2(small.actor.home.x, small.actor.home.z)), .until(always: true) { _ in false })
        _ = await show.wait(for: there, small, now, most: Self.walk)
        guard show.isGoing(now), !small.isGone, !big.isGone else { return }
        say(Telling.found(seek.call, seek.zh), as: who, symbols: ["heart.fill"])
        world.stories.greet(small.actor)
        world.stories.greet(big.actor)
        guard await show.calm(0.5, now) else { return }
        for role in show.roles where !role.isGone && role !== small { world.stories.greet(role.actor) }
        _ = await show.calm(1.5, now)
    }

    // MARK: 躲起来难过

    private func comfort(_ who: String, _ cheer: Tale.Cheer, _ friends: [String], _ now: Int, in world: World3D) async {
        // 正要藏起来，不自己喊
        show.isSecret = true
        guard let sad = show.call(who, in: world, to: cheer.hide), let element = world.pack.element(who), let word = element.spoken else { return }
        let there = TalkCue(), front = SIMD2(cheer.front[0], cheer.front[1]), floor = sad.actor.home.y
        sad.then(.go(SIMD2(cheer.hide[0], cheer.hide[1]), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .gloom)
        _ = show.gather(friends, at: cheer.friends, in: world) { _, _ in [.face(SIMD2(cheer.hide[0], cheer.hide[1])), .until(always: true) { _ in false }] }
        let all = ([cheer.hide, cheer.front] + cheer.friends).map { SIMD3<Float>($0[0], floor, $0[1]) }
        let view = all + all.map { $0 + SIMD3<Float>(0, 1.5, 0) }
        show.look(at: view)
        guard await show.arrived(there, sad, now, at: cheer.hide, view: view) else { return }
        let ask = Lookout.find(word, element.chinese)
        say(ask, symbols: ["magnifyingglass"])
        guard await waitForTap(on: who, now, in: world, again: { [weak self] in self?.say(ask, symbols: ["magnifyingglass"]) }) else { return }
        say(Lookout.here(word, element.chinese))
        show.isSecret = false
        let out = TalkCue()
        sad.restart()
        sad.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .go(front, within: StageShow.walk), .face(nil), .run { _ in out.isGiven = true }, .gloom)
        guard await show.arrived(out, sad, now, at: cheer.front, view: view) else { return }
        for one in show.roles where one !== sad && !one.isGone {
            one.restart()
            one.then(.face(front), .until(always: true) { _ in false })
        }
        say(Telling.how, as: friends.first)
        guard await show.calm(0.4, now) else { return }
        say(Telling.sad, as: who)
        guard await show.calm(0.5, now) else { return }
        guard let dish = await offer(cheer.likes, who, now, in: world) else { return }
        say(Telling.here)
        world.feast?.send(dish.toy, from: SIMD3(cheer.friends[0][0], floor + 0.6, cheer.friends[0][1]), to: sad.actor)
        guard await show.pause(2.1, now), !sad.isGone else { return }
        sad.restart()
        // 高兴得跳起来、转一圈
        sad.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .whirl(2, seconds: 1.4), .hop(aloud: true), .until(always: true) { _ in false })
        say(Telling.better, as: who, symbols: ["heart.fill"])
        for one in show.roles where one !== sad && !one.isGone { one.actor.hopForJoy() }
        _ = await show.calm(1.5, now)
    }

    /// 摆出三样，等她挑到它喜欢的。
    private func offer(_ likes: String, _ who: String, _ now: Int, in world: World3D) async -> FeastPlay.Dish? {
        let fruits = world.pack.feast?.fruits ?? []
        var dishes: [FeastPlay.Dish] = []
        for fruit in fruits.filter({ $0.word == likes }) + fruits.filter({ $0.word != likes }).shuffled() where dishes.count < Feast.choices {
            if let one = model.feast.dish(fruit, in: world) { dishes.append(one) }
            guard await show.pause(0.05, now) else { return nil }
        }
        guard let right = dishes.first, right.id == likes else { return nil }
        let line = Telling.likes(likes, right.zh)
        say(line, as: who)
        wanted = likes
        isFound = false
        hasMissed = false
        choices = dishes.shuffled()
        let isDone = await waitUntilFound(now) { [weak self] in
            self?.hinted = likes
            self?.say(line, as: who)
        }
        choices = []
        hinted = nil
        wanted = nil
        return isDone ? right : nil
    }

    // MARK: 等她

    private func waitForTap(on id: String, _ now: Int, in world: World3D, again: () -> Void) async -> Bool {
        target = id
        isFound = false
        let isDone = await waitUntilFound(now) {
            again()
            world.glitter(id)
        }
        target = nil
        return isDone
    }

    /// 她点了一个动作。正演着的先演完。
    func pick(_ command: Command) {
        guard show.isOn, asked == nil, skills.contains(command) else { return }
        asked = command
        isFound = true
        model.sound.tone(784, 0.15, volume: 0.12)
    }

    /// 等她点一个动作；久了，还没看过的那个跳一下。
    func waitForSkill(_ now: Int, _ left: Set<String>) async -> Bool {
        isFound = false
        let isDone = await waitUntilFound(now) { [weak self] in
            guard let self else { return }
            self.nudged = self.skills.first { left.contains($0.id) }?.id
            self.say(Self.what, symbols: ["questionmark"])
        }
        nudged = nil
        return isDone
    }

    /// 等她点这几个里的一个。
    func waitForTap(among ids: Set<String>, _ now: Int, again: () -> Void) async -> Bool {
        goals = ids
        isFound = false
        let isDone = await waitUntilFound(now, remind: again)
        goals = []
        return isDone
    }

    /// 久了提醒一下，一直没人理返回 false。
    private func waitUntilFound(_ now: Int, remind: () -> Void) async -> Bool {
        idle = 0
        nudges = 0
        while !isFound {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle > Self.nudge else { continue }
            idle = 0
            nudges += 1
            if nudges >= Self.patience { return false }
            remind()
        }
        return true
    }

    func role(_ id: String) -> Role? { show.roles.first { $0.actor.element.id == id && !$0.isGone } }

    private func look(at actor: Actor) {
        show.look(at: [actor.home - SIMD3(actor.size, 0, 0), actor.home + SIMD3(actor.size, actor.height * 1.6, 0)])
    }

    func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "tale")
    }

    // MARK: 录像用

    /// 现在该点哪只；wrong：点别的。没在等是 nil。
    func demoTarget(wrong: Bool) -> WorldPack.Element? {
        guard let target, !isFound else { return nil }
        return show.roles.map { $0.actor.element }.first { ($0.id == target) != wrong }
    }

    /// 几幕的小故事：点对的那个，台上的东西也算。
    func demoFind() -> String? {
        guard let id = goals.sorted().first else { return nil }
        if let element = world?.pack.element(id) { _ = tapped(element) } else { _ = found(id) }
        return id
    }

    func demoSkill() -> Bool {
        guard asked == nil, let one = skills.first(where: { !shownSkills.contains($0.id) }) ?? skills.first else { return false }
        shownSkills.insert(one.id)
        pick(one)
        return true
    }

    private var shownSkills: Set<String> = []

    func demoPick(wrong: Bool) {
        guard let wanted, let one = choices.first(where: { ($0.id == wanted) != wrong }) else { return }
        pick(one)
    }
}
