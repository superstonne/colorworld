import Foundation
import simd

// 小玩法（喷泉、游行、水果宴……）自己做的那些小东西：水珠、气球、盖子。样子和苹果的一样写法，画在 Kotlin 那边（见 Port/Stage.swift）。

public struct UIColor: Equatable, Sendable {
    public let rgb: SIMD3<Float>, alpha: Float
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) { (rgb, self.alpha) = (SIMD3(Float(red), Float(green), Float(blue)), Float(alpha)) }
    public init(white: CGFloat, alpha: CGFloat) { self.init(red: white, green: white, blue: white, alpha: alpha) }
    public init(hex: String) {
        let n = UInt32(hex.dropFirst(hex.hasPrefix("#") ? 1 : 0), radix: 16) ?? 0xffffff
        self.init(red: CGFloat((n >> 16) & 255) / 255, green: CGFloat((n >> 8) & 255) / 255, blue: CGFloat(n & 255) / 255, alpha: 1)
    }
}

public struct PhysicallyBasedMaterial: Material {
    public struct BaseColor {
        public var tint: UIColor
        public init(tint: UIColor) { self.tint = tint }
    }
    public var baseColor = BaseColor(tint: UIColor(white: 1, alpha: 1))
    public init() {}
    public var look: Look { Look(color: baseColor.tint.rgb) }
}

public struct UnlitMaterial: Material {
    public typealias BaseColor = PhysicallyBasedMaterial.BaseColor
    public struct Opacity {
        public var scale: Float
        public init(scale: Float, texture: TextureResource? = nil) { self.scale = scale }
    }
    public enum Blending { case opaque, transparent(opacity: Opacity) }
    public var color = BaseColor(tint: UIColor(white: 1, alpha: 1))
    public var blending = Blending.opaque
    public init(applyPostProcessToneMap: Bool = true) {}
    public var look: Look {
        if case .transparent(let how) = blending { return Look(color: color.tint.rgb, alpha: how.scale, isFlat: true) }
        return Look(color: color.tint.rgb, isFlat: true)
    }
}

public struct MeshBuffer<Element> {
    public let elements: [Element]
    public init(_ elements: [Element]) { self.elements = elements }
}

public struct MeshDescriptor {
    public enum Primitives { case triangles([UInt32]) }
    public var name: String
    public var positions = MeshBuffer<SIMD3<Float>>([])
    public var normals: MeshBuffer<SIMD3<Float>>?
    public var primitives: Primitives?
    public init(name: String = "") { self.name = name }
}

/// 一个形状，只做一次，好几处一起用。id 从 1 起，Kotlin 没见过的那几个来问样子。
@MainActor
public final class MeshResource {
    public enum Shape {
        case sphere(Float), box(SIMD3<Float>), plane(Float, Float)
        case mesh([SIMD3<Float>], [SIMD3<Float>], [UInt32])
        /// 她的一张画鼓成立体的：哪张画、最长一边多少米。
        case toy(String, Float)
        /// 照着世界里的一样东西复制一个：哪样、最长一边多少米。
        case copy(String, Float)
        /// 贴着她一张画的形状：哪张画，点、朝向、贴图坐标、面。
        case skin(String, [SIMD3<Float>], [SIMD3<Float>], [SIMD2<Float>], [UInt32])
    }
    private static var count = 0
    public let id: Int
    public let shape: Shape
    public init(_ shape: Shape) {
        Self.count += 1
        id = Self.count
        self.shape = shape
    }

    public static func generateSphere(radius: Float) -> MeshResource { MeshResource(.sphere(radius)) }
    public static func generateBox(size: SIMD3<Float>) -> MeshResource { MeshResource(.box(size)) }
    public static func generatePlane(width: Float, depth: Float) -> MeshResource { MeshResource(.plane(width, depth)) }
    public static func generate(from all: [MeshDescriptor]) throws -> MeshResource {
        let one = all[0]
        guard case .triangles(let faces)? = one.primitives else { return MeshResource(.mesh([], [], [])) }
        return MeshResource(.mesh(one.positions.elements, one.normals?.elements ?? [], faces))
    }

    var bounds: BoundingBox {
        switch shape {
        case .sphere(let r): return BoundingBox(min: SIMD3(repeating: -r), max: SIMD3(repeating: r))
        case .box(let size): return BoundingBox(min: size / -2, max: size / 2)
        case .plane(let w, let d): return BoundingBox(min: [-w / 2, 0, -d / 2], max: [w / 2, 0, d / 2])
        case .mesh(let points, _, _), .skin(_, let points, _, _, _): return points.reduce(BoundingBox.empty) { $0.union(BoundingBox(min: $1, max: $1)) }
        case .toy, .copy: return .empty      // 谁做的谁量，见 ownBounds
        }
    }
}

@MainActor
public final class ModelEntity: Entity {
    public struct Model {
        public var mesh: MeshResource
        public var materials: [any Material]
    }
    public var model: Model?

    public required init() { super.init() }
    public convenience init(mesh: MeshResource, materials: [any Material]) {
        self.init()
        model = Model(mesh: mesh, materials: materials)
        ownBounds = mesh.bounds
    }
    public override func copy(from old: Entity) {
        super.copy(from: old)
        model = (old as? ModelEntity)?.model
    }
}
