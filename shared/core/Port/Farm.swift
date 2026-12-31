import Foundation
import RealityKit
import simd

// 种菜搬到安卓的那一半：地、篮子、怎么数、怎么说（Garden.swift）和 iPad 是同一份，
// 这里照着 iPad 的 Garden/GardenScene.swift、Gardener.swift、CropStore.swift 把它们串起来。模型和画在 Kotlin 那边。

/// 她种过的，存在 worlds/_garden/<世界>/<编号>/：crop.json 是种了什么、摘了几个，画由 Kotlin 的 ArtStore 存在同一个文件夹，格式和 iPad 一样。
@MainActor
final class CropBook {
    private let shelf: URL?
    private var known: [String: [Crop]] = [:]

    init(works: URL?) { shelf = works?.appendingPathComponent("_garden", isDirectory: true) }

    /// 这个世界里种过的，新的在前。
    func all(in world: String) -> [Crop] {
        if let list = known[world] { return list }
        let folder = shelf?.appendingPathComponent(world, isDirectory: true)
        let names = folder.flatMap { try? FileManager.default.contentsOfDirectory(atPath: $0.path) } ?? []
        let list = names.compactMap { name in
            (try? Data(contentsOf: folder!.appendingPathComponent("\(name)/crop.json"))).flatMap { try? JSONDecoder().decode(Crop.self, from: $0) }
        }.sorted { $0.made > $1.made }
        known[world] = list
        return list
    }

    func planted(in world: String) -> [Crop] { all(in: world).filter { $0.planted != nil } }

    /// 种这个：上次没画完的接着画，没有就拿一张新的。
    func draft(_ word: String, in world: String) -> Crop {
        if let old = all(in: world).first(where: { $0.word == word && $0.planted == nil }) { return old }
        let new = Crop(word: word, world: world)
        keep(new)
        return new
    }

    func keep(_ crop: Crop) {
        var list = all(in: crop.world)
        if let i = list.firstIndex(where: { $0.id == crop.id }) { list[i] = crop } else { list.insert(crop, at: 0) }
        known[crop.world] = list
        guard let folder = shelf?.appendingPathComponent("\(crop.world)/\(crop.id)", isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(crop).write(to: folder.appendingPathComponent("crop.json"), options: .atomic)
    }

    /// 家长清空了。
    func forget() { known = [:] }
}

/// 菜地里的东西摆在哪：一垄土、请她来种的小芽、地里长出来的、篮子和里面的。照着 iPad 的 GardenScene。
@MainActor
final class FarmStage {
    /// 她种出来的一个。
    final class Fruit {
        var crop: Crop
        let thing: StageThing
        var isStored: Bool
        init(crop: Crop, thing: StageThing, isStored: Bool) { (self.crop, self.thing, self.isStored) = (crop, thing, isStored) }
    }
    enum Hit { case sprout, fruit(Fruit), basket }

    /// 最多同时几件：地里 5 个、篮子里 4 种各 5 个、小芽、篮子，再加正在走的。每件 9 个数，最后一个是脚下有没有影子。
    static let room = 36, each = 9, width = room * each
    static let fruitSize: Float = 0.36, crateSize: Float = 0.95, sproutSize: Float = 0.36, small: Float = 0.62, kinds = Garden.columns
    private static let soil: Float = 0.05

    private unowned let life: Life
    let garden: Garden
    /// 每件占一格，走了才空出来。
    private(set) var slots: [StageThing?] = Array(repeating: nil, count: room)
    /// 第几格来了一件（要做模型）：画是哪张、线稿（菜的线稿 Kotlin 自己找）。第几格空了。
    var onPlace: (Int, StageThing, Play.Ticket, [String]) -> Void = { _, _, _, _ in }
    var onLeave: (Int) -> Void = { _ in }
    private(set) var fruits: [Fruit] = []
    private(set) var sprout: StageThing?
    private var crate: StageThing?
    private var time: Float = 0, nextHop: Float = 4
    /// 正在台上：小芽不自己跳。
    var isBusy = false

    init(_ life: Life, _ garden: Garden) { (self.life, self.garden) = (life, garden) }

    /// 地里还没摘的，从左到右；篮子里的。
    var ripe: [Fruit] { fruits.filter { !$0.isStored } }
    var stored: [Fruit] { fruits.filter(\.isStored) }
    /// 篮子里有哪几种。
    var basket: [Crop] {
        var seen = Set<String>()
        return stored.map(\.crop).filter { seen.insert($0.id).inserted }
    }

    // MARK: 摆在哪

    /// 地面多高：走路的动物家都在地上，取中间那只的。
    private lazy var ground: Float = {
        let all = life.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }()
    func stand(_ spot: [Float], up: Float = 0) -> SIMD3<Float> { SIMD3(spot[0], ground + up, spot[1]) }

    /// 篮子里第 kind 种的第 k 个，一共 kinds 种。篮子一直转过来看着她，里面的跟着转。
    private func shelf(kind: Int, k: Int, kinds: Int) -> SIMD3<Float> {
        let at = Garden.shelf(kind: kind, k: k, kinds: kinds), turn = simd_quatf(angle: crate?.facing ?? 0, axis: [0, 1, 0])
        return stand(garden.basket, up: at.y) + turn.act(SIMD3<Float>(at.x, 0, at.z))
    }

    /// 一垄土：几个压扁的圆球，每个六个数，位置和三个方向多大。
    var soil: [Float] {
        let p = garden.plot, middle = stand([(p[0] + p[2]) / 2, (p[1] + p[3]) / 2])
        return garden.beds.map { stand($0) }.reduce([middle.x, middle.y, middle.z, (p[2] - p[0]) / 2, Self.soil * 0.7, (p[3] - p[1]) / 2]) {
            $0 + [$1.x, $1.y, $1.z, 0.17, Self.soil, 0.17]
        }
    }

    // MARK: 摆出来

    @discardableResult
    private func put(_ thing: StageThing, _ ticket: Play.Ticket, _ parts: [String] = []) -> Bool {
        guard let i = slots.firstIndex(where: { $0 == nil }) else { return false }
        slots[i] = thing
        onPlace(i, thing, ticket, parts)
        return true
    }

    private func put(_ prop: Garden.Prop, _ id: String, _ thing: StageThing) {
        put(thing, Play.Ticket(id: id, kind: "prop", word: id, color: prop.colors.joined(separator: ",")), prop.parts)
    }

    private func put(_ crop: Crop, _ thing: StageThing, isStored: Bool) {
        if put(thing, Play.Ticket(id: crop.id, kind: "crop", word: crop.word, color: nil)) { fruits.append(Fruit(crop: crop, thing: thing, isStored: isStored)) }
    }

    /// 刚打开世界：篮子、上次没摘完和没送完的都已经在那儿了。
    func fill(_ all: [Crop]) {
        let box = StageThing(id: "garden-crate", size: Self.crateSize, at: stand(garden.basket), scale: 1)
        crate = box
        put(garden.crate, "crate", box)
        // 最近种的几种，早的在左边，和 basket 的次序一样
        let kept = Array(all.filter { $0.stored > 0 }.prefix(Self.kinds).reversed())
        for (kind, crop) in kept.enumerated() {
            for k in 0..<min(crop.stored, garden.beds.count) {
                put(crop, StageThing(id: "\(crop.id)-s\(k)", size: Self.fruitSize, at: shelf(kind: kind, k: k, kinds: kept.count), scale: Self.small), isStored: true)
            }
        }
        if let crop = all.first(where: { $0.ripe > 0 }) { grow(crop, scale: 1) }
        refresh()
    }

    /// 地里一排一样的。scale 是 0 时先埋着，等着一个个冒出来。
    func grow(_ crop: Crop, scale: Float) {
        for k in 0..<min(crop.count ?? 0, garden.beds.count) where k >= crop.picked ?? 0 {
            put(crop, StageThing(id: "\(crop.id)-\(k)", size: Self.fruitSize, at: stand(garden.beds[k], up: Self.soil * 0.6), scale: scale), isStored: false)
        }
        refresh()
    }

    /// 还没冒出来的都长好：中途去做别的了，回来地里也是满的。
    func ripen() { ripe.forEach { $0.thing.grow(to: 1) } }

    /// 地里空了，小芽就回来，请她再种。
    func refresh() {
        guard ripe.isEmpty, !isBusy else {
            sprout?.leave()
            sprout = nil
            return
        }
        guard sprout == nil else { return }
        let new = StageThing(id: "garden-sprout", size: Self.sproutSize, at: stand(garden.beds[garden.beds.count / 2], up: Self.soil * 0.6), scale: 0)
        new.grow(to: 1)
        sprout = new
        put(garden.sprout, "sprout", new)
    }

    // MARK: 摘和送

    /// 摘下来，跳进篮子。
    func stow(_ fruit: Fruit) {
        let kinds = basket.map(\.id)
        fruit.isStored = true
        update(fruit.crop)
        // 第五种来了：最早的那种先收起来，画还在「我的创作」里
        if !kinds.contains(fruit.crop.id), kinds.count >= Self.kinds, let oldest = basket.filter({ $0.id != fruit.crop.id }).min(by: { $0.made < $1.made }) {
            for old in stored where old.crop.id == oldest.id {
                fruits.removeAll { $0 === old }
                old.thing.leave()
            }
        }
        fruit.thing.grow(to: Self.small)
        // 别的在 update 里自己挪好，刚摘的跳过去
        let all = basket, now = all.map(\.id).firstIndex(of: fruit.crop.id) ?? 0, k = stored.filter { $0.crop.id == fruit.crop.id }.count - 1
        fruit.thing.jump(to: shelf(kind: now, k: max(k, 0), kinds: all.count))
    }

    /// 同一次种的都记着新的数目。
    func update(_ crop: Crop) { for fruit in fruits where fruit.crop.id == crop.id { fruit.crop = crop } }

    /// 送到嘴边，过一会儿不见了。
    func hand(_ fruit: Fruit, to mouth: SIMD3<Float>) {
        fruits.removeAll { $0 === fruit }
        update(fruit.crop)
        fruit.thing.jump(to: mouth)
        handed.append((fruit.thing, 0.9))
    }
    private var handed: [(thing: StageThing, left: Float)] = []

    // MARK: 点到了

    func hit(_ slot: Int) -> Hit? {
        guard slots.indices.contains(slot), let thing = slots[slot], !thing.isLeaving else { return nil }
        if thing === sprout { return .sprout }
        if thing === crate { return .basket }
        return fruits.first { $0.thing === thing }.map(Hit.fruit)
    }

    /// 点了小芽、篮子：动一下。
    func bump(_ hit: Hit) {
        switch hit {
        case .sprout: sprout?.hop()
        case .basket: crate?.shake(0.5)
        case .fruit(let fruit): fruit.thing.hop()
        }
    }

    // MARK: 每帧

    /// 小动物走路绕开它们。
    var presences: [Presence] { ([sprout, crate].compactMap { $0 } + ripe.map(\.thing)).map(\.presence) }

    func update(_ dt: Float) {
        time += dt
        let shown = basket
        for (kind, crop) in shown.enumerated() {
            for (k, fruit) in stored.filter({ $0.crop.id == crop.id }).enumerated() { fruit.thing.follow(shelf(kind: kind, k: k, kinds: shown.count)) }
        }
        for i in handed.indices { handed[i].left -= dt }
        for one in handed where one.left <= 0 { one.thing.leave() }
        handed.removeAll { $0.left <= 0 }
        for (i, thing) in slots.enumerated() {
            guard let thing else { continue }
            thing.update(dt, time: time, eye: life.driver.pose.eye)
            if thing.isGone {
                slots[i] = nil
                onLeave(i)
            }
        }
        if time > nextHop, !isBusy, !life.acting.world.isHushed {
            nextHop = time + .random(in: 4...7)
            (sprout ?? ripe.randomElement()?.thing)?.hop()
        }
    }

    var numbers: [Float] {
        let lifted = Set(stored.map(\.thing.id))      // 篮子里的不落影子在半空
        return slots.flatMap { $0.map { $0.numbers + [lifted.contains($0.id) ? 0 : 1] } ?? Array(repeating: 0, count: Self.each) }
    }
}

/// 点小芽，挑一样来画；地里长出一排一样的，她一个个摘，摘一个数一声；小动物再来要几个。照着 iPad 的 Gardener。
/// 没有对错：拿了别的只说出那是什么。不理它，过一会儿就收场，地里和篮子里的都留着。
@MainActor
final class Farm {
    /// 小动物正等着要的。
    private struct Wanted {
        let who: String, order: Harvest.Order
        /// 篮子里不止一样，是她自己挑的。
        let isChoice: Bool
        var given = 0, missed = false, helped = false
        var isDone: Bool { given >= order.count }
    }

    /// 没人动几秒再问一遍、几秒收场；挑种子的盘子没人动几秒收起来；小动物走过来最多几秒（iPad 的 StageShow.walk）。
    private static let nudge: Float = 8, patience: Float = 20, open: Float = 12, walk: Float = 10

    private let pack: WorldPack
    private let teacher: Teacher
    private unowned let life: Life
    private let show: (Play.Show) -> Void
    let stage: FarmStage
    private var store: CropBook { teacher.crops }
    private var book: LanguageBook { teacher.book }
    private var world: World3D { life.acting.world }

    /// Kotlin 正在出声。
    var isVoiceBusy = false
    /// 正在台上：长出来、数、小动物来要。
    private(set) var isBusy = false { didSet { stage.isBusy = isBusy } }
    private var steps: [(Float) -> Bool] = []
    private var isOver = false, isFilled = false
    private var tray: Float = 0
    private var role: Role?
    private var wanted: Wanted?
    private var idle: Float = 0
    private var hasLooked = false
    private var round = 0
    private var lastGuest: String?

    /// 这个世界没有菜地就是 nil。
    init?(_ pack: WorldPack, teacher: Teacher, life: Life, show: @escaping (Play.Show) -> Void) {
        guard let stage = life.farm else { return nil }
        (self.pack, self.teacher, self.life, self.show, self.stage) = (pack, teacher, life, show, stage)
        stage.onPlace = { slot, thing, ticket, parts in
            show(Play.Show(kind: .toy, symbols: parts, ids: ["\(GiftStage.room + slot)", "\(thing.size)"], ticket: ticket))
        }
        stage.onLeave = { show(Play.Show(kind: .untoy, ids: ["\(GiftStage.room + $0)"])) }
    }

    func isMade(_ slot: Int) { if stage.slots.indices.contains(slot) { stage.slots[slot]?.isReady = true } }

    // MARK: 每帧

    /// mustStop：别的事上台了。
    func update(_ dt: Float, mustStop: Bool) {
        if !isFilled {
            isFilled = true
            show(Play.Show(kind: .till, ids: stage.soil.map { "\($0)" }))
            stage.fill(store.planted(in: pack.id))
        }
        stage.update(dt)
        if tray > 0 {
            tray -= dt
            if tray <= 0 { tellTray(isOpen: false) }
        }
        guard isBusy else { return }
        if mustStop { return stop() }
        while !isOver, let step = steps.first {
            guard step(dt) else { return }
            guard isBusy else { return }
            steps.removeFirst()
        }
        finish(goesBack: true)
    }

    private func then(_ step: @escaping (Float) -> Bool) { steps.append(step) }
    private func run(_ work: @escaping () -> Void) {
        then { _ in
            work()
            return true
        }
    }
    private func pause(_ seconds: Float) {
        var left = seconds
        then { dt in
            left -= dt
            return left <= 0
        }
    }
    /// 等话说完，再停几秒。
    private func calm(_ seconds: Float) {
        var quiet: Float = -0.3      // 话是 Kotlin 说的，晚一点才知道开口了
        then { [weak self] dt in
            quiet = self?.isVoiceBusy == true ? 0 : quiet + dt
            return quiet >= seconds
        }
    }
    private func wait(for cue: TalkCue, _ role: Role, most: Float = 6, done: @escaping (Bool) -> Void) {
        var left = most
        then { dt in
            left -= dt
            guard cue.isGiven || left <= 0 || role.isGone else { return false }
            done(cue.isGiven)
            return true
        }
    }

    // MARK: 点到了

    /// 她点了第 slot 格的。isFree 是台上没有别人的事，不然只动一下，不插进去。返回 true 就是这里办了。
    func tapped(_ slot: Int, isFree: Bool) -> Bool {
        guard let hit = stage.hit(slot) else { return false }
        guard isBusy || isFree else {
            stage.bump(hit)
            return true
        }
        idle = 0
        switch hit {
        case .sprout:
            stage.bump(hit)
            tellTray(isOpen: true)
        case .fruit(let fruit) where !fruit.isStored:
            closeTray()
            pick(fruit)
        case .fruit(let fruit) where wanted != nil: hand(fruit)
        case .fruit, .basket:
            closeTray()
            stage.bump(hit)
            // 篮子里有东西：叫一只小动物来要
            if !isBusy, !stage.stored.isEmpty {
                begin()
                serve()
            }
        }
        return true
    }

    /// 点到了世界里别的东西。点了来要菜的那只就再说一遍要什么。
    func tapped(_ id: String) {
        closeTray()
        guard let wanted, wanted.who == id else { return }
        idle = 0
        ask(wanted)
    }

    // MARK: 挑一样来种

    private func tellTray(isOpen: Bool) {
        if isOpen, isBusy { return }
        tray = isOpen ? Self.open : 0
        show(Play.Show(kind: .seeds, ids: isOpen ? stage.garden.crops : []))
    }
    func closeTray() { if tray > 0 { tellTray(isOpen: false) } }

    /// 盘子里点了一样：打开它的画纸，念出来。
    func choose(_ word: String) {
        guard !isBusy, stage.garden.crops.contains(word), let food = Food.find(word) else { return }
        closeTray()
        let crop = store.draft(word, in: pack.id)
        show(Play.Show(kind: .paint, ids: [crop.id], ticket: Play.Ticket(id: crop.id, kind: "crop", word: word, color: nil)))
        let said = teacher.say(Voice.article(word).capitalizedFirst + "!", food.zh + "！", word: word, again: false, waits: false)
        show(Play.Show(kind: .speak, en: said.en, zh: said.zh))
        book.heard(word, in: "paint")
    }

    /// 画好了，也存好了，种下去。先记下来再演，中间去做别的也不会丢。
    func painted(_ id: String, color: String?) {
        guard var new = store.all(in: pack.id).first(where: { $0.id == id }), new.planted == nil else { return }
        new.count = Harvest.count(before: store.planted(in: pack.id).count, most: stage.garden.beds.count)
        new.planted = Date()
        new.color = color
        store.keep(new)
        stage.grow(new, scale: 0)
        begin()
        sprout(new)
    }

    // MARK: 台上

    private func begin() {
        if isBusy { finish(goesBack: false) }
        life.stories.breakUp()
        life.handsOn = false
        (isBusy, isOver, idle, steps, hasLooked) = (true, false, 0, [], false)
        stage.refresh()
    }

    private func note(_ k: Int) { show(Play.Show(kind: .chime, ids: ["note", "\(k)"])) }

    /// 一个个冒出来，问有几个，等她摘完，再有小动物来要。
    private func sprout(_ crop: Crop) {
        let garden = stage.garden, beds = garden.beds.map { stage.stand($0) }
        look(at: beds + [stage.stand(garden.basket), stage.stand(garden.basket, up: 0.9)], row: (from: beds[0], to: beds[beds.count - 1]))
        pause(0.9)
        var left: Float = 5
        then { [weak self] dt in       // 模型还在做
            left -= dt
            return left <= 0 || self?.stage.ripe.allSatisfy(\.thing.isReady) ?? true
        }
        for (k, fruit) in stage.ripe.enumerated() {
            run { [weak self] in
                fruit.thing.grow(to: 1)
                fruit.thing.hop()
                self?.note(k)
                self?.sparkle(fruit.thing)
            }
            pause(0.4)
        }
        run { [weak self] in self?.say(Harvest.they(crop.word), picture: crop.word) }
        calm(0.7)
        run { [weak self] in
            self?.say(Harvest.howMany(crop.word), symbols: ["questionmark"])
            self?.idle = 0
        }
        var hasNudged = false
        then { [weak self] dt in
            guard let self, !self.stage.ripe.isEmpty else { return true }
            self.idle += self.isVoiceBusy ? 0 : dt
            if self.idle > Self.nudge, !hasNudged {
                hasNudged = true
                self.stage.ripe.first?.thing.hop(times: 2)
                self.say(Harvest.howMany(crop.word), symbols: ["questionmark"])
            }
            if self.idle > Self.patience { self.isOver = true }
            return self.isOver
        }
        calm(1.2)
        run { [weak self] in self?.serve() }
    }

    /// 摘一个，数一声。什么时候摘都行，不在台上也行。
    private func pick(_ fruit: FarmStage.Fruit) {
        var crop = fruit.crop
        let n = (crop.picked ?? 0) + 1
        crop.picked = n
        fruit.crop = crop
        store.keep(crop)
        stage.stow(fruit)
        note(n - 1)
        say(Harvest.counted(n), picture: crop.word)
        if crop.ripe == 0 {
            say(Harvest.thereAre(n, crop.word), interrupts: false)
            book.heard(crop.word, in: "garden")
            // 上次没摘完、这次回来摘完的：一样有小动物来要
            if !isBusy {
                begin()
                calm(1.2)
                run { [weak self] in self?.serve() }
            }
        }
        stage.refresh()
    }

    /// 一只小动物走过来，要几个。
    private func serve() {
        guard let order = Harvest.next(from: stage.basket, round: round) else { return }
        invite(order, asked: [], waited: 0)
    }

    /// 请一只过来：近的先。太久没走到的换下一只。
    private func invite(_ order: Harvest.Order, asked: Set<String>, waited: Float) {
        let spot = SIMD2<Float>(stage.garden.guest[0], stage.garden.guest[1])
        let free = life.walkers.filter { !asked.contains($0) && world.canCome($0) }
        guard asked.count < 3, let who = Nearby.order(world.walks(free, to: spot), last: lastGuest).first ?? free.first, let actor = life.actor(who) else {
            if asked.count < 3, waited < 6 { // 都在忙：等几秒
                pause(0.5)
                run { [weak self] in self?.invite(order, asked: asked, waited: waited + 0.5) }
            } else if asked.isEmpty, let first = pack.elements.first(where: { $0.kind == .actor && !life.awake.contains($0.id) }) {
                life.tapped(first.id) // 还没有涂好的小动物：招呼一只，请她先去涂
            }
            return
        }
        lastGuest = who
        let role = Role(actor: actor, stories: life.stories, haste: Nearby.haste(for: actor.seconds(to: spot) ?? 0)), there = TalkCue()
        self.role = role
        actor.enterStage(role)
        role.then(.go(spot, within: Self.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        let basket = [stage.stand(stage.garden.basket), stage.stand(stage.garden.basket, up: 0.9)]
        look(at: [stage.stand(stage.garden.guest)] + basket, over: actor)
        wait(for: there, role, most: Self.walk * 1.5 + 6) { [weak self] isHere in
            guard let self else { return }
            guard isHere else {
                role.dismiss()
                self.role = nil
                return self.invite(order, asked: asked.union([who]), waited: waited)
            }
            // 停在半路上的：篮子和它都要看得见
            if Geo.distance(actor.spot, spot) > 0.8 { self.look(at: [actor.entity.position] + basket, over: actor) }
            self.sell(order, to: who, role)
        }
    }

    /// 它站好了：说要什么，等她一个个给，吃，说好吃。
    private func sell(_ order: Harvest.Order, to who: String, _ role: Role) {
        round += 1
        let now = Wanted(who: who, order: order, isChoice: stage.basket.contains { !order.fits($0) })
        wanted = now
        idle = 0
        show(Play.Show(kind: .call, ids: [who]))
        ask(now)
        then { [weak self] dt in
            guard let self, let wanted = self.wanted, !role.isGone else {
                self?.isOver = true
                return true
            }
            if wanted.isDone { return true }
            self.idle += self.isVoiceBusy ? 0 : dt
            if self.idle > Self.nudge, !wanted.helped {
                self.wanted?.helped = true
                self.stage.stored.first { order.fits($0.crop) }?.thing.hop(times: 2)
                self.ask(wanted)
            }
            if self.idle > Self.patience { self.isOver = true }
            return self.isOver
        }
        run { [weak self] in
            guard let self, let done = self.wanted else { return }
            self.wanted = nil
            if done.isChoice {
                self.book.answered(order.word, correct: true, firstTry: !done.missed, hinted: done.helped, picked: nil, inChallenge: false)
            } else {
                self.book.heard(order.word, in: "garden")
            }
        }
        pause(0.9)
        let full = TalkCue()
        run { [weak self] in
            role.restart()
            role.then(.eat(4), .run { _ in full.isGiven = true }, .until(always: true) { _ in false })
            self?.say(Harvest.eats, interrupts: false)
        }
        wait(for: full, role) { [weak self] in if !$0 { self?.isOver = true } }
        calm(0.2)
        run { [weak self] in
            self?.show(Play.Show(kind: .call, ids: [who]))
            self?.say(Harvest.taste(order.word), as: who, symbols: ["heart.fill"])
            role.restart()
            role.then(.hop(aloud: true), .until(always: true) { _ in false })
        }
        calm(1)
    }

    private func ask(_ wanted: Wanted) {
        say(Harvest.please(wanted.order), as: wanted.who, picture: wanted.order.word)
        for key in [wanted.order.color.map(Ladder.color), Ladder.number(wanted.order.count)].compactMap({ $0 }) { book.heard(key, in: "garden") }
    }

    /// 从篮子里拿一个给它。
    private func hand(_ fruit: FarmStage.Fruit) {
        guard var now = wanted, !now.isDone, let actor = life.actor(now.who) else { return }
        guard now.order.fits(fruit.crop) else {
            fruit.thing.hop()
            say(Harvest.thats(fruit.crop), picture: fruit.crop.word)
            // 同一样、只是颜色不同的，不算没听懂这个词
            if !now.missed, fruit.crop.word != now.order.word {
                now.missed = true
                wanted = now
                book.answered(now.order.word, correct: false, firstTry: true, hinted: now.helped, picked: fruit.crop.word, inChallenge: false)
            }
            return
        }
        now.given += 1
        wanted = now
        var crop = fruit.crop
        crop.given = (crop.given ?? 0) + 1
        fruit.crop = crop
        store.keep(crop)
        let eye = life.driver.pose.eye, at = actor.entity.position, way = SIMD3<Float>(eye.x - at.x, 0, eye.z - at.z)
        stage.hand(fruit, to: at + simd_normalize(way) * actor.reach + SIMD3<Float>(0, actor.height * 0.35, 0))
        note(now.given - 1)
        say(Harvest.counted(now.given), picture: crop.word)
    }

    // MARK: 说和看

    /// picture 是气泡里画哪样菜的线稿。
    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: String? = nil, interrupts: Bool = true) {
        let name = who.flatMap { pack.element($0)?.chinese }
        let said = teacher.say(line.en, name.map { line.told(by: $0) } ?? line.zh, word: line.key, again: false, waits: false)
        show(Play.Show(kind: interrupts ? .say : .add, en: said.en, zh: said.zh, symbols: symbols, ticket: picture.map { Play.Ticket(id: $0, kind: "food", word: $0, color: nil) }))
        book.heard(line.key, in: "garden")
    }

    private func sparkle(_ thing: StageThing) {
        if let i = stage.slots.firstIndex(where: { $0 === thing }) { show(Play.Show(kind: .sparkle, ids: ["gift:\(GiftStage.room + i)"])) }
    }

    /// 镜头看过去。她自己正转着就不抢。
    private func look(at spots: [SIMD3<Float>], over who: Actor? = nil, row: (from: SIMD3<Float>, to: SIMD3<Float>)? = nil) {
        if !life.handsOn {
            hasLooked = true
            if let who { life.watch(who, over: spots) } else { life.look(over: spots, row: row) }
        }
        world.aisle.open(spots)
    }

    /// 演完了，或者演不下去了。地里没冒出来的都长好。
    private func finish(goesBack: Bool) {
        if let role {
            role.actor.munch(0, dt: .infinity)
            role.dismiss()
        }
        role = nil
        wanted = nil
        steps = []
        guard isBusy else { return }
        world.aisle.close()
        isBusy = false
        stage.ripen()
        stage.refresh()
        show(Play.Show(kind: .over))
        if goesBack, hasLooked, !life.handsOn { life.overview() }
    }

    /// 她去做别的了：让开。
    func stop() {
        closeTray()
        finish(goesBack: false)
    }

    // MARK: 自动试玩

    /// 正在问的那只要的，在第几格；wrong 是故意拿别的。没有就是 nil。
    func demoSlot(wrong: Bool = false) -> Int? {
        let fruit = wanted.map { now in stage.stored.last { now.order.fits($0.crop) != wrong } } ?? (wrong ? nil : stage.ripe.first)
        return fruit.flatMap { one in stage.slots.firstIndex { $0 === one.thing } }
    }
    var isAsked: Bool { wanted != nil }
    func isGuest(_ id: String) -> Bool { wanted?.who == id }

    /// 可能说到的每一句，打包时带上录音。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, zh: Set<String>) {
        guard let garden = pack.garden else { return ([], []) }
        let colors = PaintColor.all.filter { $0.en != nil }.map(\.hex), animals = pack.elements.filter { $0.kind == .actor }.map(\.chinese)
        var lines = [Harvest.eats] + (1...garden.beds.count).map(Harvest.counted), asked: [Wish.Line] = []
        var en = Set<String>(), zh = Set<String>()
        for word in garden.crops {
            en.insert(Voice.article(word).capitalizedFirst + "!")
            zh.insert((Food.find(word)?.zh ?? word) + "！")
            lines += [Harvest.they(word), Harvest.howMany(word)] + (1...garden.beds.count).map { Harvest.thereAre($0, word) }
            asked.append(Harvest.taste(word))
            for hex in [nil] + colors.map({ Optional($0) }) {
                var crop = Crop(word: word, world: pack.id)
                crop.color = hex
                lines.append(Harvest.thats(crop))
                for n in 1...3 { asked.append(Harvest.please(Harvest.Order(word: word, color: Voice.english(hex), count: n))) }
            }
        }
        en.formUnion((lines + asked).map(\.en))
        zh.formUnion(lines.map(\.zh))
        // 哪只说都行的那几句太多，只带不说颜色的
        for line in asked where !line.zh.contains("色") { zh.formUnion(animals.map { line.told(by: $0) }) }
        return (en, zh)
    }
}

extension Step {
    /// 一口一口地吃（iPad 的写在 GardenScene.swift）。
    static func eat(_ bites: Int) -> Step {
        Step { role, dt, _ in
            let bite: Float = 0.55, t = role.memo.time
            guard t < bite * Float(bites) else {
                role.actor.munch(0, dt: .infinity)
                return true
            }
            role.actor.stand(dt: dt)
            role.actor.munch(max(0, cos(t / bite * 2 * .pi)), bite: bite, dt: dt)
            return false
        }
    }
}
