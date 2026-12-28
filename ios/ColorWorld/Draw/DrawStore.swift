import UIKit

/// 她随便画的，存在 Documents/worlds/_drawn/<世界>/<编号>/：drawn.json 是画好没有、停在哪，其余和别的作品一样（见 ArtStore）。
/// 单独一个文件夹，原来的作品一个字都不改；家长清空作品时一起清掉。
@MainActor
final class DrawStore {
    private let arts: ArtStore
    private var known: [String: [Drawn]] = [:]

    init(works: ArtStore) { arts = ArtStore(root: works.root.appendingPathComponent("_drawn", isDirectory: true)) }

    private func file(_ one: Drawn) -> URL { arts.folder(world: one.world, element: one.id).appendingPathComponent("drawn.json") }

    /// 这个世界里画过的，新的在前。
    func all(in world: String) -> [Drawn] {
        if let list = known[world] { return list }
        let folder = arts.root.appendingPathComponent(world, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let list = names.compactMap { name -> Drawn? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name).appendingPathComponent("drawn.json")) else { return nil }
            return try? JSONDecoder().decode(Drawn.self, from: data)
        }.sorted { $0.made > $1.made }
        known[world] = list
        return list
    }

    /// 画好了的，给「我的创作」看。
    func gallery(in world: String) -> [Drawn] { all(in: world).filter { $0.done != nil } }
    /// 停在世界里的，新的在前。
    func parked(in world: String) -> [Drawn] { Array(all(in: world).filter { $0.done != nil && $0.parked?.count == 2 }.prefix(Drawn.most)) }

    /// 上次没画完的接着画，没有就拿一张新的白纸。
    func draft(in world: String) -> Drawn { all(in: world).first { $0.done == nil } ?? Drawn(world: world) }

    /// 新的，或者改过的。
    func keep(_ one: Drawn) {
        var list = all(in: one.world)
        if let i = list.firstIndex(where: { $0.id == one.id }) { list[i] = one } else { list.insert(one, at: 0) }
        known[one.world] = list
        let url = file(one)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(one).write(to: url, options: .atomic)
        } catch {
            print("随便画的没存上：\(error)")
        }
    }

    /// 停到了哪儿；nil 是不在世界里了。
    func park(_ id: String, in world: String, at spot: SIMD2<Float>?) {
        guard var one = all(in: world).first(where: { $0.id == id }) else { return }
        one.parked = spot.map { [$0.x, $0.y] }
        keep(one)
    }

    // MARK: 画

    func open(_ one: Drawn, sheet: Sheet) -> PaperEngine {
        arts.flush()
        return arts.open(world: one.world, element: one.id, sheet: sheet)
    }

    /// 每画一步存一次；done 时连整张画一起存。
    func save(_ one: Drawn, engine: PaperEngine, done: Bool = false) {
        if !all(in: one.world).contains(where: { $0.id == one.id }) { keep(one) }
        arts.save(world: one.world, element: one.id, engine: engine, awake: done ? true : nil, texture: done ? engine.textureImage(scale: 1) : nil)
        // 画写到盘上了，才能记「画好了」
        if done { arts.flush() }
    }

    func picture(of one: Drawn) -> UIImage? {
        arts.flush()
        return arts.texture(world: one.world, element: one.id).map { UIImage(cgImage: $0) }
    }

    /// 作品清空以后。
    func forget() {
        arts.flush()
        known = [:]
    }
}
