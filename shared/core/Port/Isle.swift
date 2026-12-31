import Foundation
import RealityKit

/// 我的小岛，安卓版：手里拿着什么、手指在做什么、花纹、撤销、存档、小动物要东西、说什么。
/// 照着 iPad 的 Island/IslandPlay.swift，规则（IslandGrid、IslandWish 这些）和存档格式是同一份，画面在 IsleScene。
/// 出声、画画、按钮和贴图在 Kotlin 那边：要做的一件件从 next() 拿，按钮该是什么样看 State。
@MainActor
final class Isle {
    /// 交给 Kotlin 做的一件。
    struct Show: Encodable {
        enum Kind: String, Encodable {
            /// 念 en、zh；picture 是气泡里的小图。声音：tone 从 low 到 high 赫兹；play 放 name；right 是答对那一声。
            case say, tone, play, right, sparkle
            /// 去画 look 这种的 skin 那张。
            case paint
            /// 按钮变了，看 state；手里拿的、岛上的小手学会了几次（count）。
            case state, taught
            /// 网格：第 id 件换成 look 那种、贴那张画；拿掉；藏起来。
            case put, drop, hide
        }
        let kind: Kind
        var en: String?, zh: String?, picture: String?, name: String?
        var low: Double?, high: Double?, seconds: Double?, volume: Double?
        var look: String?, skin: String?
        var id: Int?, count: Int?, size: Float?
        var isClear: Bool?, isHidden: Bool?
        var state: State?
    }

    /// 从别的世界带来的一样，id 是 "世界/元素"。
    struct Thing: Encodable, Equatable {
        let id: String, word: String, zh: String, size: Float
        let color: String?
    }

    /// 四边的按钮、托盘、泡泡该是什么样。
    struct State: Encodable, Equatable {
        struct Ring: Encodable, Equatable { let canTurn: Bool, canPaint: Bool }
        /// picture 和托盘里的图是同一个名字。
        struct Ask: Encodable, Equatable { let picture: String, hex: String?, count: Int, done: Int }
        let isBuilding: Bool, kind: String
        let held: [String: String]
        let thing: String?
        /// 每种有哪几张花纹；还能再画一张的是哪几种。
        let skins: [String: [String]], roomy: [String]
        let ground: String?
        let isPicking: Bool, isPeeking: Bool, isWide: Bool, canUndo: Bool
        let ring: Ring?
        let ask: Ask?
        /// 画面降到哪一档，见 IslandEase。
        let detail: Int
    }

    /// 打开时告诉 Kotlin 的。
    struct Opening: Encodable {
        struct Sheet: Encodable { let kind: String, zh: String, parts: [String] }
        struct Guest: Encodable { let world: String, id: String, isAwake: Bool }
        let square: [Double]
        let ground: Ground
        let sheets: [Sheet]
        let guests: [Guest]
        let things: [Thing]
        /// 上次画到一半 App 被关掉的那张：看看画过没有，再叫 painted。
        let halfway: IslandSkin?
        struct Ground: Encodable { let color: String, line: String, parts: [String] }
    }

    private enum Tool { case build, take }
    /// 正在画的那张。
    private struct Paint { let kind: String, skin: String, cells: [IslandCell] }

    let content: IslandContent
    let scene: IsleScene
    private let teacher: Teacher
    private let folder: URL?
    private let painted: [String: String]
    private var book: LanguageBook { teacher.book }

    private var tool = Tool.build { didSet { isChanged = true } }
    private var kind = IslandKind.block { didSet { isChanged = true } }
    private var held: [IslandKind: String] = [:] { didSet { isChanged = true } }
    private var thing: String? { didSet { isChanged = true } }
    private(set) var things: [Thing] = []
    private(set) var skins: [IslandSkin] = [] { didSet { isChanged = true } }
    private var isPeeking = false { didSet { isChanged = true } }
    private var isWide = false { didSet { isChanged = true } }
    private var isPicking = false { didSet { isChanged = true } }
    private var ring: IslandCell? { didSet { isChanged = true } }
    private(set) var wish: IslandWish? { didSet { isChanged = true } }
    private var asker: IslandWalker?
    private var groundSkin: String? { didSet { isChanged = true } }
    private var isChanged = true
    private var last: State?
    private var shows: [Show] = []

    private var grip = Grip.look
    private var isTight = false
    private var painting: Paint?
    private var unfinished: IslandSkin?
    private var latest: [String: String] = [:]
    private var ease = IslandEase()
    private var past: [IslandGrid] = [] { didSet { isChanged = true } }
    private var near: CameraPose?
    private var strange: [IslandSave.Item] = []
    private var isEmpty: Bool { scene.grid.pieces.isEmpty }
    private var untilWish: Float = 25
    private var wishAge: Float = 0
    private var quiet: Float = 99
    /// 她在忙（画板、家长中心、正说着话）：小动物先不开口。
    var isBusy = false
    /// 过几秒做的事。
    private var later: [(left: Float, act: @MainActor () -> Void)] = []
    private var fingers = Fingers()
    private static let writer = DispatchQueue(label: "island.save")

    /// folder 是 worlds/_island。painted：她涂好的东西 "世界/元素" 和用得最多的颜色（没有就是空的）。taught：小手示范过几次。
    init?(teacher: Teacher, folder: URL?, painted: [String: String], taught: Int) {
        guard let content = IslandContent.bundled else { return nil }
        self.content = content
        self.teacher = teacher
        self.folder = folder
        self.painted = painted
        let save = Self.load(folder), found = save.unpack(into: content.grid)
        scene = IsleScene(grid: content.grid)
        skins = save.skins ?? []
        latest = save.latest ?? [:]
        held = save.hands
        groundSkin = save.ground
        unfinished = save.unfinished
        strange = found.strange
        hint = Hint(seen: taught)
        fingers.twists = true
        fingers.builds = true
        findThings()
        scene.show(found.grid, isQuiet: true)
        if isEmpty { say(content.lines.hello.en, content.lines.hello.zh) }
    }

    // MARK: 打开

    var opening: Opening {
        let sheets = content.pieces.map { Opening.Sheet(kind: $0.kind, zh: $0.zh, parts: $0.parts) }
        let known = content.animals.filter { find($0) != nil }
        // 她涂过的先来
        let order = known.filter { painted[$0] != nil } + known.filter { painted[$0] == nil }
        let guests = order.prefix(content.guests).map { key -> Opening.Guest in
            let parts = key.split(separator: "/").map(String.init)
            return Opening.Guest(world: parts[0], id: parts[1], isAwake: painted[key] != nil)
        }
        let ground = Opening.Ground(color: content.ground.color, line: content.ground.line, parts: content.ground.parts)
        return Opening(square: content.square, ground: ground, sheets: sheets, guests: Array(guests), things: things, halfway: unfinished)
    }

    private func find(_ key: String) -> WorldPack.Element? {
        let parts = key.split(separator: "/").map(String.init)
        return parts.count == 2 ? teacher.pack(parts[0])?.element(parts[1]) : nil
    }

    func welcome(_ key: String, box: BoundingBox) -> Bool { find(key).map { scene.welcome($0, box: box) } ?? false }

    /// 她在别的世界涂过的树、花这些。
    private func findThings() {
        var found: [Thing] = []
        let packs = teacher.all()
        for one in content.things {
            for pack in packs {
                guard found.count < Self.mostKept else { break }
                guard let element = pack.elements.first(where: { e in
                    e.word == one.word && e.kind == .scenery && !e.isMany && !e.isBackdrop && painted[pack.id + "/" + e.id] != nil
                }) else { continue }
                let id = pack.id + "/" + element.id
                found.append(Thing(id: id, word: one.word, zh: element.chinese, size: one.size, color: Voice.english(painted[id])))
            }
        }
        things = found
    }
    private static let mostKept = 12

    // MARK: 交给 Kotlin

    func next() -> Show? {
        if let change = scene.next() {
            switch change {
            case .put(let id, let look, let isClear, let isHidden):
                let size: Float? = look.hasPrefix("thing:") ? sizeOf(String(look.dropFirst(6))) : nil
                return Show(kind: .put, look: look, id: id, size: size, isClear: isClear, isHidden: isHidden)
            case .drop(let id): return Show(kind: .drop, id: id)
            case .hide(let id, let isHidden): return Show(kind: .hide, id: id, isHidden: isHidden)
            }
        }
        if isChanged {
            isChanged = false
            let now = state
            if now != last {
                last = now
                return Show(kind: .state, state: now)
            }
        }
        return shows.isEmpty ? nil : shows.removeFirst()
    }

    private func sizeOf(_ thing: String) -> Float {
        let word = find(thing)?.word
        return content.things.first { $0.word == word }?.size ?? 0.7
    }

    private var state: State {
        var hands: [String: String] = [:], all: [String: [String]] = [:]
        for (k, skin) in held { hands[k.rawValue] = skin }
        for skin in skins { all[skin.kind, default: []].append(skin.id) }
        let roomy = content.kinds.filter(hasRoomForSkin).map(\.rawValue)
        let circle = ring.map { State.Ring(canTurn: scene.grid.turned($0) != nil, canPaint: scene.grid[$0]?.kind != .thing) }
        let ask = wish.flatMap { w -> State.Ask? in
            guard let picture = wishPicture else { return nil }
            return State.Ask(picture: picture, hex: w.color.flatMap(IslandWish.paint)?.hex, count: w.count, done: w.done)
        }
        return State(isBuilding: tool == .build, kind: kind.rawValue, held: hands, thing: thing, skins: all, roomy: roomy, ground: groundSkin,
                     isPicking: isPicking, isPeeking: isPeeking, isWide: isWide, canUndo: !past.isEmpty, ring: circle, ask: ask, detail: ease.level.rawValue)
    }

    static let guests = 3, moves = 256
    static let head = 16, count = head + guests * 11 + 1 + moves * 9

    /// 走一帧。镜头站在哪、看着哪（6 个）；按钮圈、泡泡、示范的小手在屏幕上哪里（各 x y 和有没有）；几只小动物，每只 11 个；
    /// 几件挪了地方，每件 9 个（第几件、在哪、怎么转、多大）。
    func step(_ dt: Float) -> [Float] {
        let dt = min(dt, 0.1)
        scene.update(dt)
        tick(dt)
        var hand = hint
        hand.step(dt, self)
        hint = hand
        let pose = scene.driver.pose, eye = pose.eye, to = pose.target
        var out: [Float] = [eye.x, eye.y, eye.z, to.x, to.y, to.z]
        func add(_ p: SIMD2<Float>?) { out += [p?.x ?? 0, p?.y ?? 0, p == nil ? 0 : 1] }
        add(ring.flatMap { scene.screen(scene.grid.floor($0) + SIMD3<Float>(0, 1.1, 0)) })
        let head = asker.map { $0.holder.position + SIMD3<Float>(0, $0.height + 0.15, 0) }
        add(wish == nil ? nil : head.flatMap { scene.screen($0) })
        add(hint.at)
        let cast = scene.cast
        out.append(Float(cast.count / 11))
        out += cast
        out += [Float](repeating: 0, count: Self.guests * 11 - cast.count)
        let some = scene.moves(Self.moves)
        out.append(Float(some.count))
        for one in some {
            out.append(Float(one.id))
            out += one.spot.numbers
        }
        return out
    }

    // MARK: 手指

    func touch(_ kind: Life.Touch, finger id: Int32, at: SIMD2<Float>, time: Double) {
        let finger = Fingers.Finger(id: id, at: at)
        let actions: [Fingers.Action]
        switch kind {
        case .down: actions = fingers.begin(finger, time: time)
        case .move: actions = fingers.move([finger], time: time)
        case .up: actions = fingers.end(finger, time: time)
        case .cancel: actions = fingers.end(finger, time: time, cancelled: true)
        case .hold: actions = fingers.hold()
        case .drop: actions = fingers.drop()
        }
        for action in actions { act(action) }
    }

    private func act(_ action: Fingers.Action) {
        switch action {
        case .press(let at):
            // 正在飞的停下来，手指底下才不会跑掉
            scene.grab()
            scene.release(still: true)
            press(at: at)
        case .slide(let at): slide(to: at)
        case .drop: drop()
        case .cancel: letGo()
        case .grab: if isLooking { scene.grab() }
        case .drag(let dx, _, _): scene.spin(dx: dx)
        case .pinch(let factor, let from, let to): scene.pinch(by: factor, from: from, to: to)
        case .twist(let angle): scene.twist(by: angle)
        case .release(let still): scene.release(still: still)
        case .tap: tap()
        case .longPress: hold()
        }
    }

    // MARK: 花纹

    private func skins(for kind: IslandKind) -> [IslandSkin] { skins.filter { $0.kind == kind.rawValue } }

    /// 花纹还放得下新的吗。
    private func hasRoomForSkin(_ kind: IslandKind) -> Bool { skins(for: kind).count < content.mostSkins || spare(kind) != nil }

    /// 岛上没用着的一张：满了的时候让位给新的。撤销回去还用得着的，最后才让。
    private func spare(_ kind: IslandKind) -> IslandSkin? {
        let used = Set(scene.grid.pieces.values.compactMap(\.skin)), free = skins(for: kind).filter { !used.contains($0.id) }
        let undone = Set(past.flatMap { $0.pieces.values.compactMap(\.skin) })
        return free.first { !undone.contains($0.id) } ?? free.first
    }

    /// 让位：用着它的那几步也不能再撤回去了，不然撤回来是一块白的。
    private func retire(_ old: IslandSkin) {
        skins.removeAll { $0.id == old.id }
        past.removeAll { $0.pieces.values.contains { $0.skin == old.id } }
    }

    func paintNew() { paintNew(kind, for: []) }
    private func paintNew(_ kind: IslandKind, for cells: [IslandCell]) {
        guard kind != .thing, hasRoomForSkin(kind) else { return }
        paint(Paint(kind: kind.rawValue, skin: String(UUID().uuidString.prefix(8)), cells: cells))
    }

    private func paint(_ paint: Paint) {
        painting = paint
        shows.append(Show(kind: .paint, look: paint.kind, skin: paint.skin))
    }

    /// 画了第一笔：记下来。App 被关掉，画过的也在。
    func drew() {
        guard let paint = painting, unfinished?.id != paint.skin else { return }
        unfinished = IslandSkin(id: paint.skin, kind: paint.kind, color: nil)
        save()
    }

    /// 画板收起来了，画好了还是半路退出来都一样：画过的就留着、换上。isBlank：一笔也没有。
    func painted(color: String?, isBlank: Bool) {
        let halfway = unfinished.map { Paint(kind: $0.kind, skin: $0.id, cells: []) }
        let isResuming = painting == nil
        guard let paint = painting ?? halfway else { return }
        painting = nil
        unfinished = nil
        let isNew = !skins.contains { $0.id == paint.skin } && groundSkin != paint.skin
        if isNew, isBlank { return save() }
        guard let skin = collect(paint, color), let kind = IslandKind(rawValue: paint.kind) else { return save() }
        guard !isResuming else { return save() }
        if !paint.cells.isEmpty {
            var grid = scene.grid
            for c in paint.cells where grid[c]?.kind == kind { grid.wear(skin.id, at: c) }
            change(to: grid)
        } else { self.kind = kind }
        // 画完就接着搭
        tool = .build
        save()
        name(kind, color: Voice.english(skin.color))
    }

    /// 收进花纹里，拿在手上。地面直接换上，返回 nil。
    private func collect(_ paint: Paint, _ color: String?) -> IslandSkin? {
        if paint.kind == "ground" {
            groundSkin = paint.skin
            return nil
        }
        guard let kind = IslandKind(rawValue: paint.kind) else { return nil }
        let skin = IslandSkin(id: paint.skin, kind: paint.kind, color: color)
        if let i = skins.firstIndex(where: { $0.id == skin.id }) {
            skins[i] = skin
        } else {
            if skins(for: kind).count >= content.mostSkins, let old = spare(kind) { retire(old) }
            skins.append(skin)
        }
        held[kind] = skin.id
        latest[paint.kind] = skin.id
        return skin
    }

    // MARK: 按钮

    private func tone(_ low: Double, _ seconds: Double, _ volume: Double, _ high: Double? = nil) {
        shows.append(Show(kind: .tone, low: low, high: high, seconds: seconds, volume: volume))
    }
    private func play(_ name: String, _ volume: Double) { shows.append(Show(kind: .play, name: name, volume: volume)) }

    func choose(_ name: String) {
        guard let kind = IslandKind(rawValue: name) else { return }
        let again = self.kind == kind && tool == .build
        letGo()
        ring = nil
        // 再点一次选中的，花纹就冒出来；带来的东西有十几样，一点就都摆出来
        isPicking = again ? !isPicking : kind == .thing
        self.kind = kind
        tool = .build
        if kind == .thing, thing == nil { thing = things.first?.id }
        tone(700, 0.08, 0.08)
        if kind != .thing { self.name(kind, color: color(of: held[kind]), again: again) } else { nameThing() }
    }

    /// 换这种的另一张花纹；空的是白的那张。
    func hold(skin: String?) {
        held[kind] = skin
        tool = .build
        isPicking = false
        tone(760, 0.08, 0.08)
        name(kind, color: color(of: skin))
    }

    func hold(thing id: String) {
        thing = id
        kind = .thing
        tool = .build
        isPicking = false
        tone(760, 0.08, 0.08)
        nameThing()
    }

    /// 锤子：再点一次就放下，回到搭建。
    func hammer() {
        letGo()
        tool = tool == .take ? .build : .take
        ring = nil
        isPicking = false
        tone(tool == .build ? 620 : 520, 0.09, 0.09)
    }

    func peek() {
        isPeeking.toggle()
        scene.isPeeking = isPeeking
        tone(isPeeking ? 880 : 660, 0.12, 0.08)
    }

    /// 看整座岛；再点一下回到刚才的地方。
    func toggleWide() {
        letGo()
        ring = nil
        if scene.isWide {
            var back = near ?? scene.nearby
            back.yaw = scene.driver.pose.yaw
            scene.look(at: back, seconds: 0.8)
        } else {
            near = scene.driver.pose
            var all = scene.overview
            all.yaw = scene.driver.pose.yaw
            scene.look(at: all, seconds: 0.8)
        }
        tone(scene.isWide ? 560 : 700, 0.1, 0.08)
    }

    func undo() {
        letGo()
        guard let last = past.popLast() else { return }
        play("island-pop", 0.6)
        scene.show(last)
        recount()
        save()
    }

    // MARK: 点岛上

    /// 这根手指在做什么。按下时就定了，抬起来才算数。
    private enum Grip {
        /// 转着看；没按着也是它。
        case look
        case greet(IslandWalker)
        /// 离得太远，点哪里就走近哪里。
        case approach(IslandCell)
        /// 放东西，从按下的这里开始。
        case build(IslandHit)
        /// 点有方向的东西：抬起来就转一格，挪开了就是放东西。
        case turn(IslandCell, IslandHit)
        /// 敲掉：before 是动手以前的岛。
        case smash(IslandHit, before: IslandGrid)
        /// 拿起来了：before 是拿起来以前的岛。
        case lift(IslandCell, IslandPiece, before: IslandGrid)
        /// 按住了屋顶：拿不起来，松手出现按钮。
        case mark(IslandCell)
        /// 从下面的托盘拖上来的。
        case carry
    }

    /// 这根手指是在转着看，镜头跟着它走。
    private var isLooking: Bool {
        switch grip {
        case .look, .greet, .approach: return true
        default: return false
        }
    }

    /// 手指底下看不见，拖着的东西往上让这么多点。
    private static let raised: Float = 44
    private static func above(_ p: SIMD2<Float>) -> SIMD2<Float> { p - SIMD2<Float>(0, raised) }

    /// 按下：先看见要放在哪，还不算放。
    private func press(at point: SIMD2<Float>) {
        letGo()
        ring = nil
        isPicking = false
        if tool != .take, let walker = scene.walker(at: point) { return grip = .greet(walker) }
        guard let hit = scene.hit(at: point) else { return }
        if scene.cellPoints < IsleScene.tooSmall { return grip = .approach(hit.beside) }
        if tool == .take { return grip = .smash(hit, before: scene.grid) }
        if let c = hit.cell, canTurn(c, hit) { return grip = .turn(c, hit) }
        grip = .build(hit)
        preview(scene.grid.spots(for: kind, at: hit))
    }

    private func spots(under point: SIMD2<Float>) -> [IslandCell] {
        guard let hit = scene.hit(at: point) else { return [] }
        return scene.grid.spots(for: kind, at: hit)
    }

    /// 挪动：岛上拖出一排，拿起来的跟着走，锤子划过去连着敲。
    private func slide(to point: SIMD2<Float>) {
        switch grip {
        case .look, .mark: break
        case .greet, .approach: grip = .look
        case .turn(_, let hit):
            grip = .build(hit)
            slide(to: point)
        case .build(let hit):
            guard kind.makesRows else { return preview(spots(under: point)) }
            guard let to = scene.column(at: point, level: hit.beside.y) else { return }
            preview(scene.grid.row(from: hit.beside, toX: to.x, z: to.z))
        case .lift(let c, let piece, _):
            var spot = c
            if let to = scene.hit(at: Self.above(point))?.beside, scene.grid.isFree(to) { spot = to }
            scene.preview([spot: scene.grid.fitted(piece, at: spot)])
        case .carry:
            preview(spots(under: Self.above(point)))
        case .smash(let first, let before):
            smash(first)
            if let hit = scene.hit(at: point, in: before) { smash(hit) }
        }
    }

    /// 挪过以后抬起来。
    private func drop() {
        let was = grip
        grip = .look
        switch was {
        case .look, .greet, .approach, .turn: break
        case .build, .carry:
            let cells = scene.ghostCells.keys.sorted { ($0.y, $0.z, $0.x) < ($1.y, $1.z, $1.x) }
            scene.preview([:])
            place(cells)
        case .lift(let c, _, let before):
            let to = scene.ghostCells.keys.first ?? c
            scene.preview([:])
            guard let new = before.moving(c, to: to) else {
                scene.show(before)
                return offer(c)
            }
            change(to: new, from: before)
            offer(to)
            play("island-pop", 0.8)
        case .mark(let c): offer(c)
        case .smash(_, let before): settle(from: before)
        }
    }

    /// 没挪动就抬起来：点一下。
    private func tap() {
        switch grip {
        case .greet(let walker):
            grip = .look
            greet(walker)
        case .approach(let c):
            grip = .look
            scene.look(at: scene.closeUp(on: scene.grid.floor(c)), seconds: 0.7)
        case .turn(let c, _):
            grip = .look
            turn(c)
        case .smash(let hit, _):
            grip = .look
            guard let c = hit.cell else { return nope() }
            remove(c)
        default: drop()
        }
    }

    /// 按住一会儿：把它拿起来。按着空地没有反应。
    private func hold() {
        let hit: IslandHit
        switch grip {
        case .build(let one), .turn(_, let one): hit = one
        default: return
        }
        guard let c = hit.cell, let piece = scene.grid[c] else { return }
        tone(760, 0.1, 0.1)
        guard piece.kind != .roof else {
            scene.preview([:])
            return grip = .mark(c)
        }
        let before = scene.grid
        var rest = before
        _ = rest.take(c)
        grip = .lift(c, piece, before: before)
        scene.show(rest)
        scene.preview([c: piece])
    }

    /// 来了第二根手指、画面盖住了：手里的不算，拿起来的放回原处；已经敲掉的留着，能撤销。
    func letGo() {
        let was = grip
        grip = .look
        hint.stop()
        scene.preview([:])
        switch was {
        case .lift(_, _, let before): scene.show(before)
        case .smash(_, let before): settle(from: before)
        default: break
        }
    }

    /// 从托盘里拖到岛上：what 0 跟着手指，1 松手放好，2 不要了。
    func carry(_ name: String, to point: SIMD2<Float>, what: Int32) {
        guard let kind = IslandKind(rawValue: name) else { return }
        var isCarrying = false
        if case .carry = grip { isCarrying = true }
        switch what {
        case 0:
            if !isCarrying {
                letGo()
                ring = nil
                isPicking = false
                self.kind = kind
                tool = .build
                grip = .carry
            }
            slide(to: point)
        case 1: if isCarrying { drop() }
        default: if isCarrying { letGo() }
        }
    }

    /// 点有方向的东西就是转它。点门的顶上、拿着屋顶点门，还是盖上去。
    private func canTurn(_ c: IslandCell, _ hit: IslandHit) -> Bool {
        guard scene.grid.turned(c) != nil else { return false }
        return scene.grid[c]?.kind != .door || !hit.isTop && kind != .roof
    }

    /// 圈上的三个按钮。
    func turnRing() { if let ring { turn(ring) } }
    func removeRing() { if let ring { remove(ring) } }
    func brushRing() { if let ring { brush(ring) } }

    /// 转一格。能一直点下去，转一圈就回来了。
    private func turn(_ c: IslandCell) {
        guard let to = scene.grid.turned(c) else { return }
        var new = scene.grid
        new.turn(c, to: to)
        change(to: new)
        offer(c)
        play("island-turn", 0.9)
    }

    /// 上面浮出按钮：转、换颜色、敲掉。
    private func offer(_ c: IslandCell) {
        let one = scene.grid[c] == nil ? nil : c
        if ring != one { ring = one }
    }

    private func nope() { tone(330, 0.12, 0.07, 300) }

    private func piece(at c: IslandCell, in grid: IslandGrid) -> IslandPiece {
        let isThing = kind == .thing
        return IslandPiece(kind: kind, turn: grid.turn(for: kind, at: c, away: scene.away), skin: isThing ? nil : held[kind], thing: isThing ? thing : nil)
    }

    /// 手里的东西放在这几格是什么样。
    private func pieces(at cells: [IslandCell]) -> [IslandCell: IslandPiece] {
        let grid = scene.grid, room = grid.room(for: kind)
        isTight = room < cells.count
        // 屋顶要么整片，要么不盖
        guard !isTight || kind.makesRows else { return [:] }
        var all: [IslandCell: IslandPiece] = [:]
        for c in cells.prefix(room) { all[c] = piece(at: c, in: grid) }
        return all
    }

    private func preview(_ cells: [IslandCell]) { scene.preview(kind == .thing && thing == nil ? [:] : pieces(at: cells)) }

    private func place(_ cells: [IslandCell]) {
        let grid = scene.grid
        guard !cells.isEmpty else {
            // 岛满了，或者那里放不了
            nope()
            guard isTight else { return }
            if quiet > 5 { say(content.lines.full.en, content.lines.full.zh) }
            quiet = 0
            return
        }
        guard kind != .thing || thing != nil else { return nope() }
        var new = grid
        for c in cells { _ = new.put(piece(at: c, in: new), at: c) }
        let homes = grid.rooms().count
        change(to: new)
        // 有方向的才马上浮出按钮，不然每放一块都冒出来
        if cells.count == 1, new.turned(cells[0]) != nil { offer(cells[0]) }
        play(noise(cells), 0.9)
        if cells.count > 1, kind.makesRows { taught(Hint.most) }
        if new.rooms().count > homes { return housed(new, near: cells[0]) }
        placed(at: cells)
    }

    /// 敲掉这一块；屋顶一次一整片。
    private func remove(_ c: IslandCell) {
        guard scene.grid[c] != nil else { return nope() }
        var new = scene.grid
        for one in new.whole(c) { _ = new.take(one) }
        ring = nil
        change(to: new)
        play("island-break", 0.9)
    }

    /// 划到的敲掉。屋顶要单独点，免得划一下整片都没了。
    private func smash(_ hit: IslandHit) {
        guard let c = hit.cell, let piece = scene.grid[c], piece.kind != .roof else { return }
        var new = scene.grid
        _ = new.take(c)
        scene.show(new)
        play("island-break", 0.7)
    }

    /// 划着敲完了：一整下算一步，撤销一次全回来。
    private func settle(from before: IslandGrid) { if scene.grid != before { remember(before) } }

    /// 放下时的声音：越高的一层越高；整片屋顶是一串；摆东西是啵的一下。
    private func noise(_ cells: [IslandCell]) -> String {
        if kind == .thing { return "island-pop" }
        return kind == .roof && cells.count > 1 ? "island-roof" : "island-put\(min(cells[0].y, 3) + 1)"
    }

    /// 给草地画花纹。
    func paintGround() {
        letGo()
        ring = nil
        isPicking = false
        tool = .build
        tone(660, 0.12, 0.1)
        paint(Paint(kind: "ground", skin: groundSkin ?? "ground", cells: []))
    }

    /// 给放好的这一块、和连着它一样的换颜色。
    private func brush(_ c: IslandCell) {
        guard let piece = scene.grid[c], piece.kind != .thing else { return nope() }
        ring = nil
        tone(660, 0.12, 0.1)
        if let skin = piece.skin { return paint(Paint(kind: piece.kind.rawValue, skin: skin, cells: [])) }
        let cells = scene.grid.alike(c)
        if hasRoomForSkin(piece.kind) { return paintNew(piece.kind, for: cells) }
        // 花纹放满了，岛上又都用着：换上手里这张
        guard let skin = held[piece.kind] ?? skins(for: piece.kind).last?.id else { return }
        var new = scene.grid
        for one in cells { new.wear(skin, at: one) }
        change(to: new)
    }

    /// before：拿起来以前的岛，撤销回到那里；平时就是现在的。
    private func change(to grid: IslandGrid, from before: IslandGrid? = nil) {
        let old = before ?? scene.grid
        guard grid != old else { return }
        scene.show(grid)
        remember(old)
    }

    private func remember(_ old: IslandGrid) {
        past = past.suffix(29) + [old]
        recount()
        save()
    }

    /// 拿走了的不算给过它。
    private func recount() {
        if let c = ring, scene.grid[c] == nil { ring = nil }
        guard var now = wish else { return }
        now.keep { scene.grid[$0] != nil }
        if now != wish { wish = now }
    }

    // MARK: 存

    private static func load(_ folder: URL?) -> IslandSave {
        guard let folder, let data = try? Data(contentsOf: folder.appendingPathComponent("island.json")) else { return IslandSave() }
        if let save = try? JSONDecoder().decode(IslandSave.self, from: data) { return save }
        // 读不出来的那份留着，不拿空的盖掉
        let aside = folder.appendingPathComponent("island-\(Int(Date().timeIntervalSince1970)).json")
        try? FileManager.default.moveItem(at: folder.appendingPathComponent("island.json"), to: aside)
        return IslandSave()
    }

    /// 每动一下就存，在后面写，不占着画面。
    private func save() {
        guard let folder else { return }
        let save = IslandSave(grid: scene.grid, skins: skins, ground: groundSkin, strange: strange, latest: latest, unfinished: unfinished)
        guard let data = try? JSONEncoder().encode(save) else { return }
        Self.writer.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? data.write(to: folder.appendingPathComponent("island.json"), options: .atomic)
        }
    }

    func close() {
        letGo()
        save()
        Self.writer.sync {}
    }

    // MARK: 说话

    /// word 是跟着它记生熟的那个词；没有就看家长定的要不要中文。
    private func say(_ en: String, _ zh: String, word: String? = nil, picture: String? = nil, again: Bool = false, waits: Bool = true) {
        var said = Teacher.Said(en: en, zh: teacher.help == .off ? nil : zh)
        if let word { said = teacher.say(en, zh, word: word, again: again, waits: waits) }
        shows.append(Show(kind: .say, en: said.en, zh: said.isLater ? nil : said.zh, picture: picture))
    }

    /// 小动物说的：中文由主播转述。
    private func say(_ words: (en: String, zh: String, told: String?), word: String? = nil, picture: String? = nil, waits: Bool = true) {
        say(words.en, words.told ?? words.zh, word: word, picture: picture, waits: waits)
    }

    private func color(of skin: String?) -> String? {
        guard let skin, let one = skins.first(where: { $0.id == skin }) else { return nil }
        return Voice.english(one.color)
    }

    private func heard(_ word: String) -> Int { book.words[word]?.heard ?? 0 }

    /// 念手里的东西："A blue door!"
    private func name(_ kind: IslandKind, color: String?, again: Bool = false) {
        guard let piece = content.piece(kind) else { return }
        name(piece.word, piece.zh, isMany: piece.isMany, color: color, picture: held[kind] ?? kind.rawValue, again: again)
    }

    private func nameThing() {
        guard let one = things.first(where: { $0.id == thing }) else { return }
        name(one.word, one.zh, isMany: false, color: one.color, picture: one.id, again: false)
    }

    private func name(_ word: String, _ zh: String, isMany: Bool, color: String?, picture: String, again: Bool) {
        let phrase = IslandWish.phrase(word, isMany: isMany, color: color)
        say(phrase.capitalizedFirst + "!", IslandWish.chinese(zh, color: color), word: word, picture: picture, again: again, waits: false)
        book.heard(word, in: "island")
        if let color { book.heard(Ladder.color(color), in: "island") }
        quiet = 0
    }

    private func greet(_ walker: IslandWalker) {
        walker.face(for: 2.4, with: "happy")
        tone(880, 0.1, 0.09)
        if wish != nil, asker === walker { return ask(walker) }
        say(IslandWish.phrase(walker.word, isMany: false, color: nil).capitalizedFirst + "!", walker.name, word: walker.word, waits: false)
        book.heard(walker.word, in: "island")
        quiet = 0
    }

    /// 刚放的那样，词和颜色。
    private var inHand: (word: String, color: String?)? {
        if kind == .thing { return things.first { $0.id == thing }.map { ($0.word, $0.color) } }
        return content.piece(kind).map { ($0.word, color(of: held[kind])) }
    }

    /// 放好了：正好是它要的就谢谢她；不是就什么也不说，不算错。一排里每块都算。
    private func placed(at cells: [IslandCell]) {
        var last: IslandWish?
        for c in cells {
            guard let now = give(at: c) else { continue }
            last = now
            if now.isGranted { break }
        }
        guard let now = last, let asker else { return }
        guard now.isGranted else {
            // 还没够：说还差几个，再等她
            asker.face(for: 3, with: "happy")
            tone(784, 0.12, 0.1)
            return askMore(asker)
        }
        let words = content.lines.thanks.filled(now.phrase, now.chinese, who: asker.name)
        asker.face(for: 3.5, with: "happy")
        endWish()
        shows.append(Show(kind: .right))
        say(words)
    }

    /// 放在这里的正好是它要的，就记上一个，返回记好以后的；不是它要的返回 nil。
    private func give(at c: IslandCell) -> IslandWish? {
        guard var now = wish, let put = inHand, now.got(put.word, color: put.color, at: c) else { return nil }
        wish = now
        wishAge = 0
        return now
    }

    private func askMore(_ walker: IslandWalker) {
        guard let wish else { return }
        say(content.lines.more.filled(wish.morePhrase, wish.moreChinese, who: walker.name), picture: wishPicture)
    }

    /// 盖好了一间房子：最近的小动物夸一句，然后进去看看。
    private func housed(_ grid: IslandGrid, near c: IslandCell) {
        let at = grid.floor(c)
        guard let room = grid.rooms().min(by: { Self.far($0, at, grid) < Self.far($1, at, grid) }),
              let walker = scene.walkers.min(by: { simd_distance($0.holder.position, at) < simd_distance($1.holder.position, at) }) else { return placed(at: [c]) }
        // 用得最多的颜色，教过的大小
        var count: [String: Int] = [:]
        for w in room.walls { if let en = color(of: grid[w]?.skin) { count[en, default: 0] += 1 } }
        let tint = count.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key, big = room.inside.count >= 9 ? "big" : "small"
        let size = heard(Ladder.size(big)) > 0 ? big : nil, house = content.house
        let phrase = IslandWish.phrase(house.word, isMany: false, color: tint, size: size), zh = IslandWish.chinese(house.zh, color: tint, size: size)
        let words = content.lines.house.filled(phrase, zh, who: walker.name)
        // 这一下也可能正好是它要的；没放够的愿望留着
        if give(at: c)?.isGranted == true { endWish() }
        walker.face(for: 2.6, with: "happy")
        shows.append(Show(kind: .sparkle))
        shows.append(Show(kind: .right))
        say(words, word: house.word, waits: false)
        book.heard(house.word, in: "island")
        later.append((2.8, { [weak self, weak walker] in
            guard let self, let walker else { return }
            self.send(walker, to: room)
        }))
    }

    private static func far(_ room: IslandGrid.Room, _ at: SIMD3<Float>, _ grid: IslandGrid) -> Float {
        room.inside.map { simd_distance(grid.floor($0), at) }.min() ?? .infinity
    }

    /// 去这间屋里睡一觉。
    private func send(_ walker: IslandWalker, to room: IslandGrid.Room) {
        let grid = scene.grid, open = grid.reach(from: walker.cell)
        let free = room.inside.filter { open[$0] != nil && grid[$0] == nil }
        guard let bed = free.max(by: { ($0.z, $0.x) < ($1.z, $1.x) }) else { return }
        walker.go(IslandPlan(aim: .sleep, goal: bed), grid: grid)
    }

    // MARK: 请她放东西

    private var nouns: [IslandWish.Noun] {
        let own = content.pieces.filter { $0.asked == true }.map { IslandWish.Noun(word: $0.word, zh: $0.zh, isMany: $0.isMany) }
        return own + things.map { IslandWish.Noun(word: $0.word, zh: $0.zh, hasColor: false) }
    }

    private func tick(_ dt: Float) {
        quiet += dt
        if isWide != scene.isWide { isWide = scene.isWide }
        if ease.add(dt) { isChanged = true }
        for i in later.indices { later[i].left -= dt }
        let due = later.filter { $0.left <= 0 }
        later.removeAll { $0.left <= 0 }
        for one in due { one.act() }
        if wish != nil {
            wishAge += dt
            if wishAge > 45 { endWish() }       // 她在忙别的，就算了
            return
        }
        untilWish -= dt
        guard untilWish <= 0, !isEmpty, !isBusy else { return }
        makeWish()
    }

    /// 自动试玩也从这里叫。
    func makeWish(_ wanted: IslandWish? = nil) {
        untilWish = 8
        let dice: (Float, Float, Float) = (.random(in: 0..<1), .random(in: 0..<1), .random(in: 0..<1))
        guard wish == nil, let walker = scene.walkers.filter({ !$0.isAsleep }).randomElement(), let new = wanted ?? IslandWish.make(nouns, heard: heard, dice: dice) else { return }
        asker = walker
        wishAge = 0
        wish = new
        ask(walker)
    }

    private func ask(_ walker: IslandWalker) {
        guard let wish else { return }
        walker.face(for: 4, with: "talk")
        if wish.done > 0 { return askMore(walker) }
        let line = wish.count > 1 || wish.isMany && wish.color == nil ? content.lines.count : content.lines.ask
        say(line.filled(wish.phrase, wish.chinese, who: walker.name), picture: wishPicture)
        book.heard(wish.word, in: "island-wish")
        if let color = wish.color { book.heard(Ladder.color(color), in: "island-wish") }
        if wish.count > 1 { book.heard(Ladder.number(wish.count), in: "island-wish") }
    }

    /// 泡泡里的小图：种类的名字，或者带来的那样。
    private var wishPicture: String? {
        guard let wish else { return nil }
        return content.pieces.first { $0.word == wish.word }?.kind ?? things.first { $0.word == wish.word }?.id
    }

    /// 点泡泡：再听一遍。
    func repeatWish() { if let asker { ask(asker) } }

    private func endWish() {
        wish = nil
        asker = nil
        untilWish = .random(in: 40...70)
    }

    // MARK: 小手示范

    private var hint: Hint
    private func taught(_ n: Int) {
        guard hint.seen < n else { return }
        hint.seen = n
        shows.append(Show(kind: .taught, count: n))
    }

    /// 头几次来，一只小手在空地上示范：按下、拖过去，就是一排。她碰一下就停；自己拖出过一排，以后不再示范。
    private struct Hint {
        static let most = 3
        var seen: Int
        private(set) var at: SIMD2<Float>?
        private var isStopped = false
        private var time: Float = 0
        private var path: (hit: IslandHit, from: SIMD2<Float>, to: SIMD2<Float>)?
        private var round = 0

        init(seen: Int) { self.seen = seen }

        mutating func stop() {
            isStopped = true
            at = nil
        }

        @MainActor
        mutating func step(_ dt: Float, _ isle: Isle) {
            guard !isStopped, seen < Self.most || path != nil else { return }
            time += dt
            guard let path else {
                guard time > 1.6, !isle.isBusy else { return }
                guard isle.tool == .build, isle.kind.makesRows, let new = Self.find(isle) else { return isStopped = true }
                self.path = new
                seen += 1
                isle.shows.append(Show(kind: .taught, count: seen))
                time = 0
                return
            }
            // 先按住一会儿，再拖；停一下，收起来，再来一遍
            if time < 1.55 {
                let t = min(max(time - 0.3, 0) / 1.2, 1), p = path.from + (path.to - path.from) * t
                at = p
                isle.rehearse(from: path.hit, to: p)
            } else if time > 2.15, at != nil {
                at = nil
                isle.scene.preview([:])
            } else if time > 2.65 {
                time = 0
                round += 1
                if round == 2 { isStopped = true }
            }
        }

        /// 画面中间找一段拖得出三块以上的空地。
        @MainActor
        private static func find(_ isle: Isle) -> (hit: IslandHit, from: SIMD2<Float>, to: SIMD2<Float>)? {
            let scene = isle.scene
            guard scene.width > 0, scene.height > 0 else { return nil }
            for y: Float in [0.55, 0.45, 0.35] {
                for x: Float in [0.35, 0.5, 0.2, 0.6] {
                    let from = SIMD2<Float>(x * scene.width, y * scene.height), to = from + SIMD2<Float>(scene.cellPoints * 3.4, 0)
                    guard let hit = scene.hit(at: from), hit.cell == nil, let end = scene.column(at: to, level: 0),
                          scene.grid.row(from: hit.beside, toX: end.x, z: end.z).count >= 3 else { continue }
                    return (hit, from, to)
                }
            }
            return nil
        }
    }

    private func rehearse(from hit: IslandHit, to point: SIMD2<Float>) {
        guard let to = scene.column(at: point, level: hit.beside.y) else { return }
        preview(scene.grid.row(from: hit.beside, toX: to.x, z: to.z))
    }

    // MARK: 要录的话

    /// 小岛上可能念到的每一句。
    static func everyLine(_ packs: [WorldPack]) -> (en: Set<String>, zh: Set<String>) {
        guard let content = IslandContent.bundled else { return ([], []) }
        let hello = content.lines.hello, full = content.lines.full
        var en: Set<String> = [hello.en, full.en], zh: Set<String> = [hello.zh, full.zh]
        let names = content.animals.compactMap { key -> (word: String, zh: String)? in
            let parts = key.split(separator: "/").map(String.init)
            guard parts.count == 2, let one = packs.first(where: { $0.id == parts[0] })?.element(parts[1]), let word = one.spoken else { return nil }
            return (word, one.chinese)
        }
        for one in names {
            en.insert(IslandWish.phrase(one.word, isMany: false, color: nil).capitalizedFirst + "!")
            zh.insert(one.zh)
        }
        func add(_ line: IslandContent.Line, _ phrase: String, _ name: String) {
            for who in names {
                let words = line.filled(phrase, name, who: who.zh)
                en.insert(words.en)
                zh.insert(words.told ?? words.zh)
            }
        }
        var nouns = content.pieces.map { IslandWish.Noun(word: $0.word, zh: $0.zh, isMany: $0.isMany) }
        for one in content.things {
            let known = Set(packs.flatMap(\.elements).filter { $0.word == one.word && $0.kind == .scenery && !$0.isMany && !$0.isBackdrop }.map(\.chinese))
            nouns += known.map { IslandWish.Noun(word: one.word, zh: $0, hasColor: false) }
        }
        var colors: [String?] = [nil, "white"]
        for one in IslandWish.colors { colors.append(one) }
        for noun in nouns {
            for color in colors {
                let phrase = IslandWish.phrase(noun.word, isMany: noun.isMany, color: color), name = IslandWish.chinese(noun.zh, color: color)
                en.insert(phrase.capitalizedFirst + "!")
                zh.insert(name)
                guard color == nil || noun.hasColor && color != "white" else { continue }
                add(content.lines.ask, phrase, name)
                add(content.lines.count, phrase, name)
                add(content.lines.thanks, phrase, name)
            }
            guard !noun.isMany else { continue }
            for n in 2...4 {
                var wish = IslandWish(word: noun.word, zh: noun.zh, isMany: false, count: n)
                add(content.lines.count, wish.phrase, wish.chinese)
                add(content.lines.thanks, wish.phrase, wish.chinese)
                for k in 1..<n {
                    _ = wish.got(noun.word, color: nil, at: IslandCell(k, 0, 0))
                    add(content.lines.more, wish.morePhrase, wish.moreChinese)
                }
            }
        }
        let house = content.house
        for color in colors {
            for size in [nil, "big", "small"] as [String?] {
                add(content.lines.house, IslandWish.phrase(house.word, isMany: false, color: color, size: size), IslandWish.chinese(house.zh, color: color, size: size))
            }
        }
        return (en, zh)
    }

    // MARK: 自动检查用

    var grid: IslandGrid { scene.grid }
    func demo(_ grid: IslandGrid) { change(to: grid) }
    func tapped(at point: SIMD2<Float>, time: Double) {
        touch(.down, finger: 0, at: point, time: time)
        touch(.up, finger: 0, at: point, time: time + 0.05)
    }
}
