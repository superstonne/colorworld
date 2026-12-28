import RealityKit
import SwiftUI

/// 它在做什么：点池塘，一只小动物跳进去游；点小火车，它爬上去睡。问一句，停一下，再说答案。
/// 去的都留在那儿接着做，她一处处点，整个游乐园就都忙起来了；再听一句动作，找是谁。
/// 没有对错，点错了只说点的那只在做什么；不理它，过一会儿自己散场。
@MainActor
final class DoingPlay {
    @MainActor
    private final class Guest {
        let id: String, role: Role
        var spot: Doing.Spot
        var trip: Outing?
        /// 绕圈走的，到了起点。
        var isLapping = false
        var isTold = false
        /// 小鸟在空中绕的圈。
        var ring: [SIMD3<Float>] = []
        init(id: String, role: Role, spot: Doing.Spot) { (self.id, self.role, self.spot) = (id, role, spot) }
        var isDoing: Bool { trip?.isDoing ?? isLapping }
    }

    /// 问完等她几秒再说答案；没人动几秒提醒一次、几秒散场；跑和走快几倍。
    private static let think = 2.2, nudge = 9.0, patience = 24.0, dash: Float = 2.8, stroll: Float = 1

    private unowned let model: AppModel
    private lazy var show = StageShow(.doing, model: model)
    private weak var world: World3D?
    private var guests: [Guest] = []
    /// 正问着是谁。
    private var wanted: Guest?
    private var hasMissed = false, isHinted = false
    /// 她又请了一只之后还没问过是谁。
    private var canAskWho = false
    private var last: String?
    /// 每处请过几回。
    private var visits: [String: Int] = [:]
    private var idle = 0.0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.doing != nil else { return }
        self.world = world
        world.doing = DoingScene(world: world)
        show.onEnd = { [weak self] in
            // 手上的东西等它们落地了自己收（DoingScene.update）
            self?.guests = []
            self?.world?.doing?.surface()
            self?.wanted = nil
            self?.last = nil
        }
    }

    func leave() {
        show.stop()
        world?.doing?.clear()
        world?.doing = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了能去的地方就请一只过去；点正在做事的那只，说它在做什么。点别的是不玩了，照平常那样；点到草地、天空是没点中，接着玩。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let doing = world.pack.doing else { return false }
        if show.isOn, let guest = guests.first(where: { $0.id == element.id }) {
            touch(guest, in: world)
            return true
        }
        guard let spot = doing.spots.first(where: { $0.by == element.id }), model.awakeIDs.contains(element.id) else {
            if show.isOn, element.isBackdrop { return true }
            show.stop()
            return false
        }
        guard show.isOn else {
            guard show.isFree, model.quest == nil, model.passage == nil, !ready(in: world).isEmpty || native(spot, in: world) != nil else { return false }
            model.worldTouched()
            guests = []
            wanted = nil
            show.begin(in: world) { [weak self] now in await self?.play(now, in: world) }
            send(to: spot, in: world)
            return true
        }
        if let guest = guests.first(where: { $0.spot == spot && !$0.role.isGone }) {
            // 刚说完又点同一处：她是想涂它
            if guest.isTold, last == spot.by {
                show.stop()
                return false
            }
            last = spot.by
            if guest.isTold { touch(guest, in: world) }
            return true
        }
        send(to: spot, in: world)
        return true
    }

    private func ready(in world: World3D) -> [String] { show.free(in: world).filter { model.awakeIDs.contains($0) } }

    /// 请一只过去：先请没事做的，都在忙就请去得最早的那只换一处。
    private func send(to spot: Doing.Spot, in world: World3D) {
        idle = 0
        wanted = nil
        canAskWho = true
        last = spot.by
        guests.removeAll { $0.role.isGone }
        let from = SIMD2(spot.from[0], spot.from[1])
        // 上得去的先来，再挑近的
        let near = ready(in: world).compactMap { id -> (id: String, far: Float)? in
            guard let actor = world.actors[id] else { return nil }
            return (id, Geo.distance(actor.spot, from) + (spot.fits == nil || spot.holds(actor.body) ? 0 : 100))
        }
        // 小鸟去飞、小鱼去游：本来就会的
        let own = native(spot, in: world)
        let count = visits[spot.by, default: 0], walker = near.min(by: { $0.far < $1.far })?.id
        if let who = Doing.isOwnTurn(count) ? own ?? walker : walker ?? own, let role = show.call(who, in: world, flying: who == own) {
            visits[spot.by] = count + 1
            let guest = Guest(id: who, role: role, spot: spot)
            guests.append(guest)
            put(guest, in: world)
        } else if let guest = guests.first(where: { $0.isTold && $0.role.actor.medium == .land }) {
            guests.removeAll { $0 === guest }
            guests.append(guest)
            if let trip = guest.trip { trip.isCalled = true } else { guest.role.restart() }
            guest.spot = spot
            put(guest, in: world)
        }
        model.sound.tone(784, 0.12, volume: 0.1)
    }

    /// 本来就会这一样、现在能来的。
    private func native(_ spot: Doing.Spot, in world: World3D) -> String? {
        world.actors.first { model.awakeIDs.contains($0.key) && Self.isOwn(spot.act, $0.value) && world.canCome($0.key, flying: true) }?.key
    }

    private static func isOwn(_ act: Doing.Act, _ actor: Actor) -> Bool { act == .fly && actor.medium == .air || act == .swim && actor.medium == .water }

    /// 走过去，开始做。
    private func put(_ guest: Guest, in world: World3D) {
        let role = guest.role, spot = guest.spot
        guest.trip = nil
        guest.isLapping = false
        guest.isTold = false
        guest.ring = []
        if Self.isOwn(spot.act, role.actor) {
            role.then(.run { $0.haste = 1.6 })
            guard spot.act == .fly else {
                let trip = Outing(spot, actor: role.actor)
                guest.trip = trip
                role.then(trip.step)
                return
            }
            let floor = world.actors.values.first { $0.medium == .land }?.home.y ?? 0, ring = Doing.circle(over: spot.from, floor: floor)
            guest.ring = ring
            role.then(.fly { _ in ring[0] }, .run { [weak guest] _ in guest?.isLapping = true })
            for k in 1..<ring.count * 12 { role.then(.fly { _ in ring[k % ring.count] }) }
            return
        }
        role.then(.run { $0.isRunning = false; $0.haste = 2 }, .go(SIMD2(spot.from[0], spot.from[1])))
        if spot.act.isLap, let way = spot.way {
            role.then(.run { [weak guest] role in
                guest?.isLapping = true
                role.isRunning = spot.act == .run
                role.haste = spot.act == .run ? Self.dash : Self.stroll
            })
            for _ in 0..<40 { for p in way { role.then(.go(SIMD2(p[0], p[1]))) } }
            return
        }
        let trip = Outing(spot, actor: role.actor)
        guest.trip = trip
        role.then(.face(spot.act == .eat || spot.holds(role.actor.body) ? spot.at.map { SIMD2($0[0], $0[2]) } : nil))
        trip.onStart = { [weak self, weak world, weak trip] in
            guard let self, let world, let trip else { return }
            let hex = self.model.store.art(world: world.pack.id, element: spot.by)?.mainColor
            if spot.act == .swim { world.doing?.dive(for: trip) }
            world.doing?.hand(trip, colors: spot.act == .eat ? [hex ?? "#ff3b30"] : hex.map { [$0] } ?? ["#ff3b30", "#ffd60a", "#0a84ff"])
        }
        role.then(trip.step)
    }

    /// 点了一只正在做事的。
    private func touch(_ guest: Guest, in world: World3D) {
        idle = 0
        guard guest.isDoing, guest.isTold else { return }
        guard let wanted else { return say(Playtime.answer(guest.spot.act), picture: guest.id) }
        guard let element = world.pack.element(guest.id), let word = element.spoken else { return }
        let isRight = guest === wanted
        if isRight || !hasMissed {
            model.book.answered(wanted.spot.act.key, correct: isRight, firstTry: !hasMissed, hinted: isHinted, picked: isRight ? nil : guest.spot.act.key, inChallenge: false)
        }
        guard isRight else {
            hasMissed = true
            return say(Playtime.answer(guest.spot.act), picture: guest.id)
        }
        self.wanted = nil
        world.sparkle(at: guest.role.actor.center, size: 0.7, colors: [])
        say(Playtime.found(word, element.chinese), picture: guest.id)
    }

    // MARK: 演

    private func play(_ now: Int, in world: World3D) async {
        while true {
            guard await show.calm(0.5, now) else { return }
            guests.removeAll { $0.role.isGone }
            if let wanted, wanted.role.isGone { self.wanted = nil }
            if let guest = guests.first(where: { $0.isDoing && !$0.isTold }) {
                await tell(guest, now, in: world)
                guard show.isGoing(now) else { return }
                continue
            }
            let isWaiting = guests.contains { !$0.isTold }, told = guests.filter(\.isTold)
            if wanted == nil, !isWaiting, canAskWho, told.count >= 2 {
                canAskWho = false
                // 不问刚说完的那只，太容易
                wanted = told.dropLast().randomElement()
                hasMissed = false
                isHinted = false
                idle = 0
                if let wanted { say(Playtime.who(wanted.spot.act), symbols: ["questionmark"]) }
                continue
            }
            // 能去的都去了，也问过了
            if wanted == nil, !isWaiting, told.count == spots(in: world).count || ready(in: world).isEmpty && told.count >= 3 { return await cheer(now, in: world) }
            idle += isWaiting ? 0 : 0.6
            if idle > Self.nudge, !isHinted {
                isHinted = true
                if let wanted {
                    say(Playtime.who(wanted.spot.act), symbols: ["questionmark"])
                    show.look(at: view(of: wanted))
                } else if let next = spots(in: world).first(where: { s in !guests.contains { $0.spot == s } }) {
                    world.glitter(next.by)
                }
            }
            if idle > Self.patience { return }
        }
    }

    private func spots(in world: World3D) -> [Doing.Spot] { (world.pack.doing?.spots ?? []).filter { model.awakeIDs.contains($0.by) } }

    /// 镜头看过去，问一句，停一下，说答案。
    private func tell(_ guest: Guest, _ now: Int, in world: World3D) async {
        show.look(at: view(of: guest))
        guard await show.pause(0.8, now) else { return }
        say(Playtime.what, symbols: ["questionmark"], picture: guest.id)
        guard await show.calm(Self.think, now), !guest.role.isGone else { return }
        say(Playtime.answer(guest.spot.act), picture: guest.id)
        guest.isTold = true
        isHinted = false
        idle = 0
        guard await show.calm(1.2, now) else { return }
        // 接着她还要点别处，要看得见整个世界
        show.lookBack()
    }

    /// 要收进画面的几处：它自己，绕圈的加上整条路。
    private func view(of guest: Guest) -> [SIMD3<Float>] {
        if !guest.ring.isEmpty { return guest.ring + guest.ring.map { $0 - SIMD3<Float>(0, 0.7, 0) } }
        let actor = guest.role.actor, at = actor.entity.position, up = SIMD3<Float>(0, actor.height + (guest.spot.act == .fly ? 0.8 : 0.3), 0)
        let side = SIMD3<Float>(0.7, 0, 0), way = (guest.spot.act.isLap ? guest.spot.way ?? [] : []).map { SIMD3<Float>($0[0], actor.home.y, $0[1]) }
        return [at, at + up, at - side, at + side] + way
    }

    private func cheer(_ now: Int, in world: World3D) async {
        let acts = guests.map(\.spot.act)
        model.say(Playtime.all(acts), symbols: ["star.fill"], waits: false)
        for guest in guests { world.sparkle(at: guest.role.actor.center, size: 0.7, colors: []) }
        for act in acts { model.book.heard(act.key, in: "doing") }
        _ = await show.calm(3, now)
    }

    private func say(_ line: Wish.Line, symbols: [String] = [], picture: String? = nil) {
        model.say(line.en, symbols: symbols, picture: picture.flatMap { model.picture(of: $0) }, word: line.key, chinese: line.zh, waits: false)
        model.book.heard(line.key, in: "doing")
    }

    // MARK: 录像用

    /// 问是谁的时候点一只。wrong：故意点别的。
    func demoAnswer(wrong: Bool = false) -> Bool {
        guard let world, let wanted, let guest = guests.first(where: { ($0 === wanted) != wrong && $0.isTold }) else { return false }
        touch(guest, in: world)
        return true
    }
    var isAsking: Bool { wanted != nil }
    /// 都到了、都说过了，可以请下一只。
    var isSettled: Bool { guests.allSatisfy { $0.isTold || $0.role.isGone } }
}
