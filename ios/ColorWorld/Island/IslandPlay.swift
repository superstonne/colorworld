import RealityKit
import SwiftUI
import UIKit

/// 正在涂小岛上的哪张花纹。
struct IslandPaint: Equatable {
    /// 种类的名字；地面是 ground。
    let kind: String
    let skin: String
    /// 画好了给哪几块换上；空的就只是拿在手里，接着往岛上放。
    var cells: [IslandCell] = []
}

/// 我的小岛：一块空地，她想盖什么盖什么。放和拿走的规则在 IslandGrid，画面在 IslandScene，存档在 IslandSave。
/// 这里管手里拿着什么、花纹、存档、小动物说什么。
@MainActor
final class IslandPlay: ObservableObject {
    enum Tool { case build, take, brush }

    /// 从别的世界带来的一样。
    struct Thing: Identifiable {
        /// "世界/元素"。
        let id: String
        let word: String
        let zh: String
        let size: Float
        let color: String?
        let picture: UIImage
    }

    let content: IslandContent
    let scene: IslandScene
    private weak var app: AppModel?
    private let store: IslandStore

    @Published private(set) var tool = Tool.build
    @Published private(set) var kind = IslandKind.block
    /// 手里拿着的花纹，每种各记各的；nil 是白的。
    @Published private(set) var held: [IslandKind: String] = [:]
    @Published private(set) var thing: String?
    @Published private(set) var things: [Thing] = []
    @Published private(set) var skins: [IslandSkin] = []
    /// 小图：种类的名字是白的那张，花纹的编号是她画的。
    @Published private(set) var pictures: [String: UIImage] = [:]
    @Published private(set) var isPeeking = false
    @Published private(set) var canUndo = false
    @Published private(set) var isEmpty = true
    @Published private(set) var wish: IslandWish?
    /// 正在要东西的是谁。
    private(set) var asker: IslandWalker?
    /// 刚放下、还能转方向的那块：上面浮着一个转圈的按钮，过几秒收起来。
    @Published private(set) var turning: IslandCell?
    private var turningAge: Float = 0
    private var groundSkin: String?
    /// 画板上正画着的那张。
    private var unfinished: IslandSkin?
    /// 每种最近画的是哪张。
    private var latest: [String: String] = [:]
    /// 画面降到哪一档了，见 IslandEase。
    @Published private(set) var detail = IslandEase.Level.full
    private var ease = IslandEase()
    private var past: [IslandGrid] = []
    private var strange: [IslandSave.Item] = []
    private var isClosed = false
    /// 多久以后再开口要；要了多久了；上次念名字过了多久。
    private var untilWish: Float = 25
    private var wishAge: Float = 0
    private var quiet: Float = 99
    private var clock = IslandClock()

    init(content: IslandContent, app: AppModel, works: ArtStore) {
        self.content = content
        self.app = app
        store = IslandStore(works: works)
        let save = store.load(), found = save.unpack(into: content.grid)
        scene = IslandScene(content: content, grid: content.grid)
        skins = save.skins ?? []
        latest = save.latest ?? [:]
        held = save.hands
        groundSkin = save.ground
        unfinished = save.unfinished
        strange = found.strange
        isEmpty = found.grid.pieces.isEmpty
        scene.show(found.grid, isQuiet: true)
        scene.onFrame = { [weak self] dt in self?.tick(dt) }
    }

    // MARK: 打开

    /// 画纸、小动物、带来的东西一样一样准备，不让画面卡住。
    func open() async {
        func breathe() async { try? await Task.sleep(nanoseconds: 16_000_000) }
        await breathe()
        app?.sound.prepare(Self.noises)
        // 先是岛上正用着的
        let used = Set(scene.grid.pieces.values.map { IslandScene.Look(kind: $0.kind, skin: $0.skin) })
        for kind in content.kinds {
            guard !isClosed else { return }
            dressBlank(kind)
            await breathe()
        }
        resume()
        dressGround()
        for skin in skins {
            guard !isClosed, let kind = IslandKind(rawValue: skin.kind) else { continue }
            if let image = store.picture(skin.id, square: content.square, side: 256) { pictures[skin.id] = icon(kind, image) }
            if used.contains(IslandScene.Look(kind: kind, skin: skin.id)) { dress(kind, skin.id) }
            await breathe()
        }
        findThings()
        for key in Set(scene.grid.pieces.values.compactMap(\.thing)) {
            guard !isClosed else { return }
            makeMold(key)
            await breathe()
        }
        scene.show(scene.grid, isQuiet: true)
        await invite()
        guard !isClosed, let app else { return }
        if isEmpty {
            let hello = content.lines.hello
            app.say(hello.en, chinese: hello.zh)
        }
    }

    /// 宇宙盖上来了：先歇着，马上又进来就接着动。
    func rest() {
        ease.pause()
        scene.isResting = true
        save()
    }
    func wake() { scene.isResting = false }

    /// 画板整个盖住了：岛不画也不动，手指底下的线才跟得上。
    func cover(_ on: Bool) {
        ease.pause()
        scene.root.isEnabled = !on
        scene.isResting = on
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        save()
        store.flush()
        scene.onFrame = nil
        scene.isResting = true
    }

    /// 作品清空了：不再存。
    func forget() {
        isClosed = true
        store.flush()
        scene.onFrame = nil
        scene.isResting = true
    }

    // MARK: 花纹

    private func paper(_ kind: String) -> Sheet? { content.food(kind).flatMap { Food.sheet($0) } }

    /// 白的那张，只在第一次做，之后一直留着小的。
    private static var blanks: [String: CGImage] = [:]

    private func blank(_ kind: String) -> CGImage? {
        if let known = Self.blanks[kind] { return known }
        guard let sheet = paper(kind) else { return nil }
        let isGround = kind == "ground"
        let engine = PaperEngine(artID: "island-blank", sheet: sheet, fills: isGround ? ["2": content.ground.color] : [:])
        let ink = isGround ? UIColor(hex: content.ground.line) : Toy.warm
        let image = engine.textureImage(scale: 1, ink: ink).flatMap { IslandStore.cut($0, square: content.square, side: 512) }
        Self.blanks[kind] = image
        return image
    }

    private func dressBlank(_ kind: IslandKind) {
        guard let image = blank(kind.rawValue) else { return }
        scene.dress(IslandScene.Look(kind: kind, skin: nil), with: image)
        pictures[kind.rawValue] = icon(kind, image)
    }

    /// 托盘里的小图：真实的样子，包着这张花纹。
    private func icon(_ kind: IslandKind, _ image: CGImage) -> UIImage { UIImage(cgImage: IslandIcon.draw(kind, picture: image) ?? image) }

    private func dressGround() {
        let mine = groundSkin.flatMap { store.picture($0, square: content.square, side: 512) }
        if let image = mine ?? blank("ground") { scene.dressGround(with: image) }
    }

    private func dress(_ kind: IslandKind, _ skin: String) {
        guard let image = store.picture(skin, square: content.square, side: 512) else { return }
        scene.dress(IslandScene.Look(kind: kind, skin: skin), with: image)
    }

    func skins(for kind: IslandKind) -> [IslandSkin] { skins.filter { $0.kind == kind.rawValue } }

    /// 花纹还放得下新的吗。
    func hasRoomForSkin(_ kind: IslandKind) -> Bool { skins(for: kind).count < content.mostSkins || spare(kind) != nil }

    /// 岛上没用着的一张：满了的时候让位给新的。画还存着，只是不再摆出来。撤销回去还用得着的，最后才让。
    private func spare(_ kind: IslandKind) -> IslandSkin? {
        let used = Set(scene.grid.pieces.values.compactMap(\.skin)), free = skins(for: kind).filter { !used.contains($0.id) }
        let undone = Set(past.flatMap { $0.pieces.values.compactMap(\.skin) })
        return free.first { !undone.contains($0.id) } ?? free.first
    }

    /// 让位：用着它的那几步也不能再撤回去了，不然撤回来是一块白的。
    private func retire(_ old: IslandSkin) {
        skins.removeAll { $0.id == old.id }
        pictures[old.id] = nil
        past.removeAll { $0.pieces.values.contains { $0.skin == old.id } }
        canUndo = !past.isEmpty
        let blank = content.kinds.map { IslandScene.Look(kind: $0, skin: nil) }
        let mine = skins.compactMap { one in IslandKind(rawValue: one.kind).map { IslandScene.Look(kind: $0, skin: one.id) } }
        scene.undress(besides: Set(blank + mine))
    }

    /// 画一张新花纹。cells 是画好以后换上的。
    func paintNew(_ kind: IslandKind, for cells: [IslandCell] = []) {
        guard kind != .thing, hasRoomForSkin(kind) else { return }
        paint(IslandPaint(kind: kind.rawValue, skin: String(UUID().uuidString.prefix(8)), cells: cells))
    }

    private func paint(_ paint: IslandPaint) {
        guard let app, let sheet = paper(paint.kind) else { return }
        let engine = store.open(paint.skin, sheet: sheet)
        engine.onEdit = { [weak self, weak engine] in
            guard let self, let engine else { return }
            self.note(paint, engine)
        }
        app.paint(paint, engine: engine)
    }

    /// 画了一笔：马上存。App 被关掉，画过的也在。
    private func note(_ paint: IslandPaint, _ engine: PaperEngine) {
        store.draft(paint.skin, engine: engine)
        guard unfinished?.id != paint.skin else { return }
        unfinished = IslandSkin(id: paint.skin, kind: paint.kind, color: nil)
        save()
    }

    /// 上次画到一半 App 被关掉的那张，现在收好。
    private func resume() {
        guard let one = unfinished else { return }
        unfinished = nil
        let isKnown = groundSkin == one.id || skins.contains { $0.id == one.id }
        if let sheet = paper(one.kind) {
            let engine = store.open(one.id, sheet: sheet)
            if isKnown || !engine.isBlank { _ = collect(IslandPaint(kind: one.kind, skin: one.id), engine) }
        }
        save()
    }

    /// 画板收起来了，画好了还是半路退出来都一样：画过的就留着、换上。
    func painted(_ paint: IslandPaint, engine: PaperEngine) {
        let isNew = !skins.contains { $0.id == paint.skin } && groundSkin != paint.skin
        unfinished = nil
        if isNew, engine.isBlank { return save() }
        guard let skin = collect(paint, engine), let kind = IslandKind(rawValue: paint.kind) else { return save() }
        if !paint.cells.isEmpty {
            var grid = scene.grid
            for c in paint.cells where grid[c]?.kind == kind { grid.wear(skin.id, at: c) }
            change(to: grid)
        } else {
            self.kind = kind
            tool = .build
        }
        save()
        name(kind, color: Voice.english(skin.color))
    }

    /// 收进花纹里，拿在手上。地面直接换上，返回 nil。
    private func collect(_ paint: IslandPaint, _ engine: PaperEngine) -> IslandSkin? {
        store.save(paint.skin, engine: engine)
        if paint.kind == "ground" {
            groundSkin = paint.skin
            dressGround()
            return nil
        }
        guard let kind = IslandKind(rawValue: paint.kind) else { return nil }
        let skin = IslandSkin(id: paint.skin, kind: paint.kind, color: engine.mainColor())
        if let i = skins.firstIndex(where: { $0.id == skin.id }) {
            skins[i] = skin
        } else {
            if skins(for: kind).count >= content.mostSkins, let old = spare(kind) { retire(old) }
            skins.append(skin)
        }
        if let image = store.picture(skin.id, square: content.square, side: 256) { pictures[skin.id] = icon(kind, image) }
        dress(kind, skin.id)
        held[kind] = skin.id
        latest[paint.kind] = skin.id
        return skin
    }

    // MARK: 从别的世界带来的

    /// 她在别的世界涂过的树、花这些。
    private func findThings() {
        guard let app else { return }
        var found: [Thing] = []
        for one in content.things {
            for pack in app.packs {
                guard let element = pack.elements.first(where: { $0.word == one.word && $0.kind == .scenery && !$0.isMany && !$0.isBackdrop && app.store.art(world: pack.id, element: $0.id)?.isAwake == true }),
                      let image = app.store.thumbnail(world: pack.id, element: element.id, most: 240) else { continue }
                found.append(Thing(id: pack.id + "/" + element.id, word: one.word, zh: element.chinese, size: one.size,
                                   color: Voice.english(app.store.art(world: pack.id, element: element.id)?.mainColor), picture: UIImage(cgImage: image)))
                if found.count >= Self.mostKept { break }
            }
            if found.count >= Self.mostKept { break }
        }
        things = found
    }
    private static let mostKept = 12

    private func makeMold(_ key: String) {
        guard !scene.hasMold(key), let app else { return }
        let parts = key.split(separator: "/").map(String.init)
        guard parts.count == 2, let pack = app.packs.first(where: { $0.id == parts[0] }), let element = pack.element(parts[1]), let sheet = pack.sheet(for: element) else { return }
        let size = content.things.first { $0.word == element.word }?.size ?? 0.7
        let engine = app.store.open(world: pack.id, element: element.id, sheet: sheet)
        guard let mask = Toy.mask(of: engine), let puff = Puff.make(mask: mask, size: size, skip: Toy.skip(sheet))?.thinned(by: 3.2),
              let image = engine.textureImage(scale: 0.6), let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return }
        var shape = MeshDescriptor(name: "thing")
        shape.positions = MeshBuffer(puff.positions)
        shape.normals = MeshBuffer(puff.normals)
        shape.textureCoordinates = MeshBuffer(puff.uvs)
        shape.primitives = .triangles(puff.indices)
        guard let mesh = try? MeshResource.generate(from: [shape]) else { return }
        scene.addMold(key, ModelEntity(mesh: mesh, materials: [Toon.material(replacing: PhysicallyBasedMaterial(), texture: texture)]))
    }

    // MARK: 小动物

    /// 请几只来住：她涂过的先来。
    private func invite() async {
        guard let app else { return }
        var list: [(pack: WorldPack, element: WorldPack.Element, isAwake: Bool)] = []
        for key in content.animals {
            let parts = key.split(separator: "/").map(String.init)
            guard parts.count == 2, let pack = app.packs.first(where: { $0.id == parts[0] }), let element = pack.element(parts[1]) else { continue }
            list.append((pack, element, app.store.art(world: pack.id, element: element.id)?.isAwake == true))
        }
        let order = list.filter(\.isAwake) + list.filter { !$0.isAwake }
        for one in order.prefix(content.guests) {
            let sheet = one.pack.sheet(for: one.element), lines = FurryAnimals.isWanted() ? one.pack.furLines(one.element) : nil
            let fur = sheet == nil || lines == nil ? nil : one.pack.furry(one.element)
            guard !isClosed, let file = one.element.file, let model = try? await Entity(contentsOf: fur ?? one.pack.model(file, isFine: false)), !isClosed else { continue }
            Toon.apply(to: model, hasFur: fur != nil)
            let taken = Set(scene.walkers.flatMap(\.claims))
            let m = scene.grid.margin, corner = [IslandCell(m + 2, 0, m + 8), IslandCell(m + 5, 0, m + 8), IslandCell(m + 8, 0, m + 7)][scene.walkers.count % 3]
            guard let start = scene.grid.refuge(near: corner, besides: taken),
                  let walker = IslandWalker(element: one.element, model: model, id: one.element.id, at: start, in: scene.grid) else { continue }
            let mine = one.isAwake ? app.store.thumbnail(world: one.pack.id, element: one.element.id, most: 1024) : nil
            let picture = mine ?? sheet.flatMap { PaperEngine(artID: "blank", sheet: $0).textureImage(scale: 1) }
            if let picture {
                // 长毛的身上只印鼻子和嘴，用存着的填色和笔迹重新合成，和世界里一样（World3D.picture）
                var body = picture
                if fur != nil, let sheet, let lines {
                    let engine = one.isAwake ? app.store.open(world: one.pack.id, element: one.element.id, sheet: sheet) : PaperEngine(artID: "blank", sheet: sheet)
                    body = engine.textureImage(scale: 0.64, coat: lines) ?? picture
                }
                if let texture = try? TextureResource.generate(from: body, options: .init(semantic: .color)) { walker.wear(texture) }
                let look = Cast.load(one.pack.url("cast.json"))?.roles[one.element.id] ?? Cast.Role()
                app.join(walker.id, picture: UIImage(cgImage: picture), look: look)
            }
            scene.welcome(walker)
            try? await Task.sleep(nanoseconds: 60_000_000)
        }
    }

    // MARK: 按钮

    func choose(_ kind: IslandKind) {
        let again = self.kind == kind && tool == .build
        self.kind = kind
        tool = .build
        if kind == .thing, thing == nil { thing = things.first?.id }
        app?.sound.tone(700, 0.08, volume: 0.08)
        if kind != .thing { name(kind, color: color(of: held[kind]), again: again) } else { nameThing() }
    }

    func hold(_ skin: String?, of kind: IslandKind) {
        held[kind] = skin
        tool = .build
        if let skin, !scene.isDressed(IslandScene.Look(kind: kind, skin: skin)) { dress(kind, skin) }
        app?.sound.tone(760, 0.08, volume: 0.08)
        name(kind, color: color(of: skin))
    }

    func hold(thing id: String) {
        thing = id
        kind = .thing
        tool = .build
        app?.sound.tone(760, 0.08, volume: 0.08)
        nameThing()
    }

    /// 锤子和画笔：再点一次就放下，回到搭建。
    func toggle(_ wanted: Tool) {
        tool = tool == wanted ? .build : wanted
        turning = nil
        app?.sound.tone(tool == .build ? 620 : 520, 0.09, volume: 0.09)
    }

    func peek() {
        isPeeking.toggle()
        scene.isPeeking = isPeeking
        app?.sound.tone(isPeeking ? 880 : 660, 0.12, volume: 0.08)
    }

    func undo() {
        guard let last = past.popLast() else { return }
        canUndo = !past.isEmpty
        app?.sound.play("island-pop", volume: 0.6)
        scene.show(last)
        isEmpty = last.pieces.isEmpty
        recount()
        save()
    }

    // MARK: 点岛上

    func tapped(at point: SIMD2<Float>) {
        if tool != .take, let walker = scene.walker(at: point) { return greet(walker) }
        guard let hit = scene.hit(at: point) else { return }
        switch tool {
        case .build: if let c = hit.cell, canTurn(c, hit) { turn(c) } else { build(at: hit) }
        case .take: take(hit)
        case .brush: brush(hit)
        }
    }

    /// 点有方向的东西就是转它。点门的顶上、拿着屋顶点门，还是盖上去。
    private func canTurn(_ c: IslandCell, _ hit: IslandHit) -> Bool {
        guard scene.grid.turned(c) != nil else { return false }
        return scene.grid[c]?.kind != .door || !hit.isTop && kind != .roof
    }

    /// 转一格。能一直点下去，转一圈就回来了。
    func turn(_ c: IslandCell) {
        guard let to = scene.grid.turned(c) else { return }
        var new = scene.grid
        new.turn(c, to: to)
        change(to: new)
        offerTurn(c)
        app?.sound.play("island-turn", volume: 0.9)
    }

    private func offerTurn(_ c: IslandCell) {
        turningAge = 0
        let one = scene.grid.turned(c) == nil ? nil : c
        if turning != one { turning = one }
    }

    /// 按住一会儿，和拿着画笔点一下一样。
    func pressed(at point: SIMD2<Float>) {
        if let hit = scene.hit(at: point) { brush(hit) }
    }

    func canPaint(at point: SIMD2<Float>) -> Bool {
        guard let hit = scene.hit(at: point) else { return false }
        return hit.cell.map { scene.grid[$0]?.kind != .thing } ?? true
    }

    private func nope() { app?.sound.tone(330, 0.12, volume: 0.07, slide: 300) }

    private func build(at hit: IslandHit) {
        let grid = scene.grid, cells = grid.spots(for: kind, at: hit)
        guard !cells.isEmpty else { return nope() }
        guard grid.room(for: kind) >= cells.count else {
            nope()
            let full = content.lines.full
            if quiet > 5 { app?.say(full.en, chinese: full.zh) }
            quiet = 0
            return
        }
        if kind == .thing {
            guard let thing else { return nope() }
            makeMold(thing)
        } else if let skin = held[kind], !scene.isDressed(IslandScene.Look(kind: kind, skin: skin)) {
            dress(kind, skin)
        }
        var new = grid
        for c in cells {
            new.put(IslandPiece(kind: kind, turn: new.turn(for: kind, at: c, away: scene.away), skin: kind == .thing ? nil : held[kind], thing: kind == .thing ? thing : nil), at: c)
        }
        let homes = grid.rooms().count
        change(to: new)
        offerTurn(cells[0])
        app?.sound.play(noise(cells), volume: 0.9)
        if new.rooms().count > homes { return housed(new, near: cells[0]) }
        placed(at: cells[0])
    }

    private func take(_ hit: IslandHit) {
        guard let c = hit.cell else { return nope() }
        var new = scene.grid
        for one in new.whole(c) { new.take(one) }
        change(to: new)
        app?.sound.play("island-break", volume: 0.9)
    }

    /// 放下时的声音：越高的一层越高；整片屋顶是一串；摆东西是啵的一下。
    private func noise(_ cells: [IslandCell]) -> String {
        if kind == .thing { return "island-pop" }
        return kind == .roof && cells.count > 1 ? "island-roof" : "island-put\(min(cells[0].y, 3) + 1)"
    }
    /// 见 ios/tools/island/sounds.py。
    static let noises = ["put1", "put2", "put3", "put4", "roof", "break", "turn", "pop"].map { "island-" + $0 }

    private func brush(_ hit: IslandHit) {
        guard let c = hit.cell, let piece = scene.grid[c] else { return paint(IslandPaint(kind: "ground", skin: groundSkin ?? "ground")) }
        guard piece.kind != .thing else { return nope() }
        app?.sound.tone(660, 0.12, volume: 0.1)
        if let skin = piece.skin { return paint(IslandPaint(kind: piece.kind.rawValue, skin: skin)) }
        let cells = scene.grid.alike(c)
        if hasRoomForSkin(piece.kind) { return paintNew(piece.kind, for: cells) }
        // 花纹放满了，岛上又都用着：换上手里这张
        guard let skin = held[piece.kind] ?? skins(for: piece.kind).last?.id else { return }
        var new = scene.grid
        for one in cells { new.wear(skin, at: one) }
        change(to: new)
    }

    private func change(to grid: IslandGrid) {
        guard grid != scene.grid else { return }
        past = past.suffix(29) + [scene.grid]
        canUndo = true
        scene.show(grid)
        isEmpty = grid.pieces.isEmpty
        recount()
        save()
    }

    /// 拿走了的不算给过它。
    private func recount() {
        if let c = turning, scene.grid.turned(c) == nil { turning = nil }
        guard var now = wish else { return }
        now.keep { scene.grid[$0] != nil }
        if now != wish { wish = now }
    }

    private func save() {
        store.keep(IslandSave(grid: scene.grid, skins: skins, ground: groundSkin, strange: strange, latest: latest, unfinished: unfinished))
    }

    // MARK: 说话

    private func color(of skin: String?) -> String? {
        skin.flatMap { id in skins.first { $0.id == id } }.flatMap { Voice.english($0.color) }
    }

    private func heard(_ word: String) -> Int { app?.book.words[word]?.heard ?? 0 }

    /// 念手里的东西："A blue door!"
    private func name(_ kind: IslandKind, color: String?, again: Bool = false) {
        guard let app, let piece = content.piece(kind) else { return }
        say(piece.word, piece.zh, isMany: piece.isMany, color: color, picture: held[kind].flatMap { pictures[$0] } ?? pictures[kind.rawValue], again: again, app)
    }

    private func nameThing() {
        guard let app, let one = things.first(where: { $0.id == thing }) else { return }
        say(one.word, one.zh, isMany: false, color: one.color, picture: one.picture, again: false, app)
    }

    private func say(_ word: String, _ zh: String, isMany: Bool, color: String?, picture: UIImage?, again: Bool, _ app: AppModel) {
        let phrase = IslandWish.phrase(word, isMany: isMany, color: color)
        app.say(phrase.capitalizedFirst + "!", picture: picture, word: word, chinese: IslandWish.chinese(zh, color: color), again: again, waits: false)
        app.book.heard(word, in: "island")
        if let color { app.book.heard(Ladder.color(color), in: "island") }
        quiet = 0
    }

    private func greet(_ walker: IslandWalker) {
        walker.face(for: 2.4, with: "happy")
        app?.sound.tone(880, 0.1, volume: 0.09)
        if wish != nil, asker === walker { return ask(walker) }
        app?.say(IslandWish.phrase(walker.word, isMany: false, color: nil).capitalizedFirst + "!", word: walker.word, chinese: walker.name, waits: false)
        app?.book.heard(walker.word, in: "island")
        quiet = 0
    }

    /// 刚放的那样，词和颜色。
    private var inHand: (word: String, color: String?)? {
        if kind == .thing { return things.first { $0.id == thing }.map { ($0.word, $0.color) } }
        return content.piece(kind).map { ($0.word, color(of: held[kind])) }
    }

    /// 放好一样：正好是它要的就谢谢她；不是就什么也不说，不算错。
    private func placed(at c: IslandCell) {
        guard let now = give(at: c), let asker else { return }
        guard now.isGranted else {
            // 还没够：说还差几个，再等她
            asker.face(for: 3, with: "happy")
            app?.sound.tone(784, 0.12, volume: 0.1)
            return askMore(asker)
        }
        let words = content.lines.thanks.filled(now.phrase, now.chinese, who: asker.name)
        asker.face(for: 3.5, with: "happy")
        endWish()
        app?.sound.right()
        app?.say(words.en, chinese: words.zh, told: words.told, as: .role(asker.id))
    }

    /// 放在这里的正好是它要的，就记上一个，返回记好以后的；不是它要的返回 nil。
    private func give(at c: IslandCell) -> IslandWish? {
        guard var now = wish, let put = inHand, now.got(put.word, color: put.color, at: c) else { return nil }
        wish = now
        wishAge = 0
        return now
    }

    private func askMore(_ walker: IslandWalker) {
        guard let app, let wish else { return }
        let words = content.lines.more.filled(wish.morePhrase, wish.moreChinese, who: walker.name)
        app.say(words.en, picture: wishPicture, chinese: words.zh, told: words.told, as: .role(walker.id))
    }

    /// 盖好了一间房子：最近的小动物夸一句，然后进去看看。
    private func housed(_ grid: IslandGrid, near c: IslandCell) {
        let at = grid.floor(c)
        guard let app, let room = grid.rooms().min(by: { a, b in Self.far(a, at, grid) < Self.far(b, at, grid) }),
              let walker = scene.walkers.min(by: { simd_distance($0.holder.position, at) < simd_distance($1.holder.position, at) }) else { return placed(at: c) }
        // 用得最多的颜色，教过的大小
        var count: [String: Int] = [:]
        for w in room.walls { if let en = color(of: grid[w]?.skin) { count[en, default: 0] += 1 } }
        let tint = count.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key, big = room.inside.count >= 9 ? "big" : "small"
        let size = heard(Ladder.size(big)) > 0 ? big : nil, house = content.house
        let words = content.lines.house.filled(IslandWish.phrase(house.word, isMany: false, color: tint, size: size),
                                               IslandWish.chinese(house.zh, color: tint, size: size), who: walker.name)
        // 这一下也可能正好是它要的；没放够的愿望留着
        if give(at: c)?.isGranted == true { endWish() }
        walker.face(for: 2.6, with: "happy")
        app.sparkle()
        app.sound.right()
        app.say(words.en, word: house.word, chinese: words.zh, told: words.told, waits: false, as: .role(walker.id))
        app.book.heard(house.word, in: "island")
        Task { [weak self, weak walker] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard let self, let walker, !self.isClosed else { return }
            self.send(walker, to: room)
        }
    }

    private static func far(_ room: IslandGrid.Room, _ at: SIMD3<Float>, _ grid: IslandGrid) -> Float {
        room.inside.map { simd_distance(grid.floor($0), at) }.min() ?? .infinity
    }

    /// 去这间屋里睡一觉。
    @discardableResult
    func send(_ walker: IslandWalker, to room: IslandGrid.Room) -> Bool {
        let open = scene.grid.reach(from: walker.cell)
        guard let bed = room.inside.filter({ open[$0] != nil && scene.grid[$0] == nil }).max(by: { ($0.z, $0.x) < ($1.z, $1.x) }) else { return false }
        walker.go(IslandPlan(aim: .sleep, goal: bed), grid: scene.grid)
        return true
    }

    // MARK: 请她放东西

    private var nouns: [IslandWish.Noun] {
        content.pieces.filter { $0.asked == true }.map { IslandWish.Noun(word: $0.word, zh: $0.zh, isMany: $0.isMany) }
            + things.map { IslandWish.Noun(word: $0.word, zh: $0.zh, hasColor: false) }
    }

    private func tick(_ dt: Float) {
        quiet += dt
        clock.add(dt, work: scene.work)
        if turning != nil {
            turningAge += dt
            if turningAge > 5 { turning = nil }
        }
        // 演示时不自己降，每次量的才能比；录像最后会专门降下来量
        if !Demo.isOn, ease.add(dt) { lower(to: ease.level) }
        if wish != nil {
            wishAge += dt
            if wishAge > 45 { endWish() }       // 她在忙别的，就算了
            return
        }
        untilWish -= dt
        guard untilWish <= 0, !isEmpty, let app, app.isIslandClear else { return }
        makeWish()
    }

    /// 演示录像也从这里叫。
    func makeWish(_ wanted: IslandWish? = nil, by who: IslandWalker? = nil) {
        untilWish = 8
        guard wish == nil, let walker = who ?? scene.walkers.filter({ !$0.isAsleep }).randomElement(),
              let new = wanted ?? IslandWish.make(nouns, heard: heard, dice: (.random(in: 0..<1), .random(in: 0..<1), .random(in: 0..<1))) else { return }
        asker = walker
        wishAge = 0
        wish = new
        ask(walker)
    }

    private func ask(_ walker: IslandWalker) {
        if let wish, wish.done > 0 {
            walker.face(for: 4, with: "talk")
            return askMore(walker)
        }
        guard let app, let wish else { return }
        let line = wish.count > 1 || wish.isMany && wish.color == nil ? content.lines.count : content.lines.ask
        let words = line.filled(wish.phrase, wish.chinese, who: walker.name)
        walker.face(for: 4, with: "talk")
        app.say(words.en, picture: wishPicture, chinese: words.zh, told: words.told, as: .role(walker.id))
        app.book.heard(wish.word, in: "island-wish")
        if let color = wish.color { app.book.heard(Ladder.color(color), in: "island-wish") }
        if wish.count > 1 { app.book.heard(Ladder.number(wish.count), in: "island-wish") }
    }

    /// 泡泡里的小图和颜色。
    var wishPicture: UIImage? {
        guard let wish else { return nil }
        if let piece = content.pieces.first(where: { $0.word == wish.word }) { return pictures[piece.kind] }
        return things.first { $0.word == wish.word }?.picture
    }
    var wishColor: String? { wish?.color.flatMap(IslandWish.paint)?.hex }

    func repeatWish() { if let asker { ask(asker) } }

    private func endWish() {
        wish = nil
        asker = nil
        untilWish = .random(in: 40...70)
    }

    // MARK: 演示和量快慢

    func lower(to level: IslandEase.Level) {
        guard level != detail else { return }
        detail = level
        scene.isBare = level >= .bare
    }

    /// 录像时直接让它算了。
    func dropWish() { endWish() }

    /// 最近这段时间一帧要多久。
    var pace: String { clock.text }
    func resetPace() { clock = IslandClock() }

    /// 直接换成一整座岛（演示录像用），能撤销。
    func demo(_ grid: IslandGrid) { change(to: grid) }
    /// 带来的东西都先做好，直接换整座岛时才摆得出来。
    func promoMolds() { things.forEach { makeMold($0.id) } }
}

/// 数一数每帧花多久。
struct IslandClock {
    private var frames = 0
    private var sum: Float = 0
    private var worst: Float = 0
    /// 其中我们自己的代码最久的一次（秒）；剩下的是在等显卡和系统。
    private var work: Double = 0
    private var slow = 0

    mutating func add(_ dt: Float, work: Double = 0) {
        self.work = max(self.work, work)
        frames += 1
        sum += dt
        worst = max(worst, dt)
        if dt > 1 / 25 { slow += 1 }
    }

    var text: String {
        guard frames > 0, sum > 0 else { return "没有画面" }
        return "每秒 \(Int((Float(frames) / sum).rounded())) 帧，最慢一帧 \(Int(worst * 1000)) 毫秒（小岛自己的代码最多占 \(String(format: "%.1f", work * 1000)) 毫秒），\(frames) 帧里慢的 \(slow) 帧"
    }
}
