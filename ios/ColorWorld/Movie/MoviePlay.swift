import RealityKit
import SwiftUI

/// 放电影：下面摆出她在各个世界画过的，挑三样，讲的那只一句一句说，台上跟着演。
/// 记起来：台上冒出她的一张画，"Is it a dog?" 她点是或不是。答错了只说它是什么，再问一遍。
@MainActor
final class MoviePlay: ObservableObject {
    struct Card: Identifiable, Equatable {
        let star: Movie.Star
        let picture: UIImage
        var id: String { star.world + "/" + star.id }
        static func == (a: Card, b: Card) -> Bool { a.id == b.id }
    }

    private static let walk = 14.0, nudge = 9.0
    private static let patience = 4

    /// 下面摆着的画；空的就是收起来了。
    @Published private(set) var cards: [Card] = []
    /// 挑好了哪几张，按挑的先后。
    @Published private(set) var chosen: [Card] = []
    /// 正等她说是不是。
    @Published private(set) var isAsking = false
    /// 等久了，哪一边跳一下。
    @Published private(set) var hinted: Bool?
    /// 正听她说：麦克风开着。
    @Published private(set) var isHearing = false

    private unowned let model: AppModel
    private lazy var show = StageShow(.movie, model: model)
    private weak var world: World3D?
    private var by: String?
    private var answer: Bool?
    private var isFound = false
    /// 等她说是不是的时候开的耳朵；话说完安静了多久。
    private var ear: Task<Void, Never>?
    private var quiet = 0.0, misheard = 0
    private var idle = 0.0, nudges = 0, round = Int.random(in: 0..<4)

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let movie = world.pack.movie else { return }
        self.world = world
        world.movie = MovieScene(world: world, at: movie.at.vec3)
        show.onEnd = { [weak self] in
            guard let self else { return }
            self.closeEar()
            self.cards = []
            self.chosen = []
            self.isAsking = false
            self.hinted = nil
            self.answer = nil
            self.by = nil
            self.world?.movie?.clear()
        }
    }

    func leave() {
        show.stop()
        world?.movie?.leave()
        world?.movie = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let movie = world.pack.movie else { return false }
        if show.isOn { return element.id == by ? show.quit() : false }
        guard element.id == movie.by || element.id == movie.forget, show.isFree, model.quest == nil, model.passage == nil, world.movie != nil,
              model.awakeIDs.contains(element.id), show.free(in: world).contains(movie.who), model.awakeIDs.contains(movie.who) else { return false }
        // 猜名字全靠听，朗读关着时不玩；放电影照样能挑
        guard element.id == movie.by || model.voiceOn, hasEnough(from: world.pack) else { return false }
        model.worldTouched()
        let isMovie = element.id == movie.by
        show.begin(in: world) { [weak self] now in
            if isMovie { await self?.play(movie, now, in: world) } else { await self?.recall(movie, now, in: world) }
        }
        by = element.id
        return true
    }

    /// 挑一张；再点一次是不要它了。
    func pick(_ card: Card) {
        guard show.isOn, !isFound, cards.contains(card) else { return }
        idle = 0
        nudges = 0
        if let k = chosen.firstIndex(of: card) {
            chosen.remove(at: k)
            return
        }
        guard chosen.count < Movie.cast else { return }
        chosen.append(card)
        model.sound.tone(523 + 130 * Double(chosen.count), 0.15, volume: 0.12)
        say(Playroom.isA(card.star.word, card.star.zh), picture: card.picture)
        if chosen.count == Movie.cast { isFound = true }
    }

    /// 说是，还是不是。
    func reply(_ isYes: Bool) {
        guard show.isOn, isAsking, !isFound else { return }
        answer = isYes
        isFound = true
        isAsking = false
        hinted = nil
    }

    // MARK: 她的画

    /// 涂好了、念得出来、能单独拿出来的，做成一张；不行就是 nil。
    private func star(_ one: WorldPack.Element, in pack: WorldPack) -> Movie.Star? {
        guard !one.isBackdrop, one.isSpread != true, !one.isMany, let word = one.word, !Count.isPair(word), !Movie.family.contains(word), one.place == nil || one.place == .land || one.place == .aloft,
              let art = model.store.art(world: pack.id, element: one.id), art.isAwake else { return nil }
        let color = Voice.english(art.mainColor)
        return Movie.Star(world: pack.id, id: one.id, word: word, zh: one.chinese, color: color,
                          tone: color.flatMap { c in PaintColor.all.last { $0.en == c }?.spokenName },
                          isAlive: one.kind == .actor, can: one.can ?? [], slot: one.wear)
    }

    /// 够不够挑：先看这个世界，数到三样就停，不把每个世界的画都翻一遍。
    private func hasEnough(from here: WorldPack) -> Bool {
        var words = Set<String>()
        for pack in [here] + model.packs.filter({ $0.id != here.id }) where model.hasArt(in: pack.id) {
            for one in pack.elements {
                if let found = star(one, in: pack) { words.insert(found.word) }
                if words.count >= Movie.cast { return true }
            }
        }
        return false
    }

    /// 每个世界里画过的都翻出来，挑几张。读盘要一会儿，趁它们走过来时做，几样一歇，不卡。
    private func gather(_ now: Int) async -> [Movie.Star] {
        var all: [Movie.Star] = []
        for pack in model.packs where model.hasArt(in: pack.id) {
            for (k, one) in pack.elements.enumerated() {
                if let found = star(one, in: pack) { all.append(found) }
                if k % 4 == 3 { guard await show.pause(0.01, now) else { return [] } }
            }
        }
        return Movie.shelf(all)
    }

    private func picture(_ star: Movie.Star, most: Int) -> CGImage? { model.store.thumbnail(world: star.world, element: star.id, most: most) }

    private func deal(_ stars: [Movie.Star], _ now: Int) async -> [Card] {
        var all: [Card] = []
        for star in stars {
            if let image = picture(star, most: 256) { all.append(Card(star: star, picture: UIImage(cgImage: image))) }
            guard await show.pause(0.03, now) else { return [] }
        }
        return all
    }

    /// 第 k 样鼓成立体的，先不上台。
    private func prepare(_ star: Movie.Star, _ k: Int, in world: World3D) -> Bool {
        guard let pack = model.packs.first(where: { $0.id == star.world }), let element = pack.element(star.id), let sheet = pack.sheet(for: element),
              let image = picture(star, most: 800) else { return false }
        return world.movie?.prepare(k, sheet: sheet, picture: image) ?? false
    }

    // MARK: 放电影

    /// 请讲的那只和观众过来。there：讲的那只到了。
    private func seat(_ movie: Movie, in world: World3D) -> (teller: Role, there: TalkCue)? {
        let others = show.free(in: world).filter { $0 != movie.who && model.awakeIDs.contains($0) }.shuffled(), there = TalkCue()
        let stage = SIMD2<Float>(movie.at[0], movie.at[2])
        guard let teller = show.call(movie.who, in: world, haste: 2) else { return nil }
        teller.then(.go(SIMD2(movie.seats[0][0], movie.seats[0][1]), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        let seats = Array(movie.seats.dropFirst())
        _ = show.gather(Array(others.prefix(seats.count)), at: seats, in: world) { _, _ in [.face(stage), .until(always: true) { _ in false }] }
        let at = movie.at.vec3, floor = teller.actor.home.y
        show.look(at: [at - SIMD3<Float>(1.3, 0, 0), at + SIMD3<Float>(1.3, 2.5, 0), SIMD3<Float>(movie.seats[0][0], floor, movie.seats[0][1])])
        return (teller: teller, there: there)
    }

    /// 台上演的、要她猜的，看客不挡着。
    private func clearStage(_ movie: Movie, _ teller: Role) {
        let at = movie.at.vec3
        let sides: [Float] = [-0.7, 0, 0.7]
        show.keepClear(sides.map { at + SIMD3<Float>($0, 0.3, 0) }, keeping: teller)
    }

    private func play(_ movie: Movie, _ now: Int, in world: World3D) async {
        guard let (teller, there) = seat(movie, in: world) else { return }
        let hand = await deal(await gather(now), now)
        guard hand.count >= Movie.cast else { return }
        _ = await show.wait(for: there, teller, now, most: Self.walk)
        // 讲的那只没走到也照样开始
        guard show.isGoing(now) else { return }
        clearStage(movie, teller)
        say(Playroom.what, as: movie.who, symbols: ["questionmark"])
        chosen = []
        isFound = false
        cards = hand
        let isDone = await waitUntilFound(now) { [weak self] in self?.say(Playroom.what, as: movie.who, symbols: ["questionmark"]) }
        guard isDone else { return }
        // 让她看见第三张也选上了
        guard await show.pause(0.6, now), await show.calm(0.2, now) else { return }
        let cast = Movie.ordered(chosen.map { $0.star })
        cards = []
        chosen = []
        say(Balloons.go, as: movie.who)
        for (k, star) in cast.enumerated() {
            guard prepare(star, k, in: world), await show.pause(0.1, now) else { return }
        }
        guard await show.calm(0.3, now) else { return }
        round += 1
        for shot in Movie.script(cast, round: round) {
            world.movie?.run(shot.move)
            if case .wear(let k) = shot.move, cast[k].slot != .head { world.movie?.wearInFront(k) }
            say(shot.line, as: movie.who)
            guard await show.pause(1.9, now), await show.calm(0.5, now) else { return }
        }
        model.sound.tone(1047, 0.25, volume: 0.14)
        for one in show.roles where !one.isGone { one.actor.hopForJoy() }
        say(Movie.end, as: teller.isGone ? nil : movie.who, symbols: ["star.fill"])
        _ = await show.calm(1.5, now)
    }

    // MARK: 记起来

    private func recall(_ movie: Movie, _ now: Int, in world: World3D) async {
        guard let (teller, there) = seat(movie, in: world) else { return }
        let stars = await gather(now)
        guard stars.count >= Movie.cast else { return }
        _ = await show.wait(for: there, teller, now, most: Self.walk)
        // 讲的那只没走到也照样开始
        guard show.isGoing(now) else { return }
        clearStage(movie, teller)
        for (turn, star) in stars.shuffled().prefix(Movie.rounds).enumerated() {
            world.movie?.clear()
            guard prepare(star, 0, in: world) else { continue }
            world.movie?.run(.enter(0))
            say(Tasting.what, as: movie.who, symbols: ["questionmark"])
            guard await show.pause(0.8, now), await show.calm(0.4, now) else { return }
            let wrong = stars.filter { $0.word != star.word }.shuffled().prefix(Movie.wrongGuesses(round: turn))
            var hasMissed = false
            for guess in Array(wrong) + [star] {
                let isIt = guess.word == star.word
                while true {
                    guard let said = await ask(guess, isIt, movie.who, now) else { return }
                    if said == isIt { break }
                    // 不说错，只说它是什么，再问一遍
                    hasMissed = true
                    world.movie?.run(.act(0, .jump))
                    say(Playroom.isA(star.word, star.zh))
                    guard await show.calm(0.5, now) else { return }
                }
                say(isIt ? Movie.yes : Movie.no)
                guard await show.calm(0.3, now) else { return }
            }
            model.book.answered(star.word, correct: true, firstTry: !hasMissed, hinted: false, picked: nil, inChallenge: false)
            model.sound.tone(784, 0.15, volume: 0.12)
            world.movie?.run(.act(0, .spin))
            say(Playroom.isA(star.word, star.zh), as: movie.who)
            guard await show.pause(1.5, now), await show.calm(0.3, now) else { return }
        }
        if !teller.isGone { teller.actor.hopForJoy() }
        say(Classroom.thanks, as: movie.who, symbols: ["heart.fill"])
        _ = await show.calm(1.2, now)
    }

    /// 问一句是不是，等她点。没人理返回 nil。
    private func ask(_ guess: Movie.Star, _ isIt: Bool, _ who: String, _ now: Int) async -> Bool? {
        let line = Movie.isIt(guess)
        say(line, as: who, symbols: ["questionmark"])
        answer = nil
        truth = isIt
        isFound = false
        isAsking = true
        openEar(line, who)
        defer { closeEar() }
        let isDone = await waitUntilFound(now) { [weak self] in
            guard let self else { return }
            // 开着麦克风时说不了话：先关上，说完再听
            self.hushEar()
            self.say(line, as: who, symbols: ["questionmark"])
            if self.nudges >= 2 { self.hinted = isIt }
        }
        isAsking = false
        hinted = nil
        return isDone ? answer : nil
    }

    // MARK: 听她说

    /// 问题说完了就开始听。没开麦克风、听不了就只等她点。
    private func openEar(_ line: Wish.Line, _ who: String) {
        ear?.cancel()
        quiet = 0
        misheard = 0
        ear = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled, let self, self.isAsking, self.model.talk.canListen else { return }
                self.quiet = self.model.voice.isBusy ? 0 : self.quiet + 0.1
                guard !self.isHearing, self.quiet > 0.4 else { continue }
                let isOpen = await self.model.talk.lend(YesNo.words) { [weak self] lines in self?.heard(lines, line, who) }
                guard !Task.isCancelled, self.isAsking else { return self.model.talk.giveBack() }
                guard isOpen else { continue }
                self.isHearing = true
            }
        }
    }

    /// 听到的和答案一样就算她答了。不一样多半是听错了：不算她错，再问一遍，点按钮也行。
    private func heard(_ lines: [String], _ line: Wish.Line, _ who: String) {
        guard isAsking, !isFound, isHearing, let said = YesNo.heard(lines) else { return }
        DemoLog.step("听到：\(said ? "是" : "不是")")
        idle = 0
        if said == truth { return reply(said) }
        misheard += 1
        // 屋里太吵，老听岔：这一问就不听了，只等她点
        if misheard >= 3 { closeEar() } else { hushEar() }
        say(line, as: who, symbols: ["questionmark"])
    }

    private func hushEar() {
        quiet = 0
        isHearing = false
        model.talk.giveBack()
    }

    private func closeEar() {
        ear?.cancel()
        ear = nil
        hushEar()
    }

    // MARK: 等她

    /// 久了提醒一下，一直没人理返回 false。
    private func waitUntilFound(_ now: Int, remind: () -> Void) async -> Bool {
        idle = 0
        nudges = 0
        while !isFound {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle > Self.nudge else { continue }
            idle = 0
            nudges += 1
            if nudges >= Self.patience { return false }
            remind()
        }
        return true
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "movie")
    }

    // MARK: 录像用

    /// 替她把答案说出来（假耳朵）。
    func demoSpeak() {
        guard isAsking, !isHearing else { return }
        model.talk.use(PretendEars([truth ? "Yes it is" : "No it isn't"], after: 1.2))
    }

    /// 替她挑一张，或者答一句。wrong：故意答反。
    func demoStep(wrong: Bool) {
        if let card = cards.first(where: { !chosen.contains($0) }) { return pick(card) }
        guard isAsking, let world, let movie = world.pack.movie, by == movie.forget else { return }
        reply(wrong ? !truth : truth)
    }

    /// 正问的这个，真的是不是。
    private var truth = false
}
