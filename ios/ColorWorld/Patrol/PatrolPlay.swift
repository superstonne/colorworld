import RealityKit
import SwiftUI

/// 潜水艇巡游：问一只在哪里，她点哪只灯就照哪只。照到了它就做一个动作，问一句，停一下，再说答案；做动作的一直做着。
/// 都找到了，再听一句动作找是谁。照到别的只说那是谁，再等她。
@MainActor
final class PatrolPlay {
    private struct Found {
        let id: String, act: Command
    }
    private enum Question: Equatable { case place(word: String), deed(id: String) }

    private static let think = 2.0, nudge = 9.0, patience = 30.0

    private unowned let model: AppModel
    private lazy var show = StageShow(.patrol, model: model)
    private weak var world: World3D?
    private var asked: Question?
    /// 她点对的那只。
    private var hit: String?
    private var found: [Found] = []
    private var hasMissed = false, isHinted = false
    private var idle = 0.0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let patrol = world.pack.patrol else { return }
        self.world = world
        world.patrol = PatrolScene(world: world, by: patrol.by)
        show.onEnd = { [weak self] in
            self?.asked = nil
            self?.found = []
            self?.world?.patrol?.rest()
        }
    }

    func leave() {
        show.stop()
        world?.patrol?.clear()
        world?.patrol = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了潜水艇就开始，再点一次是不玩了。巡游时点了一只动物，灯照过去。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let patrol = world.pack.patrol else { return false }
        if element.id == patrol.by {
            if show.isOn { return show.quit() }
            guard show.isFree, model.quest == nil, model.passage == nil, world.patrol != nil, model.awakeIDs.contains(element.id) else { return false }
            let ready = swimmers(in: world)
            guard Patrol.pick(ready).count >= Patrol.least else { return false }
            model.worldTouched()
            show.begin(in: world) { [weak self] now in await self?.play(ready, patrol, now, in: world) }
            return true
        }
        guard show.isOn, let asked, hit == nil, let actor = world.actors[element.id], show.roles.contains(where: { $0.actor === actor && !$0.isGone }),
              let word = element.spoken else { return false }
        idle = 0
        light(actor, patrol, in: world)
        let isRight: Bool, key: String, mine: String
        switch asked {
        case .place(let wanted):
            isRight = Patrol.matches(asked: wanted, tapped: word)
            key = wanted
            mine = word
        case .deed(let id):
            isRight = id == element.id
            key = found.first(where: { $0.id == id })?.act.key ?? word
            mine = found.first(where: { $0.id == element.id })?.act.key ?? word
        }
        if isRight || !hasMissed {
            model.book.answered(key, correct: isRight, firstTry: !hasMissed, hinted: isHinted, picked: isRight ? nil : mine, inChallenge: false)
        }
        if isRight {
            hit = element.id
            model.sound.tone(784, 0.15, volume: 0.12)
        } else {
            hasMissed = true
            say(Lookout.other(word, element.chinese), picture: element.id)
        }
        return true
    }

    /// 涂好的、现在能来的，打乱次序。
    private func swimmers(in world: World3D) -> [(id: String, word: String)] {
        world.actors.compactMap { (id, actor) -> (id: String, word: String)? in
            guard model.awakeIDs.contains(id), world.canCome(id, flying: true), let word = actor.element.spoken else { return nil }
            return (id: id, word: word)
        }.shuffled()
    }

    private func light(_ actor: Actor, _ patrol: Patrol, in world: World3D) {
        guard let scene = world.patrol else { return }
        scene.shine(on: actor, from: patrol.stop(near: actor.home, home: scene.home))
    }

    // MARK: 演

    private func play(_ all: [(id: String, word: String)], _ patrol: Patrol, _ now: Int, in world: World3D) async {
        // 大家都先停在自己家里，问的时候不会游走
        for one in all {
            guard let role = show.call(one.id, in: world, haste: 1.6, flying: true) else { continue }
            if role.actor.medium == .air, !role.actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
            role.then(.face(nil), .until(always: true) { _ in false })
        }
        let homes = all.compactMap { world.actors[$0.id]?.home }, acts = Command.shown.shuffled()
        guard !acts.isEmpty else { return }
        for _ in 0..<2 {
            model.sound.tone(988, 0.16, volume: 0.12)
            guard await show.pause(0.4, now) else { return }
        }
        for (k, one) in Patrol.pick(all).enumerated() {
            guard let element = world.pack.element(one.id) else { continue }
            show.look(at: homes + [world.patrol?.home ?? .zero])
            world.patrol?.dim()
            let line = Lookout.find(one.word, element.chinese)
            say(line, symbols: ["magnifyingglass"])
            guard let id = await answer(to: .place(word: one.word), line, hint: one.id, now, in: world) else { return }
            guard let role = show.roles.first(where: { $0.actor.element.id == id && !$0.isGone }) else { continue }
            let name = world.pack.element(id)?.chinese ?? element.chinese, act = acts[k % acts.count], actor = role.actor
            say(Lookout.here(one.word, name), picture: id)
            show.look(at: [actor.home - SIMD3(actor.size, 0, 0), actor.home + SIMD3(actor.size, actor.height * 1.6, 0)])
            guard await show.calm(0.3, now) else { return }
            role.restart()
            role.then(.face(nil))
            role.then(act.move.over(for: actor))
            found.append(Found(id: id, act: act))
            guard await show.pause(1.2, now) else { return }
            say(Lookout.what, symbols: ["questionmark"])
            guard await show.calm(Self.think, now) else { return }
            say(Lookout.answer(act.doing ?? "", act.during, key: act.key), picture: id)
            guard await show.calm(0.9, now) else { return }
        }
        found.removeAll { one in !show.roles.contains(where: { $0.actor.element.id == one.id && !$0.isGone }) }
        // 不问刚说完的那只，太容易
        if found.count >= 2, let one = found.dropLast().randomElement() {
            show.look(at: homes)
            world.patrol?.dim()
            let line = Lookout.who(one.act.doing ?? "", one.act.during, key: one.act.key)
            say(line, symbols: ["questionmark"])
            guard await answer(to: .deed(id: one.id), line, hint: one.id, now, in: world) != nil else { return }
            if let element = world.pack.element(one.id), let word = element.spoken { say(Lookout.other(word, element.chinese), picture: one.id) }
            guard await show.calm(0.6, now) else { return }
        }
        world.patrol?.dim()
        for role in show.roles where !role.isGone { world.stories.greet(role.actor) }
        _ = await show.calm(1, now)
    }

    /// 等她点对，返回点的是哪只。久了再问一遍、那只闪一闪；一直没人理就是 nil。
    private func answer(to question: Question, _ line: Wish.Line, hint: String, _ now: Int, in world: World3D) async -> String? {
        asked = question
        hit = nil
        hasMissed = false
        isHinted = false
        idle = 0
        while hit == nil {
            guard await show.pause(0.1, now) else { return nil }
            idle += model.voice.isBusy ? 0 : 0.1
            // 朗读关着：听不到找谁，马上照给她看
            if idle > (model.voiceOn ? Self.nudge : 0.8), !isHinted {
                isHinted = true
                say(line, symbols: ["questionmark"])
                if let actor = world.actors[hint], let patrol = world.pack.patrol { light(actor, patrol, in: world) }
                world.beckon(hint)
            }
            if idle > Self.patience { return nil }
        }
        asked = nil
        return hit
    }

    private func say(_ line: Wish.Line, symbols: [String] = [], picture: String? = nil) {
        model.say(line.en, symbols: symbols, picture: picture.flatMap { model.picture(of: $0) }, word: line.key, chinese: line.zh, waits: false)
        model.book.heard(line.key, in: "patrol")
    }

    // MARK: 录像用

    /// 现在该点哪只；wrong：故意点别的。没在问是 nil。
    func demoTarget(wrong: Bool) -> WorldPack.Element? {
        guard world != nil, let asked, hit == nil else { return nil }
        let right = show.roles.map { $0.actor.element }.filter { element in
            switch asked {
            case .place(let word): return element.spoken == word
            case .deed(let id): return element.id == id
            }
        }
        guard wrong else { return right.first }
        return show.roles.map { $0.actor.element }.first(where: { one in !right.contains(where: { $0.id == one.id }) }) ?? right.first
    }
}
