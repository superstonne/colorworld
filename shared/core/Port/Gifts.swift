import Foundation
import simd

// 每天的惊喜搬到安卓的那一半：规则（DayGift、DayMemory、DaySpots）和 iPad 是同一份，
// 这里照着 iPad 的 Days/Days.swift、DayScene.swift、World/Thing.swift 把它们串起来。模型和画在 Kotlin 那边。

/// 世界里的一件小东西：门口的惊喜、她种的花、住下来的新朋友、地里长出来的菜。
/// 位置、大小都是慢慢过去的，不会突然冒出来。数字照着 iPad 的 Thing。
@MainActor
class StageThing {
    private static let growTime: Float = 0.7, hopTime: Float = 0.5, hopHigh: Float = 0.16

    let id: String
    let size: Float
    private(set) var at: SIMD3<Float>
    /// Kotlin 把模型做好了；没好之前先不动，长出来的那一下才看得见。
    var isReady = false
    var isAsleep = false
    private(set) var isLeaving = false

    private var place: SIMD3<Float>
    private var scale: Float, from: Float, wanted: Float, grown = StageThing.growTime
    private var leap: (from: SIMD3<Float>, to: SIMD3<Float>, high: Float, seconds: Float, time: Float)?
    private var hops = 0, hop: Float = 0, shaking: Float = 0, shook: Float = 0
    private var yaw: Float?, sleep: Float = 0
    private let phase: Float
    private var up: Float = 0, press: Float = 0, lean: Float = 0

    init(id: String, size: Float, at: SIMD3<Float>, scale: Float) {
        (self.id, self.size, self.at, place) = (id, size, at, at)
        (self.scale, from, wanted) = (scale, scale, scale)
        phase = Actor.trait(.tempo, of: id) * 40
    }

    var center: SIMD3<Float> { place + SIMD3<Float>(0, size * scale * 0.5, 0) }
    var isBusy: Bool { leap != nil || hops > 0 || shaking > 0 || grown < Self.growTime }
    var isGone: Bool { isLeaving && (grown >= Self.growTime || !isReady) }
    var presence: Presence {
        Presence(id: id, at: SIMD2(at.x, at.z), reach: size * max(wanted, 0.3) * 0.38, low: at.y, high: at.y + size, isAir: false)
    }

    func grow(to scale: Float) {
        guard wanted != scale else { return }
        (from, wanted, grown) = (self.scale, scale, 0)
    }

    func leave() {
        isLeaving = true
        grow(to: 0)
    }

    func hop(times: Int = 1) {
        guard !UIAccessibility.isReduceMotionEnabled, leap == nil else { return }
        hops = max(hops, times)
    }

    /// 晃一晃：里面有东西。
    func shake(_ seconds: Float) {
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        (shaking, shook) = (seconds, 0)
    }

    /// 跳过去。远的跳得高、跳得久。
    func jump(to there: SIMD3<Float>) {
        let far = simd_distance(at, there)
        leap = (place, there, 0.5 + far * 0.18, 0.55 + far * 0.13, 0)
        at = there
    }

    /// 放在会转的东西上，跟着它走。正往那儿跳的，落点也跟着改。
    func follow(_ there: SIMD3<Float>) {
        at = there
        if leap == nil { place = there } else { leap?.to = there }
    }

    /// 正朝着哪边。
    var facing: Float { yaw ?? 0 }

    func update(_ dt: Float, time: Float, eye: SIMD3<Float>) {
        guard isReady else { return }
        let isGentle = UIAccessibility.isReduceMotionEnabled
        if grown < Self.growTime {
            grown = min(grown + dt, Self.growTime)
            scale = from + (wanted - from) * Ease.smooth(grown / Self.growTime)
        }
        if var now = leap {
            now.time += dt
            let t = min(1, now.time / now.seconds), k = Ease.smooth(t)
            place = now.from + (now.to - now.from) * k + SIMD3<Float>(0, isGentle ? 0 : 4 * now.high * k * (1 - k), 0)
            leap = t < 1 ? now : nil
            if t >= 1 { hop() }
        }
        // 一直把画好的那面给她看，转过来是慢慢的
        let away = eye - place, heading = atan2(away.x, away.z), old = yaw ?? heading
        yaw = old + Geo.difference(old, heading) * (isAsleep ? 0 : min(1, dt * 3))
        sleep += ((isAsleep ? 1 : 0) - sleep) * min(1, dt * 1.2)
        (up, press, lean) = (0, 0, 0)
        if hops > 0 {
            hop += dt / Self.hopTime
            up = sin(min(hop, 1) * .pi) * Self.hopHigh * (0.6 + size * 0.5)
            press = hop > 0.8 ? sin((min(hop, 1) - 0.8) / 0.2 * .pi) * 0.08 : 0
            if hop >= 1 { (hop, hops) = (0, hops - 1) }
        }
        if shaking > 0 {
            shaking -= dt
            shook += dt
            lean = sin(shook * 17) * 0.16 * min(1, shook * 4) * min(1, max(shaking, 0) * 4)
        }
        if !isGentle {
            // 醒着轻轻地呼吸，睡着了慢而深，身子歪一点
            press += sin(time * (1.9 - 0.9 * sleep) + phase) * (0.012 + 0.018 * sleep)
            lean += sleep * 0.14
        }
    }

    /// 位置、朝哪边、多大、跳起来多高、歪多少、压扁多少。
    var numbers: [Float] { [place.x, place.y, place.z, yaw ?? 0, isReady ? max(scale, 0) : 0, up, lean, press] }
}

/// 每天的惊喜里的一件。
@MainActor
final class GiftThing: StageThing {
    var gift: DayGift
    /// 画的是蛋里的小家伙，不是那颗蛋。
    let isHatched: Bool

    init(_ gift: DayGift, size: Float, at: SIMD3<Float>, scale: Float, isHatched: Bool) {
        (self.gift, self.isHatched) = (gift, isHatched)
        super.init(id: gift.id, size: size, at: at, scale: scale)
    }
}

/// 惊喜们摆在世界里的哪儿。照着 iPad 的 DayScene。
@MainActor
final class GiftStage {
    /// 最多同时有几件：几朵花、几位朋友、门口的一件，再加正在换样子和告别的。
    static let mostFriends = 3, mostFlowers = 12, room = 20
    /// 每帧交回去几个数：每件 8 个（见 GiftThing.numbers），再是门口那圈光的位置和多亮。
    static let width = room * 8 + 4
    private static let hatchling: Float = 0.52
    private static let garden = SIMD2<Float>(0, 4.2)

    private unowned let life: Life
    private let pack: WorldPack
    private let content: DayContent
    /// 每件占一格，走了才空出来。
    private(set) var slots: [GiftThing?] = Array(repeating: nil, count: room)
    /// 第几格来了一件（要做模型），第几格空了。
    var onPlace: (Int, GiftThing) -> Void = { _, _ in }
    var onLeave: (Int) -> Void = { _ in }
    private var time: Float = 0, haloOn: Float = 0, halo = SIMD3<Float>.zero, nextPlay: Float = 6

    init(_ life: Life, _ pack: WorldPack, _ content: DayContent) { (self.life, self.pack, self.content) = (life, pack, content) }

    var things: [GiftThing] { slots.compactMap { $0 } }
    var waiting: GiftThing? { things.first { $0.gift.opened == nil && !$0.isLeaving } }
    var presences: [Presence] { things.filter { $0.gift.kind != .flower && !$0.isLeaving }.map(\.presence) }
    func slot(of thing: GiftThing) -> Int? { slots.firstIndex { $0 === thing } }
    func thing(_ id: String) -> GiftThing? { things.first { $0.gift.id == id && !$0.isLeaving } }

    // MARK: 摆在哪

    /// 地面多高：走路的动物家都在地上，取中间那只的。
    private lazy var ground: Float = {
        let all = life.actors.values.filter { $0.medium == .land }.map(\.home.y).sorted()
        return all.isEmpty ? 0 : all[all.count / 2]
    }()
    private func stand(at p: SIMD2<Float>) -> SIMD3<Float> { SIMD3(p.x, ground, p.y) }

    /// 不能占的地方：小动物的家、演小故事要站的地方、门。
    private lazy var kept: [Crowd] = {
        var all = life.actors.values.map { Crowd(at: SIMD2($0.home.x, $0.home.z), radius: $0.reach + 0.3) }
        if let plan = StoryPlan.load(folder: pack.folder) {
            var spots: [[Float]] = []
            if let part = plan.bridge { spots += part.gate + part.parks.values.flatMap { $0 } }
            if let part = plan.water { spots += part.spots.values.map { $0 } }
            if let part = plan.nap { spots += part.spots.values.map { $0 } }
            all += spots.map { Crowd(at: $0.vec2, radius: 0.55) }
        }
        if let door = pack.door, door.count == 3 { all.append(Crowd(at: SIMD2(door[0], door[2]), radius: 1.3)) }
        return all
    }()

    private func taken(besides thing: GiftThing? = nil) -> [Crowd] {
        kept + things.filter { $0 !== thing }.map { Crowd(at: SIMD2($0.at.x, $0.at.z), radius: $0.gift.kind == .flower ? 0.45 : 0.75) }
    }

    /// 门口。写好的地方有动物站着，就挪到旁边。
    private var porch: SIMD3<Float> {
        let usual = content.porch[pack.id]?.vec2 ?? SIMD2(pack.camera.target.vec3.x, pack.camera.target.vec3.z + 1)
        let here = life.actors.values.filter { $0.medium == .land }.map { Crowd(at: $0.spot, radius: $0.reach + 0.35) }
        if here.allSatisfy({ Geo.distance($0.at, usual) >= $0.radius }) { return stand(at: usual) }
        return stand(at: pack.nav.flatMap { DaySpots.find(in: $0.land, near: usual, clear: DaySpots.open, apart: here + taken()) } ?? usual)
    }

    private func plot(for gift: DayGift, besides thing: GiftThing?) -> SIMD2<Float>? {
        guard let land = pack.nav?.land else { return nil }
        let door = content.porch[pack.id]?.vec2, free = taken(besides: thing) + (door.map { [Crowd(at: $0, radius: 0.9)] } ?? [])
        return gift.kind == .flower ? DaySpots.find(in: land, near: Self.garden, clear: DaySpots.beds, apart: free)
            : DaySpots.find(in: land, near: door ?? Self.garden, clear: DaySpots.open, apart: free)
    }

    /// 花园里还种得下。
    func canPlant(_ planted: Int) -> Bool { planted < Self.mostFlowers && plot(for: DayGift(kind: .flower, shape: "", world: ""), besides: nil) != nil }

    // MARK: 摆出来

    private func size(of kind: DayGift.Kind) -> Float {
        switch kind {
        case .egg, .letter: return 0.5
        case .flower: return 0.62
        case .guest: return 0.72
        }
    }

    @discardableResult
    private func put(_ thing: GiftThing) -> GiftThing? {
        guard let i = slots.firstIndex(where: { $0 == nil }) else { return nil }
        slots[i] = thing
        onPlace(i, thing)
        return thing
    }

    /// 刚打开世界：以前的都已经在那儿了。还没记住住在哪的，现在找一处。
    func fill(from book: GiftBook) {
        let old = book.gallery(in: pack.id)
        for one in old.filter({ $0.kind == .flower }).prefix(Self.mostFlowers) + old.filter(\.isFriend).prefix(Self.mostFriends) {
            var gift = one
            guard let spot = gift.at?.vec2 ?? plot(for: gift, besides: nil) ?? content.porch[pack.id]?.vec2 else { continue }
            if gift.at == nil {
                gift.at = [spot.x, spot.y]
                book.keep(gift)
            }
            // 花先是她上次看到的大小，等一下当着她的面长
            let scale = gift.kind == .flower ? DayGift.sizes[min(gift.seen ?? 0, DayGift.sizes.count - 1)] : 1
            put(GiftThing(gift, size: gift.inside != nil ? Self.hatchling : size(of: gift.kind), at: stand(at: spot), scale: scale, isHatched: gift.inside != nil))
        }
        if let gift = book.waiting { put(GiftThing(gift, size: size(of: gift.kind), at: porch, scale: 1, isHatched: false)) }
    }

    /// 当着孩子的面来到门口：从小长到大。
    func arrive(_ gift: DayGift) -> GiftThing? {
        guard let thing = put(GiftThing(gift, size: size(of: gift.kind), at: porch, scale: 0, isHatched: false)) else { return nil }
        thing.grow(to: 1)
        thing.hop()
        return thing
    }

    /// 蛋里的小家伙从蛋的位置长出来，蛋同时缩掉。
    func hatch(_ egg: GiftThing) -> GiftThing {
        let baby = GiftThing(egg.gift, size: Self.hatchling, at: egg.at, scale: 0.05, isHatched: true)
        egg.leave()
        put(baby)
        baby.grow(to: 1)
        return baby
    }

    /// 跳到以后住的地方，记住在哪。太挤了找不到地方就留在原地。
    func settle(_ thing: GiftThing, in book: GiftBook) {
        let spot = plot(for: thing.gift, besides: thing) ?? SIMD2(thing.at.x, thing.at.z)
        thing.gift.at = [spot.x, spot.y]
        book.keep(thing.gift)
        thing.jump(to: stand(at: spot))
        if thing.gift.kind == .flower { thing.grow(to: DayGift.sizes[0]) }
        guard thing.gift.isFriend else { return }
        // 住不下的那位缩小告别，画还在
        for old in things.filter({ $0.gift.isFriend && $0.gift.opened != nil && !$0.isLeaving }).sorted(by: { $0.gift.made > $1.gift.made }).dropFirst(Self.mostFriends) { old.leave() }
    }

    // MARK: 每帧

    func update(_ dt: Float, isNight: Bool, isQuiet: Bool) {
        time += dt
        for (i, thing) in slots.enumerated() {
            guard let thing else { continue }
            thing.isAsleep = isNight && thing.gift.isFriend
            thing.update(dt, time: time, eye: life.driver.pose.eye)
            if thing.isGone {
                slots[i] = nil
                onLeave(i)
            }
        }
        // 平时自己玩：朋友偶尔跳一下，门口的蛋晃一晃
        if time > nextPlay, isQuiet {
            nextPlay = time + .random(in: 3...6)
            if let pick = things.filter({ !$0.isBusy && !$0.isAsleep && ($0.gift.isFriend || $0.gift.opened == nil) }).randomElement() {
                if pick.gift.opened == nil, pick.gift.kind == .egg { pick.shake(0.7) } else { pick.hop() }
            }
        }
        haloOn += ((waiting == nil ? 0 : 1) - haloOn) * min(1, dt * 2.5)
        if let gift = waiting { halo = gift.at }
    }

    var numbers: [Float] {
        slots.flatMap { $0?.numbers ?? Array(repeating: 0, count: 8) } + [halo.x, halo.y, halo.z, haloOn < 0.01 ? 0 : haloOn * (0.55 + 0.2 * sin(time * 2))]
    }
}

/// 惊喜存在哪：worlds/_days/gifts/<编号>/gift.json，画也在那个文件夹里（Kotlin 的 ArtStore 写），格式和 iPad 的 DayStore 一样。
@MainActor
final class GiftBook {
    /// 今天说过「我记得」了没有，上次说的是哪一件。
    private struct Log: Codable { var recalled: Int?, told: String? }

    private let works: URL?
    private(set) var gifts: [DayGift] = []
    private var log = Log()

    init(works: URL?) {
        self.works = works
        guard let shelf else { return }
        gifts = ((try? FileManager.default.contentsOfDirectory(atPath: shelf.path)) ?? []).compactMap { name in
            (try? Data(contentsOf: shelf.appendingPathComponent("\(name)/gift.json"))).flatMap { try? JSONDecoder().decode(DayGift.self, from: $0) }
        }.sorted { $0.made < $1.made }
        log = diary.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Log.self, from: $0) } ?? Log()
    }

    private var shelf: URL? { works?.appendingPathComponent("_days/gifts", isDirectory: true) }
    private var diary: URL? { works?.appendingPathComponent("_days/log.json") }

    /// 还没打开的那个，最多一个。
    var waiting: DayGift? { gifts.last { $0.opened == nil } }
    /// 画好的，新的在前。
    func gallery(in world: String) -> [DayGift] { gifts.filter { $0.world == world && $0.opened != nil }.reversed() }

    func keep(_ gift: DayGift) {
        if let i = gifts.firstIndex(where: { $0.id == gift.id }) { gifts[i] = gift } else { gifts.append(gift) }
        write(gift, to: shelf?.appendingPathComponent("\(gift.id)/gift.json"))
    }

    func hasRecalled(on day: Int) -> Bool { log.recalled == day }
    var told: String? { log.told }
    /// 今天说过了；picture 是说的哪一件，没有可说的就是 nil。
    func recalled(_ picture: String?, on day: Int) {
        log.recalled = day
        if let picture { log.told = picture }
        write(log, to: diary)
    }

    /// 家长清空了。
    func forget() { (gifts, log) = ([], Log()) }

    /// Kotlin 存的那张画：活过来没有、用得最多的颜色、哪天画的。
    struct Art: Decodable { var isAwake: Bool?, mainColor: String?, updated: Date? }
    func art(_ folder: String) -> Art? {
        works.flatMap { try? Data(contentsOf: $0.appendingPathComponent("\(folder)/art.json")) }.flatMap { try? JSONDecoder().decode(Art.self, from: $0) }
    }
    func color(of gift: DayGift) -> String? { art("_days/gifts/\(gift.id)")?.mainColor }

    private func write(_ value: some Encodable, to url: URL?) {
        guard let url else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url, options: .atomic)
    }
}

/// 什么时候来、说什么：门口来惊喜、花长大、小动物想起她做过的事。照着 iPad 的 Days。一次只做一件，她去做别的就马上让开。
@MainActor
final class Gifts {
    private enum News { case growth, memory, waiting, gift }

    private static let heroes = 2, settling: Float = 3, pointing: Float = 14, patience = 40
    private static let friend = "friend:"

    private let pack: WorldPack
    private let teacher: Teacher
    private let content: DayContent
    private unowned let life: Life
    private let show: (Play.Show) -> Void
    let stage: GiftStage
    private var store: GiftBook { teacher.gifts }
    private var book: LanguageBook { teacher.book }
    private var today: Int { book.today() }

    /// 自动试玩、截图时不来。
    var isOn = true
    private var isFilled = false
    private var memories: [DayMemory] = []
    private(set) var isBusy = false
    /// 小手还指几秒。
    private var pointed: Float = 0
    private var next: News?
    private var look: Float = 0, ready: Float = 0
    private var hasReminded = false, hasFlown = false, waited = 0
    private var held: Actor?
    private var card = false, isThinking = false
    /// 正在一步步做的：隔几秒做下一步。被打断时 onBreak 收尾。
    private var steps: [(after: Float, work: () -> Void)] = []
    private var clock: Float = 0
    private var onBreak: (() -> Void)?

    init(_ pack: WorldPack, teacher: Teacher, life: Life, content: DayContent, show: @escaping (Play.Show) -> Void) {
        (self.pack, self.teacher, self.life, self.content, self.show) = (pack, teacher, life, content, show)
        stage = life.gifts!
        stage.onPlace = { [weak self] in self?.placed($0, $1) }
        stage.onLeave = { show(Play.Show(kind: .untoy, ids: ["\($0)"])) }
    }

    var isPointing: Bool { pointed > 0 }
    /// 正演着，或者就要来了：别的玩法先等等。
    var isHolding: Bool { isBusy || isPointing || next != nil }

    // MARK: 每帧

    /// isFree：手上没事，可以来找她。mustStop：别的事上台了。isNight：大家都睡了。
    func update(_ dt: Float, isFree: Bool, mustStop: Bool, isWindingDown: Bool, isNight: Bool) {
        if isOn, !isFilled {
            isFilled = true
            stage.fill(from: store)
            memories = remember()
        }
        stage.update(dt, isNight: isNight, isQuiet: !isBusy)
        if isPointing {
            pointed -= dt
            if pointed <= 0 { stopPointing() }
        }
        if isBusy {
            if mustStop { interrupt() } else { run(dt) }
            held?.hold()
            return
        }
        guard isOn else { return }
        look -= dt
        if look <= 0 {
            look = 1
            next = isWindingDown ? nil : news()
        }
        ready = isFree && !isPointing && !mustStop ? ready + dt : 0
        guard ready >= Self.settling, let next else { return }
        ready = 0
        start(next)
    }

    private func run(_ dt: Float) {
        clock += dt
        while let step = steps.first, clock >= step.after {
            clock = 0
            steps.removeFirst()
            step.work()
            if !isBusy { return }
        }
        if steps.isEmpty { finish() }
    }

    private func then(_ after: Float, _ work: @escaping () -> Void = {}) { steps.append((after, work)) }

    private func begin(onBreak: (() -> Void)? = nil) {
        (isBusy, steps, clock, self.onBreak) = (true, [], 0, onBreak)
        life.handsOn = false
        hasFlown = false
    }

    /// 她去涂色、开门、换页面了：马上让开，该收尾的收好。
    func interrupt() {
        guard isBusy else { return }
        let last = onBreak
        onBreak = nil
        steps = []
        last?()
        finish(flies: false)
    }

    /// 做完了：她没自己动过镜头，就慢慢退回全景。
    private func finish(flies: Bool = true) {
        (isBusy, steps, onBreak, next, look) = (false, [], nil, nil, 0)
        held?.letGo()
        held = nil
        if isThinking { show(Play.Show(kind: .unthink)) }
        isThinking = false
        closeCard()
        if !isPointing { show(Play.Show(kind: .over)) }
        if hasFlown, flies, !life.handsOn { life.overview() }
        hasFlown = false
    }

    private func fly(to p: SIMD3<Float>) {
        guard !life.handsOn else { return }
        hasFlown = true
        life.watch(p)
    }

    // MARK: 接下来做什么

    private func news() -> News? {
        guard pack.heroIDs.filter(life.awake.contains).count >= min(Self.heroes, pack.heroIDs.count) else { return nil }
        if !growing.isEmpty { return .growth }
        if !store.hasRecalled(on: today), DayMemory.pick(from: memories, today: today, told: nil) != nil { return .memory }
        if store.waiting != nil { return hasReminded ? nil : .waiting }
        return DayGift.isDue(past: store.gifts, today: today, dayOf: LanguageBook.dayNumber) ? .gift : nil
    }

    private func start(_ news: News) {
        begin()
        switch news {
        case .growth: showGrowth()
        case .memory: recall()
        case .waiting: remind()
        case .gift: bring()
        }
    }

    // MARK: 说话

    private func say(_ line: Wish.Line, by name: String? = nil, symbols: [String]? = nil, heard: [String] = [], context: String = "day") {
        let said = teacher.say(line.en, name.map { line.told(by: $0) } ?? line.zh, word: line.key, again: false, waits: false)
        show(Play.Show(kind: symbols == nil ? .speak : .say, en: said.en, zh: said.zh, symbols: symbols ?? []))
        for key in Set(heard + [line.key]) { book.heard(key, in: context) }
    }

    private func sound(_ name: String) { show(Play.Show(kind: .chime, ids: [name])) }
    private func sparkle(_ thing: GiftThing) { if let i = stage.slot(of: thing) { show(Play.Show(kind: .sparkle, ids: ["gift:\(i)"])) } }

    /// 刚认识时说的，还是她点了它才说的（context）。两种情境都听过，才算听熟。
    private func greet(_ thing: GiftThing, isTap: Bool) {
        guard let shape = content.shape(thing.gift.form) else { return }
        let knows = Ladder.canHearSentence(with: [shape.word], frame: DayGift.hello, in: pack, book: book)
        say(DayGift.greeting(shape, knows: knows), by: shape.zh, symbols: isTap ? nil : ["hand.wave.fill"], heard: knows ? [DayGift.hello] : [], context: isTap ? "tap" : "day")
    }

    /// 念它的颜色和名字："A red flower!"
    private func name(_ gift: DayGift, isTap: Bool) {
        guard let shape = content.shape(gift.form) else { return }
        let color = store.color(of: gift), zh = Voice.describeChinese(name: shape.zh, color: color)
        say(Wish.Line(en: Voice.describe(word: shape.word, color: color), zh: zh, retold: zh, key: shape.word), symbols: isTap ? nil : ["star.fill"])
    }

    // MARK: 模型

    /// 画的是哪张纸：kind 是哪一种惊喜，word 是线稿，color 是蛋里的谁（只有孵出来了才写）。
    private func ticket(_ gift: DayGift, isHatched: Bool = false) -> Play.Ticket {
        Play.Ticket(id: gift.id, kind: gift.kind.rawValue, word: gift.shape, color: isHatched ? gift.inside : nil)
    }

    private func placed(_ slot: Int, _ thing: GiftThing) {
        show(Play.Show(kind: .toy, ids: ["\(slot)", "\(thing.size)"], ticket: ticket(thing.gift, isHatched: thing.isHatched)))
    }

    /// Kotlin 把第 slot 格的模型做好了。
    func isMade(_ slot: Int) { if stage.slots.indices.contains(slot) { stage.slots[slot]?.isReady = true } }

    // MARK: 花长大了

    private var growing: [(thing: GiftThing, stage: Int)] {
        stage.things.compactMap { thing in
            guard thing.gift.kind == .flower, thing.isReady, let day = thing.gift.opened else { return nil }
            let stage = DayGift.stage(planted: LanguageBook.dayNumber(day), today: today)
            return stage > thing.gift.seen ?? 0 ? (thing, stage) : nil
        }
    }

    private func showGrowth() {
        let all = growing
        guard let first = all.first else { return }
        fly(to: first.thing.center)
        for (k, one) in all.enumerated() {
            then(k == 0 ? 1.5 : 0.3) { [weak self] in
                guard let self else { return }
                one.thing.grow(to: DayGift.sizes[one.stage])
                one.thing.gift.seen = one.stage
                self.store.keep(one.thing.gift)
                self.sparkle(one.thing)
                self.sound("grow")
            }
        }
        then(0) { [weak self] in self?.say(DayGift.grows, symbols: ["leaf.fill", "sparkles"]) }
        then(4)
    }

    // MARK: 小动物记得她

    /// 从存档里找她为它们做过的事。
    private func remember() -> [DayMemory] {
        func tint(_ hex: String?) -> (en: String, zh: String)? {
            guard let hex, let en = Voice.english(hex), let color = PaintColor.find(hex) else { return nil }
            return (en, color.spokenName)
        }
        let gave = teacher.wishes.all(in: pack.id).compactMap { wish -> DayMemory? in
            guard let day = wish.granted, wish.kind == .food || wish.kind == .surprise else { return nil }
            let deed: DayMemory.Deed = wish.word.map { .food(word: $0, zh: Food.find($0)?.zh ?? $0) } ?? .surprise
            return DayMemory(who: wish.who, deed: deed, color: tint(store.art("_wishes/\(pack.id)/\(wish.id)")?.mainColor), day: LanguageBook.dayNumber(day), picture: wish.id)
        }
        let painted = pack.elements.compactMap { element -> DayMemory? in
            guard element.kind == .actor, let art = store.art("\(pack.id)/\(element.id)"), art.isAwake == true, let day = art.updated else { return nil }
            return DayMemory(who: element.id, deed: .painted, color: tint(art.mainColor), day: LanguageBook.dayNumber(day), picture: element.id)
        }
        return (gave + painted).filter { life.actor($0.who) != nil }
    }

    /// 在别的世界里涂过、这里没有、又几天没听到的东西，搁得最久的一样。
    private func faraway(told by: String) -> DayMemory? {
        let here = Set(pack.coreWords)
        let far = teacher.all().filter { $0.id != pack.id && teacher.progress.isUnlocked($0.id) }.flatMap { other in
            other.elements.compactMap { element -> DayMemory? in
                guard let word = element.word, !element.isMany, !here.contains(word), book.rested(word) >= Wish.restDays,
                      let art = store.art("\(other.id)/\(element.id)"), art.isAwake == true, let day = art.updated else { return nil }
                return DayMemory(who: by, deed: .faraway(word: word, zh: element.chinese), color: nil, day: LanguageBook.dayNumber(day), picture: element.id, world: other.id)
            }
        }
        return far.max { book.rested($0.words[0]) < book.rested($1.words[0]) }
    }

    /// 那张画在哪：kind 是 food、surprise（愿望，word 是吃的）或 paint（世界里的东西），color 是哪个世界。
    private func ticket(_ memory: DayMemory) -> Play.Ticket {
        switch memory.deed {
        case .food(let word, _): return Play.Ticket(id: memory.picture, kind: "food", word: word, color: pack.id)
        case .surprise: return Play.Ticket(id: memory.picture, kind: "surprise", word: nil, color: pack.id)
        case .painted, .faraway: return Play.Ticket(id: memory.picture, kind: "paint", word: nil, color: memory.world ?? pack.id)
        }
    }

    /// 走过来看着她，头上冒出她画的那张画：「你昨天给我画了蓝苹果！」
    private func recall() {
        let own = DayMemory.pick(from: memories.filter { life.actor($0.who)?.canPlay() == true }, today: today, told: store.told)
        // 隔一天说一次别的世界里的
        let far = today % 2 == 0 ? own.flatMap { faraway(told: $0.who) } : nil
        guard let memory = far ?? own, let actor = life.actor(memory.who) else {
            waited += 1
            if waited * Int(Self.settling) > Self.patience { store.recalled(nil, on: today) }
            return
        }
        store.recalled(memory.picture, on: today)
        actor.halt()
        held = actor
        hasFlown = true
        life.lookAtWisher(actor)
        actor.cheer(lookingAt: life.driver.destination.eye)
        let zh = pack.element(memory.who)?.chinese ?? ""
        then(1.4) { [weak self] in
            guard let self else { return }
            self.isThinking = true
            self.show(Play.Show(kind: .call, ids: [memory.who]))
            self.show(Play.Show(kind: .think, ids: [memory.who], ticket: self.ticket(memory)))
            let knows = Ladder.canHearSentence(with: memory.words, frame: memory.frame, in: self.pack, book: self.book)
            self.say(memory.line(today: self.today, knows: knows), by: zh, symbols: ["heart.fill"], heard: memory.words)
        }
        then(3.6) { actor.cheer() }
        then(1.6) { [weak self] in
            self?.isThinking = false
            self?.show(Play.Show(kind: .unthink))
        }
        then(0.4)
    }

    // MARK: 门口有东西

    private func bring() {
        memories = remember()
        let planted = store.gallery(in: pack.id).filter { $0.kind == .flower }.count
        guard let gift = DayGift.next(past: store.gifts, in: content, world: pack.id, canPlant: stage.canPlant(planted), canWrite: !memories.isEmpty) else { return }
        store.keep(gift)
        hasReminded = true
        guard let thing = stage.arrive(gift) else { return }
        sound("arrive")
        point(at: thing)
    }

    /// 上次没打开的还在门口等着。从别的世界跟过来的，这边还没有它。
    private func remind() {
        hasReminded = true
        guard let thing = stage.waiting ?? store.waiting.flatMap({ stage.arrive($0) }) else { return }
        point(at: thing)
    }

    private func point(at thing: GiftThing) {
        // 还没说就被打断了，等她忙完再说一次；她已经点开它就不用说了
        onBreak = { [weak self] in self?.hasReminded = false }
        fly(to: thing.at + SIMD3<Float>(0, thing.size * 0.5, 0))
        then(1.2) { [weak self] in
            guard let self, let slot = self.stage.slot(of: thing) else { return }
            self.onBreak = nil
            thing.hop(times: 2)
            self.say(DayGift.arrives, symbols: ["gift.fill", "hand.tap.fill"])
            self.pointed = Self.pointing
            self.show(Play.Show(kind: .finger, ids: ["gift:\(slot)"]))
        }
        then(3.2)
    }

    private func stopPointing() {
        pointed = 0
        show(Play.Show(kind: .over))
    }

    // MARK: 点到了

    /// 她点了第 slot 格的那件。canPlay 是台上没有别的事。返回 true 就是这里办了。
    func tapped(_ slot: Int, canPlay: Bool) -> Bool {
        guard isOn, canPlay, stage.slots.indices.contains(slot), let thing = stage.slots[slot], !thing.isLeaving else { return false }
        if thing.gift.opened == nil {
            hasReminded = true
            if isPointing { stopPointing() }
            onBreak = nil
            interrupt()
            show(Play.Show(kind: .paint, ids: [thing.gift.id], ticket: ticket(thing.gift)))
            if let shape = content.shape(thing.gift.shape) { say(DayGift.answer(shape), context: "paint") }
        } else if thing.isAsleep {
            thing.shake(0.5)      // 翻个身，接着睡
        } else {
            thing.hop(times: thing.gift.isFriend ? 2 : 1)
            if !isBusy { if thing.gift.isFriend { greet(thing, isTap: true) } else { name(thing.gift, isTap: true) } }
        }
        return true
    }

    // MARK: 画好了，打开

    /// 画已经存好、贴上了。先记下来再演，中间去做别的也不会丢。
    func painted(_ id: String) {
        guard let thing = stage.thing(id), thing.gift.opened == nil else { return }
        interrupt()
        thing.gift.opened = Date()
        thing.gift.world = pack.id
        thing.gift.seen = thing.gift.kind == .flower ? 0 : nil
        store.keep(thing.gift)
        begin()
        fly(to: thing.center)
        switch thing.gift.kind {
        case .egg:
            var baby: GiftThing?
            onBreak = { [weak self] in
                guard let self else { return }
                self.stage.settle(baby ?? self.stage.hatch(thing), in: self.store)
            }
            then(1.2) { [weak self] in
                thing.shake(1.7)
                self?.sound("crack")
            }
            then(1.7) { [weak self] in
                guard let self else { return }
                self.sparkle(thing)
                self.sound("fanfare")
                let new = self.stage.hatch(thing)
                baby = new
                self.welcome(new)
            }
        case .guest:
            onBreak = { [weak self] in self.map { $0.stage.settle(thing, in: $0.store) } }
            then(1.2) { [weak self] in
                self?.sparkle(thing)
                self?.sound("fanfare")
                self?.welcome(thing)
            }
        case .flower:
            onBreak = { [weak self] in self.map { $0.stage.settle(thing, in: $0.store) } }
            then(1.2) { [weak self] in
                thing.hop()
                self?.sparkle(thing)
                self?.name(thing.gift, isTap: false)
            }
            then(2.2) { [weak self] in
                guard let self else { return }
                self.onBreak = nil
                self.stage.settle(thing, in: self.store)
                self.fly(to: thing.at + SIMD3<Float>(0, 0.25, 0))
            }
            then(1.6) { [weak self] in
                self?.sparkle(thing)
                self?.say(DayGift.planted, symbols: ["leaf.fill", "star.fill"])
            }
            then(3.6)
        case .letter:
            onBreak = { thing.leave() }
            then(1.2) { [weak self] in
                thing.hop()
                self?.sparkle(thing)
                self?.sound("letter")
            }
            then(0.7) { [weak self] in
                guard let self else { return }
                self.onBreak = nil
                thing.leave()
                // 给它画过的东西优先，再是它自己那张画
                let gave = self.memories.filter { $0.deed != .painted }
                guard let memory = (gave.isEmpty ? self.memories : gave).randomElement() else { return }
                self.card = true
                self.show(Play.Show(kind: .card, ids: [memory.who], ticket: self.ticket(memory)))
                let zh = self.pack.element(memory.who)?.chinese ?? ""
                self.then(0.6) { [weak self] in
                    self?.show(Play.Show(kind: .call, ids: [memory.who]))
                    self?.say(DayGift.thanks, by: zh, symbols: ["heart.fill"])
                }
                self.then(8)
            }
        }
    }

    /// 新朋友打个招呼，跳去自己住的地方。
    private func welcome(_ friend: GiftThing) {
        then(0.8) { [weak self] in
            friend.hop(times: 2)
            self?.greet(friend, isTap: false)
        }
        then(3) { [weak self] in
            guard let self else { return }
            self.onBreak = nil
            self.stage.settle(friend, in: self.store)
        }
        then(0.9)
    }

    /// 她点了一下，把信收起来。
    func closeCard() {
        guard card else { return }
        card = false
        show(Play.Show(kind: .uncard))
        if isBusy { (steps, clock) = ([(0.3, {})], 0) }
    }

    /// 家长先看一遍：马上再来一个，不等明天。
    func rehearse() {
        isOn = true
        guard store.waiting == nil, !isBusy else {
            hasReminded = false
            return
        }
        begin()
        then(0.8) { [weak self] in self?.bring() }
    }

    /// 可能说到的每一句，打包时带上录音。中文转述里带颜色的太多，那几句让系统读。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, zh: Set<String>) {
        guard let content = DayContent.bundled else { return ([], []) }
        var en: Set<String> = [DayGift.arrives.en, DayGift.grows.en, DayGift.planted.en, DayGift.thanks.en]
        var zh: Set<String> = [DayGift.arrives.zh, DayGift.grows.zh, DayGift.planted.zh]
        let animals = pack.elements.filter { $0.kind == .actor }, colors = ColorBox.all.flatMap(\.colors).filter { $0.en != nil }
        for one in animals { zh.insert(DayGift.thanks.told(by: one.chinese)) }
        for shape in [content.egg, content.letter] + content.flowers + content.friends {
            en.insert(DayGift.answer(shape).en)
            zh.insert(DayGift.answer(shape).zh)
        }
        for shape in content.hatchlings + content.friends {
            for knows in [false, true] { en.insert(DayGift.greeting(shape, knows: knows).en) }
            zh.insert(DayGift.greeting(shape, knows: true).told(by: shape.zh))
        }
        for shape in content.flowers {
            for hex in [nil] + colors.map({ Optional($0.hex) }) {
                en.insert(Voice.describe(word: shape.word, color: hex))
                zh.insert(Voice.describeChinese(name: shape.zh, color: hex))
            }
        }
        let tints: [(en: String, zh: String)?] = [nil] + colors.map { Optional((en: $0.en ?? "", zh: $0.spokenName)) }
        for tint in tints {
            var deeds = Food.all.map { DayMemory.Deed.food(word: $0.word, zh: $0.zh) } + [.surprise]
            if tint != nil { deeds.append(.painted) }
            for deed in deeds { for knows in [false, true] { en.insert(DayMemory(who: "", deed: deed, color: tint, day: 0, picture: "").line(today: 1, knows: knows).en) } }
        }
        for one in pack.elements where !one.isMany {
            guard let word = one.word else { continue }
            for knows in [false, true] { en.insert(DayMemory(who: "", deed: .faraway(word: word, zh: one.chinese), color: nil, day: 0, picture: "").line(today: 1, knows: knows).en) }
        }
        return (en, zh)
    }
}
