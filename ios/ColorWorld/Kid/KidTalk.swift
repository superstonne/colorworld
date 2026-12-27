import RealityKit

/// 小人听口令：和小动物用同一个「开口说」（TalkDirector），这里只管它怎么站好、怎么照做。
@MainActor
final class KidPartner: TalkPartner {
    let content: KidContent
    private let kid: Kid
    private weak var world: World3D?

    init(_ kid: Kid, content: KidContent) {
        self.kid = kid
        self.content = content
    }

    let id = Kid.id
    var center: SIMD3<Float> { kid.center }
    var size: Float { kid.height }
    var isOver: Bool { kid.isFree }

    private func eye(_ world: World3D) -> SIMD2<Float> { SIMD2(world.eye.x, world.eye.z) }

    func listen(in world: World3D) {
        self.world = world
        kid.perform([], looking: eye(world))
        world.frame(kid.center, kid.center, duration: 1.1, room: 0)
    }

    func act(_ command: Command, in world: World3D) {
        let child = eye(world)
        switch command.move {
        case .hop, .come: kid.perform([.wave], looking: child)
        case .jump, .fly, .swim: kid.perform([.jump, .jump, .jump], looking: child)
        case .spin: kid.perform([.spin, .spin], looking: child)
        case .dance: kid.perform([.happy, .spin, .happy], looking: child)
        case .sit, .sleep: kid.perform([.sit], looking: child)
        case .run, .walk:
            // 跑出去一小段，再高高兴兴地停下来
            world.overview(around: nil, duration: 1.2)
            let side = SIMD2(world.right.x, world.right.z) * 2.4
            kid.go(to: kid.spot + (kid.spot.x > 0 ? -side : side), in: world, then: [.jump], looking: child)
        case .go:
            guard let id = command.to, world.entities[id] != nil else { return kid.perform([.wave], looking: child) }
            world.overview(around: nil, duration: 1.2)
            let there = world.middle(of: id)
            kid.go(to: SIMD2(there.x, there.z), in: world, then: [.wave], looking: child)
        }
    }

    /// 它做完就自己站着，没有要收的。
    func dismiss() {}
}

extension Kids {
    /// 能听她说话的小人：在岛上，而且打扮好了。
    var partner: KidPartner? {
        guard let kid, let content, isHere, isReady else { return nil }
        return KidPartner(kid, content: content)
    }
}
