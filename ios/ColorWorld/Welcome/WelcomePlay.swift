import RealityKit
import SwiftUI

/// 迎接客人：客人敲门、问好；"How are you?" "I'm sad!" 她点出听到的是哪张脸；难过的，送花、送王冠、放音乐都行。
/// 都进来了，也问问她今天怎么样，最后一起跳舞。点错了只说点的那张脸，再等她。
@MainActor
final class WelcomePlay: ObservableObject {
    enum Tray: Equatable { case faces, gifts }

    /// 送的一样：nil 是音乐。
    struct Choice: Identifiable, Equatable {
        let gift: Welcome.Gift?
        let picture: UIImage?
        let name: String
        var id: String { gift?.by ?? "music" }
        static func == (a: Choice, b: Choice) -> Bool { a.id == b.id }
    }

    private static let nudge = 8.0, patience = 26.0, song = 5.4

    /// 下面摆着什么；nil 是收起来了。
    @Published private(set) var tray: Tray?
    @Published private(set) var choices: [Choice] = []
    /// 等久了，对的那张脸跳一下。
    @Published private(set) var hinted: Feel?

    private final class Mood { var feel: Feel? }

    private unowned let model: AppModel
    private lazy var show = StageShow(.welcome, model: model)
    private weak var world: World3D?
    /// 正听着的心情。问她自己的时候是 nil，点哪张都对。
    private var wanted: Feel?
    private var picked: Feel?
    private var given: Choice?
    private var hasMissed = false
    private var idle = 0.0
    private var round = 0, notes = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.welcome != nil else { return }
        self.world = world
        world.welcome = WelcomeScene(world: world)
        show.onEnd = { [weak self] in
            self?.tray = nil
            self?.hinted = nil
            self?.world?.welcome?.rest()
        }
    }

    func leave() {
        show.stop()
        world?.welcome?.clear()
        world?.welcome = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了城堡就开始。再点一次是不玩了，照平常那样冒出小画笔。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let welcome = world.pack.welcome, element.id == welcome.by else { return false }
        if show.isOn { return show.quit() }
        guard show.isFree, model.quest == nil, model.passage == nil, model.awakeIDs.contains(element.id) else { return false }
        let all = show.free(in: world).filter { model.awakeIDs.contains($0) }
        // 只有迎客的那一只：它自己来当客人
        let host = all.count > 1 ? welcome.host.flatMap { all.contains($0) ? $0 : nil } : nil
        let guests = Array(show.nearest(all.filter { $0 != host }, to: welcome.at, in: world).sorted { a, b in Demo.isPromo && a == "knight" && b != "knight" }.prefix(Welcome.guests))
        guard !guests.isEmpty else { return false }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in await self?.play(guests, host: host, welcome, now, in: world) }
        return true
    }

    /// 点了一张脸。
    func pick(_ feel: Feel) {
        guard show.isOn, tray == .faces, picked == nil else { return }
        idle = 0
        guard let wanted else {
            // 问的是她自己：怎么答都对。不记下来，也不存
            picked = feel
            return
        }
        if feel == wanted || !hasMissed {
            model.book.answered(wanted.key, correct: feel == wanted, firstTry: !hasMissed, hinted: hinted != nil, picked: feel == wanted ? nil : feel.key, inChallenge: false)
        }
        guard feel == wanted else {
            hasMissed = true
            return say(Greeting.face(feel))
        }
        picked = feel
        model.sound.tone(784, 0.15, volume: 0.12)
    }

    /// 挑了一样送给它。
    func give(_ choice: Choice) {
        guard show.isOn, tray == .gifts, given == nil else { return }
        given = choice
    }

    // MARK: 演

    private func play(_ guests: [String], host: String?, _ welcome: Welcome, _ now: Int, in world: World3D) async {
        let feels = Feel.plan(guests.count, round: round), door = world.box(welcome.by).center, at = SIMD2(welcome.at[0], welcome.at[1])
        round += 1
        var inside: [(role: Role, mood: Mood)] = []
        if let host, let role = show.call(host, in: world) {
            let mood = Mood()
            role.then(.go(SIMD2(welcome.greeter[0], welcome.greeter[1]), within: StageShow.walk), .face(at), feeling(mood))
            inside.append((role, mood))
        }
        let floor = world.actors[guests[0]]?.home.y ?? 0, spot = SIMD3<Float>(at.x, floor, at.y), aside = SIMD3<Float>(welcome.greeter[0], floor, welcome.greeter[1])
        let view = [spot - SIMD3(0.6, 0, 0), spot + SIMD3(0.6, 1.9, 0), aside, aside + SIMD3(0, 1.6, 0)]
        for (k, id) in guests.enumerated() {
            guard let role = show.call(id, in: world, to: welcome.at), let element = world.pack.element(id), let word = element.spoken else { continue }
            let there = TalkCue(), turned = TalkCue(), mood = Mood()
            role.then(.go(at, within: StageShow.walk), .face(SIMD2(door.x, door.z)), .run { _ in there.isGiven = true }, .wait(1.1, always: true), .face(nil), .run { _ in turned.isGiven = true }, feeling(mood))
            show.look(at: view)
            guard await show.arrived(there, role, now, at: welcome.at, view: view) else {
                guard show.isGoing(now) else { return }
                role.dismiss()
                continue
            }
            // 咚、咚、咚
            for _ in 0..<3 {
                model.sound.tone(196, 0.09, volume: 0.22)
                guard await show.pause(0.28, now) else { return }
            }
            _ = await show.wait(for: turned, role, now, most: 4)
            guard show.isGoing(now) else { return }
            say(Greeting.hello(word, element.chinese), as: id, symbols: ["hand.wave.fill"])
            guard await show.calm(0.5, now) else { return }
            say(Greeting.how, as: host)
            guard await show.calm(0.4, now) else { return }
            mood.feel = feels[k]
            say(Greeting.iAm(feels[k]), as: id)
            guard await listen(for: feels[k], id, now) else { return }
            if feels[k] == .sad {
                guard await comfort(role, mood, welcome, now, in: world) else { return }
            } else {
                role.actor.hopForJoy()
                guard await show.calm(0.8, now) else { return }
            }
            mood.feel = .happy
            // 进去等着跳舞，给下一位让出门口
            role.restart()
            role.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .go(SIMD2(welcome.party[k][0], welcome.party[k][1]), within: StageShow.walk), .face(nil), feeling(mood))
            inside.append((role, mood))
        }
        guard !inside.isEmpty else { return }
        guard await askHer(host, inside.map { $0.role }, now) else { return }
        await dance(inside.map { $0.role }, welcome, now)
    }

    /// 站着，看得出是什么心情：难过时低着头，开心时轻轻晃。
    private func feeling(_ mood: Mood) -> Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            switch mood.feel {
            case .sad: role.actor.lean(toward: -0.17, limit: dt * 0.6)
            case .happy: role.actor.lean(toward: sin(role.memo.time * 5) * 0.05, limit: dt)
            default: role.actor.lean(toward: 0, limit: dt)
            }
            return false
        }
    }

    /// 等她点出听到的是哪张脸。
    private func listen(for feel: Feel, _ who: String, _ now: Int) async -> Bool {
        wanted = feel
        picked = nil
        hasMissed = false
        hinted = nil
        idle = 0
        tray = .faces
        while picked == nil {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            if idle > Self.nudge, hinted == nil {
                hinted = feel
                say(Greeting.iAm(feel), as: who)
            }
            if idle > Self.patience { return false }
        }
        tray = nil
        hinted = nil
        return true
    }

    /// 送一样东西，它就笑起来。送什么都对；不送也不催，过一会儿放音乐给它听。
    private func comfort(_ role: Role, _ mood: Mood, _ welcome: Welcome, _ now: Int, in world: World3D) async -> Bool {
        let id = role.actor.element.id
        choices = welcome.gifts.filter { model.awakeIDs.contains($0.by) }.map { Choice(gift: $0, picture: model.smallPicture(of: $0.by), name: world.pack.element($0.by)?.chinese ?? "") }
            + [Choice(gift: nil, picture: nil, name: "音乐")]
        given = nil
        idle = 0
        tray = .gifts
        while given == nil, idle < Self.nudge * 1.5 {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
        }
        tray = nil
        role.restart()
        role.then(.run { $0.actor.lean(toward: 0, limit: .infinity) })
        if let gift = given?.gift, world.welcome?.give(gift, color: model.store.art(world: world.pack.id, element: gift.by)?.mainColor, to: role.actor) == true {
            role.then(feeling(mood))
            say(Greeting.here)
            guard await show.pause(1.3, now) else { return false }
        } else {
            role.then(.sway(2.7), feeling(mood))
            guard await sing(2.7, now) else { return false }
        }
        mood.feel = .happy
        role.actor.hopForJoy()
        world.stories.greet(role.actor)
        say(Greeting.better, as: id, symbols: ["heart.fill"])
        return await show.calm(0.7, now)
    }

    /// 也问问她。怎么答都好，不答就接着跳舞。答了什么不记、不存。
    private func askHer(_ host: String?, _ all: [Role], _ now: Int) async -> Bool {
        wanted = nil
        picked = nil
        hinted = nil
        idle = 0
        say(Greeting.how, as: host)
        tray = .faces
        while picked == nil, idle < Self.nudge {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
        }
        tray = nil
        guard let feel = picked else { return true }
        let line = Greeting.you(feel)
        model.say(line.en, symbols: ["heart.fill"], chinese: line.zh, waits: false)
        for role in all where !role.isGone {
            role.actor.hopForJoy()
            if feel != .fine { world?.stories.greet(role.actor) }
        }
        return await show.calm(0.8, now)
    }

    private func dance(_ all: [Role], _ welcome: Welcome, _ now: Int) async {
        let floor = all.first?.actor.home.y ?? 0, spots = welcome.party.map { SIMD3<Float>($0[0], floor, $0[1]) }
        // 身子长的（小龙）左右也要都在画面里
        let sides: [SIMD3<Float>] = spots.flatMap { [$0 - SIMD3<Float>(1.1, 0, 0), $0 + SIMD3<Float>(1.1, 0, 0)] }
        show.look(at: sides + spots.map { $0 + SIMD3<Float>(0, 1.8, 0) })
        say(Greeting.dance, symbols: ["music.note"])
        for role in all where !role.isGone {
            role.restart()
            role.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .sway(2.7), .whirl(1, seconds: 0.9), .sway(1.8), .hop(aloud: true), .until(always: true) { _ in false })
        }
        guard await sing(Self.song, now) else { return }
        _ = await show.calm(1.5, now)
    }

    /// 响一段小调子。
    private func sing(_ seconds: Double, _ now: Int) async -> Bool {
        let tune: [Double] = [0, 4, 7, 12, 7, 4, 5, 9, 12, 9, 7, 4]
        var time = 0.0
        while time < seconds {
            model.sound.tone(523 * pow(2, tune[notes % tune.count] / 12), 0.2, volume: 0.11)
            notes += 1
            guard await show.pause(0.3, now) else { return false }
            time += 0.3
        }
        return true
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = []) {
        model.say(line.en, symbols: symbols, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "welcome")
    }

    // MARK: 录像用

    /// 点一下现在该点的。wrong：故意点别的脸。
    func demoPick(wrong: Bool = false) {
        switch tray {
        case .faces: pick(wanted.map { right in wrong ? Feel.allCases.first { $0 != right } ?? right : right } ?? .happy)
        case .gifts: if let one = choices.randomElement() { give(one) }
        case nil: break
        }
    }
    /// 正问客人的心情，不是问她。
    var isListening: Bool { tray == .faces && wanted != nil }
}
