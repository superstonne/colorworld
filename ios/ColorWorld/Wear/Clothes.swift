import RealityKit
import UIKit

/// 一只动物身上穿的衣服，在 3D 世界里的那一半。衣服的模型和动物的骨头、时间轴一样，两边同时播同一段动作（Actor.join）。
/// 衣服不挂在动物身上，每帧照着它摆：不然给动物换画、换画法、量大小时，会把衣服也算进去。
@MainActor
final class Clothes {
    /// 贴图宽多少。身上的衣服比涂色纸小得多，不用原来那么大，省内存。
    private static let width = 1024

    let actor: Actor
    private weak var world: World3D?
    private var pieces: [String: Entity] = [:]
    /// 身上的新画法是谁给的。
    private weak var painter: Lush?

    init(actor: Actor, in world: World3D) {
        self.actor = actor
        self.world = world
    }

    var worn: Set<String> { Set(pieces.keys) }

    /// 读一件的模型，贴上她的画。
    static func load(_ file: URL, picture: CGImage) async throws -> Entity {
        let model = try await Entity(contentsOf: file)
        let texture = try await TextureResource(image: small(picture), options: .init(semantic: .color))
        Toon.apply(to: model)
        Lush.models(model) { one in
            guard var component = one.components[ModelComponent.self] else { return }
            component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
            one.components.set(component)
        }
        return model
    }

    private static func small(_ picture: CGImage) -> CGImage {
        guard picture.width > width else { return picture }
        let size = CGSize(width: width, height: width * picture.height / picture.width), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in UIImage(cgImage: picture).draw(in: CGRect(origin: .zero, size: size)) }.cgImage ?? picture
    }

    /// 穿上。原来就穿着这件的，换成新的这一版。返回 false 是模型对不上，没穿。
    @discardableResult
    func put(_ model: Entity, as id: String) -> Bool {
        takeOff(id)
        guard let world else { return false }
        // 先放进世界再动，不在世界里的放不了动作
        world.root.addChild(model)
        guard actor.join(model) else {
            model.removeFromParent()
            return false
        }
        pieces[id] = model
        if let lush = world.lush, lush === painter { lush.adoptFriend(model) }
        follow(model)
        tuck()
        return true
    }

    func takeOff(_ id: String) {
        guard let old = pieces.removeValue(forKey: id) else { return }
        actor.part(with: old)
        old.removeFromParent()
        tuck()
    }

    /// 长毛的动物：压在衣服底下的毛收起来，脱了再放出来。
    private func tuck() {
        guard let world else { return }
        Toon.tuck(actor.entity, under: Set(pieces.keys.compactMap { world.pack.element($0)?.wear }))
    }

    func takeOffAll() { worn.forEach(takeOff) }

    /// 每帧，在动物走完这一步以后叫。
    func update() {
        // 实景刚打开、换了一份，都要重新给衣服换上
        if let lush = world?.lush, lush !== painter {
            painter = lush
            pieces.values.forEach { lush.adoptFriend($0) }
        }
        pieces.values.forEach(follow)
    }

    private func follow(_ model: Entity) {
        model.isEnabled = actor.entity.isEnabled
        model.setTransformMatrix(actor.place, relativeTo: nil)
    }
}
