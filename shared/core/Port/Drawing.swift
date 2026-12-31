import Foundation
import RealityKit

// 照镜子、随便画了就能玩，在安卓上缺的那几样：她的画在 Kotlin 那边，这里只拿到算好的数。

extension MirrorPlay {
    /// 她涂的那张每一块里抽了些什么颜色的点，Kotlin 贴画时就量好了："世界/元素"。
    static var known: [String: [Int: [SIMD3<Int>]]] = [:]
    static func dots(in image: CGImage, on sheet: Sheet) -> [Int: [SIMD3<Int>]]? { known[image.key] }
}

extension Sheet {
    /// 她正点在镜子里的哪一块，Kotlin 说的。
    @MainActor static var touched: Int?
    /// 自动试玩时没有人说点在哪一块：照部位写着的地方找。
    @MainActor static var parts: [Looks.Part] = []
    @MainActor func region(at p: CGPoint) -> Int? { Self.touched ?? Self.parts.first { $0.places.contains { $0.at == p } }?.regions.first }
}

/// 从她的画里读出来的：Puff 的格子里每格有多不透明，和用得最多的几种颜色。
struct DrawnInk {
    let ink: [Float]
    let picture: CGImage
    let colors: [SIMD3<Float>]
    @MainActor static var known: [String: DrawnInk] = [:]

    init(id: String, ink: [Float], colors: [SIMD3<Float>]) { (self.ink, self.colors, picture) = (ink, colors, CGImage("drawn:" + id)) }
    @MainActor init?(_ engine: PaperEngine) {
        guard let one = Self.known[engine.artID] else { return nil }
        self = one
    }
}

extension TextureResource {
    struct CreateOptions {
        enum Semantic { case color }
        init(semantic: Semantic) {}
    }
    static func generate(from image: CGImage, options: CreateOptions) throws -> TextureResource { TextureResource(name: image.key) }
}

extension Toy {
    /// 她画的东西，形状在这边鼓好，贴上她的画。
    static func body(_ puff: Puff, texture: TextureResource, line: Float?) -> ModelEntity? {
        guard !puff.positions.isEmpty else { return nil }
        let mesh = MeshResource(.skin(texture.name, puff.positions, puff.normals, puff.uvs, puff.indices))
        return ModelEntity(mesh: mesh, materials: [])
    }
}

extension Lush { func adoptFriend(_ toy: Entity) {} }

extension Food {
    /// 随便画的是一张白纸。
    static func sheet(_ food: Food?) -> Sheet? { food.flatMap { sheet($0) } ?? Sheet(parts: []) }
}

/// 她随便画的有哪些、停在哪。画存在 Kotlin 那边（worlds/_drawn/<世界>/<编号>），这里只有说明，写在同一个地方。
@MainActor
final class DrawStore {
    private let root: URL
    private var known: [String: [Drawn]] = [:]

    init(works: AppModel.Shelf) { root = works.root }
    init(root: URL) { self.root = root }

    private func file(_ world: String) -> URL { root.appendingPathComponent(world).appendingPathComponent("drawn.json") }

    /// 新的在前。
    func all(in world: String) -> [Drawn] {
        if let list = known[world] { return list }
        let list = (try? Data(contentsOf: file(world))).flatMap { try? JSONDecoder().decode([Drawn].self, from: $0) } ?? []
        known[world] = list
        return list
    }
    func gallery(in world: String) -> [Drawn] { all(in: world).filter { $0.done != nil } }
    func parked(in world: String) -> [Drawn] { Array(all(in: world).filter { $0.done != nil && $0.parked?.count == 2 }.prefix(Drawn.most)) }
    func draft(in world: String) -> Drawn { all(in: world).first { $0.done == nil } ?? Drawn(world: world) }

    func keep(_ one: Drawn) {
        var list = all(in: one.world)
        if let i = list.firstIndex(where: { $0.id == one.id }) { list[i] = one } else { list.insert(one, at: 0) }
        known[one.world] = list
        let url = file(one.world)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(list).write(to: url, options: .atomic)
        } catch {
            print("随便画的没存上：\(error)")
        }
    }
    func park(_ id: String, in world: String, at spot: SIMD2<Float>?) {
        guard var one = all(in: world).first(where: { $0.id == id }) else { return }
        one.parked = spot.map { [$0.x, $0.y] }
        keep(one)
    }

    func open(_ one: Drawn, sheet: Sheet) -> PaperEngine { PaperEngine(artID: one.id, sheet: sheet) }
    /// 画由 Kotlin 存。
    func save(_ one: Drawn, engine: PaperEngine, done: Bool = false) {}
    func forget() { known = [:] }
}
