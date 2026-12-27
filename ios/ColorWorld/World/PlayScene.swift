import Foundation

/// 小任务里要演的那几只怎么站、做什么。借小故事的办法一步步做（Role.swift），只认元素和口令，不管模型长什么样、多大。
/// 看谁在做动作时，一只一直做，别的都站好，所以只有一个答案；喂食时大家站好等着，不会拖到一半走开。
@MainActor
final class PlayScene {
    private var roles: [Role] = []
    private weak var world: World3D?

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
        for id in free.sorted() {
            guard let actor = world.actors[id] else { continue }
            let role = Role(actor: actor, stories: world.stories, haste: 1)
            actor.enterStage(role)
            role.then(.face(nil))
            if id == doer, let command { role.then(command.move.over(for: actor)) } else { role.then(.until(always: true) { _ in false }) }
            roles.append(role)
        }
        self.world = world
        if doer != nil { world.isHushed = true }
    }

    /// 演完了，各自接着过日子。
    func dismiss() {
        roles.forEach { $0.dismiss() }
        roles = []
        world?.isHushed = false
    }

    /// 点了涂好的小动物，它做一个动作给她看，做完自己走开。正忙着就返回 false。
    static func show(_ command: Command, by id: String, in world: World3D) -> Bool {
        guard let actor = world.actors[id], actor.canPlay() else { return false }
        let role = Role(actor: actor, stories: world.stories, haste: 1.6)
        actor.enterStage(role)
        role.then(.face(nil))
        role.then(command.move.steps(for: actor, in: world))
        return true
    }

    /// 先站好看着孩子，要做什么等会儿再加，go 给了信号才动。问「它会不会」时用，免得问到一半它走开了。
    /// 正飞着的先飞回落脚的地方停好。正忙着就是 nil。
    static func poise(_ id: String, in world: World3D) -> (role: Role, go: TalkCue)? {
        guard let actor = world.actors[id], actor.canPlay(flying: true) else { return nil }
        let role = Role(actor: actor, stories: world.stories, haste: 1.6), go = TalkCue()
        actor.enterStage(role)
        if actor.medium == .air, !actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        role.then(.face(nil), .cue(go))
        return (role, go)
    }
}

extension Command.Move {
    /// 站在原地一遍遍地做，够她慢慢找。
    @MainActor
    fileprivate func over(for actor: Actor) -> [Step] {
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
