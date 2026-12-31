import RealityKit
import SwiftUI

/// 照镜子：点镜子，涂好的小动物走过来，镜子里出现她画的那张。先随她点，点哪里说哪里；
/// 再问几个："How many ears does it have?" 一个一个点着数。点了别的，就说她点的是什么，再问一遍。
@MainActor
final class MirrorPlay: ObservableObject {
    /// 镜子里的样子。
    struct Look: Equatable {
        let who: String
        let picture: UIImage
    }
    /// 正在动的几处。
    struct Wiggle: Equatable {
        let id: Int
        let places: [WorldPack.BodyPart.Place]
    }

    private static let nudge = 8.0, patience = 24.0

    @Published private(set) var look: Look?
    @Published private(set) var wiggle: Wiggle?
    /// 数过的，在上面留一颗星。
    @Published private(set) var counted: [WorldPack.BodyPart.Place] = []

    private unowned let model: AppModel
    private lazy var show = StageShow(.mirror, model: model)
    private weak var world: World3D?
    private var parts: [Looks.Part] = []
    private var tints: [String: PaintChat.Tint] = [:]
    private var sheet: Sheet?
    private var ask: Looks.Ask?
    private var met: Set<String> = [], asked: Set<String> = []
    private var idle = 0.0
    private var round = 0, wiggles = 0
    private var hasMissed = false, isHinted = false
    /// 刚说了一处，等话说完再往下。
    private var isTold = false
    private var lastGuest: String?

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let mirror = world.pack.mirror else { return }
        self.world = world
        world.mirror = MirrorScene(world: world, mirror: mirror)
        show.onEnd = { [weak self] in self?.close() }
    }

    func leave() {
        show.stop()
        world?.mirror?.clear()
        world?.mirror = nil
        world = nil
    }

    func stop() { show.stop() }

    private func close() {
        look = nil
        wiggle = nil
        counted = []
        ask = nil
        sheet = nil
        parts = []
        tints = [:]
    }

    // MARK: 点镜子

    func tapped(at point: CGPoint?, over entity: Entity? = nil) -> Bool {
        guard let point, let world, model.world === world, let scene = world.mirror, model.board == nil, model.quest == nil, model.passage == nil, !model.awakening, !model.isDelivering,
              scene.isTouched(at: point, over: entity.flatMap { world.element(for: $0) }.flatMap { world.actors[$0.id] }) else { return false }
        scene.hop()
        guard show.isFree else { return true }
        model.worldTouched()
        model.sound.tone(880, 0.1, volume: 0.1)
        start(in: world)
        return true
    }

    /// 能来照镜子的：涂好的、没在忙的、部位都标好了的。
    private func guests(in world: World3D) -> [WorldPack.Element] {
        show.free(in: world).compactMap { world.pack.element($0) }.filter { model.awakeIDs.contains($0.id) && Looks.parts(of: $0).count > 1 }
    }

    private func start(in world: World3D) {
        let all = guests(in: world)
        let first = world.pack.mirror.flatMap { show.nearest(all.map(\.id), to: $0.guest, in: world, last: lastGuest).first }
        guard let guest = all.first(where: { $0.id == first }) ?? all.first else {
            // 还没有涂好的：说说这是什么，请她先去涂一只
            model.say("It's a mirror!", picture: nil, word: "mirror", chinese: "这是镜子！", waits: false)
            if let first = world.pack.elements.first(where: { $0.kind == .actor && !model.awakeIDs.contains($0.id) && Looks.parts(of: $0).count > 1 }) { world.greet(first.id) }
            return
        }
        lastGuest = guest.id
        met = []
        asked = []
        ask = nil
        idle = 0
        isTold = false
        show.begin(in: world) { [weak self] now in await self?.play(guest, now, in: world) }
    }

    // MARK: 演

    private func play(_ guest: WorldPack.Element, _ now: Int, in world: World3D) async {
        guard let mirror = world.pack.mirror, let role = show.call(guest.id, in: world, to: mirror.guest), let actor = world.actors[guest.id] else { return }
        let there = TalkCue(), spot = SIMD3<Float>(mirror.guest[0], actor.home.y, mirror.guest[1])
        role.then(.go(SIMD2(spot.x, spot.z), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        let view = [spot, world.mirror?.center ?? spot]
        show.look(at: view)
        guard await show.arrived(there, role, now, at: mirror.guest, view: view), open(guest, in: world) else { return }
        let word = guest.spoken ?? guest.id
        model.say("Look! \(Voice.itIs(word))!", picture: model.picture(of: guest.id), word: word, chinese: "看！是\(guest.chinese)！", waits: false)
        // 先随她点
        while met.count < min(Looks.free, parts.count) {
            guard await show.pause(0.1, now) else { return }
            idle += model.voice.isBusy ? 0 : 0.1
            if idle > Self.nudge { break }
        }
        for _ in 0..<Looks.asks {
            guard await show.calm(0.9, now) else { return }
            guard let next = Looks.next(parts, asked: asked, round: round) else { break }
            round += 1
            put(next)
            guard await answered(now) else { return }
        }
        guard await show.calm(0.6, now) else { return }
        actor.hopForJoy()
        model.sound.tone(784, 0.3, volume: 0.16)
        wiggle(parts.flatMap(\.places))
        model.say("Bye-bye!", word: "bye", chinese: "再见！", waits: false, as: .role(guest.id))
        _ = await show.calm(1.2, now)
    }

    private func put(_ next: Looks.Ask) {
        ask = next
        asked.insert(next.part.word)
        counted = []
        hasMissed = false
        isHinted = false
        isTold = false
        idle = 0
        say(Looks.question(next), symbols: ["questionmark"])
    }

    /// 等她答完。久了自己指给她看一遍，再久就收场。
    private func answered(_ now: Int) async -> Bool {
        while ask != nil {
            if isTold {
                // 点了别的：说完那是什么，再问一遍
                guard await show.calm(0.5, now) else { return false }
                isTold = false
                if let ask { say(Looks.question(ask), symbols: ["questionmark"]) }
            }
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle < Self.patience else { return false }
            if idle > Self.nudge, !isHinted, let ask {
                isHinted = true
                wiggle(ask.part.places)
                say(Looks.question(ask), symbols: ["questionmark"])
            }
        }
        return true
    }

    // MARK: 镜子里

    /// 镜子里换成她画的那张，看看每个部位她涂成了什么颜色。
    private func open(_ guest: WorldPack.Element, in world: World3D) -> Bool {
        guard let sheet = world.pack.sheet(for: guest), let image = model.store.texture(world: world.pack.id, element: guest.id) else { return false }
        self.sheet = sheet
        parts = Looks.parts(of: guest)
        tints = Self.dots(in: image, on: sheet).map { Self.tints(of: parts, dots: $0) } ?? [:]
        look = Look(who: guest.id, picture: UIImage(cgImage: image))
        return true
    }

    /// 每一块里都是些什么颜色的点。
    private static func dots(in image: CGImage, on sheet: Sheet) -> [Int: [SIMD3<Int>]]? {
        let scale: CGFloat = 0.25
        guard let context = Paper.makeContext(scale: scale) else { return nil }
        context.draw(image, in: Paper.bounds(context))
        // 换成一定是红绿蓝的顺序再读
        let wide = context.width, high = context.height
        var bytes = [UInt8](repeating: 0, count: wide * high * 4)
        guard let small = context.makeImage() else { return nil }
        let isRead = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let flat = CGContext(data: raw.baseAddress, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            flat.draw(small, in: CGRect(x: 0, y: 0, width: wide, height: high))
            return true
        }
        guard isRead else { return nil }
        var dots: [Int: [SIMD3<Int>]] = [:]
        for y in 0..<high {
            for x in 0..<wide {
                guard let region = sheet.region(at: CGPoint(x: (CGFloat(x) + 0.5) / scale, y: (CGFloat(y) + 0.5) / scale)) else { continue }
                let i = (y * wide + x) * 4
                dots[region, default: []].append(SIMD3(Int(bytes[i]), Int(bytes[i + 1]), Int(bytes[i + 2])))
            }
        }
        return dots
    }

    private static func tints(of parts: [Looks.Part], dots: [Int: [SIMD3<Int>]]) -> [String: PaintChat.Tint] {
        let palette = ColorBox.all.flatMap(\.colors).compactMap { c in c.en.map { (hex: c.hex, en: $0) } }
        var tints: [String: PaintChat.Tint] = [:]
        for part in parts where !part.regions.isEmpty {
            guard let hex = Looks.color(of: part.regions.flatMap { dots[$0] ?? [] }, in: palette), let en = Voice.english(hex), let zh = PaintColor.find(hex)?.spokenName else { continue }
            tints[part.word] = PaintChat.Tint(en: en, zh: zh)
        }
        return tints
    }

    /// 点了镜子里的画，纸面坐标。
    func touched(_ p: CGPoint) {
        guard show.isOn, look != nil else { return }
        idle = 0
        guard let touch = Looks.touch(p, region: sheet?.region(at: p), parts: parts) else { return }
        met.insert(touch.part.word)
        let place = touch.part.places[touch.spot]
        guard let ask else {
            // 随便点：几个一起动，说有几个
            wiggle(touch.part.places)
            return say(Looks.tell(touch.part, tint: tints[touch.part.word]))
        }
        guard touch.part == ask.part else {
            if !hasMissed { model.book.answered(PaintChat.key(ask.part.word), correct: false, firstTry: true, hinted: isHinted, picked: PaintChat.key(touch.part.word), inChallenge: false) }
            hasMissed = true
            isTold = true
            wiggle(touch.part.places)
            return say(Looks.tell(touch.part, tint: tints[touch.part.word]))
        }
        if case .count(let part) = ask {
            wiggle([place])
            guard !counted.contains(place) else { return }
            counted.append(place)
            let n = counted.count
            model.sound.tone(523 * pow(2, Double(n * 2) / 12), 0.2, volume: 0.14)
            model.say(Looks.number(n), symbols: [], chinese: Count.chinese(n) + "！", waits: false)
            guard n >= part.places.count else { return }
        }
        model.book.answered(PaintChat.key(ask.part.word), correct: true, firstTry: !hasMissed, hinted: isHinted, picked: nil, inChallenge: false)
        self.ask = nil
        wiggle(ask.part.places)
        say(Looks.tell(ask.part, tint: tints[ask.part.word]), interrupts: false)
    }

    private func wiggle(_ places: [WorldPack.BodyPart.Place]) {
        wiggles += 1
        wiggle = Wiggle(id: wiggles, places: places)
    }

    private func say(_ line: Wish.Line, symbols: [String] = [], interrupts: Bool = true) {
        model.say(line.en, symbols: symbols, picture: look?.picture, word: line.key, chinese: line.zh, waits: false, interrupts: interrupts)
        model.book.heard(line.key, in: "mirror")
    }

    // MARK: 录像用

    func demoStart() { if let world, show.isFree { start(in: world) } }

    /// 没问时挨个点；问了就点它，数的一个一个点。wrong：故意点别的。
    func demoTouch(_ step: Int, wrong: Bool = false) {
        guard look != nil, !parts.isEmpty else { return }
        guard let ask else { return touched(parts[step % parts.count].places[0].at) }
        if wrong, let other = parts.first(where: { $0 != ask.part }) { return touched(other.places[0].at) }
        if let place = ask.part.places.first(where: { !counted.contains($0) }) { touched(place.at) }
    }
}
