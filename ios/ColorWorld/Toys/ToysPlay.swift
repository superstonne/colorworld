import RealityKit
import SwiftUI

/// 玩具房的四样玩法，一次只玩一样。
/// 我带了什么："What do you have?" "I have a car!" 轮到她，从自己涂过的里挑一样；再问 "Who has the car?"
/// 插笔筒："Four pencils, please!" 点一支插一支，数一声。
/// 玩具熊："I don't have a toy." 朋友和她一人拿来一样。
/// 拼图：她的画变成四块，拼好了从画架里跳出来。点错了只说那是什么。
@MainActor
final class ToysPlay: ObservableObject {
    private static let walk = 14.0, nudge = 8.0
    /// 提醒几次还没人理就散场。
    private static let patience = 4

    /// 下面摆着的几样；空的就是收起来了。
    @Published private(set) var choices: [FeastPlay.Dish] = []
    /// 正拼着的，和那张画。
    @Published private(set) var jigsaw: Jigsaw?
    @Published private(set) var picture: UIImage?
    /// 等久了，哪一块跳一下。
    @Published private(set) var hinted: Int?

    private unowned let model: AppModel
    private lazy var show = StageShow(.toys, model: model)
    private weak var world: World3D?
    /// 从点哪个元素开始的。
    private var by: String?
    /// 正等她点哪个；点了要做什么，返回够了没有。
    private var target: String?
    private var onTap: (() -> Bool)?
    private var onWrong: ((WorldPack.Element) -> Void)?
    private var picked: FeastPlay.Dish?
    private var isFound = false, hasMissed = false, isHelped = false
    private var idle = 0.0, nudges = 0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.toys != nil else { return }
        self.world = world
        world.toys = ToysScene(world: world)
        show.onEnd = { [weak self] in
            guard let self else { return }
            self.choices = []
            self.jigsaw = nil
            self.picture = nil
            self.hinted = nil
            self.by = nil
            self.picked = nil
            self.stopAsking()
            self.world?.toys?.rest()
        }
    }

    func leave() {
        show.stop()
        world?.toys?.rest()
        world?.toys = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了架子、笔筒、积木、画架就开始，再点一次是不玩了。问的时候点到的都算回答。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let toys = world.pack.toys else { return false }
        if show.isOn {
            if element.id == by { return show.quit() }
            guard let target, !isFound, element.spoken != nil else { return false }
            idle = 0
            nudges = 0
            let isRight = element.id == target
            // 只问动物时，点到别的不算回答
            guard isRight || world.actors[target] == nil || world.actors[element.id] != nil else { return false }
            if isRight {
                isFound = onTap?() ?? true
            } else {
                hasMissed = true
                onWrong?(element)
            }
            return true
        }
        guard show.isFree, model.quest == nil, model.passage == nil, world.toys != nil, model.awakeIDs.contains(element.id) else { return false }
        let friends = show.free(in: world).filter { model.awakeIDs.contains($0) }.shuffled(), things = toys.things.filter { model.awakeIDs.contains($0) }.shuffled()
        if let one = toys.show, one.by == element.id {
            guard !friends.isEmpty, things.count >= 2 else { return false }
            begin(element.id, in: world) { [weak self] now in await self?.share(one, friends, things, now, in: world) }
            return true
        }
        if let one = toys.cup, one.by == element.id {
            let pens = one.things.filter { model.awakeIDs.contains($0) }
            guard let asker = friends.first, !pens.isEmpty else { return false }
            begin(element.id, in: world) { [weak self] now in await self?.fill(one, pens.shuffled(), asker, now, in: world) }
            return true
        }
        if let one = toys.gift, one.by == element.id {
            let others = friends.filter { $0 != one.who }
            guard friends.contains(one.who), !others.isEmpty, things.count >= 2 else { return false }
            begin(element.id, in: world) { [weak self] now in await self?.comfort(one, others, things, now, in: world) }
            return true
        }
        if let one = toys.puzzle, one.by == element.id {
            guard let id = (things + friends).randomElement(), let image = model.picture(of: id) else { return false }
            begin(element.id, in: world) { [weak self] now in await self?.puzzle(one, id, image, now, in: world) }
            return true
        }
        return false
    }

    private func begin(_ id: String, in world: World3D, _ act: @escaping @MainActor (Int) async -> Void) {
        model.worldTouched()
        show.begin(in: world, act)
        by = id
    }

    /// 从下面挑了一样，哪样都行。
    func pick(_ dish: FeastPlay.Dish) {
        guard show.isOn, !isFound, choices.contains(dish) else { return }
        picked = dish
        isFound = true
        choices = []
        model.sound.tone(784, 0.15, volume: 0.12)
    }

    /// 一块拼图放在 spot（板子边长算 1）。放对了返回 true。
    func drop(_ piece: Int, at spot: SIMD2<Double>) -> Bool {
        idle = 0
        nudges = 0
        hinted = nil
        guard show.isOn, var now = jigsaw, now.drop(piece, at: spot) else { return false }
        jigsaw = now
        model.sound.tone(523 + 130 * Double(now.placed.count), 0.15, volume: 0.12)
        if now.isDone { isFound = true }
        return true
    }

    // MARK: 我带了什么

    private func share(_ plan: Toys.Show, _ friends: [String], _ things: [String], _ now: Int, in world: World3D) async {
        var toys = await dishes(things, now, in: world)
        guard toys.count >= 2, show.isGoing(now) else { return }
        // 至少留一样给她拿
        let count = min(friends.count, plan.spots.count, toys.count - 1)
        look(at: Array(plan.spots) + [plan.mine], in: world)
        let seated = show.gather(Array(friends.prefix(count)), at: Array(plan.spots.prefix(count)), in: world) { _, cue in
            [.face(nil), .run { _ in cue.isGiven = true }, .until(always: true) { _ in false }]
        }
        var owners: [(role: Role, toy: FeastPlay.Dish)] = []
        for one in seated { owners.append((role: one.role, toy: toys.removeFirst())) }
        guard !owners.isEmpty else { return }
        // 大家都站好、转过来了再开口
        _ = await show.wait(for: seated, now, most: Self.walk)
        guard show.isGoing(now) else { return }
        for one in owners where !one.role.isGone {
            say(Playroom.what)
            guard await show.calm(0.3, now) else { return }
            await tell(one.role, one.toy, in: world, now)
            guard await show.calm(0.5, now) else { return }
        }
        say(Playroom.what, as: name(owners.first { !$0.role.isGone }?.role), symbols: ["questionmark"])
        guard let mine = await offer(toys, again: { [weak self] in self?.say(Playroom.what, symbols: ["questionmark"]) }, now) else { return }
        world.toys?.bring(mine.fruit.by ?? mine.id, mine.toy, to: spot(plan.mine, in: world))
        say(Playroom.you(mine.fruit.word, mine.zh), picture: mine.picture)
        guard await show.calm(0.8, now) else { return }
        // 只有一只时一听就知道是它，不问
        let here = owners.filter { !$0.role.isGone }
        for one in here.count > 1 ? Array(here.shuffled().prefix(2)) : [] {
            let ask = Playroom.who(one.toy.fruit.word, one.toy.zh), id = one.role.actor.element.id
            say(ask, symbols: ["questionmark"])
            onWrong = { [weak self] other in
                // 点到别的那只，它说自己有什么；没拿东西的说自己是谁
                if let held = here.first(where: { $0.role.actor.element.id == other.id }) {
                    self?.say(Playroom.have(held.toy.fruit.word, held.toy.zh), as: other.id, picture: held.toy.picture)
                } else if let word = other.spoken {
                    self?.say(Telling.iAm(word, other.chinese), as: other.id)
                }
            }
            guard await waitForTap(on: id, again: { [weak self] in self?.say(ask, symbols: ["questionmark"]) }, now, in: world) else { return }
            model.book.answered(one.toy.fruit.word, correct: true, firstTry: !hasMissed, hinted: isHelped, picked: nil, inChallenge: false)
            say(Playroom.have(one.toy.fruit.word, one.toy.zh), as: id, picture: one.toy.picture)
            if !one.role.isGone { one.role.actor.hopForJoy() }
            guard await show.calm(0.8, now) else { return }
        }
        say(Playroom.play, symbols: ["heart.fill"])
        for one in here where !one.role.isGone { world.stories.greet(one.role.actor) }
        _ = await show.calm(1.5, now)
    }

    /// 它拿出一样，说自己有什么。
    private func tell(_ role: Role, _ toy: FeastPlay.Dish, in world: World3D, _ now: Int) async {
        world.toys?.hold(toy.fruit.by ?? toy.id, toy.toy, by: role.actor)
        model.sound.tone(659, 0.12, volume: 0.1)
        guard await show.pause(0.8, now) else { return }
        say(Playroom.have(toy.fruit.word, toy.zh), as: name(role), picture: toy.picture)
    }

    // MARK: 插笔筒

    private func fill(_ plan: Toys.Cup, _ pens: [String], _ asker: String, _ now: Int, in world: World3D) async {
        guard let role = show.call(asker, in: world, to: plan.asker) else { return }
        let there = TalkCue(), cup = plan.at.vec3
        role.then(.go(SIMD2(plan.asker[0], plan.asker[1]), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        let spots: [SIMD3<Float>] = plan.things.map { world.box($0).center } + [cup, cup + SIMD3<Float>(0, 0.7, 0), spot(plan.asker, in: world)]
        show.look(at: spots)
        guard await show.arrived(there, role, now, at: plan.asker, view: spots) else { return }
        for round in 0..<Toys.rounds {
            let id = pens[round % pens.count], need = Toys.count(round: round)
            guard let pen = world.pack.element(id), let word = pen.word else { continue }
            let ask = Playroom.please(need, word, pen.chinese)
            var count = 0
            say(ask, as: asker)
            onWrong = { [weak self] other in
                guard let word = other.spoken else { return }
                self?.say(Playroom.isA(word, other.chinese))
            }
            onTap = { [weak self] in
                guard let self else { return true }
                // 第一下就点对了哪种，才算听懂
                if count == 0 { self.model.book.answered(word, correct: true, firstTry: !self.hasMissed, hinted: self.isHelped, picked: nil, inChallenge: false) }
                self.world?.toys?.plant(id, count, at: cup)
                count += 1
                self.model.sound.tone(523 + 70 * Double(count), 0.12, volume: 0.11)
                self.say(Balloons.counted(count))
                return count >= need
            }
            guard await waitForTap(on: id, again: { [weak self] in self?.say(ask, as: asker) }, now, in: world), await show.calm(0.5, now) else { return }
            say(Playroom.howMany(word, pen.chinese))
            guard await show.calm(0.7, now) else { return }
            say(Playroom.total(need, word, pen.chinese), as: asker, symbols: ["heart.fill"])
            if !role.isGone { role.actor.hopForJoy() }
            guard await show.calm(1.2, now) else { return }
            world.toys?.rest()
        }
        say(Classroom.thanks, as: asker, symbols: ["star.fill"])
        _ = await show.calm(1, now)
    }

    // MARK: 玩具熊没有玩具

    private func comfort(_ plan: Toys.Gift, _ friends: [String], _ things: [String], _ now: Int, in world: World3D) async {
        var toys = await dishes(things, now, in: world)
        // 它正难过，走过来时不喊
        show.isSecret = true
        guard toys.count >= 2, show.isGoing(now), let sad = show.call(plan.who, in: world, to: plan.at) else { return }
        let there = TalkCue(), at = SIMD2<Float>(plan.at[0], plan.at[1])
        sad.then(.go(at, within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .gloom)
        // 朋友一起过来站在旁边，说到谁谁就拿出来
        let count = min(friends.count, plan.friends.count, 2, toys.count - 1)
        let near = show.gather(Array(friends.prefix(count)), at: Array(plan.friends.prefix(count)), in: world) { _, cue in
            [.face(at), .run { _ in cue.isGiven = true }, .until(always: true) { _ in false }]
        }
        look(at: [plan.at] + plan.friends, in: world)
        guard await show.arrived(there, sad, now, at: plan.at, view: ([plan.at] + plan.friends).map { spot($0, in: world) }) else { return }
        say(Greeting.how)
        guard await show.calm(0.4, now) else { return }
        say(Greeting.iAm(.sad), as: plan.who)
        guard await show.calm(0.3, now) else { return }
        say(Playroom.none, as: plan.who)
        guard await show.calm(0.5, now) else { return }
        // 摆在它前面，她那样放正中
        let floor = sad.actor.home.y
        let places = [SIMD3<Float>(at.x - 0.75, floor, at.y + 0.55), SIMD3<Float>(at.x + 0.75, floor, at.y + 0.55)]
        show.isSecret = false
        for one in near {
            _ = await show.wait(for: one.cue, one.role, now, most: Self.walk)
            guard show.isGoing(now), !sad.isGone else { return }
            // 没走到的在半路上也拿出来，玩具自己飞过去
            guard !one.role.isGone else { continue }
            let toy = toys.removeFirst()
            await tell(one.role, toy, in: world, now)
            guard await show.calm(0.3, now) else { return }
            say(Greeting.here, as: name(one.role))
            world.toys?.give(toy.fruit.by ?? toy.id, to: places[one.place])
            guard await show.calm(0.7, now) else { return }
        }
        say(Playroom.what, symbols: ["questionmark"])
        guard let mine = await offer(toys, again: { [weak self] in self?.say(Playroom.what, symbols: ["questionmark"]) }, now), !sad.isGone else { return }
        world.toys?.bring(mine.fruit.by ?? mine.id, mine.toy, to: SIMD3(at.x, floor, at.y + 0.9))
        say(Playroom.you(mine.fruit.word, mine.zh), picture: mine.picture)
        guard await show.pause(1, now), await show.calm(0.4, now), !sad.isGone else { return }
        sad.restart()
        sad.then(.run { $0.actor.lean(toward: 0, limit: .infinity) }, .whirl(2, seconds: 1.4), .hop(aloud: true), .until(always: true) { _ in false })
        say(Greeting.better, as: plan.who, symbols: ["heart.fill"])
        guard await show.calm(0.6, now) else { return }
        say(Playroom.play)
        for one in show.roles where !one.isGone { one.actor.hopForJoy() }
        _ = await show.calm(1.8, now)
    }

    // MARK: 拼图

    private func puzzle(_ plan: Toys.Puzzle, _ id: String, _ image: UIImage, _ now: Int, in world: World3D) async {
        guard let element = world.pack.element(id), let word = element.word else { return }
        let front = spot(plan.at, in: world), easel = world.box(plan.by)
        show.look(at: [easel.center - easel.extents / 2, easel.center + easel.extents / 2, front])
        guard await show.pause(0.8, now) else { return }
        isFound = false
        picture = image
        jigsaw = Jigsaw()
        say(Playroom.whatIsIt, symbols: ["questionmark"])
        let isDone = await waitUntilFound(now) { [weak self] in
            guard let self, let jigsaw = self.jigsaw else { return }
            self.hinted = jigsaw.order.first { !jigsaw.placed.contains($0) }
        }
        guard isDone else { return }
        say(Playroom.isA(word, element.chinese))
        guard await show.pause(1.4, now) else { return }
        jigsaw = nil
        picture = nil
        if let toy = world.copy(of: id, size: 0.8), world.actors[id] == nil {
            world.toys?.pop(id, toy, from: plan.by, to: front)
        } else if let role = show.call(id, in: world, haste: 2.4) {
            // 画的是小伙伴：它自己跑过来
            role.then(.go(SIMD2(front.x, front.z), within: StageShow.walk), .face(nil), .hop(aloud: true), .until(always: true) { _ in false })
        }
        model.sound.tone(1047, 0.25, volume: 0.14)
        _ = await show.calm(3, now)
    }

    // MARK: 等她

    /// 够它们各拿一样、她再挑就行，不把架子上的都做一遍。
    private func dishes(_ ids: [String], _ now: Int, in world: World3D) async -> [FeastPlay.Dish] {
        var all: [FeastPlay.Dish] = []
        for id in ids.prefix(Toys.choices + 3) {
            if let element = world.pack.element(id), let word = element.word, let image = model.smallPicture(of: id), let toy = world.copy(of: id, size: ToysScene.size) {
                let thing = Feast.Fruit(by: id, word: word, isMany: nil, colors: nil)
                all.append(FeastPlay.Dish(fruit: thing, zh: element.chinese, picture: image, isMine: true, toy: toy))
            }
            guard await show.pause(0.05, now) else { return [] }
        }
        return all
    }

    /// 摆出她的几样，等她挑。
    private func offer(_ toys: [FeastPlay.Dish], again: () -> Void, _ now: Int) async -> FeastPlay.Dish? {
        picked = nil
        isFound = false
        choices = Array(toys.prefix(Toys.choices))
        let isDone = await waitUntilFound(now, remind: again)
        choices = []
        return isDone ? picked : nil
    }

    private func waitForTap(on id: String, again: () -> Void, _ now: Int, in world: World3D) async -> Bool {
        target = id
        isFound = false
        hasMissed = false
        isHelped = false
        let isDone = await waitUntilFound(now) {
            isHelped = true
            again()
            if let actor = world.actors[id] { actor.hopForJoy() } else { world.glitter(id) }
        }
        stopAsking()
        return isDone
    }

    private func stopAsking() {
        target = nil
        onTap = nil
        onWrong = nil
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

    private func name(_ role: Role?) -> String? { role?.actor.element.id }

    private func spot(_ at: [Float], in world: World3D) -> SIMD3<Float> {
        SIMD3<Float>(at[0], world.actors.values.first { $0.medium == .land }?.home.y ?? 0, at[1])
    }

    private func look(at spots: [[Float]], in world: World3D) {
        let all: [SIMD3<Float>] = spots.map { spot($0, in: world) }
        show.look(at: all + all.map { $0 + SIMD3<Float>(0, 1.5, 0) })
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "toys")
    }

    // MARK: 录像用

    /// 替她做一步：挑一样、放一块、点该点的。wrong：先点错。
    func demoStep(wrong: Bool) {
        guard let world, show.isOn else { return }
        if let one = choices.first { return pick(one) }
        if let jigsaw, let piece = jigsaw.order.first(where: { !jigsaw.placed.contains($0) }) {
            _ = drop(piece, at: wrong ? SIMD2(0.5, -0.3) : Jigsaw.home(piece))
            return
        }
        guard let target, !isFound else { return }
        let isActor = world.actors[target] != nil
        let others = isActor ? show.roles.map { $0.actor.element.id } : world.pack.toys?.cup?.things ?? []
        guard let id = wrong ? others.first(where: { $0 != target }) : target, let element = world.pack.element(id) else { return }
        _ = tapped(element)
    }
}
