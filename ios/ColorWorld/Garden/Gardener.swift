import RealityKit
import SwiftUI

/// 种菜：点小芽，挑一样来画；地里长出一排一样的，她一个个摘，摘一个数一声；小动物再来要几个。
/// 没有对错：拿了别的只说出那是什么。不理它，过一会儿就收场，地里和篮子里的都留着。
/// 3D 里的样子在 GardenScene，存档在 CropStore，怎么说在 Garden.swift 的 Harvest。
@MainActor
final class Gardener: ObservableObject {
    /// 小动物正等着要的。
    private struct Wanted {
        let who: String
        let order: Harvest.Order
        /// 篮子里不止一样，是她自己挑的。
        let isChoice: Bool
        var given = 0
        var missed = false, helped = false
        var isDone: Bool { given >= order.count }
    }

    /// 没人动几秒再问一遍、几秒收场；小动物走过来最多几秒；挑种子的盘子没人动几秒收起来。
    private static let nudge = 8.0, patience = 20.0, open = 12.0

    @Published private(set) var isTrayOpen = false
    /// 盘子里每一样的线稿。
    private(set) var pictures: [String: UIImage] = [:]
    /// 正在台上：长出来、数、小动物来要。
    private(set) var isBusy = false {
        didSet {
            guard isBusy != oldValue else { return }
            scene?.isBusy = isBusy
            model.objectWillChange.send()
        }
    }
    private unowned let model: AppModel
    let store: CropStore
    private weak var world: World3D?
    private var scene: GardenScene? { world?.garden }
    private var showing: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var shows = 0
    private var role: Role?
    private var wanted: Wanted?
    private var idle = 0.0
    private var back: CameraPose?
    private var round = 0
    private var lastGuest: String?

    init(model: AppModel) {
        self.model = model
        store = CropStore(works: model.store)
    }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let garden = world.pack.garden else { return }
        self.world = world
        let scene = GardenScene(world: world, garden: garden, store: store)
        world.garden = scene
        scene.fill()
    }

    func leave() {
        shows += 1
        showing?.cancel()
        closing?.cancel()
        role?.dismiss()
        role = nil
        wanted = nil
        if isBusy { world?.aisle.close() }
        back = nil
        isTrayOpen = false
        isBusy = false
        scene?.clear()
        world?.garden = nil
        world = nil
    }

    func forget() {
        leave()
        store.forget()
    }

    // MARK: 点到了

    /// 她点的是不是菜地里的；是的话这里就办了。
    func tapped(at point: CGPoint?, over entity: Entity? = nil) -> Bool {
        guard let point, let world, model.world === world, let scene, model.board == nil, model.quest == nil, model.passage == nil, !model.awakening, !model.isDelivering else { return false }
        let element = entity.flatMap { world.element(for: $0) }
        guard let hit = scene.touched(at: point, over: element.flatMap { world.actors[$0.id] }) else {
            closeTray()
            // 点了来要菜的那只：再说一遍要什么
            guard let wanted, let element, element.id == wanted.who else { return false }
            idle = 0
            ask(wanted)
            return true
        }
        // 台上是别人的事：只动一下，不插进去
        guard isBusy || Turns.Busy.stage.isDisjoint(with: model.busy) else {
            scene.bump(hit)
            return true
        }
        model.worldTouched()
        idle = 0
        switch hit {
        case .sprout:
            model.sound.tone(880, 0.1, volume: 0.1)
            scene.bump(hit)
            openTray()
        case .fruit(let fruit) where !fruit.isStored:
            closeTray()
            pick(fruit)
        case .fruit(let fruit) where wanted != nil:
            hand(fruit)
        case .fruit, .basket:
            closeTray()
            model.sound.tone(660, 0.1, volume: 0.1)
            scene.bump(hit)
            // 篮子里有东西：叫一只小动物来要
            if !isBusy, !scene.stored.isEmpty { begin { [weak self] in await self?.serve(show: $0, in: $1, scene: $2) } }
        }
        return true
    }

    // MARK: 挑一样来种

    private func openTray() {
        guard let garden = world?.pack.garden, !isBusy else { return }
        for word in garden.crops { _ = drawing(word) }
        withAnimation(Ease.pop) { isTrayOpen = true }
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.open * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.closeTray()
        }
    }

    /// 一样的线稿，画过一次就留着。
    private func drawing(_ word: String) -> UIImage? {
        if pictures[word] == nil { pictures[word] = Food.find(word).flatMap { Food.sheet($0)?.art.lines }.map { UIImage(cgImage: $0) } }
        return pictures[word]
    }

    func closeTray() {
        closing?.cancel()
        guard isTrayOpen else { return }
        withAnimation(Ease.pop) { isTrayOpen = false }
    }

    /// 盘子里点了一样：念出来，打开它的画纸。
    func choose(_ word: String) {
        guard let world, let food = Food.find(word) else { return }
        closeTray()
        model.plant(store.draft(word, in: world.pack.id))
        guard model.board != nil else { return }
        model.say(Voice.article(word).capitalizedFirst + "!", word: word, chinese: food.zh + "！", waits: false)
        model.book.heard(word, in: "paint")
    }

    /// 画板从哪里长出来。
    var bedPoint: CGPoint? { scene?.bedPoint }

    func paper(for crop: Crop) -> PaperEngine? { Food.find(crop.word).flatMap { Food.sheet($0) }.map { store.open(crop, sheet: $0) } }

    /// 画好了，种下去。先存好再演，中间去做别的也不会丢。
    func painted(_ crop: Crop, engine: PaperEngine) {
        guard let scene else { return }
        var new = crop
        new.count = Harvest.count(before: store.planted(in: crop.world).count, most: scene.garden.beds.count)
        new.planted = Date()
        new.color = engine.mainColor()
        store.save(new, engine: engine, done: true)
        store.keep(new)
        scene.grow(new, scale: 0)
        model.buddy.happened("她种下了自己画的\(Food.find(crop.word)?.zh ?? crop.word)，地里长出来\(Count.chinese(new.count ?? 0))个")
        begin { [weak self] in await self?.sprout(new, show: $0, in: $1, scene: $2) }
    }

    // MARK: 台上

    /// 上台演一段。演完、被打断都从 finish 下来。
    private func begin(_ act: @escaping @MainActor (Int, World3D, GardenScene) async -> Void) {
        guard let world, let scene else { return }
        // 正问着「它会不会」：先收了，不然两边一起说话
        if !isBusy { model.stopAskingCan() }
        shows += 1
        showing?.cancel()
        let show = shows
        isBusy = true
        idle = 0
        scene.refresh()
        showing = Task { [weak self] in
            await act(show, world, scene)
            guard let self, self.shows == show else { return }
            self.finish()
        }
    }

    /// 一个个冒出来，问有几个，等她摘完，再有小动物来要。
    private func sprout(_ crop: Crop, show: Int, in world: World3D, scene: GardenScene) async {
        let beds = scene.garden.beds.map { scene.stand($0) }
        look(at: beds + [scene.stand(scene.garden.basket), scene.stand(scene.garden.basket, up: 0.9)], in: world, row: beds.first.flatMap { a in beds.last.map { (from: a, to: $0) } })
        guard await pause(0.9, show) else { return }
        for (k, fruit) in scene.ripe.enumerated() {
            fruit.thing.grow(to: 1)
            fruit.thing.hop()
            model.sound.tone(523 * pow(2, Double([0, 2, 4, 7, 9][min(k, 4)]) / 12), 0.3, volume: 0.16)
            world.sparkle(at: fruit.thing.at + SIMD3<Float>(0, 0.2, 0), size: 0.35, colors: [])
            guard await pause(0.4, show) else { return }
        }
        say(Harvest.they(crop.word), picture: drawing(crop.word))
        guard await calm(0.7, show) else { return }
        say(Harvest.howMany(crop.word), symbols: ["questionmark"])
        idle = 0
        var hasNudged = false
        while !scene.ripe.isEmpty {
            guard await pause(0.1, show) else { return }
            idle += model.voice.isBusy ? 0 : 0.1
            if idle > Self.nudge, !hasNudged {
                hasNudged = true
                scene.ripe.first?.thing.hop(times: 2)
                say(Harvest.howMany(crop.word), symbols: ["questionmark"])
            }
            if idle > Self.patience { return }
        }
        guard await calm(1.2, show) else { return }
        await serve(show: show, in: world, scene: scene)
    }

    /// 摘一个，数一声。什么时候摘都行，不在台上也行。
    private func pick(_ fruit: GardenScene.Fruit) {
        guard let scene else { return }
        var crop = fruit.crop
        let n = (crop.picked ?? 0) + 1
        crop.picked = n
        fruit.crop = crop
        store.keep(crop)
        scene.stow(fruit)
        model.sound.tone(523 * pow(2, Double([0, 2, 4, 7, 9][min(n - 1, 4)]) / 12), 0.25, volume: 0.16)
        say(Harvest.counted(n), picture: drawing(crop.word))
        if crop.ripe == 0 {
            say(Harvest.thereAre(n, crop.word), picture: drawing(crop.word), interrupts: false)
            model.book.heard(crop.word, in: "garden")
            // 上次没摘完、这次回来摘完的：一样有小动物来要
            if !isBusy {
                begin { [weak self] show, world, scene in
                    guard let self, await self.calm(1.2, show) else { return }
                    await self.serve(show: show, in: world, scene: scene)
                }
            }
        }
        scene.refresh()
    }

    /// 一只小动物走过来，要几个。
    private func serve(show: Int, in world: World3D, scene: GardenScene) async {
        guard let order = Harvest.next(from: scene.basket, round: round), let (who, role) = await invite(show: show, in: world, scene: scene) else { return }
        round += 1
        let now = Wanted(who: who, order: order, isChoice: scene.basket.contains { !order.fits($0) })
        wanted = now
        idle = 0
        model.sound.play(who, volume: 0.6)
        ask(now)
        while wanted?.isDone == false {
            guard await pause(0.1, show), !role.isGone else { return }
            idle += model.voice.isBusy ? 0 : 0.1
            if idle > Self.nudge, wanted?.helped == false {
                wanted?.helped = true
                scene.stored.first { order.fits($0.crop) }?.thing.hop(times: 2)
                ask(now)
            }
            if idle > Self.patience { return }
        }
        guard let done = wanted else { return }
        wanted = nil
        if done.isChoice {
            model.book.answered(order.word, correct: true, firstTry: !done.missed, hinted: done.helped, picked: nil, inChallenge: false)
        } else {
            model.book.heard(order.word, in: "garden")
        }
        guard await pause(0.9, show) else { return }
        let full = TalkCue()
        role.restart()
        role.then(.eat(4), .run { _ in full.isGiven = true }, .until(always: true) { _ in false })
        say(Harvest.eats, interrupts: false)
        guard await wait(for: full, role, show) else { return }
        guard await calm(0.2, show) else { return }
        model.sound.play(who, volume: 0.5)
        say(Harvest.taste(order.word), as: who, symbols: ["heart.fill"])
        role.restart()
        role.then(.hop(aloud: true), .until(always: true) { _ in false })
        _ = await calm(1, show)
    }

    /// 请一只过来：近的先。太久没走到的就在原地停下来要，镜头跟过去；半路走了的换下一只。一只都没有才返回 nil。
    private func invite(show: Int, in world: World3D, scene: GardenScene) async -> (who: String, role: Role)? {
        let spot = scene.garden.guest, basket = scene.garden.basket
        var asked: Set<String> = [], waited = 0.0
        while asked.count < 3 {
            let free = world.wishes.walkers.filter { !asked.contains($0) && world.actors[$0]?.canPlay() == true }
            let near = Nearby.order(world.walks(free, to: SIMD2(spot[0], spot[1])), last: lastGuest)
            guard let who = near.first ?? free.first, let actor = world.actors[who] else {
                // 都在忙：等几秒
                guard waited < 6, await pause(0.5, show) else { break }
                waited += 0.5
                continue
            }
            asked.insert(who)
            lastGuest = who
            let role = Role(actor: actor, stories: world.stories, haste: Nearby.haste(for: actor.seconds(to: SIMD2(spot[0], spot[1])) ?? 0)), there = TalkCue()
            self.role = role
            actor.enterStage(role)
            role.then(.go(SIMD2(spot[0], spot[1]), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
            look(at: [scene.stand(spot), scene.stand(basket), scene.stand(basket, up: 0.9)], in: world, over: who)
            if await wait(for: there, role, show, most: Double(StageShow.walk) * 1.5 + 6) {
                // 停在半路上的：篮子和它都要看得见
                if Geo.distance(actor.spot, SIMD2(spot[0], spot[1])) > 0.8 {
                    look(at: [actor.entity.position, scene.stand(basket), scene.stand(basket, up: 0.9)], in: world, over: who)
                }
                return (who: who, role: role)
            }
            guard isOn(show) else { return nil }
            role.dismiss()
            self.role = nil
        }
        // 还没有涂好的小动物：招呼一只，请她先去涂
        if isOn(show), asked.isEmpty, let first = world.pack.elements.first(where: { $0.kind == .actor && !model.awakeIDs.contains($0.id) }) { world.greet(first.id) }
        return nil
    }

    private func ask(_ wanted: Wanted) {
        say(Harvest.please(wanted.order), as: wanted.who, picture: model.foodPicture(wanted.order.word))
        for key in [wanted.order.color.map(Ladder.color), Ladder.number(wanted.order.count)].compactMap({ $0 }) { model.book.heard(key, in: "garden") }
    }

    /// 从篮子里拿一个给它。
    private func hand(_ fruit: GardenScene.Fruit) {
        guard var now = wanted, !now.isDone, let scene, let actor = world?.actors[now.who] else { return }
        guard now.order.fits(fruit.crop) else {
            fruit.thing.hop()
            say(Harvest.thats(fruit.crop), picture: drawing(fruit.crop.word))
            // 同一样、只是颜色不同的，不算没听懂这个词
            if !now.missed, fruit.crop.word != now.order.word {
                now.missed = true
                wanted = now
                model.book.answered(now.order.word, correct: false, firstTry: true, hinted: now.helped, picked: fruit.crop.word, inChallenge: false)
            }
            return
        }
        now.given += 1
        wanted = now
        var crop = fruit.crop
        crop.given = (crop.given ?? 0) + 1
        fruit.crop = crop
        store.keep(crop)
        let way = SIMD3<Float>(world?.eye.x ?? 0, 0, world?.eye.z ?? 0) - SIMD3(actor.entity.position.x, 0, actor.entity.position.z)
        scene.hand(fruit, to: actor.entity.position + simd_normalize(way) * actor.reach + SIMD3<Float>(0, actor.height * 0.35, 0))
        model.sound.tone(523 * pow(2, Double([0, 2, 4, 7, 9][min(now.given - 1, 4)]) / 12), 0.25, volume: 0.16)
        say(Harvest.counted(now.given), picture: drawing(crop.word))
    }

    // MARK: 说和看

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil, interrupts: Bool = true) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host, interrupts: interrupts)
        model.book.heard(line.key, in: "garden")
    }

    /// 镜头看过去。她自己正转着就不抢。
    private func look(at spots: [SIMD3<Float>], in world: World3D, over who: String? = nil, row: (from: SIMD3<Float>, to: SIMD3<Float>)? = nil) {
        guard !world.isHeld else { return }
        if back == nil { back = world.destination }
        world.relay.hands = false
        if let who { world.watch(who, over: spots, clearing: true) } else { world.look(over: spots, row: row) }
        world.aisle.open(spots)
    }

    // MARK: 等

    private func isOn(_ show: Int) -> Bool { !Task.isCancelled && shows == show && world != nil && model.world === world && !model.mustStop(.garden) }

    private func pause(_ seconds: Double, _ show: Int) async -> Bool {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
        return isOn(show)
    }

    /// 等话说完，再停几秒。
    private func calm(_ seconds: Double, _ show: Int) async -> Bool {
        var quiet = 0.0
        while quiet < seconds {
            guard await pause(0.1, show) else { return false }
            quiet = model.voice.isBusy ? 0 : quiet + 0.1
        }
        return true
    }

    private func wait(for cue: TalkCue, _ role: Role, _ show: Int, most: Double = 6) async -> Bool {
        var waited = 0.0
        while !cue.isGiven {
            guard await pause(0.05, show), !role.isGone, waited < most else { return false }
            waited += 0.05
        }
        return true
    }

    /// 演完了，或者演不下去了。地里没冒出来的都长好。
    private func finish(goesBack: Bool = true) {
        if let role {
            role.actor.munch(0, dt: .infinity)
            role.dismiss()
        }
        role = nil
        wanted = nil
        if isBusy { world?.aisle.close() }
        isBusy = false
        scene?.ripen()
        scene?.refresh()
        // 她自己动过镜头、去做别的了，就不替她转回去
        if goesBack, let back, let world, !world.relay.hands, !world.isHeld, Turns.Busy.stage.union(.hands).isDisjoint(with: model.busy) { world.goBack(to: back) }
        back = nil
    }

    /// 她去做别的了：让开。
    func stop() {
        closeTray()
        guard isBusy else { return }
        shows += 1
        showing?.cancel()
        showing = nil
        finish(goesBack: false)
    }

    // MARK: 录像用

    /// 摘下一个；给下一个。wrong：故意拿别的。没有可拿的返回 false。
    func demoPick() -> Bool {
        guard let fruit = scene?.ripe.first else { return false }
        idle = 0
        pick(fruit)
        return true
    }

    func demoHand(wrong: Bool = false) -> Bool {
        guard let wanted, let fruit = scene?.stored.last(where: { wanted.order.fits($0.crop) != wrong }) else { return false }
        idle = 0
        hand(fruit)
        return true
    }

    var isAsked: Bool { wanted != nil }
}
