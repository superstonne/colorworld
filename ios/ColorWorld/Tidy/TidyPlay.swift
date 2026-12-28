import RealityKit
import SwiftUI

/// 一起收拾：东西乱飞，"Where is the pencil?" 她找到了，"It's under the chair!"，再听一句放哪里，点那个地方。
/// 收好一样数一样。点错了只说点的是什么，再等她。
@MainActor
final class TidyPlay {
    private enum Question { case find(id: String), put(id: String, home: Tidy.Home) }

    private static let nudge = 9.0
    /// 提醒几次还没人理就散场。
    private static let patience = 4

    private unowned let model: AppModel
    private lazy var show = StageShow(.tidy, model: model)
    private weak var world: World3D?
    private var asked: Question?
    private var isFound = false, hasMissed = false, isHinted = false, isDone = false
    private var idle = 0.0, nudges = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.tidy != nil else { return }
        self.world = world
        world.tidy = TidyScene(world: world)
        show.onEnd = { [weak self] in
            guard let self else { return }
            self.asked = nil
            // 自己演完的慢慢飞回去；中途走开的马上放好
            if self.isDone { self.world?.tidy?.goHome() } else { self.world?.tidy?.restore() }
            self.isDone = false
        }
    }

    func leave() {
        show.stop()
        world?.tidy?.restore()
        world?.tidy = nil
        world = nil
    }

    /// 别的事要用这里了：正飞回去的也马上放好。
    func stop() {
        show.stop()
        world?.tidy?.restore()
    }

    // MARK: 她点了什么

    /// 点了桌子就开始。收拾的时候，点到的东西、地方都算回答。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let tidy = world.pack.tidy else { return false }
        guard show.isOn else {
            world.tidy?.restore()
            let things = tidy.things.filter { model.awakeIDs.contains($0) }
            guard element.id == tidy.by, show.isFree, model.quest == nil, model.passage == nil, model.awakeIDs.contains(element.id), !things.isEmpty else { return false }
            model.worldTouched()
            show.begin(in: world) { [weak self] now in await self?.play(things.shuffled(), tidy, now, in: world) }
            return true
        }
        // 桌子也可能是答案，再点它不算不玩了；一直没人理会自己收场
        guard let asked, !isFound else { return element.id == tidy.by }
        guard let word = element.spoken else { return false }
        idle = 0
        nudges = 0
        let isRight: Bool, key: String, mine: String?
        switch asked {
        case .find(let id):
            isRight = element.id == id
            key = world.pack.element(id)?.word ?? word
            mine = word
        case .put(let id, let home):
            // 又点了一下手上这样：再说一遍放哪里，不算答错
            if element.id == id {
                ask(asked, in: world)
                return true
            }
            isRight = element.id == home.by
            key = world.pack.element(home.by)?.word ?? word
            mine = word
        }
        if isRight || !hasMissed {
            model.book.answered(key, correct: isRight, firstTry: !hasMissed, hinted: isHinted, picked: isRight ? nil : mine, inChallenge: false)
        }
        if isRight {
            isFound = true
            model.sound.tone(784, 0.15, volume: 0.12)
        } else {
            hasMissed = true
            say(Classroom.other(word, element.chinese), picture: element.id)
        }
        return true
    }

    // MARK: 演

    private func play(_ things: [String], _ tidy: Tidy, _ now: Int, in world: World3D) async {
        guard let scene = world.tidy else { return }
        let teacher = tidy.teacher.flatMap { model.awakeIDs.contains($0) ? show.call($0, in: world, haste: 2, flying: true) : nil }
        if let teacher {
            if teacher.actor.medium == .air, !teacher.actor.isPerched { teacher.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
            // 一转身就弄乱了
            teacher.then(.whirl(2, seconds: 1.6), .face(nil), .until(always: true) { _ in false })
        }
        let who = teacher?.actor.element.id
        let round = Array(things.prefix(Tidy.rounds)), still = tidy.things.filter { !round.contains($0) }.map { scene.base($0) }
        let plan = tidy.scatter(round, busy: still)
        guard !plan.isEmpty else { return }
        var places: [SIMD3<Float>] = tidy.spots.map { $0.at.vec3 }
        for home in tidy.homes { places += home.at.map { $0.vec3 } }
        let tops: [SIMD3<Float>] = places.map { $0 + SIMD3<Float>(0, 0.7, 0) }
        show.look(at: places + tops)
        guard await show.pause(0.8, now) else { return }
        for (k, one) in plan.enumerated() { scene.fly(one.id, to: one.spot.at.vec3, late: Float(k) * 0.25) }
        model.sound.tone(520, 0.3, volume: 0.14, slide: 880)
        say(Classroom.oops, as: who)
        guard await show.pause(1.9, now), await show.calm(0.4, now) else { return }
        // 每处放到第几个了
        var used: [String: Int] = [:], turn = Int.random(in: 0..<2)
        for (k, one) in plan.enumerated() {
            guard let near = world.pack.element(one.spot.by), let nearWord = near.spoken, let home = tidy.home(for: one.spot, round: turn),
                  let place = world.pack.element(home.by), place.spoken != nil else { continue }
            guard await wait(for: .find(id: one.id), who, now, in: world) else { return }
            say(Classroom.place(one.spot.how, nearWord, near.chinese), picture: one.id)
            guard await show.calm(0.5, now) else { return }
            guard await wait(for: .put(id: one.id, home: home), who, now, in: world) else { return }
            let slot = used[home.by, default: 0]
            used[home.by] = slot + 1
            turn += 1
            scene.fly(one.id, to: tidy.seat(in: home, slot: slot, busy: still))
            guard await show.pause(1.2, now) else { return }
            say(Balloons.counted(k + 1))
            guard await show.calm(0.3, now) else { return }
            say(Classroom.thanks, as: who, symbols: ["heart.fill"])
            guard await show.calm(0.5, now) else { return }
        }
        if let teacher, !teacher.isGone {
            teacher.actor.hopForJoy()
            world.stories.greet(teacher.actor)
        }
        say(Classroom.done, symbols: ["star.fill"])
        guard await show.calm(1.6, now) else { return }
        isDone = true
    }

    /// 问一句，等她点对。久了再问一遍、该点的闪一闪；一直没人理返回 false。
    private func wait(for question: Question, _ who: String?, _ now: Int, in world: World3D) async -> Bool {
        speaker = who
        asked = question
        isFound = false
        hasMissed = false
        isHinted = false
        idle = 0
        nudges = 0
        ask(question, in: world)
        while !isFound {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle > Self.nudge else { continue }
            idle = 0
            nudges += 1
            if nudges >= Self.patience { return false }
            isHinted = true
            ask(question, in: world)
            world.glitter(target(question))
        }
        asked = nil
        return true
    }

    private var speaker: String?

    private func target(_ question: Question) -> String {
        switch question {
        case .find(let id): return id
        case .put(_, let home): return home.by
        }
    }

    private func ask(_ question: Question, in world: World3D) {
        guard let element = world.pack.element(target(question)), let word = element.spoken else { return }
        switch question {
        case .find: say(Classroom.find(word, element.chinese), as: speaker, symbols: ["magnifyingglass"])
        case .put(let id, let home): say(Classroom.put(home.how, word, element.chinese), as: speaker, picture: id)
        }
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: String? = nil) {
        model.say(line.en, symbols: symbols, picture: picture.flatMap { model.picture(of: $0) }, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "tidy")
    }

    // MARK: 录像用

    /// 现在该点哪个；wrong：点别的。没在问是 nil。
    func demoTarget(wrong: Bool) -> WorldPack.Element? {
        guard let world, let asked, !isFound, let tidy = world.pack.tidy else { return nil }
        let right = target(asked)
        guard wrong else { return world.pack.element(right) }
        var held: String?
        if case .put(let id, _) = asked { held = id }
        return tidy.things.first { $0 != right && $0 != held }.flatMap { world.pack.element($0) }
    }
}
