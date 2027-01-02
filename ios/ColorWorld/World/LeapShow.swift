import RealityKit
import UIKit

/// 画好的小动物从画纸里跳到岛上（时间和轨迹在 PaperLeap.swift）。
/// 跳的是一个替身：站好不动的它，穿着孩子刚涂好的颜色。真的那只在原地藏着，替身一落地就换回来，所以别的规则都不用知道这件事。
@MainActor
final class LeapShow {
    /// 屏幕上的纸：外框（点，和 3D 画面同一套坐标），孩子画好的那张，和画跳走以后印着的淡淡的线。
    struct Page {
        let frame: CGRect
        let drawing: CGImage?
        let image: CGImage?
    }

    let id: String
    private let rule: PaperLeap
    private let page: Page
    /// 纸的坐标。替身在里面摆得和线稿一样，整个一起压扁、挪、转。
    private let stage = Entity()
    private let sheet: ModelEntity
    private let drawing: ModelEntity
    private let actor: Actor
    /// 纸的坐标相对于站在家里、朝向 0 的它。
    private let offset: SIMD3<Float>
    private let facing: simd_quatf
    private var time: Float = 0
    /// 画出来几帧了；画板还盖着时先等着不动。
    private var frames = 0
    var isReady: Bool { frames >= 4 }
    var isWaiting: Bool
    private var hasFollowed = false
    private(set) var hasTakenOff = false
    private(set) var hasLanded = false
    var onTakeOff: (() -> Void)?
    /// 镜头该跟过去了。
    var onFollow: (() -> Void)?

    /// standing 是站好的样子（材质是旧的），real 是现在在岛上的那只。
    init?(element: WorldPack.Element, standing: Entity, real: Entity, actor: Actor, page: Page, waits: Bool, in root: Entity) {
        guard let home = element.home?.vec3, page.frame.height > 10 else { return nil }
        let camera = element.paintCamera, look = camera.lookAt.vec3
        id = element.id
        self.page = page
        isWaiting = waits
        self.actor = actor
        offset = look - home
        facing = PaperLeap.turn(from: camera.position.vec3, to: look, up: camera.up.vec3)

        let copy = standing.clone(recursive: true)
        copy.isEnabled = true
        Self.dropShadows(copy)
        Self.dye(copy, like: real)
        Lush.blend(copy, old: 0)      // 颜色已经是新的，不从旧的慢慢化过来
        Toon.hush(copy, tone: .one, amount: 0)
        Toon.tuck(copy, under: [])
        copy.orientation = facing.inverse
        copy.position = facing.inverse.act(-offset)
        stage.addChild(copy)
        let bounds = copy.visualBounds(relativeTo: stage)
        guard !bounds.isEmpty, simd_length(bounds.extents).isFinite else { return nil }
        rule = PaperLeap(span: camera.orthoHeight, back: max(0, -bounds.min.z), front: max(0, bounds.max.z))

        sheet = Self.paper(page.image)
        drawing = Self.paper(page.drawing)
        root.addChild(sheet)
        root.addChild(drawing)
        root.addChild(stage)
        actor.entity.isEnabled = false
    }

    /// 每帧。eye、target 是镜头，size 是 3D 画面的大小。
    func update(dt: Float, eye: SIMD3<Float>, target: SIMD3<Float>, halfView: Float, size: CGSize) {
        guard !hasLanded else { return }
        frames += 1
        if !isWaiting { time += min(dt, 0.05) }      // 刚收起画板时会卡一下，不能跳过一大段
        let slot = page.frame
        let view = PaperLeap.View(eye: eye, turn: PaperLeap.turn(from: eye, to: target, up: [0, 1, 0]), halfView: halfView, height: Float(size.height),
                                  paper: SIMD2(Float(slot.midX - size.width / 2), Float(size.height / 2 - slot.midY)), paperHeight: Float(slot.height))
        let q = actor.upright
        let home = PaperLeap.Stand(at: actor.entity.position + q.act(offset), turn: q * facing, size: .one)
        place(stage, rule.body(at: time, view: view, home: home))
        if let spot = rule.sheet(at: time, view: view, home: home) { place(sheet, spot) } else { sheet.isEnabled = false }
        if let now = rule.drawing(at: time, view: view) {
            place(drawing, now.spot)
            drawing.components.set(OpacityComponent(opacity: now.share))
        } else {
            drawing.isEnabled = false
        }
        if time >= PaperLeap.follows, !hasFollowed {
            hasFollowed = true
            onFollow?()
        }
        if time >= PaperLeap.takesOff, !hasTakenOff {
            hasTakenOff = true
            onTakeOff?()
        }
        if time >= PaperLeap.lands { hasLanded = true }
    }

    /// 落地了，或者被跳过了：替身和纸收走，真的那只露出来。
    func end() {
        hasLanded = true
        stage.removeFromParent()
        sheet.removeFromParent()
        drawing.removeFromParent()
        actor.entity.isEnabled = true
    }

    private static func paper(_ image: CGImage?) -> ModelEntity {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        if let image, let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) {
            material.color = .init(tint: .white, texture: .init(texture))
        } else {
            material.color = .init(tint: .white)
        }
        return ModelEntity(mesh: .generatePlane(width: 4.0 / 3, height: 1, cornerRadius: 0.05), materials: [material])
    }

    private func place(_ entity: Entity, _ spot: PaperLeap.Stand) {
        entity.transform = Transform(scale: spot.size, rotation: spot.turn, translation: spot.at)
    }

    /// 脚下的影子不跟着跳。
    private static func dropShadows(_ entity: Entity) {
        for child in Array(entity.children) {
            if child.name.hasPrefix("shadow_") { child.removeFromParent() } else { dropShadows(child) }
        }
    }

    /// 身上每一层都换成真的那只现在的颜色和画法，落地换回来时看不出来。
    private static func dye(_ copy: Entity, like real: Entity) {
        if var mine = copy.components[ModelComponent.self], let theirs = real.components[ModelComponent.self], mine.materials.count == theirs.materials.count {
            mine.materials = theirs.materials
            copy.components.set(mine)
        }
        for child in copy.children {
            if let same = real.children.first(where: { $0.name == child.name }) { dye(child, like: same) }
        }
    }
}
