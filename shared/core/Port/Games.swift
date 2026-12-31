import Foundation
import RealityKit

// 小玩法（水果宴、气球游行、喷泉、潜水艇、帐篷、收拾、玩具房、迎客、电影、小故事帮忙、它在做什么）在安卓上的 App 那一头。
// 玩法本身是 ios/ColorWorld 里那几份，一个字没改；它们向 iPad 的 AppModel 要的东西，这里照样子给。

@MainActor
final class AppModel {
    /// 一张涂过的画：用得最多的颜色，活过来没有。
    struct Art { let mainColor: String?, isAwake: Bool }

    @MainActor
    final class Shelf {
        fileprivate unowned let model: AppModel
        fileprivate init(_ model: AppModel) { self.model = model }
        func art(world: String, element: String) -> Art? {
            if world == model.pack.id {
                let color = model.play.mainColor(of: element), isAwake = model.awakeIDs.contains(element)
                return isAwake || color != nil ? Art(mainColor: color, isAwake: isAwake) : nil
            }
            return model.teacher.painted[world + "/" + element].map { Art(mainColor: $0.isEmpty ? nil : $0, isAwake: true) }
        }
        func thumbnail(world: String, element: String, most: Int) -> CGImage? {
            art(world: world, element: element).map { _ in CGImage("art:\(world)/\(element)") }
        }
    }

    @MainActor
    final class Tones {
        fileprivate var show: (Play.Show) -> Void = { _ in }
        func tone(_ frequency: Double, _ seconds: Double = 0.12, volume: Float = 0.16, slide: Double? = nil) {
            show(Play.Show(kind: .tone, ids: ["\(frequency)", "\(seconds)", "\(volume)"] + (slide.map { ["\($0)"] } ?? [])))
        }
    }

    /// 有没有人在说话。刚说要念、Kotlin 还没出声的那一小会儿也算。
    @MainActor
    final class Mouth {
        fileprivate(set) var isSpeaking = false
        fileprivate var until = Date.distantPast
        var isBusy: Bool { isSpeaking || Beat.now() < until }
    }

    /// 放电影时借麦克风听一句「是」还是「不是」。
    @MainActor
    final class Ear {
        fileprivate unowned let model: AppModel
        fileprivate init(_ model: AppModel) { self.model = model }
        private var heard: (@MainActor ([String]) -> Void)?
        private var pretend: PretendEars?
        fileprivate(set) var isLent = false
        var canListen: Bool { pretend != nil || model.play.talking.canListen }
        func use(_ ears: PretendEars) { pretend = ears }

        func lend(_ words: [String], heard: @escaping @MainActor ([String]) -> Void) async -> Bool {
            guard canListen, !isLent, !model.play.talking.isActive else { return false }
            isLent = true
            self.heard = heard
            if let pretend {
                self.pretend = nil
                Task { [weak self] in
                    try? await Beat.sleep(nanoseconds: UInt64(pretend.after * 1_000_000_000))
                    self?.hear(pretend.lines)
                }
            } else { model.show(Play.Show(kind: .listen, ids: words)) }
            return true
        }
        func giveBack() {
            guard isLent else { return }
            isLent = false
            heard = nil
            model.show(Play.Show(kind: .unlisten))
        }
        /// Kotlin 听到的。没借出去返回 false。
        func hear(_ lines: [String]) -> Bool {
            guard isLent else { return false }
            if !lines.isEmpty { heard?(lines) }
            return true
        }
    }

    /// 苹果那边数据变了要报一声，界面才重画；这边每帧自己看。
    struct Bell { func send() {} }

    let objectWillChange = Bell()
    let sound = Tones(), voice = Mouth()
    private(set) lazy var store = Shelf(self)
    private(set) lazy var talk = Ear(self)
    private(set) lazy var feast = FeastPlay(model: self)
    private(set) lazy var spring = SpringPlay(model: self)
    private(set) lazy var parade = ParadePlay(model: self)
    private(set) lazy var doing = DoingPlay(model: self)
    private(set) lazy var tent = TentPlay(model: self)
    private(set) lazy var welcome = WelcomePlay(model: self)
    private(set) lazy var patrol = PatrolPlay(model: self)
    private(set) lazy var tale = TalePlay(model: self)
    private(set) lazy var tidy = TidyPlay(model: self)
    private(set) lazy var toys = ToysPlay(model: self)
    private(set) lazy var movie = MoviePlay(model: self)

    private let pack: WorldPack
    private let teacher: Teacher
    private unowned let play: Play
    private let show: (Play.Show) -> Void
    private(set) weak var world: World3D?

    init(_ pack: WorldPack, teacher: Teacher, play: Play, world: World3D, show: @escaping (Play.Show) -> Void) {
        (self.pack, self.teacher, self.play, self.show, self.world) = (pack, teacher, play, show, world)
        sound.show = show
        world.onSparkle = { show(Play.Show(kind: .sparkle, ids: [$0])) }
        spring.enter(world)
        parade.enter(world)
        doing.enter(world)
        tent.enter(world)
        welcome.enter(world)
        patrol.enter(world)
        feast.enter(world)
        tale.enter(world)
        tidy.enter(world)
        toys.enter(world)
        movie.enter(world)
    }

    /// 世界要拆了。
    func leave() {
        spring.leave()
        parade.leave()
        doing.leave()
        tent.leave()
        welcome.leave()
        patrol.leave()
        feast.leave()
        tale.leave()
        tidy.leave()
        toys.leave()
        movie.leave()
        Toy.forget()
        Beat.settle()
    }

    // MARK: 玩法要问的

    var awakeIDs: Set<String> { world?.awakeIDs ?? [] }
    var book: LanguageBook { teacher.book }
    var packs: [WorldPack] { teacher.all() }
    var voiceOn: Bool { !teacher.isSilent }
    var quest: Quest? { play.quest }
    var passage: String? { play.turns.contains(.passage) ? "door" : nil }
    var board: String? { nil }
    var awakening: Bool { world?.isAwakening ?? false }
    var isDelivering: Bool { world?.life?.wishes.isDelivering ?? false }

    var busy: Turns.Busy {
        var now = play.turns
        func add(_ one: Turns.Busy, _ isOn: Bool) { if isOn { now.insert(one) } }
        add(.held, world?.isHeld == true)
        add(.speech, voice.isBusy)
        add(.spring, spring.isBusy)
        add(.parade, parade.isBusy)
        add(.doing, doing.isBusy)
        add(.tent, tent.isBusy)
        add(.welcome, welcome.isBusy)
        add(.patrol, patrol.isBusy)
        add(.feast, feast.isBusy)
        add(.tale, tale.isBusy)
        add(.tidy, tidy.isBusy)
        add(.toys, toys.isBusy)
        add(.movie, movie.isBusy)
        return now
    }
    /// 正玩着哪一样。
    var isPlaying: Bool { spring.isBusy || parade.isBusy || doing.isBusy || tent.isBusy || isShowing }
    /// 这几样演的时候，点到别的只弹一下。
    private var isShowing: Bool { tent.isBusy || welcome.isBusy || patrol.isBusy || feast.isBusy || tale.isBusy || tidy.isBusy || toys.isBusy || movie.isBusy }

    func mustStop(_ mine: Turns.Busy) -> Bool { Turns.mustStop(mine, busy) }
    func stopAskingCan() {}
    func worldTouched() {
        focused = nil
        show(Play.Show(kind: .started))
    }
    func hasArt(in world: String) -> Bool { world == pack.id ? !awakeIDs.isEmpty : teacher.painted.keys.contains { $0.hasPrefix(world + "/") } }
    func picture(of id: String) -> UIImage? { pack.element(id) == nil ? nil : UIImage(cgImage: CGImage("art:\(pack.id)/\(id)")) }
    func smallPicture(of id: String) -> UIImage? { picture(of: id) }
    /// 她最近画的那张。
    func foodDrawing(_ food: String) -> UIImage? {
        teacher.wishes.all(in: pack.id).filter { $0.granted != nil && $0.word == food }.max { ($0.granted ?? .distantPast) < ($1.granted ?? .distantPast) }
            .map { UIImage(cgImage: CGImage("wish:\(pack.id)/\($0.id)/\(food)")) }
    }

    func say(_ text: String, symbols: [String] = [], picture: UIImage? = nil, word: String? = nil, chinese: String? = nil, told: String? = nil,
             again: Bool = false, waits: Bool = true, as who: Speaker = .host, interrupts: Bool = true) {
        guard voiceOn else { return }
        let zh = who.role == nil ? chinese : told ?? chinese
        var said = Teacher.Said(en: text)
        if let zh { said = teacher.say(text, zh, word: word ?? text, again: again, waits: waits) }
        voice.until = Beat.now().addingTimeInterval(0.8)
        show(Play.Show(kind: interrupts ? .say : .add, en: said.en, zh: said.isLater ? nil : said.zh, symbols: symbols, picture: picture?.key))
    }

    // MARK: Kotlin 那边的事

    /// 开始出声了、说完了。
    func speaking(_ isOn: Bool) { voice.isSpeaking = isOn }

    /// 上次点的是哪个还没涂的，什么时候。
    private var focused: (id: String, at: Date)?
    /// 演着的时候连点两下还没涂的，是想去涂它。
    private func wantsToPaint(_ element: WorldPack.Element) -> Bool {
        guard !element.isBackdrop, !awakeIDs.contains(element.id) else { return false }
        let isAgain = focused.map { $0.id == element.id && Beat.now().timeIntervalSince($0.at) < 4 } ?? false
        focused = (element.id, Beat.now())
        return isAgain
    }

    /// 点到一样东西，次序和 iPad 的 AppModel.tapped 一样。返回 true 是这里办了。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard quest == nil, !isDelivering, passage == nil else { return false }
        let isTaken = spring.tapped(element) || tent.tapped(element) || welcome.tapped(element) || patrol.tapped(element) || feast.tapped(element)
            || tale.tapped(element) || tidy.tapped(element) || toys.tapped(element) || movie.tapped(element) || doing.tapped(element)
        if isTaken {
            if !element.isBackdrop { world?.life?.praise(element.id) }
            return true
        }
        if parade.isBusy || isShowing {
            if wantsToPaint(element) {
                stop()
                return false
            }
            if !element.isBackdrop { world?.life?.praise(element.id) }
            return true
        }
        return false
    }

    /// 手指点在画面上的哪一处（dp），底下是哪样东西；先问台上不是元素的那几样：气球摊、飘着的气球。
    func touched(at point: CGPoint, over id: String?) -> Bool {
        if parade.tapped(at: point, over: id.flatMap { world?.actors[$0]?.entity }) || tale.tapped(at: point) { return true }
        // 点了空的地方：喷泉喷天空的颜色；别的正演着，就当没点中
        guard id == nil else { return false }
        if spring.isBusy, let sky = pack.elements.first(where: { $0.place == .sky && $0.isBackdrop }) { return spring.tapped(sky) }
        return isPlaying
    }

    /// 她去做别的了。
    func stop() {
        guard isPlaying else { return }
        spring.stop()
        parade.stop()
        doing.stop()
        tent.stop()
        welcome.stop()
        patrol.stop()
        feast.stop()
        tale.stop()
        tidy.stop()
        toys.stop()
        movie.stop()
    }

    // MARK: 下面那一排

    /// 下面摆着什么：Kotlin 只管画，点了告诉这边。没有字。
    struct Tray: Encodable, Equatable {
        struct Card: Encodable, Equatable {
            let id: String
            var picture: String?, symbol: String?, color: String?
            /// 选上了；等久了，该点的跳一下。
            var isOn = false, isHinted = false
        }
        /// fruit、faces、gifts、balloons、skills、movie、yesno、jigsaw。
        let kind: String
        var cards: [Card] = []
        var isHearing = false
        /// 拼图：那张画；每块从哪开始、家在哪（板子边长算 1）。
        var picture: String?, starts: [[Double]]?, homes: [[Double]]?
    }
    private var tray: Tray?

    private func fruit(_ all: [FeastPlay.Dish], _ hinted: String?) -> Tray? {
        all.isEmpty ? nil : Tray(kind: "fruit", cards: all.map { Tray.Card(id: $0.id, picture: $0.picture.key, isHinted: $0.id == hinted) })
    }

    private var wantedTray: Tray? {
        if let one = fruit(feast.choices, feast.hinted) ?? fruit(tale.choices, tale.hinted) ?? fruit(toys.choices, nil) { return one }
        if let jigsaw = toys.jigsaw, let picture = toys.picture {
            let cards = (0..<Jigsaw.pieces).map { Tray.Card(id: "\($0)", isOn: jigsaw.placed.contains($0), isHinted: toys.hinted == $0) }
            func spot(_ p: SIMD2<Double>) -> [Double] { [p.x, p.y] }
            return Tray(kind: "jigsaw", cards: cards, picture: picture.key, starts: (0..<Jigsaw.pieces).map { spot(jigsaw.start($0)) }, homes: (0..<Jigsaw.pieces).map { spot(Jigsaw.home($0)) })
        }
        if !tale.skills.isEmpty { return Tray(kind: "skills", cards: tale.skills.map { Tray.Card(id: $0.id, symbol: Self.symbol($0), isOn: $0 == tale.asked, isHinted: $0.id == tale.nudged) }) }
        if !tent.choices.isEmpty { return Tray(kind: "fruit", cards: tent.choices.map { Tray.Card(id: $0.id, picture: $0.picture.key, isHinted: $0.id == tent.hinted) }) }
        switch welcome.tray {
        case .faces?: return Tray(kind: "faces", cards: Feel.allCases.map { Tray.Card(id: $0.id, isHinted: $0 == welcome.hinted) })
        case .gifts?: return Tray(kind: "gifts", cards: welcome.choices.map { Tray.Card(id: $0.id, picture: $0.picture?.key, symbol: $0.gift == nil ? "music.note" : nil) })
        case nil: break
        }
        if !parade.shelf.isEmpty { return Tray(kind: "balloons", cards: parade.shelf.map { Tray.Card(id: $0, color: $0, isHinted: $0 == parade.hinted) }) }
        if !movie.cards.isEmpty {
            let chosen = Set(movie.chosen.map(\.id))
            return Tray(kind: "movie", cards: movie.cards.map { Tray.Card(id: $0.id, picture: $0.picture.key, isOn: chosen.contains($0.id)) })
        }
        if movie.isAsking {
            let cards = [true, false].map { Tray.Card(id: $0 ? "yes" : "no", symbol: $0 ? "hand.thumbsup.fill" : "hand.raised.fill", isHinted: movie.hinted == $0) }
            return Tray(kind: "yesno", cards: cards, isHearing: movie.isHearing)
        }
        return nil
    }

    private static func symbol(_ c: Command) -> String {
        switch c.move {
        case .swim: return "figure.pool.swim"
        case .fly: return "bird.fill"
        case .run: return "figure.run"
        case .walk: return "figure.walk"
        case .jump: return "hare.fill"
        default: return "star.fill"
        }
    }

    /// 每帧看一眼摆着的变了没有。
    func update() {
        let now = isPlaying ? wantedTray : nil
        guard now != tray else { return }
        tray = now
        show(Play.Show(kind: .shelf, tray: now))
    }

    func pick(_ id: String) {
        switch tray?.kind {
        case "fruit":
            if let one = feast.choices.first(where: { $0.id == id }) { feast.pick(one) }
            else if let one = tale.choices.first(where: { $0.id == id }) { tale.pick(one) }
            else if let one = toys.choices.first(where: { $0.id == id }) { toys.pick(one) }
            else if tent.choices.contains(where: { $0.id == id }) { tent.pick(id) }
        case "skills": if let one = tale.skills.first(where: { $0.id == id }) { tale.pick(one) }
        case "faces": if let one = Feel(rawValue: id) { welcome.pick(one) }
        case "gifts": if let one = welcome.choices.first(where: { $0.id == id }) { welcome.give(one) }
        case "balloons": parade.pick(id)
        case "movie": if let one = movie.cards.first(where: { $0.id == id }) { movie.pick(one) }
        case "yesno": movie.reply(id == "yes")
        default: break
        }
    }
    /// 一块拼图放在 spot（板子边长算 1），放对了返回 true。
    func drop(_ piece: Int, at spot: SIMD2<Double>) -> Bool { toys.drop(piece, at: spot) }

    // MARK: 自动试玩、检查用

    /// 这个世界里点哪几样东西会开始玩，和玩的是什么。
    var doors: [(what: String, id: String)] {
        var all: [(what: String, id: String)] = []
        func add(_ what: String, _ id: String?) { if let id { all.append((what: what, id: id)) } }
        add("spring", pack.spring?.by)
        if pack.parade != nil { all.append((what: "parade", id: "")) }
        add("doing", pack.doing?.spots.first?.by)
        add("tent", pack.tent?.by)
        add("welcome", pack.welcome?.by)
        add("patrol", pack.patrol?.by)
        add("feast", pack.feast?.by)
        add("tale", pack.tale?.by)
        add("skills", pack.tale?.skills?.by)
        for one in pack.tale?.plots ?? [] where one.by != pack.tale?.by { add("tale-" + one.by, one.by) }
        add("tidy", pack.tidy?.by)
        add("toys-show", pack.toys?.show?.by)
        add("toys-cup", pack.toys?.cup?.by)
        add("toys-gift", pack.toys?.gift?.by)
        add("toys-puzzle", pack.toys?.puzzle?.by)
        add("movie", pack.movie?.by)
        add("recall", pack.movie?.forget)
        return all
    }

    func demoStart(_ what: String) -> Bool {
        guard let one = doors.first(where: { $0.what == what }) else { return false }
        demoSpot = 0
        if one.id.isEmpty { parade.demoStart() } else if let element = pack.element(one.id) { _ = tapped(element) }
        return isPlaying
    }
    private var demoSpot = 0

    /// 替她做一步。wrong：故意做错。
    func demoStep(wrong: Bool) {
        if spring.isBusy { _ = spring.demoTap(wrong: wrong) }
        if parade.isBusy { parade.demoPick(wrong: wrong) }
        if tent.isBusy { tent.demoPick(wrong: wrong) }
        if welcome.isBusy { welcome.demoPick(wrong: wrong) }
        if feast.isBusy { feast.demoPick(wrong: wrong) }
        if toys.isBusy { toys.demoStep(wrong: wrong) }
        if movie.isBusy { movie.demoStep(wrong: wrong) }
        if patrol.isBusy, let one = patrol.demoTarget(wrong: wrong) { _ = patrol.tapped(one) }
        if tidy.isBusy, let one = tidy.demoTarget(wrong: wrong) { _ = tidy.tapped(one) }
        if tale.isBusy {
            if !tale.choices.isEmpty { tale.demoPick(wrong: wrong) }
            else if !tale.skills.isEmpty { _ = tale.demoSkill() }
            else if let one = tale.demoTarget(wrong: wrong) { _ = tale.tapped(one) }
            else { _ = tale.demoFind() }
        }
        if doing.isBusy, doing.isSettled {
            let spots = pack.doing?.spots ?? []
            if doing.isAsking { _ = doing.demoAnswer(wrong: wrong) } else if demoSpot + 1 < spots.count {
                demoSpot += 1
                if let one = pack.element(spots[demoSpot].by) { _ = doing.tapped(one) }
            }
        }
    }
}

/// 自动试玩时替她说话的假耳朵。
struct PretendEars {
    let lines: [String], after: Double
    init(_ lines: [String], after: Double) { (self.lines, self.after) = (lines, after) }
}

/// 和 iPad 的 PlayScene.swift 一样。
extension Command.Move {
    /// 站在原地一遍遍地做，够她慢慢找。
    @MainActor
    func over(for actor: Actor) -> [Step] {
        let once: [Step]
        switch self {
        case .sleep: once = [.sleep { _ in false }]
        case .spin: once = [.whirl(2, seconds: 1.8), .wait(0.5, always: true)]
        case .dance: once = [.sway(2.7), .wait(0.4, always: true)]
        default: once = [.bounce(2, high: max(0.35, actor.height * 0.55)), .wait(0.6, always: true)]
        }
        return Array(repeating: once, count: 60).flatMap { $0 }
    }
}

/// 和 iPad 的 TalkDirector.swift 一样。
extension Role {
    func then(_ more: [Step]) { for step in more { then(step) } }
}
