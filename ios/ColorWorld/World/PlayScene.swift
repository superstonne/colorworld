import RealityKit
import UIKit

/// 小任务里要演的那几只怎么站、做什么。借小故事的办法一步步做（Role.swift），只认元素和口令，不管模型长什么样、多大。
/// 看谁在做动作时，一只一直做，别的都站好，所以只有一个答案；喂食时大家站好等着，不会拖到一半走开。
@MainActor
final class PlayScene {
    private var roles: [Role] = []
    private weak var world: World3D?
    /// 客人走到柜台前了。别的题一开始就好了。
    private let ready = TalkCue()
    private var guest: Role?
    var isReady: Bool { guest == nil || ready.isGiven || guest?.isGone == true }
    /// 客人来买东西：镜头先跟着它走过来，开口时凑近看它和店里的衣服。
    var isShopping: Bool { guest != nil }
    /// 被风吹跑的那样，和它原来在哪。
    private var blown: (entity: Entity, rest: Transform)?

    /// 手上没事、能来演的：元素 id → 怎么走动。正演着小故事时谁都不借。
    static func free(in world: World3D) -> [String: String] {
        guard !world.stories.isPlaying else { return [:] }
        return world.actors.filter { $0.value.canPlay() }.mapValues { $0.element.behavior ?? "walk" }
    }

    /// 借不到要演的那只就是 nil。
    init?(_ play: TaskPlay, in world: World3D) {
        let free = Set(Self.free(in: world).keys)
        var doer: String?, command: Command?
        if case .act(let id, let who) = play {
            guard free.contains(who), let found = Command.shown.first(where: { $0.id == id }) else { return nil }
            doer = who
            command = found
            // 涂好的有谁在地上忙着、请不来站好，它可能也在蹦，过几秒再试
            let awake = world.actors.filter { world.awakeIDs.contains($0.key) && !free.contains($0.key) }
            guard awake.allSatisfy({ $0.value.medium == .air }) else { return nil }
        }
        var buyer: String?
        if case .buy(let who) = play {
            guard free.contains(who), world.pack.shop != nil else { return nil }
            buyer = who
        }
        if case .seek(let seek) = play {
            guard free.contains(seek.who), world.awakeIDs.contains(seek.id), world.entities[seek.id] != nil else { return nil }
        }
        // 来买东西时只请客人上台：别的站在原地，挡着路和镜头的让开（Aisle.swift）
        for id in buyer.map({ [$0] }) ?? free.sorted() {
            guard let actor = world.actors[id] else { continue }
            let role = Role(actor: actor, stories: world.stories, haste: 1)
            actor.enterStage(role)
            if id == buyer, let shop = world.pack.shop {
                let at = SIMD2<Float>(shop.counter[0], shop.counter[1])
                role.haste = actor.seconds(to: at).map { Nearby.haste(for: $0) } ?? 2
                role.then(.go(at, within: StageShow.walk))
                guest = role
            }
            role.then(.face(nil))
            if id == buyer { role.then(.run { [ready] _ in ready.isGiven = true }) }
            if id == doer, let command { role.then(command.move.over(for: actor)) } else { role.then(.until(always: true) { _ in false }) }
            roles.append(role)
        }
        self.world = world
        if doer != nil || buyer != nil { world.isHushed = true }
        if case .seek(let seek) = play { blow(seek, in: world) }
    }

    /// 客人过来的路上，镜头跟着它和柜台。
    func watchGuest() {
        guard let world, let guest, let shop = world.pack.shop, !world.isHeld else { return }
        let here = guest.actor.entity.position, there = SIMD3<Float>(shop.counter[0], here.y, shop.counter[1])
        world.relay.hands = false
        world.watch(guest.actor.element.id, over: [there, here], clearing: true)
        world.aisle.open([there, there + SIMD3<Float>(0, guest.actor.height * 0.6, 0)])
    }

    /// 客人开口了：凑近看它、它要的，和旁边另外几件。answers 是算对的那几件。
    func watchGoods(_ answers: Set<String>) {
        guard let world, let guest, !world.isHeld else { return }
        let actor = guest.actor, at = actor.entity.position
        let goods = world.pack.garments.filter { world.entities[$0.id] != nil }.map { one -> (id: String, at: SIMD3<Float>) in (id: one.id, at: world.box(one.id).center) }
        let seen = Self.stall(goods, answers: answers, near: at)
        let spots = [at, at + SIMD3<Float>(0, actor.height, 0)] + goods.filter { seen.contains($0.id) }.map { $0.at }
        world.relay.hands = false
        world.look(over: spots)
        world.aisle.open(spots)
    }

    /// 画面里收进哪几件：要的，加上离客人最近的三件别的。不能只剩要的那件，那就不用听了。
    nonisolated static func stall(_ goods: [(id: String, at: SIMD3<Float>)], answers: Set<String>, near guest: SIMD3<Float>) -> Set<String> {
        let others = goods.filter { !answers.contains($0.id) }.sorted { simd_distance($0.at, guest) < simd_distance($1.at, guest) }.prefix(3)
        return answers.union(others.map { $0.id })
    }

    /// 风一吹，飘起来，落到那边去。
    private func blow(_ seek: Seek, in world: World3D) {
        guard let entity = world.entities[seek.id] else { return }
        let box = world.box(seek.id), low = box.center - SIMD3<Float>(0, box.extents.y / 2, 0)
        blown = (entity, entity.transform)
        var there = Transform(matrix: entity.transformMatrix(relativeTo: nil)), up = there
        there.translation += seek.spot.at.vec3 - low
        guard !UIAccessibility.isReduceMotionEnabled else { return entity.setTransformMatrix(there.matrix, relativeTo: nil) }
        up.translation = (up.translation + there.translation) / 2 + SIMD3<Float>(0, 1.1, 0)
        entity.move(to: up, relativeTo: nil, duration: 0.8, timingFunction: .easeOut)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 820_000_000)
            // 中途不玩了的，已经送回去了
            guard self?.blown != nil else { return }
            entity.move(to: there, relativeTo: nil, duration: 0.8, timingFunction: .easeIn)
        }
    }

    /// 演完了，各自接着过日子。
    func dismiss() {
        roles.forEach { $0.dismiss() }
        roles = []
        world?.aisle.close()
        world?.isHushed = false
        // 吹跑的送回原处。直接放好，不慢慢飘：她可能正要去涂它
        if let blown {
            blown.entity.stopAllAnimations(recursive: false)
            blown.entity.transform = blown.rest
        }
        blown = nil
    }

    /// 点了涂好的小动物，它做一个动作给她看，做完自己走开。正忙着就返回 false。
    static func show(_ command: Command, by id: String, in world: World3D) -> Bool {
        guard let actor = world.actors[id], actor.canPlay() else { return false }
        let role = Role(actor: actor, stories: world.stories, haste: 1.6)
        actor.enterStage(role)
        role.then(.face(nil))
        role.then(command.move.steps(for: actor, in: world, to: command.to))
        return true
    }

    /// 点了空地：离那里最近的、涂好又闲着的小动物走过去，到了看着她跳一下。刚叫过来的那只还没走到，就让它改去新的地方。
    /// 谁都过不去（隔着河）：离那里最近的朝那边走到头，再叫 short，让它开口说一句。
    /// 在地上走的都忙着、或者这个世界没有在地上走的，才是 nil。
    @discardableResult
    static func call(to point: SIMD2<Float>, in world: World3D, short: (@MainActor (String) -> Void)? = nil) -> String? {
        func send(_ role: Role, to spot: SIMD2<Float>, isShort: Bool = false) {
            role.then(.go(spot), .face(nil))
            // 要开口的就不叫了，免得叫声和话叠在一起
            if isShort, let short { role.then(.run { short($0.actor.element.id) }, .hop()) } else { role.then(.hop(aloud: true)) }
        }
        let now = world.called.flatMap { $0.isGone ? nil : $0 }
        func turn(_ role: Role, to spot: SIMD2<Float>, isShort: Bool = false) -> String {
            role.restart()
            role.actor.stop()
            send(role, to: spot, isShort: isShort)
            return role.actor.element.id
        }
        if let now, let spot = now.actor.footing(near: point, within: 0.8) { return turn(now, to: spot) }
        let free = world.actors.values.compactMap { actor -> (actor: Actor, spot: SIMD2<Float>, far: Float)? in
            guard actor.canPlay(), let spot = actor.footing(near: point, within: 0.8) else { return nil }
            return (actor, spot, Geo.distance(actor.spot, spot))
        }
        guard let one = free.min(by: { $0.far < $1.far }) ?? nearest(to: point, in: world, or: now?.actor) else { return nil }
        let isShort = Geo.distance(one.spot, point) > 0.8
        if let now, one.actor === now.actor { return turn(now, to: one.spot, isShort: isShort) }
        let role = Role(actor: one.actor, stories: world.stories, haste: 1.8)
        one.actor.enterStage(role)
        send(role, to: one.spot, isShort: isShort)
        world.called = role
        return one.actor.element.id
    }

    /// 谁都到不了 point 时派谁去：现在离得最近的，走到它够得着的最近一处。busy 是刚叫过来、还在路上的那只，也算。
    static func nearest(to point: SIMD2<Float>, in world: World3D, or busy: Actor? = nil) -> (actor: Actor, spot: SIMD2<Float>, far: Float)? {
        world.actors.values.compactMap { actor -> (actor: Actor, spot: SIMD2<Float>, far: Float)? in
            guard actor.canPlay() || actor === busy, let spot = actor.footing(near: point, within: .infinity) else { return nil }
            return (actor, spot, Geo.distance(actor.spot, point))
        }.min { $0.far < $1.far }
    }

    /// 先站好看着孩子，要做什么等会儿再加，go 给了信号才动。问「它会不会」时用，免得问到一半它走开了。
    /// 正飞着的先飞回落脚的地方停好。正忙着就是 nil。
    static func poise(_ id: String, in world: World3D) -> (role: Role, go: TalkCue)? {
        guard let actor = world.actors[id], actor.canPlay(flying: true) else { return nil }
        let role = Role(actor: actor, stories: world.stories, haste: 1.6), go = TalkCue()
        actor.enterStage(role)
        actor.surface()
        if actor.medium == .air, !actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        role.then(.face(nil), .cue(go))
        return (role, go)
    }
}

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
