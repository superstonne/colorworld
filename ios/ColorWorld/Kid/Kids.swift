import RealityKit
import SwiftUI

/// 孩子自己操控的小人：什么时候来、听谁的、说什么。3D 里的样子在 Kid，怎么走在 KidWalk，画存在 KidStore。
/// 它不算「要涂的东西」：不进星星计数，不影响接力、小故事、许愿和小任务。
/// 涂色永远在前：没涂过的东西照旧是点一下去涂，小人不抢。惊喜、许愿、小任务、开口说正在进行时，它不说话、不摆按钮。
@MainActor
final class Kids: ObservableObject {
    /// 停在东西旁边多远（米）；按钮亮几秒；头一次来之前，画面安静几秒。
    private static let beside: Float = 0.42, menuTime = 6.0, settling = 2.0
    private static let ground: Float = 0.011

    /// 家长的开关。演示和截图时默认没有它，-demo kid… 那几个画面才来。
    @Published var isOn = Demo.isOn ? Demo.screen?.hasPrefix("kid") == true : UserDefaults.standard.object(forKey: "kidOn") as? Bool ?? true {
        didSet {
            guard isOn != oldValue else { return }
            if !Demo.isOn { UserDefaults.standard.set(isOn, forKey: "kidOn") }
            if isOn { if let world = model.world { enter(world) } } else { sayGoodbye() }
        }
    }
    /// 头顶上的几个动作按钮亮着。
    @Published private(set) var isMenuOpen = false
    /// 已经在世界里了。
    @Published private(set) var isHere = false
    /// 正在换上新的样子：镜头、说话都归它，别的先等等。
    private(set) var isBusy = false { didSet { if isBusy != oldValue { model.objectWillChange.send() } } }
    private var shows = 0
    /// 画板上正在挑的样子。
    @Published private(set) var look: KidLook?

    let content = KidContent.bundled
    private let store: KidStore?
    private unowned let model: AppModel
    private(set) var kid: Kid?
    private weak var world: World3D?
    private var arriving: Task<Void, Never>?
    private var dressing: Task<Void, Never>?
    private var showing: Task<Void, Never>?
    private var menuTimer: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        store = content.map { KidStore(works: model.store, content: $0) }
    }

    /// 她打扮过了。
    var isReady: Bool { store?.look.isReady == true }
    /// 别的事正在进行：小人站着看，不走、不说、不摆按钮。
    private var isAside: Bool {
        model.board != nil || model.quest != nil || model.passage != nil || model.awakening || model.isDelivering || model.talking || model.days.isBusy
    }
    /// 按钮能不能露出来。小动物在等她点许愿的泡泡时也不露。
    var isClear: Bool { !isAside && model.wish == nil && !model.showUniverse && !model.showCreations && model.worldVisible }

    // MARK: 进出世界

    /// 世界加载好了，幕布还盖着。
    func enter(_ world: World3D) {
        leave()
        self.world = world
        guard isOn, let content, let store, let place = content.worlds[world.pack.id] else { return }
        arriving = Task { [weak self] in
            // 画好过的已经在岛上等她；第一次要等她涂好了一样东西、手上没事，才从门口走出来
            let isOld = store.look.isReady
            var calm = 0.0
            while !isOld, calm < Self.settling {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard !Task.isCancelled, let self, self.model.world === world else { return }
                let isCalm = self.model.created > 0 && self.model.may(.kid)
                calm = isCalm || Demo.isOn ? calm + 0.5 : 0
            }
            guard let picture = store.open()?.textureImage(), let look = try? await Kid.load(store.look.name, content: content, picture: picture),
                  !Task.isCancelled, let self, self.model.world === world, self.isOn else { return }
            self.arrive(look, picture: picture, at: isOld ? place.spot.vec2 : place.door.vec2, in: world)
            guard !isOld else { return }
            self.kid?.go(to: place.spot.vec2, in: world, then: [.wave], looking: SIMD2(world.eye.x, world.eye.z))
            self.model.sound.tone(784, 0.3, volume: 0.12, slide: 1046)
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled, self.isClear else { return }
            self.say(content.lines.blank, symbols: ["paintbrush.pointed.fill", "heart.fill"])
        }
    }

    private func arrive(_ look: Kid.Look, picture: CGImage, at spot: SIMD2<Float>, in world: World3D) {
        guard let content else { return }
        let route = world.pack.nav.map { KidRoute(land: $0.land, bridge: world.stories.bridgeWay, ground: Self.ground) }
        let start = SIMD3(spot.x, Self.ground, spot.y), eye = SIMD2(world.eye.x, world.eye.z)
        let kid = Kid(look: look, content: content, route: route, at: start, yaw: Geo.heading(from: spot, to: eye), grows: true)
        world.root.addChild(kid.holder)
        world.kid = kid
        self.kid = kid
        introduce(picture)
        isHere = true
    }

    /// 让它也能开口：头像用她画的那张脸。
    private func introduce(_ picture: CGImage) {
        guard let kid else { return }
        model.join(Kid.id, picture: UIImage(cgImage: picture), look: Cast.bundled.look(of: .role(Kid.id)) ?? Cast.Role(), body: kid.bob)
    }

    /// 去别的世界了，或者家长清空了。
    func leave() {
        arriving?.cancel()
        dressing?.cancel()
        showing?.cancel()
        isBusy = false
        closeMenu()
        world?.kid = nil
        world = nil
        kid = nil
        isHere = false
    }

    /// 家长关掉了：缩小走掉，不是突然没了。
    private func sayGoodbye() {
        if let kid, let world { world.shrinkAway(kid.holder) }
        leave()
    }

    func forget() {
        leave()
        store?.forget()
    }

    // MARK: 说话

    private func say(_ line: TalkContent.Line, symbols: [String]) {
        model.say(line.en, symbols: symbols, chinese: line.zh, told: line.told, waits: false, as: .role(Kid.id))
    }

    // MARK: 孩子点了什么

    func isKid(_ entity: Entity) -> Bool { kid.map { $0.holder === entity } ?? false }

    /// 点到它自己：还没涂过就去涂；涂过的亮出动作按钮。
    func tappedSelf() {
        guard let world, let kid, !isAside else { return }
        model.sound.tone(880, 0.1, volume: 0.1)
        if !isReady { return model.paintKid() }
        kid.perform([], looking: SIMD2(world.eye.x, world.eye.z))
        guard isClear else { return }
        if isMenuOpen { closeMenu() } else { openMenu() }
    }

    /// 点了空地：走过去。返回 true 是它真的去了，别的反应就不用了。
    @discardableResult
    func walk(to point: CGPoint) -> Bool {
        guard let world, let kid, !isAside, let seen = world.sight(at: point) else { return false }
        let at = world.eye + world.way(through: point) * seen.far
        closeMenu()
        kid.go(to: SIMD2(at.x, at.z), in: world)
        return true
    }

    /// 点了涂好的东西或者小动物：跑过去，和它打招呼。
    func visit(_ element: WorldPack.Element, at point: CGPoint?) {
        guard let world, let kid, !isAside, !element.isInTheSky else { return }
        closeMenu()
        guard let actor = world.actors[element.id] else {
            if let point { walk(to: point) }
            return
        }
        // 停在它旁边、靠自己这一侧；会飞的、水里的，走到最近的岸边
        let away = kid.spot - actor.spot, far = max(Geo.distance(kid.spot, actor.spot), 0.01)
        let stop = far < actor.reach + Self.beside ? kid.spot : actor.spot + away / far * (actor.reach + Self.beside)
        kid.go(to: stop, in: world, then: [.wave], looking: actor.spot)
    }

    func canPaint(_ entity: Entity) -> Bool { isKid(entity) && !isAside }

    // MARK: 动作按钮

    enum Trick: String, CaseIterable, Identifiable {
        case jump, wave, sit, happy
        var id: String { rawValue }
        var acts: [KidWalk.Act] {
            switch self {
            case .jump: return [.jump, .jump]
            case .wave: return [.wave]
            case .sit: return [.sit]
            case .happy: return [.happy, .spin, .happy]
            }
        }
        /// 对应「开口说」里的哪个口令，按的时候念它。
        var command: String {
            switch self {
            case .jump: return "jump"
            case .wave: return "hello"
            case .sit: return "sit"
            case .happy: return "dance"
            }
        }
    }

    func perform(_ trick: Trick) {
        guard let world, let kid, isClear else { return }
        kid.perform(trick.acts, looking: SIMD2(world.eye.x, world.eye.z))
        stayOpen()
        guard let command = model.talk.content?.commands.first(where: { $0.id == trick.command }) else { return }
        model.say(command.say + "!", symbols: ["heart.fill"], word: command.key, chinese: command.zh, told: command.zh, waits: false, as: .role(Kid.id))
        model.book.heard(command.key, in: "act")
    }

    private func openMenu() {
        withAnimation(Ease.pop) { isMenuOpen = true }
        stayOpen()
    }

    private func stayOpen() {
        menuTimer?.cancel()
        menuTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.menuTime * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.closeMenu()
        }
    }

    func closeMenu() {
        menuTimer?.cancel()
        guard isMenuOpen else { return }
        withAnimation(Ease.pop) { isMenuOpen = false }
    }

    // MARK: 画和换装

    /// 打开它的涂色纸。
    func paper() -> PaperEngine? {
        guard let store, kid != nil else { return nil }
        showing?.cancel()
        isBusy = false
        closeMenu()
        look = store.look
        return store.open().map(ready)
    }

    private func ready(_ engine: PaperEngine) -> PaperEngine {
        engine.stayInside = model.stayInside
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.model.voice.cancelLater()
            self.store?.save(engine)
        }
        return engine
    }

    /// 画板上换一种发型或者一套衣服：画过的都收好，换回来还在。
    func choose(_ piece: KidContent.Piece) {
        guard let store, let content, let engine = model.board?.engine, !engine.isDrawing else { return }
        let isHair = content.hairs.contains(piece)
        model.say(piece.say + "!", word: "say:" + piece.id, chinese: piece.zh, waits: false)
        guard (isHair ? store.look.hair : store.look.outfit) != piece.id,
              let new = store.change(engine, hair: isHair ? piece.id : nil, outfit: isHair ? nil : piece.id) else { return }
        withAnimation(Ease.settle) { look = store.look }
        model.changeKid(ready(new))
        preview(new)
    }

    /// 挑一个肤色，就是把皮肤那一块填上；想涂别的颜色照样涂，撤销也能退回去。
    func choose(tone: String) {
        guard let content, let engine = model.board?.engine, !engine.isDrawing, let p = engine.sheet.points()[content.skin] else { return }
        let tool = engine.tool, color = engine.color
        engine.color = tone
        if engine.fill(at: p) { model.sound.tone(660, 0.08, volume: 0.08) }
        engine.tool = tool
        engine.color = color
    }

    /// 小预览换成这一身。
    func preview(_ engine: PaperEngine) {
        guard let content, let store, let world else { return }
        dressing?.cancel()
        if let kid, kid.look.name == store.look.name { return show(kid.look, engine: engine, in: world) }
        dressing = Task { [weak self, weak world] in
            guard let picture = engine.textureImage(scale: 1), let look = try? await Kid.load(store.look.name, content: content, picture: picture),
                  !Task.isCancelled, let self, let world, self.model.board?.engine === engine else { return }
            self.show(look, engine: engine, in: world)
        }
    }

    private func show(_ look: Kid.Look, engine: PaperEngine, in world: World3D) {
        world.lush?.adopt(look.still)
        world.preview.show(look.still, engine: engine)
    }

    /// 屏幕上在哪，画板从那里长出来。
    var place2D: CGPoint? { world?.circle(around: Kid.id)?.center }

    /// 不画了：已经画的留着，世界里的它也换上。
    func paused(_ engine: PaperEngine) { finish(engine, isReady: false) }

    /// 画好了：镜头过去，转一圈换上新的样子，开心一下。
    func finished(_ engine: PaperEngine) { finish(engine, isReady: true) }

    private func finish(_ engine: PaperEngine, isReady: Bool) {
        guard let store, let content else { return }
        store.save(engine, isReady: isReady)
        dressing?.cancel()
        look = nil
        guard let world, let picture = engine.textureImage() else { return }
        let name = store.look.name
        shows += 1
        let show = shows
        isBusy = isReady
        showing = Task { [weak self] in
            defer { if let self, self.shows == show { self.isBusy = false } }
            guard let new = try? await Kid.load(name, content: content, picture: picture), !Task.isCancelled,
                  let self, let kid = self.kid, self.model.world === world else { return }
            self.introduce(picture)
            guard isReady else { return kid.change(to: new) {} }
            kid.perform([], looking: SIMD2(world.eye.x, world.eye.z))
            let isFlying = !world.isHeld
            if isFlying {
                world.relay.hands = false
                world.frame(kid.center, kid.center, duration: 1.1, room: 0)
            }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled, self.kid === kid else { return }
            let colors = WashInk.colors(of: picture)
            kid.change(to: new) { [weak self, weak world] in
                world?.sparkle(at: kid.center, size: 0.9, colors: colors)
                if let self, !self.model.sound.has("awaken") { self.model.sound.fanfare() } else { self?.model.sound.play("awaken", volume: 0.6) }
            }
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled, !self.model.mustStop(.kid) else { return }
            kid.perform([.happy, .wave], looking: SIMD2(world.eye.x, world.eye.z))
            if self.isClear { self.say(content.lines.ready, symbols: ["figure.play", "heart.fill"]) }
            try? await Task.sleep(nanoseconds: 3_400_000_000)
            guard !Task.isCancelled, !self.model.mustStop(.kid) else { return }
            // 她没自己动过镜头，就慢慢退回全景
            if isFlying, !world.relay.hands, !world.isHeld { world.overview(around: nil, duration: 1.4) }
        }
    }
}
