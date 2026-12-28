import UIKit

/// 她种过的，存在 Documents/worlds/_garden/<世界>/<编号>/：crop.json 是种了什么、摘了几个，其余和别的作品一样（见 ArtStore）。
/// 放在作品文件夹里面，家长清空作品时一起清掉。吃完了画也留着，在「我的创作」里。
@MainActor
final class CropStore {
    private let arts: ArtStore
    private var known: [String: [Crop]] = [:]

    init(works: ArtStore) { arts = ArtStore(root: works.root.appendingPathComponent("_garden", isDirectory: true)) }

    private func file(_ crop: Crop) -> URL { arts.folder(world: crop.world, element: crop.id).appendingPathComponent("crop.json") }

    /// 这个世界里种过的，新的在前。
    func all(in world: String) -> [Crop] {
        if let list = known[world] { return list }
        let folder = arts.root.appendingPathComponent(world, isDirectory: true)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let list = names.compactMap { name -> Crop? in
            guard let data = try? Data(contentsOf: folder.appendingPathComponent(name).appendingPathComponent("crop.json")) else { return nil }
            return try? JSONDecoder().decode(Crop.self, from: data)
        }.sorted { $0.made > $1.made }
        known[world] = list
        return list
    }

    func planted(in world: String) -> [Crop] { all(in: world).filter { $0.planted != nil } }

    /// 种这个：上次没画完的接着画，没有就拿一张新的。
    func draft(_ word: String, in world: String) -> Crop {
        all(in: world).first { $0.word == word && $0.planted == nil } ?? Crop(word: word, world: world)
    }

    /// 新种的，或者改过的。
    func keep(_ crop: Crop) {
        var list = all(in: crop.world)
        if let i = list.firstIndex(where: { $0.id == crop.id }) { list[i] = crop } else { list.insert(crop, at: 0) }
        known[crop.world] = list
        let url = file(crop)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(crop).write(to: url, options: .atomic)
        } catch {
            print("种的菜没存上：\(error)")
        }
    }

    // MARK: 画

    func open(_ crop: Crop, sheet: Sheet) -> PaperEngine {
        arts.flush()
        return arts.open(world: crop.world, element: crop.id, sheet: sheet)
    }

    /// 每画一步存一次；done 时连整张画一起存。
    func save(_ crop: Crop, engine: PaperEngine, done: Bool = false) {
        if !all(in: crop.world).contains(where: { $0.id == crop.id }) { keep(crop) }
        arts.save(world: crop.world, element: crop.id, engine: engine, awake: done ? true : nil, texture: done ? engine.textureImage(scale: 1) : nil)
        // 画写到盘上了，才能记「画好了」
        if done { arts.flush() }
    }

    func picture(of crop: Crop) -> UIImage? {
        arts.flush()
        return arts.texture(world: crop.world, element: crop.id).map { UIImage(cgImage: $0) }
    }

    /// 作品清空以后。
    func forget() {
        arts.flush()
        known = [:]
    }
}
