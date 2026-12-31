import Foundation
import RealityKit

/// 给小动物穿衣服：她画好一件，小动物走过去换上，转一圈，说自己穿着什么；点挂着的衣服，换成以前画的哪一版都行。
/// 换哪件、怎么说是 iPad 那份 Wear.swift，怎么演照着 iPad 的 Wardrobe。没有对错，画过的都留着。
/// 画是 Kotlin 存的（worlds/_wardrobe/<世界>/<衣服>/<编号>.png），这里只记有哪几版、谁穿着什么，格式和 iPad 的 wardrobe.json 一样。
@MainActor
final class Wearing {
    struct Closet: Codable {
        struct Print: Codable, Equatable {
            let id: String
            var color: String?
        }
        var prints: [String: [Print]]?
        var outfits: [String: Wear.Outfit]?
        /// 又改过、还没点「画好了」的。
        var edited: [String]?
    }

    /// 等别的事忙完最多几秒；问完等她说几秒；衣柜没人动几秒收起来；一次摆几版；走过去最多几秒。
    private static let patience: Float = 25, pause: Float = 2.5, open: Float = 9, most = 12, walk: Float = 10

    private let pack: WorldPack
    private let teacher: Teacher
    private unowned let life: Life
    private let show: (Play.Show) -> Void
    private let file: URL?
    private var closet: Closet
    /// 有模型的："rabbit/cap"。
    private var models: Set<String> = []
    /// 每样东西用得最多的颜色，由 Play 给：衣柜里还没有的用它。
    var paint: (String) -> String? = { _ in nil }

    /// 正在台上换；Kotlin 正在出声。
    private(set) var isBusy = false
    var isVoiceBusy = false
    /// 衣柜开着：哪件、谁穿、还开几秒。
    private var rack: (garment: String, who: String, left: Float)?

    private var steps: [(Float) -> Bool] = []
    private(set) var isWaiting = false
    private var waited: Float = 0
    private var next: (() -> Void)?
    private var role: Role?
    /// 还没换到身上的那一下：被打断也直接换好。
    private var pending: String?

    init(_ pack: WorldPack, teacher: Teacher, life: Life, show: @escaping (Play.Show) -> Void) {
        (self.pack, self.teacher, self.life, self.show) = (pack, teacher, life, show)
        file = teacher.closets?.appendingPathComponent(pack.id).appendingPathComponent("wardrobe.json")
        closet = file.flatMap { SavedFile.read(Closet.self, at: $0) } ?? Closet()
    }

    private func save() {
        guard let file, let data = try? JSONEncoder().encode(closet) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: 谁穿着什么

    /// 世界装好了，have 是有哪些模型：上次穿着的接着穿。
    func enter(_ have: Set<String>) {
        models = have
        for who in life.awakeActors.map(\.element.id) where !outfit(who).pieces.isEmpty { tellOutfit(who) }
    }

    private func outfit(_ who: String) -> Wear.Outfit { closet.outfits?[who] ?? Wear.Outfit() }
    private func prints(_ garment: String) -> [Closet.Print] { closet.prints?[garment] ?? [] }

    private func set(_ outfit: Wear.Outfit, _ who: String) {
        closet.outfits = (closet.outfits ?? [:]).merging([who: outfit]) { $1 }
        save()
    }

    /// 身上就穿这几件："衣服:哪一版"。
    private func tellOutfit(_ who: String) {
        let all = outfit(who).pieces.values.filter { models.contains("\(who)/\($0.id)") }.sorted { $0.id < $1.id }
        show(Play.Show(kind: .wear, symbols: all.compactMap { pack.element($0.id)?.wear?.rawValue }, ids: [who] + all.map { "\($0.id):\($0.print ?? "")" }))
    }

    private func wearer(of garment: String) -> String? {
        let all = life.awakeActors.map(\.element.id).filter { models.contains("\($0)/\(garment)") }
        return all.first { outfit($0).isWearing(garment) } ?? all.first
    }

    private func tint(_ piece: Wear.Outfit.Piece) -> String? { prints(piece.id).first { $0.id == piece.print }?.color ?? paint(piece.id) }

    /// 谁穿着哪几件，聊天时用（iPad 的 Wardrobe.wears）。
    func wears(_ who: String) -> [Wear.Worn] {
        let outfit = outfit(who)
        return Wear.Slot.allCases.compactMap { slot -> Wear.Worn? in
            guard let piece = outfit.piece(slot), models.contains("\(who)/\(piece.id)"), let element = pack.element(piece.id), let word = element.word else { return nil }
            let color = tint(piece)
            return Wear.Worn(en: element.isMany ? Count.plural(word) : word, zh: element.chinese, color: color == nil ? "" : BuddyWire.colorName(color))
        }
    }

    // MARK: 她做了什么

    /// 正在改这一件：还没画好就退出去的，下次点「画好了」也算新的一版。
    func edited(_ garment: String) {
        guard pack.element(garment)?.wear != nil, closet.edited?.contains(garment) != true else { return }
        closet.edited = (closet.edited ?? []) + [garment]
        save()
    }

    /// 画好了一件，print 是这一版的编号。返回 false 是没改过，不用再存一张。
    func painted(_ garment: String, print: String, color: String?, isNew: Bool) -> Bool {
        guard pack.element(garment)?.wear != nil else { return false }
        let old = prints(garment).first
        let isKept = isNew || old == nil || closet.edited?.contains(garment) == true
        if isKept { keep(garment, print, color) }
        dress(garment, print: isKept ? print : old?.id)
        return isKept
    }

    private func keep(_ garment: String, _ print: String, _ color: String?) {
        closet.prints = (closet.prints ?? [:]).merging([garment: [Closet.Print(id: print, color: color)] + prints(garment)]) { $1 }
        closet.edited?.removeAll { $0 == garment }
        save()
    }

    /// 点了挂着的一件涂好的衣服：打开衣柜，没穿着就穿上最近画的那一版。print 是衣柜里还没有时用的编号，用上了返回 true，Kotlin 去存那张画。
    func tapped(_ garment: String, print: String, isFree: Bool) -> Bool {
        guard isFree, let element = pack.element(garment), element.wear != nil, life.awake.contains(garment), let who = wearer(of: garment) else { return false }
        let isFirst = prints(garment).isEmpty
        if isFirst { keep(garment, print, paint(garment)) }
        rack = (garment, who, Self.open)
        let isWorn = outfit(who).isWearing(garment)
        tellRack()
        if !isWorn { dress(garment, print: prints(garment).first?.id) }
        return isFirst
    }

    /// 衣柜里点了一版；空的是衣架，脱下来挂回去。
    func choose(_ print: String) {
        guard let rack else { return }
        self.rack?.left = Self.open
        if print.isEmpty {
            stop()
            var now = outfit(rack.who)
            now.takeOff(rack.garment)
            set(now, rack.who)
            tellOutfit(rack.who)
            tellRack()
        } else if prints(rack.garment).contains(where: { $0.id == print }) {
            dress(rack.garment, print: print)
        }
    }

    /// 衣柜的样子：ids 是哪件、身上那一版（没穿是空的）、然后是摆着的几版。空着是收起来。
    private func tellRack() {
        guard let rack else { return show(Play.Show(kind: .rack)) }
        let worn = outfit(rack.who).pieces.values.first { $0.id == rack.garment }?.print ?? ""
        let shown = prints(rack.garment).enumerated().filter { $0.offset < Self.most || $0.element.id == worn }.map(\.element.id)
        show(Play.Show(kind: .rack, ids: [rack.garment, worn] + shown))
    }

    func closeRack() {
        guard rack != nil else { return }
        rack = nil
        tellRack()
    }

    // MARK: 换上

    private func dress(_ garment: String, print: String?) {
        guard let element = pack.element(garment), let slot = element.wear, let who = wearer(of: garment) else { return }
        stop()
        let piece = Wear.Outfit.Piece(id: garment, print: print)
        var now = outfit(who)
        now.put(piece, on: slot)
        // 先记下来：还没轮到它换就退出去了，下次进来也穿着
        set(now, who)
        if rack?.garment == garment { tellRack() }
        show(Play.Show(kind: .load, ids: [who, "\(garment):\(print ?? "")"]))
        pending = who
        (isWaiting, waited) = (true, 0)
        next = { [weak self] in self?.perform(element, piece, who) }
    }

    private func change() {
        guard let who = pending else { return }
        pending = nil
        tellOutfit(who)
    }

    /// isFree：台上没别的事。mustStop：别的事上台了。
    func update(_ dt: Float, isFree: Bool, mustStop: Bool) {
        if var now = rack {
            now.left -= dt
            rack = now
            if now.left <= 0 { closeRack() }
        }
        if isWaiting, let who = pending {
            waited += dt
            let canCome = life.actor(who).map { $0.canDrop(flying: false) && ($0.script.map { !$0.isAway && !$0.isLeaping } ?? true) } ?? false
            // 等模型读好，最少一会儿
            if isFree, canCome, !isVoiceBusy, waited > 0.8 {
                isWaiting = false
                isBusy = true
                next?()
                next = nil
            } else if waited > Self.patience { stop() }
            return
        }
        guard isBusy else { return }
        if mustStop || role?.isGone == true && !steps.isEmpty { return stop() }
        while let step = steps.first {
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
    private func until(_ cue: TalkCue, most: Float = 6) {
        var left = most
        then { [weak self] dt in
            left -= dt
            if left <= 0, !cue.isGiven { self?.stop() }
            return cue.isGiven
        }
    }
    /// 等话说完，再停几秒。
    private func calm(_ seconds: Float) {
        var calm: Float = -0.3 // 话是 Kotlin 说的，晚一点才知道开口了
        then { [weak self] dt in
            calm = self?.isVoiceBusy == true ? 0 : calm + dt
            return calm >= seconds
        }
    }

    /// 走过去、转一圈换上、一问一答。
    private func perform(_ element: WorldPack.Element, _ piece: Wear.Outfit.Piece, _ who: String) {
        guard let actor = life.actor(who) else { return stop() }
        let fit = pack.shop.map { SIMD2<Float>($0.fit[0], $0.fit[1]) }
        let slow = fit.flatMap { actor.seconds(to: $0) }
        let role = Role(actor: actor, stories: life.stories, haste: slow.map { Nearby.haste(for: $0) } ?? 2)
        let there = TalkCue(), turn = TalkCue(), done = TalkCue()
        self.role = role
        life.handsOn = false
        life.stories.breakUp()
        actor.enterStage(role)
        if let fit {
            life.watch(SIMD3(fit.x, actor.entity.position.y + actor.height * 0.6, fit.y))
            role.then(.go(fit, within: Self.walk))
        }
        role.then(.face(nil), .run { _ in there.isGiven = true }, .cue(turn))
        until(there, most: Self.walk * 1.5 + 6)
        run { [weak self] in
            // 走到半路就停下来换的：镜头跟过去；到了就凑近看清楚
            if self?.life.handsOn == false { self?.life.lookAtWisher(actor) }
            role.then(.whirl(1, seconds: 0.9), .run { _ in done.isGiven = true }, .until(always: true) { _ in false })
            turn.isGiven = true
        }
        // 转到一半换上
        var half: Float = 0.45
        then { dt in
            half -= dt
            return half <= 0
        }
        run { [weak self] in
            self?.change()
            self?.show(Play.Show(kind: .sparkle, ids: [who]))
            self?.show(Play.Show(kind: .chime, ids: ["wear"]))
        }
        until(done)
        run { [weak self] in
            self?.say(Wear.question, symbols: ["questionmark"], name: "")
        }
        calm(Self.pause)
        let name = actor.element.chinese
        run { [weak self] in
            guard let self else { return }
            let color = self.tint(piece)
            self.say(Wear.wearing(element, color: color), name: name, picture: element.id)
            if let word = element.word { self.teacher.book.heard(word, in: "wear") }
            if let en = Voice.english(color) { self.teacher.book.heard(Ladder.color(en), in: "wear") }
        }
        calm(0.6)
        guard element.wear == .shoes else { return run { role.skipRest() } }
        // 新鞋子要跳一跳
        run { [weak self] in self?.say(Wear.canJump, name: name) }
        calm(1.8)
        let landed = TalkCue()
        run { [weak self] in
            self?.say(Wear.yesJump, name: name)
            self?.teacher.book.heard("say:jump", in: "wear")
            role.restart()
            role.then(.bounce(3, high: max(0.35, actor.height * 0.45)), .run { _ in landed.isGiven = true }, .until(always: true) { _ in false })
        }
        until(landed)
        calm(0.4)
    }

    private func say(_ line: Wish.Line, symbols: [String] = ["heart.fill"], name: String, picture: String? = nil) {
        let said = teacher.say(line.en, name.isEmpty ? line.zh : line.told(by: name), word: line.key, again: false, waits: false)
        show(Play.Show(kind: .say, en: said.en, zh: said.zh, symbols: symbols, ids: picture.map { [$0] } ?? []))
        teacher.book.heard(line.key, in: "wear")
    }

    /// 演完了，或者演不下去了：没换上的马上换好。
    private func finish(goesBack: Bool) {
        change()
        role?.dismiss()
        role = nil
        steps = []
        next = nil
        isWaiting = false
        guard isBusy else { return }
        isBusy = false
        show(Play.Show(kind: .over))
        if goesBack, !life.handsOn { life.overview() }
    }

    /// 她去做别的了：马上换好，让开。
    func stop() { finish(goesBack: false) }

    /// 可能说到的每一句。
    static func everyLine(_ pack: WorldPack) -> (en: Set<String>, zh: Set<String>) {
        guard !pack.garments.isEmpty else { return ([], []) }
        var lines = [Wear.question], en = Set<String>(), zh = Set<String>()
        for one in pack.garments { for hex in [nil] + PaintColor.all.map({ Optional($0.hex) }) { lines.append(Wear.wearing(one, color: hex)) } }
        lines += [Wear.canJump, Wear.yesJump]
        en = Set(lines.map(\.en))
        zh.insert(Wear.question.zh)
        for actor in pack.elements where actor.kind == .actor { zh.formUnion(lines.dropFirst().map { $0.told(by: actor.chinese) }) }
        return (en, zh)
    }
}
