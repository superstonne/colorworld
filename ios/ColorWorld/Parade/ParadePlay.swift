import RealityKit
import SwiftUI

/// 彩虹大游行：点气球摊，小动物一只一只来要气球："Two blue balloons, please!" 下面一排气球，点一个飘过去一个。
/// 点了别的颜色，只说出那是什么颜色，再等她点。都拿到了就出发，走一圈，最后气球飞上天。
@MainActor
final class ParadePlay: ObservableObject {
    private static let nudge = 8.0, patience = 24.0, march = 45.0

    /// 摊子上摆着的颜色；空的就是收起来了。
    @Published private(set) var shelf: [String] = []
    /// 等久了，要的那种跳一下。
    @Published private(set) var hinted: String?

    private unowned let model: AppModel
    private lazy var show = StageShow(.parade, model: model)
    private weak var world: World3D?
    private var order: Balloons.Order?
    private var who: String?
    private var given = 0, round = 0, notes = 0
    private var idle = 0.0
    private var hasMissed = false

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let parade = world.pack.parade else { return }
        self.world = world
        world.parade = ParadeScene(world: world, parade: parade)
        show.onEnd = { [weak self] in
            guard let self else { return }
            self.shelf = []
            self.hinted = nil
            self.order = nil
            self.who = nil
            self.world?.parade?.release()
        }
    }

    func leave() {
        show.stop()
        world?.parade?.clear()
        world?.parade = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点摊子：开始；正演着就是不玩了，气球放飞。
    func tapped(at point: CGPoint?, over entity: Entity? = nil) -> Bool {
        guard let point, let world, model.world === world, let scene = world.parade, model.board == nil, model.quest == nil, model.passage == nil, !model.awakening, !model.isDelivering,
              scene.isTouched(at: point, over: entity.flatMap { world.element(for: $0) }.flatMap { world.actors[$0.id] }) else { return false }
        scene.hop()
        if show.isOn {
            _ = show.quit()
            return true
        }
        guard show.isFree else { return true }
        model.worldTouched()
        model.sound.tone(880, 0.1, volume: 0.1)
        start(in: world)
        return true
    }

    /// 点了一个气球。
    func pick(_ hex: String) {
        guard show.isOn, let order, let who, given < order.count, let world, let actor = world.actors[who], let en = Voice.english(hex) else { return }
        idle = 0
        guard en == order.color else {
            if !hasMissed { model.book.answered(Ladder.color(order.color), correct: false, firstTry: true, hinted: hinted != nil, picked: Ladder.color(en), inChallenge: false) }
            hasMissed = true
            return say(Balloons.thats(en))
        }
        given += 1
        world.parade?.give(hex, to: actor)
        model.sound.tone(523 * pow(2, Double([0, 4, 7][min(given - 1, 2)]) / 12), 0.25, volume: 0.16)
        say(Balloons.counted(given))
        guard given == order.count else { return }
        model.book.answered(Ladder.color(order.color), correct: true, firstTry: !hasMissed, hinted: hinted != nil, picked: nil, inChallenge: false)
        model.book.heard(Ladder.number(order.count), in: "parade")
    }

    // MARK: 演

    private func start(in world: World3D) {
        let free = show.free(in: world).filter { model.awakeIDs.contains($0) }
        let all = (world.pack.parade.map { show.nearest(free, to: $0.guest, in: world) } ?? free).sorted { a, b in Demo.isPromo && a == "rabbit" && b != "rabbit" }.prefix(Balloons.guests)
        guard !all.isEmpty else {
            // 还没有涂好的：说说这是什么，请她先去涂一只
            model.say(Count.phrase(3, Balloons.noun).capitalizedFirst + "!", word: Balloons.noun, chinese: "三个气球！", waits: false)
            if let first = world.pack.elements.first(where: { $0.kind == .actor && !model.awakeIDs.contains($0.id) }) { world.greet(first.id) }
            return
        }
        let used = world.pack.elements.compactMap { model.store.art(world: world.pack.id, element: $0.id)?.mainColor }
        let colors = Balloons.shelf(used: Demo.isPromo ? ["#ff3b30", "#ffd60a", "#0a84ff", "#34c759"] : used)
        show.begin(in: world) { [weak self] now in await self?.play(Array(all), colors, now, in: world) }
    }

    private func play(_ guests: [String], _ colors: [String], _ now: Int, in world: World3D) async {
        guard let parade = world.pack.parade else { return }
        var ready: [Role] = []
        for (k, id) in guests.enumerated() {
            guard let role = show.call(id, in: world, to: parade.guest), let actor = world.actors[id], let next = Balloons.next(colors, round: round) else { continue }
            round += 1
            // 前面拿到的往旁边让一让
            let there = TalkCue(), spot = SIMD3<Float>(parade.guest[0], actor.home.y, parade.guest[1])
            role.then(.go(SIMD2(spot.x, spot.z), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
            let view = [spot + SIMD3<Float>(0, 1.4, 0), world.parade?.center ?? spot]
            show.look(at: view)
            guard await show.arrived(there, role, now, at: parade.guest, view: view) else {
                guard show.isGoing(now) else { return }
                role.dismiss()
                continue
            }
            guard await serve(id, next, colors, now) else { return }
            ready.append(role)
            guard k + 1 < guests.count else { break }
            let first = parade.way[0]
            role.restart()
            role.then(.go(SIMD2(first[0], first[1] - Float(k) * 0.8), within: StageShow.walk), .face(nil), .until(always: true) { _ in false })
            guard await show.pause(1.2, now) else { return }
        }
        guard !ready.isEmpty else { return }
        await march(ready, parade, now, in: world)
    }

    /// 一只要气球，等她发完。
    private func serve(_ id: String, _ next: Balloons.Order, _ colors: [String], _ now: Int) async -> Bool {
        who = id
        order = next
        given = 0
        idle = 0
        hasMissed = false
        hinted = nil
        shelf = colors
        ask(next, by: id)
        while given < next.count {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            if idle > Self.nudge, hinted == nil {
                hinted = colors.first { Voice.english($0) == next.color }
                ask(next, by: id)
            }
            if idle > Self.patience { return false }
        }
        guard await show.calm(0.5, now) else { return false }
        order = nil
        shelf = []
        say(Balloons.thanks, as: id, symbols: ["heart.fill"])
        return await show.calm(0.4, now)
    }

    private func ask(_ next: Balloons.Order, by id: String) {
        say(Balloons.please(next), as: id)
        for key in [Ladder.color(next.color), Ladder.number(next.count)] { model.book.heard(key, in: "parade") }
    }

    /// 出发：一只跟一只走一圈，边走边响小调子，走完气球飞上天。
    private func march(_ roles: [Role], _ parade: Parade, _ now: Int, in world: World3D) async {
        say(Balloons.go, symbols: ["flag.fill"])
        let floor = roles.first?.actor.home.y ?? 0
        show.look(at: parade.way.map { SIMD3($0[0], floor, $0[1]) } + parade.way.map { SIMD3($0[0], floor + 1.6, $0[1]) })
        let done = roles.map { _ in TalkCue() }
        for (k, role) in roles.enumerated() {
            role.restart()
            role.then(.wait(Float(k) * 1.6, always: true))
            // 最后一处错开站，不挤在一起
            for (n, spot) in parade.way.enumerated() { role.then(.go(SIMD2(spot[0] + (n == parade.way.count - 1 ? Float(k) * 0.9 : 0), spot[1]), within: StageShow.walk)) }
            role.then(.face(nil), .run { _ in done[k].isGiven = true }, .until(always: true) { _ in false })
        }
        let tune: [Double] = [0, 4, 7, 4, 5, 9, 7, 4, 2, 5, 4, 0]
        var waited = 0.0
        while zip(roles, done).contains(where: { !$0.isGone && !$1.isGiven }), waited < Self.march {
            guard await show.pause(0.4, now) else { return }
            waited += 0.4
            if !model.voice.isBusy {
                model.sound.tone(523 * pow(2, tune[notes % tune.count] / 12), 0.18, volume: 0.09)
                notes += 1
            }
        }
        for role in roles where !role.isGone { role.actor.hopForJoy() }
        world.glitter("rainbow")
        guard await show.pause(0.8, now) else { return }
        world.parade?.release()
        say(Balloons.bye, symbols: ["balloon.fill"])
        _ = await show.calm(2.4, now)
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = ["balloon.fill"]) {
        model.say(line.en, symbols: symbols, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "parade")
    }

    // MARK: 录像用

    func demoStart() { if let world, show.isFree { start(in: world) } }
    func demoPick(wrong: Bool = false) {
        guard let order, let hex = shelf.first(where: { (Voice.english($0) == order.color) != wrong }) else { return }
        pick(hex)
    }
}
