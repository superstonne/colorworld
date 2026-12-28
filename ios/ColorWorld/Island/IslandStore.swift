import UIKit

/// 小岛存在 Documents/worlds/_island/：island.json 是放了什么，skins 里是她画的花纹（和别的作品一样，见 ArtStore）。
/// 放在作品文件夹里面，家长清空作品时一起清掉。
@MainActor
final class IslandStore {
    private let arts: ArtStore
    private let queue = DispatchQueue(label: "island.save", qos: .utility)
    private var file: URL { arts.root.appendingPathComponent("island.json") }

    init(works: ArtStore) { arts = ArtStore(root: works.root.appendingPathComponent("_island", isDirectory: true)) }

    func load() -> IslandSave {
        guard let data = try? Data(contentsOf: file) else { return IslandSave() }
        do { return try JSONDecoder().decode(IslandSave.self, from: data) } catch {
            // 读不出来的那份留着，不拿空的盖掉
            print("小岛读不出来：\(error)")
            try? FileManager.default.moveItem(at: file, to: arts.root.appendingPathComponent("island-\(Int(Date().timeIntervalSince1970)).json"))
            return IslandSave()
        }
    }

    /// 每动一下就存，在后面写，不占着画面。
    func keep(_ save: IslandSave) {
        let url = file
        queue.async {
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(save).write(to: url, options: .atomic)
            } catch { print("小岛没存上：\(error)") }
        }
    }

    func open(_ skin: String, sheet: Sheet) -> PaperEngine {
        arts.flush()
        return arts.open(world: "skins", element: skin, sheet: sheet)
    }

    func save(_ skin: String, engine: PaperEngine) {
        arts.save(world: "skins", element: skin, engine: engine, awake: true, texture: engine.textureImage(scale: 1, ink: Toy.warm))
        arts.flush()
    }

    /// 每画一步先存笔迹；整张花纹等收起画板时再做。
    func draft(_ skin: String, engine: PaperEngine) { arts.save(world: "skins", element: skin, engine: engine) }

    /// 花纹那一块正方形，缩成 side 像素。
    func picture(_ skin: String, square: [Double], side: Int) -> CGImage? {
        arts.texture(world: "skins", element: skin).flatMap { Self.cut($0, square: square, side: side) }
    }

    static func cut(_ image: CGImage, square: [Double], side: Int) -> CGImage? {
        guard square.count == 3 else { return nil }
        let k = Double(image.width) / Double(Food.width)
        guard let part = image.cropping(to: CGRect(x: square[0] * k, y: square[1] * k, width: square[2] * k, height: square[2] * k)),
              let context = Paper.makeContext(width: side, height: side) else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(x: 0, y: 0, width: side, height: side))
        return context.makeImage()
    }

    func flush() {
        arts.flush()
        queue.sync {}
    }
}
