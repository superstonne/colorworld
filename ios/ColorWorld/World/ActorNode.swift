import SpriteKit

/// 一个会动的角色：每个部件一个精灵，按支点挂在父部件上。
/// 节点结构：ActorNode（站的位置）→ flip（朝向）→ bob（上下弹）→ 根部件 → 子部件…
final class ActorNode: SKNode {
    let element: WorldPack.Element
    private let flip = SKNode()
    private let bob = SKNode()
    private(set) var partNodes: [String: SKSpriteNode] = [:]
    private var roles: [String: String] = [:]
    /// 涂过色、活过来了。没活的只轻轻动耳朵，等孩子发现。
    private(set) var isAwake = false
    private var home: CGPoint

    init(element: WorldPack.Element, parts: [PartImage], awake: Bool, worldHeight: CGFloat) {
        self.element = element
        home = CGPoint(x: element.x ?? 0, y: worldHeight - (element.y ?? 0))
        super.init()
        name = element.id
        position = home
        addChild(flip)
        flip.addChild(bob)
        bob.setScale(CGFloat(element.scale ?? 1))
        build(parts: parts)
        isAwake = awake
        zPosition = 100 + CGFloat(element.z)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// 换上新的部件图（孩子刚画好）。
    func rebuild(parts: [PartImage]) {
        bob.removeAllChildren()
        partNodes = [:]
        build(parts: parts)
    }

    private func build(parts: [PartImage]) {
        guard let defs = element.parts, let foot = element.foot else { return }
        let images = Dictionary(uniqueKeysWithValues: parts.map { ($0.id, $0) })
        let pivots = Dictionary(uniqueKeysWithValues: defs.map { ($0.id, CGPoint(x: $0.pivot[0], y: $0.pivot[1])) })
        // 先建好所有节点，再按父子挂起来
        for def in defs {
            let node: SKSpriteNode
            let pivot = pivots[def.id]!
            if let image = images[def.id] {
                let f = image.frame
                node = SKSpriteNode(texture: SKTexture(cgImage: image.image), size: f.size)
                node.anchorPoint = CGPoint(x: (pivot.x - f.minX) / max(f.width, 1), y: 1 - (pivot.y - f.minY) / max(f.height, 1))
            } else {
                node = SKSpriteNode(color: .clear, size: CGSize(width: 1, height: 1))
            }
            node.name = def.id
            partNodes[def.id] = node
            roles[def.id] = def.role ?? "none"
        }
        for def in defs {
            guard let node = partNodes[def.id] else { continue }
            let pivot = pivots[def.id]!
            if let parentID = def.parent, let parent = partNodes[parentID], let parentPivot = pivots[parentID] {
                node.position = CGPoint(x: pivot.x - parentPivot.x, y: -(pivot.y - parentPivot.y))
                node.zPosition = 1
                parent.addChild(node)
            } else {
                node.position = CGPoint(x: pivot.x - foot[0], y: -(pivot.y - foot[1]))
                bob.addChild(node)
            }
        }
    }

    /// 角色在屏幕上占的范围（场景坐标），点击用。
    var hitFrame: CGRect { calculateAccumulatedFrame().insetBy(dx: -16, dy: -16) }

    // MARK: 动作

    /// 活过来：开始自己的行为。
    func wake(in roam: CGRect) {
        isAwake = true
        removeAction(forKey: "life")
        startIdle()
        run(.repeatForever(.sequence([.wait(forDuration: 1.5, withRange: 2), .run { [weak self] in self?.wander(in: roam) }])),
            withKey: "life")
    }

    /// 还没涂色：只是轻轻动一动，像在等孩子发现。
    func doze() {
        isAwake = false
        startIdle(gentle: true)
    }

    private func startIdle(gentle: Bool = false) {
        for (id, node) in partNodes {
            node.removeAction(forKey: "idle")
            let k: CGFloat = gentle ? 0.6 : 1
            switch roles[id] ?? "none" {
            case "ear":
                node.run(.repeatForever(.sequence([
                    .wait(forDuration: gentle ? 2.5 : 1.2, withRange: 2),
                    .rotate(toAngle: 0.22 * k, duration: 0.12), .rotate(toAngle: -0.08 * k, duration: 0.14),
                    .rotate(toAngle: 0, duration: 0.12),
                ])), withKey: "idle")
            case "tail":
                node.run(.repeatForever(.sequence([
                    .rotate(toAngle: 0.25 * k, duration: 0.3), .rotate(toAngle: -0.15 * k, duration: 0.3),
                ])), withKey: "idle")
            case "head":
                node.run(.repeatForever(.sequence([
                    .wait(forDuration: 2, withRange: 3),
                    .rotate(toAngle: 0.08 * k, duration: 0.4), .rotate(toAngle: 0, duration: 0.5),
                ])), withKey: "idle")
            case "wing":
                guard !gentle else { break }
                node.run(.repeatForever(.sequence([
                    .scaleY(to: 0.35, duration: 0.09), .scaleY(to: 1, duration: 0.09),
                ])), withKey: "idle")
            case "fin":
                node.run(.repeatForever(.sequence([
                    .rotate(toAngle: 0.2 * k, duration: 0.25), .rotate(toAngle: -0.2 * k, duration: 0.25),
                ])), withKey: "idle")
            default:
                break
            }
        }
        // 呼吸
        bob.removeAction(forKey: "breath")
        let s = CGFloat(element.scale ?? 1)
        bob.run(.repeatForever(.sequence([.scaleY(to: s * 1.025, duration: 0.9), .scaleY(to: s, duration: 0.9)])),
                withKey: "breath")
    }

    private func face(toward x: CGFloat) {
        let right = x >= position.x
        flip.xScale = right ? 1 : -1
    }

    private func wander(in roam: CGRect) {
        guard action(forKey: "move") == nil, !roam.isEmpty else { return }
        let target = CGPoint(x: .random(in: roam.minX...roam.maxX), y: .random(in: roam.minY...roam.maxY))
        go(to: target)
    }

    /// 走到一个地方，方式看行为。
    func go(to target: CGPoint, then done: (() -> Void)? = nil) {
        face(toward: target.x)
        let distance = hypot(target.x - position.x, target.y - position.y)
        let finish = SKAction.run { done?() }
        switch element.behavior {
        case "hop":
            let hops = max(1, Int(distance / 70))
            var steps: [SKAction] = []
            let dx = (target.x - position.x) / CGFloat(hops), dy = (target.y - position.y) / CGFloat(hops)
            for _ in 0..<hops {
                steps.append(hop(by: CGVector(dx: dx, dy: dy), height: 34))
            }
            run(.sequence(steps + [finish]), withKey: "move")
        case "fly":
            let move = SKAction.move(to: target, duration: Double(distance / 90))
            move.timingMode = .easeInEaseOut
            let flutter = SKAction.repeat(.sequence([.moveBy(x: 0, y: 10, duration: 0.25), .moveBy(x: 0, y: -10, duration: 0.25)]),
                                          count: max(1, Int(distance / 45)))
            bob.run(flutter)
            run(.sequence([move, finish]), withKey: "move")
        case "swim", "float":
            let move = SKAction.move(to: target, duration: Double(distance / (element.behavior == "swim" ? 60 : 25)))
            move.timingMode = .easeInEaseOut
            run(.sequence([move, finish]), withKey: "move")
        default: // walk
            let move = SKAction.move(to: target, duration: Double(distance / 55))
            let waddle = SKAction.repeat(.sequence([.rotate(toAngle: 0.05, duration: 0.18), .rotate(toAngle: -0.05, duration: 0.18)]),
                                         count: max(1, Int(distance / 20)))
            bob.run(.sequence([waddle, .rotate(toAngle: 0, duration: 0.1)]))
            run(.sequence([move, finish]), withKey: "move")
        }
    }

    /// 一跳：先压扁，再弹起来落下。
    private func hop(by v: CGVector, height: CGFloat) -> SKAction {
        let s = CGFloat(element.scale ?? 1)
        let squash = SKAction.run { [weak self] in
            self?.bob.run(.sequence([.scaleX(to: s * 1.12, y: s * 0.86, duration: 0.08),
                                     .scaleX(to: s * 0.92, y: s * 1.1, duration: 0.1),
                                     .wait(forDuration: 0.22),
                                     .scaleX(to: s * 1.08, y: s * 0.9, duration: 0.06),
                                     .scale(to: s, duration: 0.1)]))
        }
        let up = SKAction.moveBy(x: v.dx / 2, y: v.dy / 2 + height, duration: 0.17)
        up.timingMode = .easeOut
        let down = SKAction.moveBy(x: v.dx / 2, y: v.dy / 2 - height, duration: 0.17)
        down.timingMode = .easeIn
        return .sequence([squash, .wait(forDuration: 0.08), up, down, .wait(forDuration: 0.12)])
    }

    /// 被点了一下：开心地跳一下。
    func greet() {
        guard action(forKey: "greet") == nil else { return }
        run(hop(by: .zero, height: 40), withKey: "greet")
    }
}
