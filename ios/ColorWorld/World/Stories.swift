import RealityKit
import UIKit

/// 小故事：涂好的动物自己排队过桥、去水边看小鱼跳、在树下打盹、一只接一只问好，演完接着过日子。
/// 谁演、走到哪写在内容包的 stories.json（见 StoryPlan），这里只管怎么演。
/// 点到正在演的动物，它照样停下来看孩子、开心一下，再接着演。
/// 不和别的玩法抢动物：涂色接力、许愿、守护者挑战时不开始；该许愿了先让许愿，正在演的早点散场。
/// 数字和浏览器试玩版 playground/src/stories.js 一致。
@MainActor
final class Stories {
    typealias Kind = StoryPlan.Kind

    /// 打开世界后、两个故事之间歇几秒；刚涂好桥、河、树，最多过几秒就演；一个故事最多几秒。
    private static let first: ClosedRange<Float> = 5...8, every: ClosedRange<Float> = 7...14, soon: Float = 4, limit: Float = 150
    /// 过桥时脚步快几倍；小鱼赶过来时快几倍；大家睡几秒；叫声多大。
    private static let brisk: Float = 1.45, dart: Float = 2.2, nap: ClosedRange<Float> = 7...10, voice: Float = 0.22

    /// 一个故事里大家共用的记号。只记数，不抓住动物。
    private final class Act {
        var here = 0, top = 0, over = 0, down = 0, turn = 0
        var isSeen = false, isDone = false, isUp = false
        var wet: Set<String> = []
        /// 没有小鱼、没有蝴蝶时，到这个时间就不等了。
        var enough: Float?
    }

    private unowned let world: World3D
    private let plan: StoryPlan?
    private let bits: StoryBits
    /// 家长区的开关。关掉时正在演的会演完。
    var isOn = false
    /// 界面那边现在方不方便开始。
    var mayStart: (() -> Bool)?
    /// 有小动物等着许愿、界面那边也方便：正在演的早点散场。
    var isWishWaiting: (() -> Bool)?
    /// 有没有别的正事在等：等一会儿就散，还是马上散。
    enum Hurry { case no, soon, now }
    var isSomeoneWaiting: (() -> Hurry)?
    /// 有要演的小任务在等：演了一会儿就早点散场，动物才腾得出来。
    var isTaskWaiting = false
    private static let enough: Float = 20
    /// 早点散场：地上的马上接着过日子，桥上的就地掉头走回来。
    private(set) var isClosing = false
    private(set) var now: Kind?
    /// 正在演的。排在最前面的 teamSize 个是一队，后面是来帮忙的。
    private(set) var roles: [Role] = []
    private var teamSize = 0
    private var age: Float = 0
    private var gap = Float.random(in: Stories.first)
    private var bag = StoryBag()
    private var wish: Kind?
    private var known: Set<String>?

    init(world: World3D) {
        self.world = world
        plan = StoryPlan.load(folder: world.pack.folder)
        bits = StoryBits(root: world.root, isLush: { [weak world] in world?.lush != nil })
    }

    var isPlaying: Bool { now != nil }
    /// 有东西正在活过来：演着的也先站住，不走到镜头前面。
    var isHolding: Bool { world.isMakingRoom }
    var kinds: [Kind] { plan?.kinds ?? [] }
    /// 镂空的栏杆是哪个元素。
    var rail: String? { plan?.bridge?.rail }
    /// 过桥的路，从这头到那头，小人也走这条。没有桥就是空的。
    var bridgeWay: [SIMD3<Float>] { plan?.bridge?.way.map(\.vec3) ?? [] }
    /// 孩子在哪边。
    var child: SIMD2<Float> { SIMD2(world.eye.x, world.eye.z) }

    // MARK: 开始和结束

    /// 现在演这个；人不够就返回 false。
    @discardableResult
    func start(_ kind: Kind) -> Bool {
        guard now == nil, let plan else { return false }
        let isStarted: Bool
        switch kind {
        case .bridge: if let part = plan.bridge { isStarted = crossBridge(part) } else { isStarted = false }
        case .water: if let part = plan.water { isStarted = playInWater(part) } else { isStarted = false }
        case .nap: if let part = plan.nap { isStarted = takeNap(part) } else { isStarted = false }
        case .hello: if let part = plan.hello { isStarted = sayHello(part) } else { isStarted = false }
        }
        guard isStarted else { return false }
        now = kind
        age = 0
        isClosing = false
        return true
    }

    func update(dt: Float) {
        bits.update(dt: dt, camera: world.camera.orientation)
        guard now == nil else { return follow(dt) }
        listen()
        guard isOn, isGoodTime else { return }
        gap -= dt
        guard gap <= 0 else { return }
        gap = 1      // 人没凑齐：过一秒再看
        if let kind = wish, start(kind) {
            wish = nil
            bag.note(kind)
            return
        }
        _ = bag.pick(from: kinds) { start($0) }
    }

    private var isGoodTime: Bool {
        plan != nil && !UIAccessibility.isReduceMotionEnabled && !world.isAwakening && !world.relay.isBusy
            && !world.wishes.isActive && !isWished && mayStart?() ?? true
    }

    /// 该许愿了，也没有别的事拦着。
    private var isWished: Bool { world.wishes.isDue && isWishWaiting?() ?? false }

    /// 演到哪了。
    private func follow(_ dt: Float) {
        age += dt
        let hurry = isSomeoneWaiting?() ?? .no
        if !isClosing, age > Self.limit || hurry == .now || (isWished || (isTaskWaiting || hurry == .soon) && age > Self.enough) && world.relay.isQuiet {
            isClosing = true
            turnBack()
        }
        for role in roles where !role.isOver {
            // 会飞的被孩子点到就自己飞回家，不拉着它演；散场时也马上飞走，不去追走开了的那只；桥上的走下来再散
            let isFlyer = role.actor.medium == .air
            if isFlyer && role.isTouched || isClosing && (isFlyer || !role.isAway) { role.leave() }
        }
        guard roles.allSatisfy({ $0.isOver }) else { return }
        now = nil
        isClosing = false
        roles = []
        teamSize = 0
        gap = .random(in: Self.every)
    }

    /// 桥上的就地掉头，沿原路走回来，不用先走到对岸：排在最后的变成带头的。还没走到桥头的本来就在草地上，直接散。
    private func turnBack() {
        for (i, role) in team.enumerated() where !role.isOver && role.isAway && !role.track.isEmpty {
            let back = BridgeWay(points: role.track).wayBack(from: role.actor.spot)
            role.restart()
            if !back.isEmpty { role.then(.along(back) { $0.stories.behind(i) }) }
            role.then(.run {
                $0.isAway = false
                $0.isParked = false
            })
        }
    }

    /// 刚涂好桥、河、树：下一个就演在那里的故事。
    private func listen() {
        let awake = world.awakeIDs
        guard let old = known else {
            known = awake
            return
        }
        guard awake != old else { return }
        known = awake
        for id in awake.subtracting(old) {
            guard let kind = plan?.sparked(by: id) else { continue }
            wish = kind
            gap = min(gap, Self.soon)
        }
    }

    /// 她点了要一起玩的东西：小故事让出来，剩下的不等走了的那只。
    func breakUp() {
        guard isPlaying, !isClosing else { return }
        isClosing = true
        turnBack()
    }

    // MARK: 选演员

    /// 手上没有要紧事的，按 ids 的顺序。
    private func free(_ ids: [String]) -> [Actor] { ids.compactMap { world.actors[$0] }.filter { $0.canPlay() } }

    /// 涂好了两只以上就等凑够两只再演，只涂了一只就它自己演。
    private func enough(_ ids: [String]) -> Int { max(1, min(2, ids.filter(world.awakeIDs.contains).count)) }

    private func cast(_ actor: Actor, haste: Float = 1) -> Role {
        let role = Role(actor: actor, stories: self, haste: haste)
        actor.enterStage(role)
        roles.append(role)
        return role
    }

    private func cast(team: [Actor], haste: Float = 1) -> [Role] {
        teamSize = team.count
        return team.map { cast($0, haste: haste) }
    }

    private var team: ArraySlice<Role> { roles.prefix(teamSize) }
    /// 一队里还在演的有几只。
    private var present: Int { team.filter { !$0.isGone }.count }

    /// 过来帮忙的（小鱼、蝴蝶）还在不在。
    private var hasGuest: Bool { roles.dropFirst(teamSize).contains { !$0.isGone } }

    /// 排在第 i 只前面（后面）的、还在演的那只。它已经站定了就是 nil：
    /// 小狗停在对岸桥头边上等大家，兔子要是还跟它排队，就永远过不去。
    private func ahead(of i: Int) -> Actor? { walking(team.prefix(i).last { !$0.isGone }) }
    private func behind(_ i: Int) -> Actor? { walking(team.dropFirst(i + 1).first { !$0.isGone }) }
    private func walking(_ role: Role?) -> Actor? { role?.isParked == true ? nil : role?.actor }

    // MARK: 小东西

    /// 叫一声，头上冒几颗爱心。
    func greet(_ actor: Actor) {
        world.relay.play?(actor.element.id, Self.voice, 0)
        let p = actor.entity.position + SIMD3<Float>(0, actor.height + 0.06, 0)
        bits.cheer(at: p, size: actor.size, eye: world.eye)
    }

    func splash(at p: SIMD2<Float>, big: Float) { bits.splash(at: SIMD3(p.x, -0.02, p.y), big: big) }

    func bubble(over actor: Actor) {
        let p = actor.entity.position + SIMD3<Float>(0, actor.height * 0.7, 0)
        bits.bubble(at: p, size: 0.03 + actor.height * 0.022)
    }

    // MARK: 排队过桥

    /// 一只跟着一只，在桥上停下来看小鱼跳，走到对岸高兴一下，再排队回来。
    private func crossBridge(_ plan: StoryPlan.Bridge) -> Bool {
        let actors = free(plan.cast)
        guard actors.count >= 2 else { return false }
        let way = BridgeWay(points: plan.way.map(\.vec3)), ground = way.points[0].y
        let stops = way.stops(deck: plan.deck, reaches: actors.map { $0.reach }, gap: Role.gap + 0.06)
        guard stops.count == actors.count else { return false }
        let act = Act(), roles = cast(team: actors, haste: Self.brisk), foot = SIMD2<Float>(way.points[0].x, way.points[0].z)

        // 小鱼跳过了。没有小鱼（还没涂、正忙、来不了）：看看水就走
        let seen: @MainActor (Role) -> Bool = { role in
            let stories = role.stories
            if act.isSeen { return true }
            guard !stories.hasGuest, act.top >= stories.present else { return false }
            let time = act.enough ?? stories.age + 2.5
            act.enough = time
            return stories.age > time
        }
        for (i, role) in roles.enumerated() {
            let stop = stops[i], wait = Float(i), last = Float(roles.count - 1 - i)
            let park = (plan.parks[role.actor.element.id] ?? []).map { SIMD3<Float>($0[0], ground, $0[1]) }
            role.track = way.points + park
            let up = Array(way.points[..<stop.next]) + [stop.at]
            let down = Array(way.points[stop.next...]) + park
            let back = Array(park.dropLast().reversed()) + Array(way.points.reversed())
            role.then(.go(plan.gate[i].vec2), .face(foot), .run { _ in act.here += 1 },
                      .until { act.here >= $0.stories.present }, .wait(wait * 0.35), .run { $0.isAway = true })
            role.then(.along(up) { $0.stories.ahead(of: i) }, .face(plan.look.vec2), .run { _ in act.top += 1 },
                      .until(seen), .wait(wait * 0.18), .hop(), .wait(0.4 + wait * 0.3))
            role.then(.along(down) { $0.stories.ahead(of: i) }, .face(nil), .run { _ in act.over += 1 },
                      // 一定等齐了、排好队再往回走：先到的马上掉头，会和还在过来的头对头堵在桥上
                      .until(always: true) { act.over >= $0.stories.present }, .wait(wait * 0.22), .hop(aloud: i == 0), .wait(0.6 + last * 1.6, always: true))
            role.then(.along(back) { $0.stories.behind(i) }, .run {
                $0.isAway = false
                $0.isParked = false
            }, .goHome())
        }
        if let fish = free([plan.jumper]).first {
            let show = cast(fish, haste: Self.dart)
            show.then(.go(plan.leap[0].vec2), .until { act.top >= $0.stories.present }, .wait(0.5),
                      .leap(to: plan.leap[1].vec2) { _ in act.isSeen = true }, .wait(1.2), .leap(to: plan.leap[0].vec2))
        }
        return true
    }

    // MARK: 玩水

    /// 大家到水边，小鱼轮流跳到每一只跟前，溅起水花，它就高兴得跳起来；小鸭子在旁边扎猛子。
    private func playInWater(_ plan: StoryPlan.Water) -> Bool {
        let ids = plan.spots.keys.sorted(), actors = free(ids)
        guard let fish = free([plan.jumper]).first, !actors.isEmpty, actors.count >= enough(ids) else { return false }
        func leaps(_ actor: Actor) -> [[Float]] { plan.leaps[actor.element.id] ?? [] }
        var order = actors.sorted { leaps($0)[0][1] < leaps($1)[0][1] }
        if Bool.random() { order.reverse() }
        let act = Act(), roles = cast(team: actors), show = cast(fish, haste: Self.dart)
        let isDone: @MainActor (Role) -> Bool = { act.isDone || !$0.stories.hasGuest }

        for (i, role) in roles.enumerated() {
            let id = role.actor.element.id
            role.then(.go((plan.spots[id] ?? []).vec2), .face(leaps(role.actor)[1].vec2), .run { _ in act.here += 1 },
                      .until { act.wet.contains(id) || isDone($0) }, .hop(aloud: role.actor === order[0]),
                      .until(isDone), .wait(Float(i) * 0.2), .hop(), .wait(0.5))
        }
        show.then(.go(leaps(order[0])[0].vec2), .until { act.here >= $0.stories.present })
        for actor in order {
            let id = actor.element.id, pair = leaps(actor)
            show.then(.go(pair[0].vec2), .leap(to: pair[1].vec2) { _ in act.wet.insert(id) }, .wait(1))
        }
        show.then(.run { _ in act.isDone = true })
        if let duck = free([plan.diver]).first {
            cast(duck).then(.go(plan.duck.vec2), .dabble(2.6), .wait(1.5), .dabble(3), .wait(0.5), .hop())
        }
        return true
    }

    // MARK: 树下打盹

    /// 一只只走到树下躺下；蝴蝶飞来停在最高的那只头上，大家醒了，伸个懒腰。
    private func takeNap(_ plan: StoryPlan.Nap) -> Bool {
        let ids = plan.spots.keys.sorted(), actors = free(ids).sorted { $0.height > $1.height }
        guard let big = actors.first, actors.count >= enough(ids) else { return false }
        let act = Act(), long = Float.random(in: Self.nap), roles = cast(team: actors)

        // 蝴蝶没来，或者半路被孩子叫走了：睡够了自己醒
        let isMorning: @MainActor (Role) -> Bool = { role in
            let stories = role.stories
            if act.isUp { return true }
            guard !stories.hasGuest, act.down >= stories.present else { return false }
            let time = act.enough ?? stories.age + long
            act.enough = time
            return stories.age > time
        }
        for (i, role) in roles.enumerated() {
            let turn = Float(i)
            role.then(.go((plan.spots[role.actor.element.id] ?? []).vec2), .face(nil), .run { _ in act.down += 1 },
                      .wait(0.5 + turn * 0.5), .sleep(until: isMorning), .wait(turn * 0.5), .hop(), .wait(1))
        }
        if let crown = plan.crown[big.element.id]?.vec3, let guest = world.actors[plan.guest], guest.canPlay(flying: true) {
            // 躺着的那只的头顶，它动蝴蝶也跟着
            let top: @MainActor (Role) -> SIMD3<Float> = { role in
                role.stories.team.first?.actor.entity.convert(position: crown, to: nil) ?? role.actor.home
            }
            cast(guest).then(.fly { $0.actor.home }, .run { $0.isAway = false }, .until { act.down >= $0.stories.present }, .wait(long * 0.5),
                             .fly(to: top), .perch(on: top, seconds: 3), .run { _ in act.isUp = true })
        }
        return true
    }

    // MARK: 一个接一个问好

    /// 一只朝最近的那只跳一下、叫一声，那只再传给下一只，最后一起朝孩子跳一下。
    private func sayHello(_ plan: StoryPlan.Hello) -> Bool {
        var left = free(plan.cast)
        guard left.count >= 2 else { return false }
        var line = [left.remove(at: Int.random(in: 0..<left.count))]
        while line.count < 6, let me = line.last?.spot,
              let i = left.indices.min(by: { Geo.distance(left[$0].spot, me) < Geo.distance(left[$1].spot, me) }) {
            line.append(left.remove(at: i))
        }
        let act = Act(), count = line.count, roles = cast(team: line)
        /// 看着第 k 只。
        func look(_ k: Int) -> Step { .watch { role in role.stories.roles.indices.contains(k) ? role.stories.roles[k].actor.spot : role.stories.child } }
        for (i, role) in roles.enumerated() {
            if i > 0 { role.then(.until { _ in act.turn >= i }, look(i - 1)) }
            if i < count - 1 { role.then(look(i + 1)) }
            role.then(.hop(aloud: true), .run { _ in act.turn = max(act.turn, i + 1) }, .until { _ in act.turn >= count },
                      .face(nil), .wait(Float(i) * 0.15), .hop(), .wait(0.4))
        }
        return true
    }
}

extension Array where Element == Float {
    var vec2: SIMD2<Float> { count >= 2 ? SIMD2(self[0], self[1]) : .zero }
}
