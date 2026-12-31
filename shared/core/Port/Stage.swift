import Foundation
import RealityKit

// 小玩法（Feast、Parade、Spring……）的画面那一半。iPad 上它们直接往 RealityKit 里添东西；
// 这里添进替身，每帧把看得见的一件件报给 Kotlin 去画。规则和画面的代码都是 iPad 那几份，原样编进来。

/// 一张画：key 说是哪张，画在 Kotlin 那边。
/// art:世界/元素（涂过的是她的画，没涂过是线稿）、wish:世界/哪个愿望/什么吃的、parts:{parts,colors} 照着形状画一张。
final class CGImage: Equatable {
    let key: String
    init(_ key: String) { self.key = key }
    static func == (a: CGImage, b: CGImage) -> Bool { a.key == b.key }
}
struct UIImage: Equatable {
    let cgImage: CGImage?
    init(cgImage: CGImage) { self.cgImage = cgImage }
    var key: String { cgImage?.key ?? "" }
}

/// 内容包里写好形状的一张画纸。
struct Sheet {
    let parts: [String]
}
extension Food {
    static func sheet(_ food: Food) -> Sheet? { food.parts.isEmpty ? nil : Sheet(parts: food.parts) }
}
extension WorldPack {
    /// 她的画自己带着剪影，这里不用真的画纸。
    func sheet(for element: Element) -> Sheet? { Sheet(parts: []) }
}

/// 只用来照着形状上色。
struct PaperEngine {
    let artID: String, sheet: Sheet, fills: [String: String]
    init(artID: String, sheet: Sheet, fills: [String: String] = [:]) { (self.artID, self.sheet, self.fills) = (artID, sheet, fills) }

    func textureImage(scale: CGFloat = 1) -> CGImage? {
        struct Page: Encodable { let parts: [String], colors: [String] }
        let colors = (0..<sheet.parts.count).map { fills[String($0 + 2)] ?? Paper.white }
        let coder = JSONEncoder()
        coder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? coder.encode(Page(parts: sheet.parts, colors: colors)) else { return nil }
        return CGImage("parts:" + String(decoding: data, as: UTF8.self))
    }
}

@MainActor
enum Toy {
    /// 每张画竖着占最长一边的几成，Kotlin 量好告诉这边；没量过的当 0.8。
    static var tall: [String: Float] = [:]
    /// 同一张画、一样大的共用一个形状。
    private static var made: [String: MeshResource] = [:]

    static func make(_ engine: PaperEngine, size: Float, wearing picture: CGImage? = nil, isLush: Bool = false) -> ModelEntity? {
        guard let picture = picture ?? engine.textureImage() else { return nil }
        return body(.toy(picture.key, size), high: size * (tall[picture.key] ?? 0.8), wide: size)
    }

    /// 底边正中在原点。
    static func body(_ shape: MeshResource.Shape, high: Float, wide: Float) -> ModelEntity {
        let key: String
        switch shape {
        case .toy(let name, let size): key = "toy \(size) \(name)"
        case .copy(let name, let size): key = "copy \(size) \(name)"
        default: key = ""
        }
        let mesh = made[key] ?? MeshResource(shape)
        if !key.isEmpty { made[key] = mesh }
        let toy = ModelEntity(mesh: mesh, materials: [])
        toy.name = "toy"
        toy.ownBounds = BoundingBox(min: [-wide / 2, 0, -wide / 2], max: [wide / 2, high, wide / 2])
        return toy
    }
    /// 换世界了：她可能又改了画，重新做。
    static func forget() { made = [:] }
}

@MainActor
enum GardenScene {
    static func toy(_ prop: Garden.Prop, id: String, size: Float, isLush: Bool) -> ModelEntity? {
        let fills = Dictionary(uniqueKeysWithValues: prop.colors.enumerated().map { (String($0.offset + 2), $0.element) })
        return Toy.make(PaperEngine(artID: id, sheet: Sheet(parts: prop.parts), fills: fills), size: size, isLush: isLush)
    }
}

extension Toon {
    static func convert(_ material: any RealityKit.Material) -> any RealityKit.Material { material }
}

@MainActor
enum Mood {
    /// 一片只有颜色的光、影子。
    static func light(_ color: UIColor) -> (any RealityKit.Material)? {
        var material = UnlitMaterial(applyPostProcessToneMap: false)
        material.color = UnlitMaterial.BaseColor(tint: color)
        material.blending = .transparent(opacity: .init(scale: color.alpha, texture: nil))
        return material
    }
}

/// 毛和描边在 Kotlin 那边自己加，这里什么都不用做。
@MainActor
final class Lush {
    var footShade: Float { 1 }
    func adoptFriend(_ toy: Entity, isBare: Bool) {}
    static func paper(of toy: Entity) -> TextureResource? { nil }
    static func keepOld(_ toy: Entity, paper: TextureResource?) {}
    static func outline(_ toy: Entity, width: Float) {}
    static func blend(_ toy: Entity, old: Float) {}
}

enum DemoLog {
    static let on = false
    static func step(_ text: String) {}
}

/// 小玩法用的钟：跟着世界的画面走。进了画板、退到后台，世界停了它也停，回来接着演。
/// gather.py 把那几个文件里的 Task.sleep、Date() 换成这里的，检查时也就能一帧帧快快地走完。
@MainActor
enum Beat {
    private static var time = 0.0
    private static var last = 0
    private static var waits: [Int: (due: Double, go: CheckedContinuation<Void, any Error>)] = [:]
    /// 刚有事做完：多跑两遍，让接着的那几步马上走。
    private static var isFresh = true

    /// 写在默认参数里的「现在」：Swift 不认得那里也在主线程上。
    nonisolated static func clock() -> Date { MainActor.assumeIsolated { now() } }
    static func now() -> Date { Date(timeIntervalSinceReferenceDate: time) }

    static func sleep(nanoseconds: UInt64) async throws {
        last += 1
        let id = last, due = time + Double(nanoseconds) / 1_000_000_000
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (go: CheckedContinuation<Void, any Error>) in
                if Task.isCancelled { go.resume(throwing: CancellationError()) } else { waits[id] = (due, go) }
            }
        } onCancel: {
            Task { @MainActor in
                waits.removeValue(forKey: id)?.go.resume(throwing: CancellationError())
                isFresh = true
            }
        }
    }

    static func step(_ dt: Float) {
        time += Double(dt)
        for (id, one) in waits.filter({ $0.value.due <= time }).sorted(by: { ($0.value.due, $0.key) < ($1.value.due, $1.key) }) {
            waits[id] = nil
            one.go.resume()
            isFresh = true
        }
        settle()
    }

    /// 排着队的几步现在就走。安卓没有谁替我们转主线程的队列，自己转。
    static func settle() {
        let times = isFresh ? 4 : 1
        isFresh = false
        for _ in 0..<times { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
    }
    static func wake() { isFresh = true }
}

/// 这一帧台上看得见的东西。
@MainActor
final class Stage {
    /// 每件几个数：第几件、哪个形状、颜色 3、多实、管不管光（1 是不管）、摆在哪（4×4 矩阵，一列一列）。
    static let width = 23
    private var numbers: [ObjectIdentifier: Int] = [:]
    private var last = 0
    private var shapes: [Int: MeshResource] = [:]

    func frame(_ root: Entity) -> [Float] {
        var out: [Float] = [], seen: [ObjectIdentifier: Int] = [:]
        func walk(_ entity: Entity, _ base: simd_float4x4, _ pale: Float) {
            guard entity.isEnabled else { return }
            let now = base * entity.transformMatrix(relativeTo: entity.parent), alpha = pale * entity.components.opacity
            if let one = entity as? ModelEntity, let model = one.model {
                let key = ObjectIdentifier(one), look = model.materials.first?.look ?? Look()
                let number = numbers[key] ?? { last += 1; return last }()
                seen[key] = number
                shapes[model.mesh.id] = model.mesh
                out += [Float(number), Float(model.mesh.id), look.color.x, look.color.y, look.color.z, look.alpha * alpha, look.isFlat ? 1 : 0]
                for c in [now.columns.0, now.columns.1, now.columns.2, now.columns.3] { out += [c.x, c.y, c.z, c.w] }
            }
            for child in entity.children { walk(child, now, alpha) }
        }
        let still = simd_float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1))
        for child in root.children { walk(child, still, 1) }
        numbers = seen
        return out
    }

    struct Shape: Encodable {
        let kind: String
        var size: [Float] = []
        var name: String?
        var points: [Float]?, normals: [Float]?, faces: [UInt32]?, uvs: [Float]?
    }

    /// Kotlin 第一次见到的形状是什么样。
    func shape(_ id: Int) -> Shape? {
        guard let mesh = shapes[id] else { return nil }
        switch mesh.shape {
        case .sphere(let r): return Shape(kind: "sphere", size: [r])
        case .box(let size): return Shape(kind: "box", size: [size.x, size.y, size.z])
        case .plane(let w, let d): return Shape(kind: "plane", size: [w, d])
        case .mesh(let points, let normals, let faces):
            return Shape(kind: "mesh", points: points.flatMap { [$0.x, $0.y, $0.z] }, normals: normals.flatMap { [$0.x, $0.y, $0.z] }, faces: faces)
        case .skin(let picture, let points, let normals, let uvs, let faces):
            return Shape(kind: "skin", name: picture, points: points.flatMap { [$0.x, $0.y, $0.z] }, normals: normals.flatMap { [$0.x, $0.y, $0.z] }, faces: faces, uvs: uvs.flatMap { [$0.x, $0.y] })
        case .toy(let picture, let size): return Shape(kind: "toy", size: [size], name: picture)
        case .copy(let id, let size): return Shape(kind: "copy", size: [size], name: id)
        }
    }
}
