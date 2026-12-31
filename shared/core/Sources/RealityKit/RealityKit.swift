import Foundation
@_exported import simd

// 安卓没有苹果的 RealityKit。Actor.swift 这些管「怎么过日子」的规则只用到它很小的一角：
// 一个东西在哪、朝哪、多大，正在放哪一段动作。这里照样子写一份，规则一个字不用改；
// 真正画出来是 Kotlin 那边的 Filament，每帧把这里的数拿去摆（见 Port/Life.swift）。

@MainActor
open class Entity {
    public var name = ""
    public private(set) weak var parent: Entity?
    public private(set) var children: [Entity] = []
    public var position = SIMD3<Float>.zero
    public var orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
    public var scale = SIMD3<Float>(repeating: 1)
    public var components = ComponentSet()
    public var availableAnimations: [AnimationResource] = []
    /// 模型有多大，由 Kotlin 量好告诉这边。没有模型的是空的。
    public var ownBounds = BoundingBox.empty
    /// 正在放的一段；换动作时，上一段还要淡出多久。
    public private(set) var player: AnimationPlaybackController?
    public private(set) var fading: (player: AnimationPlaybackController, left: Float, whole: Float)?

    /// 藏起来了没有；藏起来的连里面的一起不画。
    public var isEnabled = true

    public required init() {}

    public var transform: Transform {
        get { Transform(scale: scale, rotation: orientation, translation: position) }
        set { (scale, orientation, position) = (newValue.scale, newValue.rotation, newValue.translation) }
    }

    public func removeFromParent() {
        parent?.children.removeAll { $0 === self }
        parent = nil
    }

    public func clone(recursive: Bool) -> Self {
        let new = Self()
        new.copy(from: self)
        if recursive { for child in children { new.addChild(child.clone(recursive: true)) } }
        return new
    }

    open func copy(from old: Entity) {
        name = old.name
        transform = old.transform
        isEnabled = old.isEnabled
        components = old.components
        ownBounds = old.ownBounds
    }

    public func position(relativeTo other: Entity?) -> SIMD3<Float> {
        let at = transformMatrix(relativeTo: other).columns.3
        return SIMD3(at.x, at.y, at.z)
    }

    public func setPosition(_ p: SIMD3<Float>, relativeTo other: Entity?) {
        guard let parent, parent !== other else { return position = p }
        let whole = other.map { $0.convert(position: p, to: nil) } ?? p, q = parent.transformMatrix(relativeTo: nil).inverse * SIMD4(whole, 1)
        position = SIMD3(q.x, q.y, q.z)
    }

    /// other（空着是整个世界）里的一个方向，在自己身上是朝哪。
    public func convert(direction way: SIMD3<Float>, from other: Entity?) -> SIMD3<Float> {
        let whole = other.map { $0.transformMatrix(relativeTo: nil) * SIMD4(way, 0) } ?? SIMD4(way, 0), q = transformMatrix(relativeTo: nil).inverse * whole
        return SIMD3(q.x, q.y, q.z)
    }

    public func addChild(_ child: Entity) {
        child.parent?.children.removeAll { $0 === child }
        child.parent = self
        children.append(child)
    }

    /// 大小。只在刚装好时量一次，那时都还没转，只算挪和放大。
    public func visualBounds(recursive: Bool = true, relativeTo other: Entity?) -> BoundingBox {
        var box = ownBounds
        if recursive { for child in children { box = box.union(child.visualBounds(relativeTo: self)) } }
        var e: Entity? = self
        while let now = e, now !== other, !box.isEmpty {
            box = BoundingBox(min: box.min * now.scale + now.position, max: box.max * now.scale + now.position)
            e = now.parent
        }
        return box
    }

    public func transformMatrix(relativeTo other: Entity?) -> simd_float4x4 {
        let x = orientation.act([scale.x, 0, 0]), y = orientation.act([0, scale.y, 0]), z = orientation.act([0, 0, scale.z])
        let mine = simd_float4x4(SIMD4(x, 0), SIMD4(y, 0), SIMD4(z, 0), SIMD4(position, 1))
        guard let parent, parent !== other else { return mine }
        return parent.transformMatrix(relativeTo: other) * mine
    }

    /// 自己身上的一点，在 other（空着是整个世界）里是哪里。
    public func convert(position p: SIMD3<Float>, to other: Entity?) -> SIMD3<Float> {
        let q = transformMatrix(relativeTo: other) * SIMD4(p, 1)
        return SIMD3(q.x, q.y, q.z)
    }

    @discardableResult
    public func playAnimation(_ clip: AnimationResource, transitionDuration: TimeInterval = 0, startsPaused: Bool = false) -> AnimationPlaybackController {
        let new = AnimationPlaybackController(clip.definition)
        fading = player.flatMap { transitionDuration > 0 ? ($0, Float(transitionDuration), Float(transitionDuration)) : nil }
        player = new
        return new
    }

    /// 动作往前走 dt 秒。真的 RealityKit 自己会走，这边由 Life 每帧叫一次。
    public func stepAnimation(_ dt: Float) {
        player?.step(dt)
        guard var old = fading else { return }
        old.player.step(dt)
        old.left -= dt
        fading = old.left > 0 ? old : nil
    }
}

public struct Transform {
    public var scale: SIMD3<Float>, rotation: simd_quatf, translation: SIMD3<Float>
    public init(scale: SIMD3<Float> = SIMD3(repeating: 1), rotation: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0]), translation: SIMD3<Float> = .zero) {
        (self.scale, self.rotation, self.translation) = (scale, rotation, translation)
    }
}

/// 淡一点。
public struct OpacityComponent {
    public var opacity: Float
    public init(opacity: Float) { self.opacity = opacity }
}

public struct ComponentSet {
    var hasModel = false
    public private(set) var opacity: Float = 1
    public init() {}
    public func has(_ kind: ModelComponent.Type) -> Bool { hasModel }
    public subscript(_ kind: ModelComponent.Type) -> ModelComponent? { hasModel ? ModelComponent() : nil }
    public mutating func set(_ model: ModelComponent) { hasModel = true }
    public mutating func set(_ pale: OpacityComponent) { opacity = pale.opacity }
}

/// 材质和贴图在 Kotlin 那边，这里只要有个名字。
public protocol Material { var look: Look { get } }
extension Material { public var look: Look { Look() } }
/// 画的时候要的几个数：什么颜色、多实、管不管光。
public struct Look: Equatable {
    public var color = SIMD3<Float>(repeating: 1), alpha: Float = 1, isFlat = false
    public init(color: SIMD3<Float> = SIMD3(repeating: 1), alpha: Float = 1, isFlat: Bool = false) { (self.color, self.alpha, self.isFlat) = (color, alpha, isFlat) }
}
/// 一张贴图，只有名字，画在 Kotlin 那边。
public final class TextureResource: Sendable {
    public let name: String
    public init(name: String) { self.name = name }
}

public struct ModelComponent {
    public var materials: [any Material] = []
    public init() {}
}

public struct BoundingBox: Equatable, Sendable {
    public var min: SIMD3<Float>, max: SIMD3<Float>
    public static let empty = BoundingBox(min: SIMD3(repeating: .infinity), max: SIMD3(repeating: -.infinity))

    public init(min: SIMD3<Float>, max: SIMD3<Float>) { (self.min, self.max) = (min, max) }
    public var isEmpty: Bool { min.x > max.x }
    public var extents: SIMD3<Float> { isEmpty ? .zero : max - min }
    public var center: SIMD3<Float> { isEmpty ? .zero : (min + max) / 2 }
    public func union(_ other: BoundingBox) -> BoundingBox { BoundingBox(min: simd_min(min, other.min), max: simd_max(max, other.max)) }
}

public enum AnimationRepeatMode: Sendable { case none, `repeat` }

/// 整条时间轴，或者从里面剪出来的一段（秒）。
public struct AnimationView: Sendable {
    public let start: Double, end: Double, repeatMode: AnimationRepeatMode

    public init(source: AnimationView, repeatMode: AnimationRepeatMode, trimStart: Double, trimEnd: Double) {
        (start, end, self.repeatMode) = (trimStart, trimEnd, repeatMode)
    }
    public init(whole end: Double) { (start, self.end, repeatMode) = (0, end, .none) }
}

public final class AnimationResource: Sendable {
    public let definition: AnimationView
    init(_ definition: AnimationView) { self.definition = definition }

    public static func generate(with view: AnimationView) throws -> AnimationResource { AnimationResource(view) }
    /// 模型里的整条时间轴。
    public static var timeline: AnimationResource { AnimationResource(AnimationView(whole: 3600)) }
}

public final class AnimationPlaybackController {
    public var speed: Float = 1
    /// 这一段放到第几秒。
    public var time: TimeInterval = 0
    private let view: AnimationView
    init(_ view: AnimationView) { self.view = view }

    private var length: Double { max(view.end - view.start, 0.001) }

    func step(_ dt: Float) {
        time += Double(dt * speed)
        time = view.repeatMode == .repeat ? time.truncatingRemainder(dividingBy: length) : min(time, length)
    }

    /// 现在该看整条时间轴的第几秒。最后一帧停在这一段里面，不露出下一段的头一帧。
    public var moment: Float { Float(view.start + min(time, max(length - 1.0 / 24, 0))) }
}
