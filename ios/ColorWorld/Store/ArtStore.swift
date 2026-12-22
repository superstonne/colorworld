import UIKit

/// 孩子给一个元素画的样子。
struct ElementArt: Codable {
    var fills: [String: String] = [:]
    var painted: [String] = []
    var log: [DrawStep] = []
    var hasBrush = false
    /// 点过“画好了”，元素已经活过来。
    var isAwake = false
    /// 用得最多的颜色，唤醒时念出来。
    var mainColor: String?
    /// 部件图在纸上的位置 [x, y, w, h]，和 parts/ 里的图一一对应。
    var partFrames: [String: [Double]] = [:]
    var updated = Date()
}

/// 作品存在 App 自己的文件夹：Documents/worlds/<世界>/<元素>/
///   art.json   填色、碰过的块、每一步
///   brush.png  笔迹层
///   parts/     活过来以后的部件图（可以随时从上面两个重新生成）
@MainActor
final class ArtStore {
    let root: URL
    private let queue = DispatchQueue(label: "art-store", qos: .utility)

    init(root: URL = ArtStore.defaultRoot) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    nonisolated static var defaultRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("worlds", isDirectory: true)
    }

    func folder(world: String, element: String) -> URL {
        root.appendingPathComponent(world, isDirectory: true).appendingPathComponent(element, isDirectory: true)
    }

    func art(world: String, element: String) -> ElementArt? {
        let url = folder(world: world, element: element).appendingPathComponent("art.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ElementArt.self, from: data)
    }

    func brush(world: String, element: String) -> CGImage? {
        UIImage(contentsOfFile: folder(world: world, element: element).appendingPathComponent("brush.png").path)?.cgImage
    }

    /// 上次活过来时切好的部件图。
    func parts(world: String, element: String) -> [PartImage] {
        guard let art = art(world: world, element: element) else { return [] }
        let dir = folder(world: world, element: element).appendingPathComponent("parts", isDirectory: true)
        return art.partFrames.compactMap { id, f in
            guard f.count == 4,
                  let image = UIImage(contentsOfFile: dir.appendingPathComponent("\(id).png").path)?.cgImage else { return nil }
            return PartImage(id: id, image: image, frame: CGRect(x: f[0], y: f[1], width: f[2], height: f[3]))
        }
    }

    /// 打开一个元素的涂色纸，接着上次画。
    func open(world: String, element: String, sheet: Sheet) -> PaperEngine {
        let saved = art(world: world, element: element)
        return PaperEngine(artID: "\(world)/\(element)", sheet: sheet, fills: saved?.fills ?? [:],
                           brushImage: saved?.hasBrush == true ? brush(world: world, element: element) : nil,
                           painted: saved?.painted ?? [], log: saved?.log ?? [])
    }

    /// 存画。awake 为 nil 时保留原来的状态。parts 是活过来以后的部件图。
    func save(world: String, element: String, engine: PaperEngine, awake: Bool? = nil, parts: [PartImage]? = nil) {
        var art = self.art(world: world, element: element) ?? ElementArt()
        art.fills = engine.fills
        art.painted = Array(engine.painted)
        art.log = engine.log
        art.hasBrush = engine.hasBrush
        if let awake { art.isAwake = awake }
        if awake == true { art.mainColor = engine.mainColor() }
        if let parts {
            art.partFrames = Dictionary(uniqueKeysWithValues: parts.map {
                ($0.id, [$0.frame.minX, $0.frame.minY, $0.frame.width, $0.frame.height].map { Double($0) })
            })
        }
        art.updated = Date()
        let brush = engine.hasBrush ? engine.brushImage() : nil
        write(world: world, element: element, art: art, brush: brush, parts: parts)
    }

    private func write(world: String, element: String, art: ElementArt, brush: CGImage?, parts: [PartImage]?) {
        let dir = folder(world: world, element: element)
        let json = try? JSONEncoder().encode(art)
        let brushData = brush.flatMap { UIImage(cgImage: $0).pngData() }
        let partData = parts?.map { ($0.id, UIImage(cgImage: $0.image).pngData()) }
        queue.async {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let brushData {
                try? brushData.write(to: dir.appendingPathComponent("brush.png"), options: .atomic)
            } else {
                try? fm.removeItem(at: dir.appendingPathComponent("brush.png"))
            }
            if let partData {
                let partsDir = dir.appendingPathComponent("parts", isDirectory: true)
                try? fm.removeItem(at: partsDir)
                try? fm.createDirectory(at: partsDir, withIntermediateDirectories: true)
                for (id, data) in partData { try? data?.write(to: partsDir.appendingPathComponent("\(id).png"), options: .atomic) }
            }
            // art.json 最后写：它在，前面的文件就都在
            try? json?.write(to: dir.appendingPathComponent("art.json"), options: .atomic)
        }
    }

    /// 等后台写完，测试用。
    func flush() { queue.sync {} }

    func clearAll() {
        flush()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
}
