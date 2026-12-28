import RealityKit
import SwiftUI

/// 帐篷里是谁：几只小动物钻进去，一只从门帘里露出一点点。问一句，给一点提示，她从下面几张自己的画里挑。
/// 挑了别的，只说那是谁，它再多露出来一点。猜中了它跳出来；最后剩一只，它自己跳出来说。
@MainActor
final class TentPlay: ObservableObject {
    private static let think = 2.4, nudge = 7.0
    /// 提醒几次还没人理就散场。
    private static let patience = 4

    struct Choice: Identifiable, Equatable {
        let id: String
        let name: String
        let picture: UIImage
        static func == (a: Choice, b: Choice) -> Bool { a.id == b.id }
    }

    /// 下面摆着的画；空的就是收起来了。
    @Published private(set) var choices: [Choice] = []
    /// 等久了，对的那张跳一下。
    @Published private(set) var hinted: String?

    private unowned let model: AppModel
    private lazy var show = StageShow(.tent, model: model)
    private weak var world: World3D?
    /// 正露着的那只。
    private var peeking: Hiding?
    private var hints: [Wish.Line] = []
    private var told = 0, looks = 0
    private var hasMissed = false, isFound = false
    private var idle = 0.0, nudges = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.tent != nil else { return }
        self.world = world
        show.onEnd = { [weak self] in self?.rest() }
    }

    func leave() {
        show.stop()
        world = nil
    }

    func stop() { show.stop() }

    private func rest() {
        choices = []
        hinted = nil
        peeking = nil
    }

    // MARK: 她点了什么

    /// 点了帐篷就开始。再点一次是不玩了，照平常那样冒出小画笔。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let tent = world.pack.tent, element.id == tent.by else { return false }
        if show.isOn { return show.quit() }
        // 只有一只就不用猜了
        let all = show.nearest(show.free(in: world).filter { model.awakeIDs.contains($0) }, to: tent.front, in: world).prefix(Tent.guests)
        guard show.isFree, model.quest == nil, model.passage == nil, model.awakeIDs.contains(element.id), all.count >= 2 else { return false }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in await self?.play(Array(all), tent, now, in: world) }
        return true
    }

    /// 挑了一张。
    func pick(_ id: String) {
        guard show.isOn, let peeking, !isFound, choices.contains(where: { $0.id == id }), let element = world?.pack.element(id), let word = element.spoken else { return }
        idle = 0
        nudges = 0
        let right = peeking.actor.element, isRight = right.id == id
        if let key = right.word, isRight || !hasMissed {
            model.book.answered(key, correct: isRight, firstTry: !hasMissed, hinted: hinted != nil, picked: isRight ? nil : element.word, inChallenge: false)
        }
        guard isRight else {
            hasMissed = true
            say(Guess.thats(word, element.chinese), picture: id)
            return lookOut()
        }
        isFound = true
        choices = []
        say(Guess.found(word, element.chinese), picture: id)
    }

    /// 多露出来一点。
    private func lookOut() {
        looks = min(looks + 1, Tent.peeks.count - 1)
        peeking?.share = Tent.peeks[looks]
        model.sound.tone(659, 0.1, volume: 0.09)
    }

    // MARK: 演

    private func play(_ ids: [String], _ tent: Tent, _ now: Int, in world: World3D) async {
        var hidden: [Hiding] = []
        let door = SIMD3<Float>(tent.door[0], tent.door[1], tent.door[2]), front = SIMD2<Float>(tent.front[0], tent.front[1])
        show.look(at: [door, door + SIMD3(0, 1.6, 0), SIMD3(front.x - 0.9, door.y, front.y), SIMD3(front.x + 0.9, door.y, front.y)])
        show.isSecret = true
        // 先都过来排着，一只进去了下一只再上前
        let roles = ids.compactMap { show.call($0, in: world, haste: 2.4, to: tent.front) }
        for (k, role) in roles.enumerated().dropFirst() { role.then(.go(SIMD2(tent.line[k - 1][0], tent.line[k - 1][1]), within: StageShow.walk), .face(front), .until(always: true) { _ in false }) }
        for role in roles {
            let there = TalkCue(), hiding = Hiding(tent, actor: role.actor, place: hidden.count)
            role.restart()
            role.then(.go(front, within: StageShow.walk), .face(SIMD2(door.x, door.z)), .run { _ in there.isGiven = true }, hiding.step)
            // 出来以后回自己家那边，不在门口乱走、蹭着旁边的滑梯
            let home = SIMD2<Float>(role.actor.home.x, role.actor.home.z)
            role.then(.go(home, within: StageShow.walk), .face(nil))
            _ = await show.wait(for: there, role, now, most: Double(StageShow.walk) * 1.5 + 6)
            guard show.isGoing(now) else { return }
            // 慢了一点的接着走进去，走了的才不等
            guard !role.isGone else {
                role.dismiss()
                continue
            }
            hidden.append(hiding)
            // 进去一只数一只
            say(Balloons.counted(hidden.count))
            guard await show.pause(1.1, now) else { return }
        }
        guard hidden.count >= 2 else { return }
        for one in hidden.shuffled() {
            let left = hidden.filter { $0.phase == .inside }
            guard left.contains(where: { $0 === one }) else { continue }
            guard await guess(one, among: left, now, in: world) else { return }
        }
        world.sparkle(at: door + SIMD3(0, 1, 0), size: 1, colors: [])
        _ = await show.calm(1.5, now)
    }

    /// 一只露出来，等她猜。
    private func guess(_ one: Hiding, among left: [Hiding], _ now: Int, in world: World3D) async -> Bool {
        let element = one.actor.element
        guard let word = element.spoken else { return true }
        peeking = one
        hints = Guess.hints(hex: model.store.art(world: world.pack.id, element: element.id)?.mainColor, body: element.body ?? [])
        (told, looks, nudges, idle, hasMissed, isFound) = (0, 0, 0, 0, false, false)
        hinted = nil
        one.share = Tent.peeks[0]
        guard await show.calm(0.6, now) else { return false }
        say(Guess.what, symbols: ["questionmark"])
        guard await show.calm(0.7, now) else { return false }
        tellHint()
        if left.count > 1 {
            choices = left.map(\.actor.element).sorted { $0.id < $1.id }.compactMap { e in model.smallPicture(of: e.id).map { Choice(id: e.id, name: e.chinese, picture: $0) } }
            while !isFound {
                guard await show.pause(0.1, now) else { return false }
                idle += model.voice.isBusy ? 0 : 0.1
                guard idle > Self.nudge else { continue }
                idle = 0
                nudges += 1
                // 不想猜了：都出来，散场
                if nudges >= Self.patience { return false }
                if told < hints.count { tellHint() } else {
                    hinted = element.id
                    say(Guess.what, symbols: ["questionmark"])
                }
                lookOut()
            }
        } else {
            // 就剩它了：停一下，自己跳出来说
            guard await show.calm(Self.think, now) else { return false }
            say(Guess.found(word, element.chinese), picture: element.id)
        }
        one.isCalled = true
        model.sound.tone(1047, 0.25, volume: 0.14)
        // 跳出来、走开，给下一只让出门口
        return await show.calm(1.8, now)
    }

    private func tellHint() {
        guard told < hints.count else { return }
        say(hints[told])
        told += 1
    }

    private func say(_ line: Wish.Line, symbols: [String] = [], picture: String? = nil) {
        model.say(line.en, symbols: symbols, picture: picture.flatMap { model.picture(of: $0) }, word: line.key, chinese: line.zh, waits: false)
        model.book.heard(line.key, in: "tent")
    }

    // MARK: 录像用

    func demoPick(wrong: Bool = false) {
        guard let right = peeking?.actor.element.id, let one = choices.first(where: { ($0.id == right) != wrong }) else { return }
        pick(one.id)
    }
}
