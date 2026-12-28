import RealityKit
import SwiftUI

/// 穿衣服：她画好一件，小动物走过去换上，转一圈，说自己穿着什么。点挂着的衣服，换成以前画的哪一版都行。
/// 没有对错，不锁，画过的都留着。3D 里的样子在 Clothes，存档在 WearStore，怎么说在 Wear。
@MainActor
final class Wardrobe: ObservableObject {
    /// 衣柜打开着：哪一件，有哪几版。
    struct Rack: Equatable {
        struct Item: Equatable, Identifiable {
            let print: WearStore.Print
            let picture: UIImage?
            var id: String { print.id }
        }
        let garment: String
        let who: String
        let items: [Item]
        /// 身上正穿着的那一版，没穿是 nil。
        var worn: String?
    }

    /// 等别的事忙完最多几秒；走过去最多几秒；问完等她说几秒；衣柜没人动几秒收起来。most：衣柜一次摆几版。
    private static let most = 12, patience = 25.0, pause = 2.5, open = 9.0

    @Published private(set) var rack: Rack?
    /// 正在台上换衣服。
    private(set) var isBusy = false { didSet { if isBusy != oldValue { model.objectWillChange.send() } } }
    private unowned let model: AppModel
    private let store: WearStore
    private weak var world: World3D?
    private var showing: Task<Void, Never>?
    private var closing: Task<Void, Never>?
    private var role: Role?
    /// 正要换上的那件：中途被打断，也直接换好，不丢。
    private var pending: (() -> Void)?
    private var back: CameraPose?
    private var shows = 0

    init(model: AppModel) {
        self.model = model
        store = WearStore(works: model.store)
    }

    // MARK: 进出世界

    /// 世界加载好了：上次穿着的接着穿。
    func enter(_ world: World3D) {
        leave()
        self.world = world
        for who in world.actors.keys where world.awakeIDs.contains(who) {
            let outfit = store.outfit(of: who, in: world.pack.id)
            for piece in outfit.pieces.values {
                Task { [weak self, weak world] in
                    guard let self, let world, let model = await self.load(piece, for: who, in: world), self.world === world,
                          // 读的时候可能已经换了别的
                          self.store.outfit(of: who, in: world.pack.id).isWearing(piece.id), let clothes = self.clothes(of: who, in: world),
                          !clothes.worn.contains(piece.id) else { return }
                    clothes.put(model, as: piece.id)
                }
            }
        }
    }

    func leave() {
        showing?.cancel()
        closing?.cancel()
        role?.dismiss()
        role = nil
        pending = nil
        back = nil
        if isBusy { world?.aisle.close() }
        isBusy = false
        rack = nil
        world?.clothes = [:]
        world = nil
    }

    func forget() {
        leave()
        store.forget()
    }

    private func clothes(of who: String, in world: World3D) -> Clothes? {
        if let clothes = world.clothes[who] { return clothes }
        guard let actor = world.actors[who] else { return nil }
        let new = Clothes(actor: actor, in: world)
        world.clothes[who] = new
        return new
    }

    private func load(_ piece: Wear.Outfit.Piece, for who: String, in world: World3D) async -> Entity? {
        guard let file = world.pack.wearFile(piece.id, by: who),
              let picture = piece.print.flatMap({ store.picture($0, of: piece.id, in: world.pack.id) }) ?? model.store.texture(world: world.pack.id, element: piece.id) else { return nil }
        return try? await Clothes.load(file, picture: picture)
    }

    /// 谁来穿：涂好了、有这一件的模型。正穿着它的先来。
    private func wearer(of garment: String, in world: World3D) -> String? {
        world.actors.keys.filter { world.awakeIDs.contains($0) && world.pack.wearFile(garment, by: $0) != nil }
            .min { a, b in
                let first = store.outfit(of: a, in: world.pack.id).isWearing(garment), second = store.outfit(of: b, in: world.pack.id).isWearing(garment)
                return first == second ? a < b : first
            }
    }

    // MARK: 给别人看的

    /// 谁穿着哪几件，聊天时用。
    func wears(_ who: String) -> [Wear.Worn] {
        guard let world else { return [] }
        let outfit = store.outfit(of: who, in: world.pack.id)
        return Wear.Slot.allCases.compactMap { slot in
            guard let piece = outfit.piece(slot), world.clothes[who]?.worn.contains(piece.id) == true, let element = world.pack.element(piece.id), let word = element.word else { return nil }
            let color = tint(of: piece, in: world)
            return Wear.Worn(en: element.isMany ? Count.plural(word) : word, zh: element.chinese, color: color == nil ? "" : BuddyWire.colorName(color))
        }
    }

    private func tint(of piece: Wear.Outfit.Piece, in world: World3D) -> String? {
        store.prints(of: piece.id, in: world.pack.id).first { $0.id == piece.print }?.color ?? model.store.art(world: world.pack.id, element: piece.id)?.mainColor
    }

    // MARK: 她做了什么

    /// 正在改这一件：还没画好就退出去的，下次点「画好了」也算新的一版。
    func edited(_ element: WorldPack.Element) {
        guard element.wear != nil, let world else { return }
        store.edit(element.id, in: world.pack.id)
    }

    /// 画好了一件：收进衣柜，等活过来的那一下演完，小动物来穿上。
    func painted(_ element: WorldPack.Element, image: CGImage, color: String?, isNew: Bool) {
        guard element.wear != nil, let world else { return }
        let old = store.prints(of: element.id, in: world.pack.id).first
        let print = isNew || old == nil || store.isEdited(element.id, in: world.pack.id) ? store.add(image, color: color, of: element.id, in: world.pack.id) : old
        dress(element, print: print?.id)
    }

    /// 点了挂着的一件涂好的衣服：打开衣柜，没穿着就穿上最近画的那一版。
    func tapped(_ element: WorldPack.Element) {
        guard element.wear != nil, let world, model.may(.wear, besides: [.speech, .held]), let who = wearer(of: element.id, in: world) else { return }
        // 以前就涂好的，衣柜里还没有：现在收进去
        if store.prints(of: element.id, in: world.pack.id).isEmpty, let image = model.store.texture(world: world.pack.id, element: element.id) {
            store.add(image, color: model.store.art(world: world.pack.id, element: element.id)?.mainColor, of: element.id, in: world.pack.id)
        }
        let prints = store.prints(of: element.id, in: world.pack.id), outfit = store.outfit(of: who, in: world.pack.id)
        let worn = outfit.pieces.values.first { $0.id == element.id }?.print
        // 画过很多版时先摆最近的，正穿着的一定在
        let shown = prints.enumerated().filter { $0.offset < Self.most || $0.element.id == worn }.map(\.element)
        let items = shown.map { Rack.Item(print: $0, picture: store.thumbnail($0.id, of: element.id, in: world.pack.id)) }
        withAnimation(Ease.pop) { rack = Rack(garment: element.id, who: who, items: items, worn: worn) }
        stayOpen()
        if worn == nil { dress(element, print: prints.first?.id) }
    }

    /// 衣柜里点了一版：换上。
    func choose(_ print: String) {
        guard let rack, let world, let element = world.pack.element(rack.garment) else { return }
        stayOpen()
        model.sound.tone(880, 0.1, volume: 0.1)
        dress(element, print: print)
    }

    /// 衣柜里点了衣架：脱下来挂回去。
    func hangUp() {
        guard let rack, let world else { return }
        stop()
        stayOpen()
        model.sound.tone(660, 0.1, volume: 0.1)
        var outfit = store.outfit(of: rack.who, in: world.pack.id)
        outfit.takeOff(rack.garment)
        store.wear(outfit, by: rack.who, in: world.pack.id)
        world.clothes[rack.who]?.takeOff(rack.garment)
        self.rack?.worn = nil
    }

    private func stayOpen() {
        closing?.cancel()
        closing = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.open * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.close()
        }
    }

    func close() {
        closing?.cancel()
        guard rack != nil else { return }
        withAnimation(Ease.pop) { rack = nil }
    }

    // MARK: 换上

    private func dress(_ element: WorldPack.Element, print: String?) {
        guard let slot = element.wear, let world, let who = wearer(of: element.id, in: world) else { return }
        stop()
        shows += 1
        let show = shows, piece = Wear.Outfit.Piece(id: element.id, print: print)
        var outfit = store.outfit(of: who, in: world.pack.id)
        outfit.put(piece, on: slot)
        // 先记下来：还没轮到它换就退出去了，下次进来也穿着
        store.wear(outfit, by: who, in: world.pack.id)
        if rack?.garment == element.id { rack?.worn = print }
        showing = Task { [weak self, weak world] in
            // 读模型不跟着打断：她点开别的了，衣服照样要换上
            guard let self, let world, let model = await (Task { await self.load(piece, for: who, in: world) }).value, self.world === world else { return }
            let change = { [weak self, weak world] in
                guard let self, let world, let clothes = self.clothes(of: who, in: world) else { return }
                let now = self.store.outfit(of: who, in: world.pack.id)
                // 等的时候又换了别的，或者脱了，就不穿这件
                guard now.piece(slot) == piece else { return }
                clothes.worn.subtracting(now.pieces.values.map(\.id)).forEach { clothes.takeOff($0) }
                clothes.put(model, as: element.id)
            }
            guard !Task.isCancelled, self.shows == show else { return change() }
            self.pending = change
            await self.perform(element, piece: piece, by: who, show: show, in: world)
            guard self.shows == show else { return }
            self.finish()
        }
    }

    private func change() {
        let now = pending
        pending = nil
        now?()
    }

    /// 走过去、转一圈换上、一问一答。哪一步被打断都直接换好。
    private func perform(_ element: WorldPack.Element, piece: Wear.Outfit.Piece, by who: String, show: Int, in world: World3D) async {
        var waited = 0.0
        while !(model.may(.wear) && world.canCome(who)) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            waited += 0.2
            guard !Task.isCancelled, self.world === world, waited < Self.patience else { return }
        }
        guard shows == show, let actor = world.actors[who] else { return }
        let walk = world.pack.shop.flatMap { actor.seconds(to: SIMD2($0.fit[0], $0.fit[1])) }
        let role = Role(actor: actor, stories: world.stories, haste: walk.map { Nearby.haste(for: $0) } ?? 2), there = TalkCue(), turn = TalkCue(), done = TalkCue()
        self.role = role
        isBusy = true
        world.stories.breakUp()
        actor.enterStage(role)
        if let fit = world.pack.shop?.fit {
            if !world.isHeld {
                back = world.destination
                world.relay.hands = false
                let at = SIMD3<Float>(fit[0], actor.entity.position.y, fit[1])
                world.watch(who, over: [at], clearing: true)
                world.aisle.open([at, at + SIMD3<Float>(0, actor.height * 0.6, 0)])
            }
            role.then(.go(SIMD2(fit[0], fit[1]), within: StageShow.walk))
        }
        role.then(.face(nil), .run { _ in there.isGiven = true }, .cue(turn))
        guard await wait(for: there, role, show, most: Double(StageShow.walk) * 1.5 + 6) else { return }
        // 走到半路就停下来换的：镜头跟过去
        if back != nil, !world.isHeld, !world.relay.hands, let fit = world.pack.shop?.fit, Geo.distance(actor.spot, SIMD2(fit[0], fit[1])) > 0.8 {
            world.watch(who, over: [actor.entity.position], clearing: true)
            world.aisle.open([actor.entity.position, actor.center])
        }
        // 转到一半换上
        role.then(.whirl(1, seconds: 0.9), .run { _ in done.isGiven = true }, .until(always: true) { _ in false })
        turn.isGiven = true
        try? await Task.sleep(nanoseconds: 450_000_000)
        guard isOn(show) else { return }
        change()
        let color = tint(of: piece, in: world)
        world.sparkle(at: actor.center, size: 0.8, colors: [])
        model.sound.play("awaken", volume: 0.5)
        guard await wait(for: done, role, show) else { return }
        let ask = Wear.question
        model.say(ask.en, symbols: ["questionmark"], word: ask.key, chinese: ask.zh, waits: false)
        model.book.heard(ask.key, in: "wear")
        guard await calm(Self.pause, role, show) else { return }
        let name = actor.element.chinese
        say(Wear.wearing(element, color: color), as: who, name: name, picture: model.picture(of: element.id))
        if let word = element.word { model.book.heard(word, in: "wear") }
        if let en = Voice.english(color) { model.book.heard(Ladder.color(en), in: "wear") }
        model.buddy.happened("\(name)刚穿上她画的\(element.chinese)")
        guard await calm(0.6, role, show) else { return }
        guard element.wear == .shoes else { return role.skipRest() }
        // 新鞋子要跳一跳
        say(Wear.canJump, as: who, name: name)
        guard await calm(1.8, role, show) else { return }
        say(Wear.yesJump, as: who, name: name)
        model.book.heard("say:jump", in: "wear")
        role.restart()
        let landed = TalkCue()
        role.then(.bounce(3, high: max(0.35, actor.height * 0.45)), .run { _ in landed.isGiven = true })
        _ = await wait(for: landed, role, show)
        _ = await calm(0.4, nil, show)
    }

    private func say(_ line: Wish.Line, as who: String, name: String, picture: UIImage? = nil) {
        model.say(line.en, symbols: ["heart.fill"], picture: picture, word: line.key, chinese: line.zh, told: line.told(by: name), waits: false, as: .role(who), interrupts: false)
        model.book.heard(line.key, in: "wear")
    }

    /// 还轮得到我们。
    private func isOn(_ show: Int) -> Bool { !Task.isCancelled && shows == show && world != nil && model.world === world && !model.mustStop(.wear) }

    private func wait(for cue: TalkCue, _ role: Role, _ show: Int, most: Double = 6) async -> Bool {
        var waited = 0.0
        while !cue.isGiven {
            try? await Task.sleep(nanoseconds: 50_000_000)
            waited += 0.05
            guard isOn(show), !role.isGone, waited < most else { return false }
        }
        return isOn(show)
    }

    /// 等话说完，再停几秒。
    private func calm(_ seconds: Double, _ role: Role?, _ show: Int) async -> Bool {
        var calm = 0.0
        while calm < seconds {
            try? await Task.sleep(nanoseconds: 100_000_000)
            guard isOn(show), role?.isGone != true else { return false }
            calm = model.voice.isBusy ? 0 : calm + 0.1
        }
        return true
    }

    /// 演完了，或者演不下去了。
    private func finish(goesBack: Bool = true) {
        change()
        if isBusy { world?.aisle.close() }
        role?.dismiss()
        role = nil
        isBusy = false
        // 她自己动过镜头、去做别的了，就不替她转回去
        if goesBack, let back, let world, !world.relay.hands, !world.isHeld, Turns.Busy.stage.union(.hands).isDisjoint(with: model.busy) { world.goBack(to: back) }
        back = nil
    }

    /// 她去做别的了：马上换好，让开。
    func stop() {
        shows += 1
        showing?.cancel()
        showing = nil
        finish(goesBack: false)
    }
}
