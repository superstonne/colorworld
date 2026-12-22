import SpriteKit
import UIKit

/// 一个世界的 SpriteKit 场景：纸面底色、整张线稿、涂过色的环境元素、角色。
/// 世界坐标和美术图一致（左上原点、y 向下）；场景里 y 向上，用 sk(_:) 换算。
@MainActor
final class WorldScene: SKScene {
    let pack: WorldPack
    private let store: ArtStore
    private let world = SKNode()
    private let cam = SKCameraNode()
    private var hits: HitTable?
    private(set) var actors: [String: ActorNode] = [:]
    private var scenery: [String: SKSpriteNode] = [:]
    /// 点到一个元素。
    var onTap: ((WorldPack.Element) -> Void)?
    /// 点到守护者之门。
    var onDoor: (() -> Void)?
    private var door: SKNode?

    private var worldSize: CGSize { pack.worldSize }
    var zoomRange: ClosedRange<CGFloat> = 0.3...2.2

    init(pack: WorldPack, store: ArtStore, viewSize: CGSize) {
        self.pack = pack
        self.store = store
        super.init(size: viewSize)
        scaleMode = .resizeFill
        backgroundColor = UIColor(hex: pack.paper)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        addChild(world)
        addChild(cam)
        camera = cam
        build()
        look(at: CGPoint(x: pack.start.x, y: pack.start.y), zoom: CGFloat(pack.start.zoom), animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func sk(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: worldSize.height - p.y) }
    func art(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: worldSize.height - p.y) }

    // MARK: 搭建

    private func build() {
        let paper = SKSpriteNode(color: UIColor(hex: pack.paper), size: worldSize)
        paper.anchorPoint = .zero
        paper.zPosition = -10
        world.addChild(paper)
        for tile in pack.map.tiles {
            guard let image = UIImage(contentsOfFile: pack.folder.appendingPathComponent(tile.file).path) else { continue }
            let node = SKSpriteNode(texture: SKTexture(image: image), size: CGSize(width: tile.w, height: tile.h))
            node.anchorPoint = CGPoint(x: 0, y: 1)
            node.position = sk(CGPoint(x: tile.x, y: tile.y))
            node.zPosition = 50 // 线稿在涂过色的环境上面，涂色不会盖住别人的线
            world.addChild(node)
        }
        hits = pack.hitTable()
        for element in pack.elements {
            let saved = store.art(world: pack.id, element: element.id)
            let awake = saved?.isAwake == true
            switch element.kind {
            case .scenery:
                if awake, let part = store.parts(world: pack.id, element: element.id).first { showScenery(element, part) }
            case .actor:
                var parts = awake ? store.parts(world: pack.id, element: element.id) : []
                if parts.isEmpty, let sheet = pack.sheet(for: element) {
                    // 没画过：用空白的纸切出黑白的部件
                    parts = Cutout.parts(of: PaperEngine(artID: "blank", sheet: sheet), parts: element.parts ?? [],
                                         outputScale: textureScale(element))
                }
                let node = ActorNode(element: element, parts: parts, awake: awake, worldHeight: worldSize.height)
                world.addChild(node)
                actors[element.id] = node
                if awake { node.wake(in: roam(element)) } else { node.doze() }
            }
        }
    }

    /// 部件图的清晰度：放到最大时一个点对应两个像素左右就够，再大浪费内存。
    func textureScale(_ element: WorldPack.Element) -> CGFloat {
        switch element.kind {
        case .actor: return min(PaperEngine.scale, CGFloat(element.scale ?? 1) * zoomRange.upperBound * 1.5)
        case .scenery:
            let r = element.rect ?? [0, 0, 800, 600]
            return min(PaperEngine.scale, CGFloat(r[2]) / Paper.size.width * 1.5)
        }
    }

    func roam(_ element: WorldPack.Element) -> CGRect {
        guard let r = element.roam, r.count == 4 else { return .zero }
        return CGRect(x: r[0], y: worldSize.height - r[1] - r[3], width: r[2], height: r[3])
    }

    /// 环境元素在世界里的矩形（场景坐标）。
    private func worldRect(_ element: WorldPack.Element, paper f: CGRect) -> CGRect {
        let r = element.rect ?? [0, 0, 800, 600]
        let k = CGFloat(r[2]) / Paper.size.width
        let x = CGFloat(r[0]) + f.minX * k, y = CGFloat(r[1]) + f.minY * k
        return CGRect(x: x, y: worldSize.height - y - f.height * k, width: f.width * k, height: f.height * k)
    }

    private func showScenery(_ element: WorldPack.Element, _ part: PartImage) {
        scenery[element.id]?.removeFromParent()
        let rect = worldRect(element, paper: part.frame)
        let node = SKSpriteNode(texture: SKTexture(cgImage: part.image), size: rect.size)
        node.name = element.id
        node.zPosition = 10 + CGFloat(element.z)
        world.addChild(node)
        scenery[element.id] = node
        Motion.apply(element.motion ?? "none", to: node, rect: rect)
    }

    // MARK: 活过来

    /// 孩子画好了：换上新画，播放唤醒。
    func awaken(_ element: WorldPack.Element, parts: [PartImage]) {
        switch element.kind {
        case .scenery:
            guard let part = parts.first else { return }
            showScenery(element, part)
            if let node = scenery[element.id] { Motion.bloom(node) }
        case .actor:
            guard let node = actors[element.id] else { return }
            node.rebuild(parts: parts)
            Motion.bloom(node)
            node.wake(in: roam(element))
        }
        let center = elementCenter(element)
        Motion.sparkle(at: center, in: world)
    }

    func elementCenter(_ element: WorldPack.Element) -> CGPoint {
        switch element.kind {
        case .actor:
            guard let node = actors[element.id] else { return .zero }
            let f = node.calculateAccumulatedFrame()
            return CGPoint(x: f.midX, y: f.midY)
        case .scenery:
            let r = element.rect ?? [0, 0, 800, 600]
            return sk(CGPoint(x: r[0] + r[2] / 2, y: r[1] + r[3] / 2))
        }
    }

    // MARK: 镜头

    var zoom: CGFloat { 1 / cam.xScale }

    /// p 是世界坐标（y 向下）。
    func look(at p: CGPoint, zoom: CGFloat, animated: Bool, duration: TimeInterval = 0.5) {
        let z = min(max(zoom, fitZoom), zoomRange.upperBound)
        let target = clamp(sk(p), zoom: z)
        guard animated, !UIAccessibility.isReduceMotionEnabled else {
            cam.setScale(1 / z)
            cam.position = target
            return
        }
        let move = SKAction.group([.move(to: target, duration: duration), .scale(to: 1 / z, duration: duration)])
        move.timingMode = .easeInEaseOut
        cam.run(move)
    }

    func focus(on element: WorldPack.Element) {
        let c = elementCenter(element)
        look(at: art(c), zoom: max(zoom, 1.2), animated: true)
    }

    /// 整个世界刚好放得下的缩放。
    private var fitZoom: CGFloat {
        guard size.width > 0 else { return zoomRange.lowerBound }
        return max(zoomRange.lowerBound, min(size.width / worldSize.width, size.height / worldSize.height))
    }

    private func clamp(_ p: CGPoint, zoom z: CGFloat) -> CGPoint {
        let halfW = size.width / z / 2, halfH = size.height / z / 2
        func c(_ v: CGFloat, _ half: CGFloat, _ total: CGFloat) -> CGFloat {
            half * 2 >= total ? total / 2 : min(max(v, half), total - half)
        }
        return CGPoint(x: c(p.x, halfW, worldSize.width), y: c(p.y, halfH, worldSize.height))
    }

    /// 单指拖动：translation 是屏幕上的位移（点，y 向下）。
    func pan(by translation: CGPoint) {
        cam.removeAllActions()
        let p = CGPoint(x: cam.position.x - translation.x / zoom, y: cam.position.y + translation.y / zoom)
        cam.position = clamp(p, zoom: zoom)
    }

    /// 双指缩放：以手指中心（视图坐标）为焦点。
    func pinch(by factor: CGFloat, around viewPoint: CGPoint) {
        cam.removeAllActions()
        let before = convertPoint(fromView: viewPoint)
        let z = min(max(zoom * factor, fitZoom), zoomRange.upperBound)
        cam.setScale(1 / z)
        let after = convertPoint(fromView: viewPoint)
        cam.position = clamp(CGPoint(x: cam.position.x + before.x - after.x, y: cam.position.y + before.y - after.y), zoom: z)
    }

    // MARK: 点击

    func tap(at viewPoint: CGPoint) {
        let p = convertPoint(fromView: viewPoint)
        if let door, door.calculateAccumulatedFrame().insetBy(dx: -20, dy: -20).contains(p) {
            onDoor?()
            return
        }
        // 角色在上面，先看角色；叠在一起时选最上面的
        let hitActors = actors.values.filter { $0.hitFrame.contains(p) }.sorted { $0.zPosition > $1.zPosition }
        if let actor = hitActors.first {
            if actor.isAwake { actor.greet() }
            onTap?(actor.element)
            return
        }
        if let index = hits?.element(at: art(p)), pack.elements.indices.contains(index) {
            let element = pack.elements[index]
            if let node = scenery[element.id] { Motion.nudge(node) }
            onTap?(element)
        }
    }

    // MARK: 语言任务

    /// 提示：对的东西轻轻发光、跳一下。
    func hint(_ ids: Set<String>) {
        for id in ids {
            guard let element = pack.element(id) else { continue }
            if let actor = actors[id] { actor.greet() }
            if let node = scenery[id] { Motion.nudge(node) }
            Motion.halo(at: elementCenter(element), in: world)
        }
    }

    /// 答对了：它开心地跳一下，冒出光点。
    func cheer(_ id: String) {
        guard let element = pack.element(id) else { return }
        actors[id]?.greet()
        Motion.sparkle(at: elementCenter(element), in: world)
    }

    /// 挑战里找到的动物跟着回到门边。
    func bringHome(_ id: String) {
        guard let actor = actors[id], let door else { return }
        let home = CGPoint(x: door.position.x + .random(in: -160...160), y: door.position.y - .random(in: 40...120))
        actor.go(to: home)
    }

    /// 门：核心词大多独立理解以后出现，不弹窗、不催。
    func showDoor(_ visible: Bool) {
        guard visible != (door != nil), let spot = pack.door, spot.count == 2 else { return }
        if !visible {
            door?.run(.sequence([.fadeOut(withDuration: 0.4), .removeFromParent()]))
            door = nil
            return
        }
        let node = Motion.portal()
        node.position = sk(CGPoint(x: spot[0], y: spot[1]))
        node.zPosition = 90
        node.alpha = 0
        world.addChild(node)
        node.run(.fadeIn(withDuration: 1.2))
        door = node
    }

    var doorCenter: CGPoint? { door.map { art($0.position) } }

    override func didChangeSize(_ oldSize: CGSize) {
        super.didChangeSize(oldSize)
        cam.position = clamp(cam.position, zoom: zoom)
    }
}
