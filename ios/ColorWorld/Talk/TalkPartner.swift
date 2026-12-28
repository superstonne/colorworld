import RealityKit

/// 听她说话、照着做的那位：涂好的小动物，现在都是小动物。
@MainActor
protocol TalkPartner: AnyObject {
    var id: String { get }
    var center: SIMD3<Float> { get }
    var size: Float { get }
    /// 做完了。
    var isOver: Bool { get }
    /// 放下手里的事，站好看着她，镜头也过去。
    func listen(in world: World3D)
    func act(_ command: Command, in world: World3D)
    /// 不玩了，接着过日子。
    func dismiss()
}

/// 小动物借小故事的办法听和做。
@MainActor
final class TalkAnimal: TalkPartner {
    let actor: Actor
    private let role: Role
    private let cue = TalkCue()

    init(_ actor: Actor, in world: World3D) {
        self.actor = actor
        role = Role(actor: actor, stories: world.stories, haste: 1.6)
    }

    var id: String { actor.element.id }
    var center: SIMD3<Float> { actor.center }
    var size: Float { actor.size }
    var isOver: Bool { role.isOver }

    func listen(in world: World3D) {
        actor.enterStage(role)
        // 正飞着的先飞下来停好
        let isFlying = actor.medium == .air && !actor.isPerched
        if isFlying { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
        role.then(.face(nil), .cue(cue))
        world.lookAtWisher(actor.element.id, at: isFlying ? actor.home : nil)
    }

    func act(_ command: Command, in world: World3D) {
        // 跑过来要看得见：镜头先退开
        if command.move == .come { world.overview(around: nil, duration: 1.2) }
        let places = command.move.places(for: actor, in: world, to: command.to)
        role.then(command.move.steps(for: actor, in: world, to: command.to))
        // 要跑一段、飞一圈：退到整段路都看得见
        if !places.isEmpty { world.watch(actor.element.id, over: places) }
        cue.isGiven = true
    }

    func dismiss() { role.dismiss() }
}
