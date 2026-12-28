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

    private unowned let model: AppModel
    private lazy var show = StageShow(.tale, model: model)
    private weak var world: World3D?
    /// 正等她点哪只、挑哪样。
    private var target: String?, wanted: String?
    private var isFound = false, hasMissed = false
    private var idle = 0.0, nudges = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.tale != nil else { return }
        self.world = world
        show.onEnd = { [weak self] in
            self?.choices = []
            self?.hinted = nil
            self?.target = nil
            self?.wanted = nil
        }
    }

    func leave() {
        show.stop()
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
        guard element.id == tale.by else { return false }
        if show.isOn {
            show.stop()
            return false
        }
        guard show.isFree, model.quest == nil, model.passage == nil, model.awakeIDs.contains(element.id) else { return false }
        let ready = world.actors.filter { model.awakeIDs.contains($0.key) && $0.value.canPlay(flying: tale.seek != nil) }.map { $0.key }.sorted()
        guard ready.contains(tale.who) else { return false }
        if let seek = tale.seek {
            guard ready.contains(seek.goal), ready.count >= 3 else { return false }
            model.worldTouched()
            show.begin(in: world) { [weak self] now in await self?.search(tale.who, seek, ready, now, in: world) }
            return true
        }
        guard let cheer = tale.cheer else { return false }
        let walkers = show.free(in: world).filter { ready.contains($0) && $0 != tale.who }
        guard !walkers.isEmpty, show.free(in: world).contains(tale.who) else { return false }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in await self?.comfort(tale.who, cheer, Array(walkers.shuffled().prefix(cheer.friends.count)), now, in: world) }
        return true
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
        small.then(small.actor.medium == .air ? .fly { _ in spot } : .go(SIMD2(spot.x, spot.z)))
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
        guard let sad = show.call(who, in: world, haste: 2), let element = world.pack.element(who), let word = element.spoken else { return }
        let there = TalkCue(), front = SIMD2(cheer.front[0], cheer.front[1]), floor = sad.actor.home.y
        sad.then(.go(SIMD2(cheer.hide[0], cheer.hide[1])), .face(nil), .run { _ in there.isGiven = true }, gloom)
        for (k, id) in friends.enumerated() {
            show.call(id, in: world, haste: 2)?.then(.go(SIMD2(cheer.friends[k][0], cheer.friends[k][1])), .face(SIMD2(cheer.hide[0], cheer.hide[1])), .until(always: true) { _ in false })
        }
        let all = ([cheer.hide, cheer.front] + cheer.friends).map { SIMD3<Float>($0[0], floor, $0[1]) }
        show.look(at: all + all.map { $0 + SIMD3(0, 1.5, 0) })
        guard await show.wait(for: there, sad, now, most: Self.walk) else { return }
        let ask = Lookout.find(word, element.chinese)
        say(ask, symbols: ["magnifyingglass"])
        guard await waitForTap(on: who, now, in: world, again: { [weak self] in self?.say(ask, symbols: ["magnifyingglass"]) }) else { return }
        say(Lookout.here(word, element.chinese))
        let out = TalkCue()
        sad.restart()
        sad.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .go(front), .face(nil), .run { _ in out.isGiven = true }, gloom)
        guard await show.wait(for: out, sad, now, most: Self.walk) else { return }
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

    /// 低着头站着。
    private var gloom: Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            role.actor.lean(toward: -0.17, limit: dt * 0.6)
            return false
        }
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

    private func role(_ id: String) -> Role? { show.roles.first { $0.actor.element.id == id && !$0.isGone } }

    private func look(at actor: Actor) {
        show.look(at: [actor.home - SIMD3(actor.size, 0, 0), actor.home + SIMD3(actor.size, actor.height * 1.6, 0)])
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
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

    func demoPick(wrong: Bool) {
        guard let wanted, let one = choices.first(where: { ($0.id == wanted) != wrong }) else { return }
        pick(one)
    }
}
