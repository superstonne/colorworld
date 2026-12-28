import RealityKit
import SwiftUI

/// 颜色喷泉：点涂好的喷泉，一只小动物跑过来，问它是什么颜色，喷泉就喷出她给它涂的那种颜色。
/// 然后她点什么，喷泉就喷什么颜色；喷了好几种，就成了彩虹。没有对错，不理它过一会儿自己停。
@MainActor
final class SpringPlay {
    /// 问完等她几秒再说答案；没人动几秒再问一遍、几秒收场；喷了几种就算彩虹。
    private static let think = 2.2, nudge = 9.0, patience = 22.0, enough = 5

    private unowned let model: AppModel
    private lazy var show = StageShow(.spring, model: model)
    private weak var world: World3D?
    private var ask: Colors.Ask?
    private var shown: [String] = []
    private var idle = 0.0
    private var round = 0
    private var hasMissed = false, isHinted = false
    /// 刚点了一样，等话说完再问下一个。
    private var isTold = false
    private var lastGuest: String?
    /// 刚点的是喷泉自己。
    private var hasToldItself = false

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard let spring = world.pack.spring else { return }
        self.world = world
        world.spring = SpringScene(world: world, spring: spring)
        show.onEnd = { [weak self] in
            self?.ask = nil
            self?.world?.spring?.rest()
        }
    }

    func leave() {
        show.stop()
        world?.spring?.clear()
        world?.spring = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了喷泉就开始；正喷着时点什么都是问它的颜色。再点一次喷泉是不玩了，照平常那样冒出小画笔。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let spring = world.pack.spring else { return false }
        if element.id == spring.by {
            // 正问的就是喷泉自己：是在回答，不是不玩了；刚答完手快多点的一下也不算
            if show.isOn, isAsked(element, in: world) {
                tell(element, in: world)
                hasToldItself = true
                return true
            }
            if show.isOn { return hasToldItself && isTold ? true : show.quit() }
            guard show.isFree, model.quest == nil, model.passage == nil, model.awakeIDs.contains(element.id), !things(in: world).isEmpty else { return false }
            model.worldTouched()
            start(spring, in: world)
            return true
        }
        guard show.isOn else { return false }
        tell(element, in: world)
        return true
    }

    /// 现在问的是不是它，或者要的颜色它有。
    private func isAsked(_ element: WorldPack.Element, in world: World3D) -> Bool {
        switch ask {
        case .what(let thing)?: return thing.id == element.id
        case .want(let en)?: return self.thing(element, in: world)?.en == en
        case nil: return false
        }
    }

    /// 她涂过的、说得出颜色的。天空草地太大，不拿来问，她自己点到了照样说。
    private func things(in world: World3D) -> [Colors.Thing] {
        world.pack.elements.filter { !$0.isBackdrop && model.awakeIDs.contains($0.id) }.compactMap { self.thing($0, in: world) }
    }

    private func thing(_ element: WorldPack.Element, in world: World3D) -> Colors.Thing? {
        guard let word = element.spoken, let hex = model.store.art(world: world.pack.id, element: element.id)?.mainColor, Voice.english(hex) != nil else { return nil }
        return Colors.Thing(id: element.id, word: element.isMany ? Count.plural(word) : word, zh: element.chinese, hex: hex, isMany: element.isMany)
    }

    /// 说出这一样是什么颜色，喷泉跟着喷。
    private func tell(_ element: WorldPack.Element, in world: World3D) {
        idle = 0
        isTold = true
        hasToldItself = false
        guard let thing = self.thing(element, in: world), let en = thing.en, let answer = Colors.answer(thing.hex) else {
            // 还没涂的：白纸就是白色
            if !model.awakeIDs.contains(element.id) { say(Colors.blank, picture: model.picture(of: element.id)) }
            return
        }
        if case .want(let wanted)? = ask, !hasMissed || en == wanted {
            model.book.answered(Ladder.color(wanted), correct: en == wanted, firstTry: !hasMissed, hinted: isHinted, picked: en == wanted ? nil : Ladder.color(en), inChallenge: false)
            hasMissed = en != wanted
        }
        say(answer, picture: model.picture(of: element.id))
        spray(thing, in: world)
        // 要的不是这种：喷了也接着等它要的
        if case .want(let wanted)? = ask, en != wanted { return }
        ask = nil
    }

    private func spray(_ thing: Colors.Thing, in world: World3D) {
        guard let en = thing.en, let spring = world.pack.spring else { return }
        world.spring?.spray(thing.hex)
        model.sound.tone(523 * pow(2, Double([0, 2, 4, 7, 9, 12][min(shown.count, 5)]) / 12), 0.3, volume: 0.16)
        guard !shown.contains(en) else { return }
        shown.append(en)
        world.sparkle(at: SIMD3(spring.top[0], spring.top[1] + 0.3, spring.top[2]), size: 0.6, colors: [])
        show.roles.first { !$0.isGone }?.actor.hopForJoy()
    }

    // MARK: 演

    private func start(_ spring: Spring, in world: World3D) {
        shown = []
        ask = nil
        idle = 0
        isTold = false
        show.begin(in: world) { [weak self] now in await self?.play(spring, now, in: world) }
    }

    private func play(_ spring: Spring, _ now: Int, in world: World3D) async {
        await greet(spring, now, in: world)
        guard show.isGoing(now) else { return }
        // 接着她点什么就喷什么，要看得见整个世界
        show.lookBack()
        while shown.count < Self.enough {
            guard await show.calm(isTold ? 1.4 : 0.6, now) else { return }
            isTold = false
            if ask == nil {
                guard let next = Colors.next(things(in: world), shown: shown, round: round) else { break }
                round += 1
                ask = next
                hasMissed = false
                isHinted = false
                idle = 0
                put(next, in: world)
            }
            while ask != nil, !isTold {
                guard await show.pause(0.1, now) else { return }
                idle += model.voice.isBusy ? 0 : 0.1
                if idle > Self.nudge, !isHinted, let ask {
                    isHinted = true
                    point(at: ask, in: world)
                    put(ask, in: world)
                }
                if idle > Self.patience { return }
            }
        }
        await cheer(now, in: world)
    }

    /// 一只涂好的小动物跑过来，先问它自己是什么颜色。没有能来的就直接开始。
    private func greet(_ spring: Spring, _ now: Int, in world: World3D) async {
        let known = Dictionary(uniqueKeysWithValues: things(in: world).map { ($0.id, $0) })
        let free = show.free(in: world).filter { known[$0] != nil }
        guard let who = show.nearest(free, to: spring.guest, in: world, last: lastGuest).first, let thing = known[who], let role = show.call(who, in: world, to: spring.guest), let actor = world.actors[who] else { return }
        lastGuest = who
        let there = TalkCue(), spot = SIMD3<Float>(spring.guest[0], actor.home.y, spring.guest[1])
        role.then(.go(SIMD2(spot.x, spot.z), within: StageShow.walk), .face(nil), .run { _ in there.isGiven = true }, .until(always: true) { _ in false })
        let view = [spot, SIMD3<Float>(spring.top[0], spring.top[1], spring.top[2])]
        show.look(at: view)
        guard await show.arrived(there, role, now, at: spring.guest, view: view) else { return }
        // 等它走的时候她已经点了别的：不再问它
        guard shown.isEmpty else { return }
        say(Colors.question(nil), symbols: ["questionmark"], picture: model.picture(of: who))
        guard await show.calm(Self.think, now), shown.isEmpty, let answer = Colors.answer(thing.hex) else { return }
        say(answer, picture: model.picture(of: who))
        spray(thing, in: world)
        _ = await show.calm(1, now)
    }

    private func put(_ ask: Colors.Ask, in world: World3D) {
        switch ask {
        case .what(let thing):
            say(Colors.question(thing), symbols: ["questionmark"], picture: model.picture(of: thing.id))
            nudge(thing.id, in: world)
        case .want(let en):
            let who = show.roles.first { !$0.isGone }?.actor.element.id
            say(Colors.please(en), as: who, symbols: ["drop.fill"])
        }
    }

    /// 等久了：让她要点的那个闪一下。
    private func point(at ask: Colors.Ask, in world: World3D) {
        switch ask {
        case .what(let thing): nudge(thing.id, in: world)
        case .want(let en): if let one = things(in: world).first(where: { $0.en == en }) { nudge(one.id, in: world) }
        }
    }

    /// 指给她看是哪一个：东西闪一下，小动物蹦一下。
    private func nudge(_ id: String, in world: World3D) {
        world.beckon(id)
    }

    /// 都喷过了：一起冲高，把颜色说一遍。
    private func cheer(_ now: Int, in world: World3D) async {
        guard shown.count > 1, await show.calm(0.6, now) else { return }
        world.spring?.cheer()
        model.say(Colors.all(shown), symbols: ["rainbow"], waits: false)
        for en in shown { model.book.heard(Ladder.color(en), in: "spring") }
        for role in show.roles where !role.isGone { role.actor.hopForJoy() }
        guard shown.count >= Self.enough else { _ = await show.calm(2, now); return }
        guard await show.calm(0.4, now) else { return }
        say(Colors.rainbow, symbols: ["rainbow"])
        world.spring?.cheer()
        _ = await show.calm(3, now)
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "spring")
    }

    // MARK: 录像用

    /// 点一下问到的那个。wrong：故意点别的颜色。
    func demoTap(wrong: Bool = false) -> Bool {
        guard let world, let ask else { return false }
        let all = things(in: world)
        let one: Colors.Thing?
        switch ask {
        case .what(let thing): one = thing
        case .want(let en): one = all.first { ($0.en == en) != wrong }
        }
        guard let one, let element = world.pack.element(one.id) else { return false }
        tell(element, in: world)
        return true
    }
}
