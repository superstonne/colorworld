import SwiftUI
import RealityKit

/// 让孩子天天想来的三件事：每天一个小惊喜、小动物记得她做过的、白天黑夜跟着真实时间。
/// 这里管什么时候来、说什么；3D 里的样子在 DayScene、DayThing，天色在 DayLight，睡觉在 DayBedtime，规则在 DayGift、DayMemory。
/// 一次只做一件，做的时候别的玩法先等等。几天没来也没关系：东西都还在，不提这件事。
@MainActor
final class Days: ObservableObject {
    /// 小动物想起来的那张画，冒在它头上。
    struct Thought: Identifiable, Equatable {
        let id = UUID()
        let who: String
        let picture: UIImage
        static func == (a: Thought, b: Thought) -> Bool { a.id == b.id }
    }

    /// 信里的画。
    struct Card: Identifiable {
        let id = UUID()
        let who: String
        let picture: UIImage
    }

    private enum News { case growth, memory, waiting, gift }

    /// 涂好几个主角以后才开始，刚来时先涂色。进了世界先看一眼，过几秒再开始。
    private static let heroes = 2, settling = 3.0
    /// 小手指几秒；没有小动物腾得出空，等几秒就算了。
    private static let pointing = 14.0, patience = 40

    @Published private(set) var thought: Thought?
    @Published private(set) var card: Card?
    /// 小手正指着门口的惊喜。
    @Published private(set) var isPointing = false
    /// 正在做一件：镜头、说话都归它。
    private(set) var isBusy = false { didSet { if isBusy != oldValue { model.objectWillChange.send() } } }

    let content = DayContent.bundled
    let light: DayLight
    let store: DayStore
    private unowned let model: AppModel
    private(set) var scene: DayScene?
    private var bedtime: DayBedtime?
    private var flow: Task<Void, Never>?
    private var moment: Task<Void, Never>?
    private var pointer: Task<Void, Never>?
    /// 正在说话的那只，别走开。
    private weak var held: Actor?
    private var next: News?
    private var memories: [DayMemory] = []
    private var hasReminded = false
    /// 镜头是我们飞过去的，完了要退回来。
    private var hasFlown = false
    private var waited = 0

    /// 演示和截图时默认不来惊喜，只有 -demo day… 那几个画面才来。
    private var isOn: Bool { !Demo.isOn || Demo.screen?.hasPrefix("day") == true }
    private var today: Int { model.book.today() }

    init(model: AppModel) {
        self.model = model
        light = DayLight(content: content)
        store = DayStore(works: model.store)
    }

    /// 有惊喜等着来：别的玩法先不开始（Turns.swift）。
    var isNext: Bool { next != nil }
    var isWindingDown: Bool { bedtime?.isOn ?? false }

    // MARK: 进出世界

    /// 世界加载好了，幕布还盖着。
    func enter(_ world: World3D) {
        leave()
        light.settle()
        guard let content else { return }
        let scene = DayScene(world: world, content: content, store: store)
        self.scene = scene
        let bed = DayBedtime(world: world, grace: content.bedtime.grace)
        bed.onSleepy = { [weak self] who in self?.say(DayGift.sleepy, as: who, symbols: ["moon.fill"]) }
        bed.onNight = { [weak self] in
            self?.say(DayGift.night, symbols: ["moon.stars.fill"])
            self?.scene?.isNight = true
        }
        bedtime = bed
        world.onFrame = { [weak self, weak world] dt in
            guard let self, let world, self.model.world === world else { return }
            self.frame(dt)
        }
        guard isOn else { return }
        scene.fill()
        for thing in scene.things where thing.gift.isFriend && thing.gift.opened != nil { introduce(thing) }
        memories = remember(in: world)
        next = news(in: world)
        flow = Task { [weak self] in await self?.live(in: world) }
    }

    /// 去别的世界了，或者家长清空了。
    func leave() {
        flow?.cancel()
        moment?.cancel()
        pointer?.cancel()
        held = nil
        next = nil
        scene = nil
        bedtime = nil
        hasReminded = false
        hasFlown = false
        waited = 0
        thought = nil
        card = nil
        isPointing = false
        isBusy = false
    }

    func forget() {
        leave()
        store.forget()
    }

    private func frame(_ dt: Float) {
        light.update(dt: Double(dt))
        held?.hold()
        bedtime?.update(dt: dt, isDue: light.isBedtime, isFree: model.may(.sleep), now: light.preview == .night)
        if !light.isBedtime { scene?.isNight = false }
        scene?.update(dt: dt, night: light.night, created: Float(model.created))
    }

    // MARK: 接下来做什么

    private func live(in world: World3D) async {
        var ready = 0.0
        while !Task.isCancelled, model.world === world {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, model.world === world else { return }
            next = news(in: world)
            // 手上没事、画面安静了几秒才开始，不打断她
            ready = model.may(.day) ? ready + 1 : 0
            guard ready >= Self.settling, let next else { continue }
            ready = 0
            isBusy = true
            switch next {
            case .growth: await showGrowth(in: world)
            case .memory: await recall(in: world)
            case .waiting: await remind(in: world)
            case .gift: await bringGift(in: world)
            }
            guard !Task.isCancelled else { return }
            finish(in: world)
        }
    }

    private func news(in world: World3D) -> News? {
        guard !isWindingDown, world.pack.heroIDs.filter(model.awakeIDs.contains).count >= min(Self.heroes, world.pack.heroIDs.count) else { return nil }
        if !growing.isEmpty { return .growth }
        if !store.hasRecalled(on: today), DayMemory.pick(from: memories, today: today, told: nil) != nil { return .memory }
        if store.waiting != nil { return hasReminded ? nil : .waiting }
        return content != nil && DayGift.isDue(past: store.gifts, today: today, dayOf: LanguageBook.dayNumber) ? .gift : nil
    }

    /// 等几秒。她去做别的了（进画板、开门答题、回宇宙）就马上返回 false，后面的不做了。
    private func wait(_ seconds: Double, in world: World3D) async -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while isStillOurs(world) {
            let left = end.timeIntervalSinceNow
            guard left > 0 else { return true }
            try? await Task.sleep(nanoseconds: UInt64(min(left, 0.1) * 1_000_000_000))
        }
        return false
    }

    private func isStillOurs(_ world: World3D) -> Bool { !Task.isCancelled && model.world === world && !model.mustStop(.day) }

    private func look(at p: SIMD3<Float>, in world: World3D) {
        guard !world.isHeld else { return }
        hasFlown = true
        world.relay.hands = false
        world.frame(p, p, duration: 1.1, room: 0)
    }

    /// 做完了：她没自己动过镜头，就慢慢退回全景。
    private func finish(in world: World3D) {
        withAnimation(Ease.fade) { thought = nil }
        held?.letGo()
        held = nil
        isBusy = false
        if hasFlown, !model.mustStop(.day), !world.relay.hands, !world.isHeld { world.overview(around: nil, duration: 1.4) }
        hasFlown = false
    }

    // MARK: 说话

    /// 说一句。who 是 nil 就是主播说。heard：句子里还有哪些词算听过一遍。
    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil, heard: [String] = [], context: String = "day") {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap(name(of:)).map { line.told(by: $0) }, waits: false, as: who.map { .role($0) } ?? .host)
        for key in Set(heard + [line.key]) { model.book.heard(key, in: context) }
    }

    private static let friend = "friend:"
    private func voice(of gift: DayGift) -> String { Self.friend + gift.id }

    /// 主播转述时怎么叫它。
    private func name(of who: String) -> String? {
        guard who.hasPrefix(Self.friend) else { return model.pack?.element(who)?.chinese }
        return scene?.thing(String(who.dropFirst(Self.friend.count))).flatMap { content?.shape($0.gift.form)?.zh }
    }

    private func introduce(_ thing: DayThing) {
        guard let picture = store.picture(of: thing.gift) else { return }
        model.join(voice(of: thing.gift), picture: picture, look: model.voice.cast.visitor(thing.gift.form), body: thing.bob)
    }

    /// context：刚认识时说的，还是她点了它才说的。两种情境都听过，才算听熟。
    private func greet(_ thing: DayThing, context: String = "day") {
        guard let shape = content?.shape(thing.gift.form), let pack = model.pack else { return }
        let knows = Ladder.canHearSentence(with: [shape.word], frame: DayGift.hello, in: pack, book: model.book)
        say(DayGift.greeting(shape, knows: knows), as: voice(of: thing.gift), symbols: ["hand.wave.fill"], heard: knows ? [DayGift.hello] : [], context: context)
    }

    /// 念它的颜色和名字："A red flower!"
    private func name(_ gift: DayGift) {
        guard let shape = content?.shape(gift.form) else { return }
        let color = store.color(of: gift)
        let zh = Voice.describeChinese(name: shape.zh, color: color)
        say(Wish.Line(en: Voice.describe(word: shape.word, color: color), zh: zh, retold: zh, key: shape.word), picture: store.picture(of: gift))
    }

    // MARK: 花长大了

    private var growing: [(thing: DayThing, stage: Int)] {
        (scene?.things ?? []).compactMap { thing in
            guard thing.gift.kind == .flower, let day = thing.gift.opened else { return nil }
            let stage = DayGift.stage(planted: LanguageBook.dayNumber(day), today: today)
            return stage > thing.gift.seen ?? 0 ? (thing, stage) : nil
        }
    }

    private func showGrowth(in world: World3D) async {
        guard let first = growing.first else { return }
        look(at: first.thing.center, in: world)
        guard await wait(1.5, in: world) else { return }
        // 一起长，一朵接一朵
        for (k, one) in growing.enumerated() {
            if k > 0 { guard await wait(0.3, in: world) else { return } }
            one.thing.grow(to: DayGift.sizes[one.stage])
            one.thing.gift.seen = one.stage
            store.keep(one.thing.gift)
            world.sparkle(at: one.thing.center, size: 0.5, colors: [])
            model.sound.tone(660 * pow(1.12, Double(k)), 0.3, volume: 0.12)
        }
        say(DayGift.grows, symbols: ["leaf.fill", "sparkles"], picture: store.picture(of: first.thing.gift))
        _ = await wait(4, in: world)
    }

    // MARK: 小动物记得她

    /// 从存档里找她为它们做过的事。
    private func remember(in world: World3D) -> [DayMemory] {
        let id = world.pack.id
        func tint(_ hex: String?) -> (en: String, zh: String)? {
            guard let hex, let en = Voice.english(hex), let color = PaintColor.find(hex) else { return nil }
            return (en, color.spokenName)
        }
        let gave = model.wishes.all(in: id).compactMap { wish -> DayMemory? in
            guard let day = wish.granted, wish.kind == .food || wish.kind == .surprise else { return nil }
            let deed: DayMemory.Deed = wish.word.map { .food(word: $0, zh: Food.find($0)?.zh ?? $0) } ?? .surprise
            return DayMemory(who: wish.who, deed: deed, color: tint(model.wishes.color(of: wish)), day: LanguageBook.dayNumber(day), picture: wish.id)
        }
        let painted = world.pack.elements.compactMap { element -> DayMemory? in
            guard element.kind == .actor, let art = model.store.art(world: id, element: element.id), art.isAwake else { return nil }
            return DayMemory(who: element.id, deed: .painted, color: tint(art.mainColor), day: LanguageBook.dayNumber(art.updated), picture: element.id)
        }
        return (gave + painted).filter { world.actors[$0.who] != nil }
    }

    /// 在别的世界里涂过、这里没有、又几天没听到的东西，搁得最久的一样。
    private func faraway(from world: World3D, told by: String) -> DayMemory? {
        let here = Set(world.pack.coreWords)
        let far = model.packs.filter { $0.id != world.pack.id && model.progress.isUnlocked($0.id) }.flatMap { pack in
            pack.elements.compactMap { element -> DayMemory? in
                guard let word = element.word, !element.isMany, !here.contains(word), model.book.rested(word) >= Wish.restDays,
                      let art = model.store.art(world: pack.id, element: element.id), art.isAwake else { return nil }
                return DayMemory(who: by, deed: .faraway(word: word, zh: element.chinese), color: nil,
                                 day: LanguageBook.dayNumber(art.updated), picture: element.id, world: pack.id)
            }
        }
        return far.max { model.book.rested($0.words[0]) < model.book.rested($1.words[0]) }
    }

    private func picture(of memory: DayMemory, in world: World3D) -> UIImage? {
        if let far = memory.world { return model.store.texture(world: far, element: memory.picture).map { UIImage(cgImage: $0) } }
        if memory.deed == .painted { return model.store.texture(world: world.pack.id, element: memory.picture).map { UIImage(cgImage: $0) } }
        return model.wishes.all(in: world.pack.id).first { $0.id == memory.picture }.flatMap { model.wishes.picture(of: $0) }
    }

    /// 走过来看着她，头上冒出她画的那张画：「你昨天给我画了蓝苹果！」
    private func recall(in world: World3D) async {
        let here = memories.filter { world.actors[$0.who]?.canPlay() == true }
        let own = DayMemory.pick(from: here, today: today, told: store.told)
        // 隔一天说一次别的世界里的
        let far = today % 2 == 0 ? own.flatMap { faraway(from: world, told: $0.who) } : nil
        guard let memory = far ?? own, let actor = world.actors[memory.who],
              let picture = picture(of: memory, in: world) else {
            waited += 1
            if waited * Int(Self.settling) > Self.patience { store.recalled(nil, on: today) }
            return
        }
        store.recalled(memory.picture, on: today)
        actor.halt()
        held = actor
        hasFlown = true
        world.relay.hands = false
        world.lookAtWisher(memory.who)
        actor.cheer(lookingAt: world.destination.eye)
        guard await wait(1.4, in: world) else { return }
        withAnimation(Ease.pop) { thought = Thought(who: memory.who, picture: picture) }
        model.sound.play(memory.who, volume: 0.5)
        let knows = Ladder.canHearSentence(with: memory.words, frame: memory.frame, in: world.pack, book: model.book)
        say(memory.line(today: today, knows: knows), as: memory.who, symbols: ["heart.fill"], picture: picture, heard: memory.words)
        guard await wait(3.6, in: world) else { return }
        actor.cheer()
        guard await wait(1.6, in: world) else { return }
        withAnimation(Ease.fade) { thought = nil }
        _ = await wait(0.4, in: world)
    }

    // MARK: 门口有东西

    private func bringGift(in world: World3D) async {
        memories = remember(in: world)
        guard let content, let scene,
              let gift = DayGift.next(past: store.gifts, in: content, world: world.pack.id, canPlant: scene.canPlant, canWrite: !memories.isEmpty) else { return }
        store.keep(gift)
        hasReminded = true
        guard let thing = scene.arrive(gift) else { return }
        model.sound.tone(784, 0.4, volume: 0.14, slide: 1046)
        await show(thing, in: world)
    }

    /// 上次没打开的还在门口等着：说一句，不飞镜头。
    private func remind(in world: World3D) async {
        hasReminded = true
        // 从别的世界跟过来的，这边还没有它
        if scene?.waiting == nil, let gift = store.waiting { _ = scene?.arrive(gift) }
        guard let thing = scene?.waiting else { return }
        await show(thing, in: world)
    }

    private func show(_ thing: DayThing, in world: World3D) async {
        look(at: thing.at + SIMD3<Float>(0, thing.size * 0.5, 0), in: world)
        guard await wait(1.2, in: world) else {
            // 还没说就被打断了，等她忙完再说一次；她已经点开它就不用说了
            if model.board?.gift == nil { hasReminded = false }
            return
        }
        thing.hop(times: 2)
        say(DayGift.arrives, symbols: ["gift.fill", "hand.tap.fill"])
        point()
        _ = await wait(3.2, in: world)
    }

    private func point() {
        pointer?.cancel()
        withAnimation(Ease.fade) { isPointing = true }
        pointer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.pointing * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.stopPointing()
        }
    }

    private func stopPointing() {
        pointer?.cancel()
        guard isPointing else { return }
        withAnimation(Ease.fade) { isPointing = false }
        model.objectWillChange.send()
    }

    // MARK: 点到了

    /// 她点的是不是我们的东西；是的话这里就办了。
    func tapped(at point: CGPoint?, over entity: Entity? = nil) -> Bool {
        guard isOn, let point, let scene, let world = model.world, model.board == nil, model.quest == nil, model.passage == nil, !model.awakening, !model.isDelivering else { return false }
        let actor = entity.flatMap { world.element(for: $0) }.flatMap { world.actors[$0.id] }
        guard let thing = scene.touched(at: point, over: actor) else { return false }
        model.worldTouched()
        model.sound.tone(880, 0.1, volume: 0.1)
        if thing.gift.opened == nil {
            stopPointing()
            model.paint(thing.gift)
            if let shape = content?.shape(thing.gift.shape) { say(DayGift.answer(shape), picture: nil, context: "paint") }
        } else if thing.isAsleep {
            thing.shake(0.5)      // 翻个身，接着睡
        } else {
            thing.hop(times: thing.gift.isFriend ? 2 : 1)
            if !isBusy { if thing.gift.isFriend { greet(thing, context: "tap") } else { name(thing.gift) } }
        }
        return true
    }

    // MARK: 画和打开

    func paper(for gift: DayGift) -> PaperEngine? {
        content?.shape(gift.shape).flatMap(DayDress.sheet).map { store.open(gift, sheet: $0) }
    }

    /// 屏幕上在哪，画板从那里长出来。
    func place(of gift: DayGift) -> CGPoint? { scene?.thing(gift.id).flatMap { scene?.circle(of: $0)?.center } }

    /// 没画完就回来了：先穿上画了一半的。
    func paused(_ gift: DayGift, engine: PaperEngine) {
        guard let thing = scene?.thing(gift.id), !engine.isBlank else { return }
        scene?.wear(thing, engine)
    }

    /// 画好了，打开。先存好再演，中间去做别的也不会丢。
    func painted(_ gift: DayGift, engine: PaperEngine) {
        guard let world = model.world, let scene, let thing = scene.thing(gift.id) else { return }
        moment?.cancel()
        isBusy = true
        next = nil
        scene.wear(thing, engine)
        var done = gift
        done.opened = Date()
        done.world = world.pack.id
        done.seen = gift.kind == .flower ? 0 : nil
        // 蛋里的小家伙也先做好，它的样子存成这份惊喜的画
        let inside = gift.inside.flatMap { content?.shape($0) }.flatMap { DayDress.hatched($0, from: engine) }
        store.save(done, engine: engine, done: true, picture: inside?.picture)
        thing.gift = done
        store.keep(done)
        moment = Task { [weak self] in
            await self?.open(thing, engine: engine, inside: inside, scene: scene, in: world)
            guard !Task.isCancelled else { return }
            self?.finish(in: world)
        }
    }

    private func open(_ thing: DayThing, engine: PaperEngine, inside: (engine: PaperEngine, picture: CGImage)?, scene: DayScene, in world: World3D) async {
        let colors = engine.textureImage(scale: 1).map(WashInk.colors) ?? []
        look(at: thing.center, in: world)
        var isHere = await wait(1.2, in: world)
        switch thing.gift.kind {
        case .egg:
            thing.shake(1.7)
            model.sound.tone(420, 0.12, volume: 0.12)
            if isHere { isHere = await wait(1.7, in: world) }
            guard let inside, let toy = Toy.make(inside.engine, size: 0.52, wearing: inside.picture, isLush: world.lush != nil) else { return scene.settle(thing) }
            world.sparkle(at: thing.center, size: 0.9, colors: colors)
            model.sound.fanfare()
            await welcome(scene.hatch(thing, toy), isHere: isHere, scene: scene, in: world)
        case .guest:
            world.sparkle(at: thing.center, size: 0.9, colors: colors)
            model.sound.fanfare()
            await welcome(thing, isHere: isHere, scene: scene, in: world)
        case .flower:
            thing.hop()
            world.sparkle(at: thing.center, size: 0.6, colors: colors)
            name(thing.gift)
            if isHere { isHere = await wait(2.2, in: world) }
            scene.settle(thing)
            guard isHere else { return }
            look(at: thing.at + SIMD3<Float>(0, 0.25, 0), in: world)
            guard await wait(1.6, in: world) else { return }
            world.sparkle(at: thing.at + SIMD3<Float>(0, 0.15, 0), size: 0.5, colors: colors)
            say(DayGift.planted, symbols: ["leaf.fill", "sunrise.fill"])
            _ = await wait(3.6, in: world)
        case .letter:
            thing.hop()
            world.sparkle(at: thing.center, size: 0.7, colors: colors)
            model.sound.tone(660, 0.3, volume: 0.12, slide: 990)
            if isHere { isHere = await wait(0.7, in: world) }
            thing.leave()
            // 给它画过的东西优先，再是它自己那张画
            let gave = memories.filter { $0.deed != .painted }
            guard isHere, let memory = (gave.isEmpty ? memories : gave).randomElement(), let picture = picture(of: memory, in: world) else { return }
            withAnimation(Ease.page) { card = Card(who: memory.who, picture: picture) }
            guard await wait(0.6, in: world) else { return closeCard() }
            say(DayGift.thanks, as: memory.who, symbols: ["heart.fill"])
            for _ in 0..<16 where card != nil { guard await wait(0.5, in: world) else { break } }
            closeCard()
        }
    }

    /// 新朋友打个招呼，跳去自己住的地方。
    private func welcome(_ friend: DayThing, isHere: Bool, scene: DayScene, in world: World3D) async {
        introduce(friend)
        var isHere = isHere
        if isHere { isHere = await wait(0.8, in: world) }
        if isHere {
            friend.hop(times: 2)
            greet(friend)
            isHere = await wait(3, in: world)
        }
        scene.settle(friend)
        guard isHere else { return }
        _ = await wait(0.9, in: world)
    }

    func closeCard() {
        guard card != nil else { return }
        withAnimation(Ease.page) { card = nil }
    }

    // MARK: 家长先看一遍

    /// 马上再来一个，不等明天。
    func rehearseGift() {
        model.showParent = false
        guard let world = model.world, store.waiting == nil, !isBusy, isOn else {
            hasReminded = false
            return
        }
        isBusy = true
        moment = Task { [weak self] in
            guard let self else { return }
            // 等家长中心收起来
            if await self.wait(0.8, in: world) { await self.bringGift(in: world) }
            guard !Task.isCancelled else { return }
            self.finish(in: world)
        }
    }

    /// 演示画面用：换一种惊喜，或者马上画好。
    func demo(_ kind: DayGift.Kind) {
        guard let world = model.world, let scene, let content else { return }
        var gift = DayGift.next(past: [], in: content, world: world.pack.id, canPlant: true, canWrite: true)
        if kind != .egg {
            let shape = kind == .guest ? content.friends[0].id : kind == .flower ? content.flowers[0].id : content.letter.id
            gift = DayGift(kind: kind, shape: shape, world: world.pack.id)
        }
        guard let gift else { return }
        store.keep(gift)
        hasReminded = true
        _ = scene.arrive(gift)
        point()
    }
}
