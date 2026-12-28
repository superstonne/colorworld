import ImageIO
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
    var updated = Date()
    /// 贴图是用哪一版线稿和画法合成的（3：天空化成柔和的颜色；4：天空的颜色叠多了不发灰；5：天空的颜色更接近她选的）；旧的在打开世界时重新合成一次。
    var look: Int?
    static let currentLook = 5
}

extension ElementArt {
    /// 哪一项缺了、读不懂，就只有那一项从头来，别的都还在。
    init(from decoder: Decoder) throws {
        let all = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        fills = (try? all.decode([String: String].self, forKey: .fills)) ?? [:]
        painted = (try? all.decode([String].self, forKey: .painted)) ?? []
        log = ((try? all.decode([Lossy<DrawStep>].self, forKey: .log)) ?? []).compactMap(\.value)
        hasBrush = (try? all.decode(Bool.self, forKey: .hasBrush)) ?? false
        isAwake = (try? all.decode(Bool.self, forKey: .isAwake)) ?? false
        mainColor = try? all.decode(String.self, forKey: .mainColor)
        updated = (try? all.decode(Date.self, forKey: .updated)) ?? Date()
        look = try? all.decode(Int.self, forKey: .look)
    }
}

/// 作品存在 App 自己的文件夹：Documents/worlds/<世界>/<元素>/
///   art.json   填色、碰过的块、每一步
///   brush.png  笔迹层
///   texture.png  贴到 3D 模型上的整张画（可以随时从上面两个重新生成）
@MainActor
final class ArtStore {
    let root: URL
    private let queue = DispatchQueue(label: "art-store", qos: .utility)
    /// 还没写到盘上的画，先从这里读：刚存完马上去读，不会读到旧的。
    private let pending = Pending()

    private final class Pending: @unchecked Sendable {
        private let lock = NSLock()
        private var arts: [String: (id: UUID, art: ElementArt)] = [:]

        func art(_ key: String) -> ElementArt? { lock.withLock { arts[key]?.art } }
        func add(_ key: String, _ id: UUID, _ art: ElementArt) { lock.withLock { arts[key] = (id, art) } }
        /// 写完了。后面又存过一次的话，留着等那一次。
        func done(_ key: String, _ id: UUID) { lock.withLock { if arts[key]?.id == id { arts[key] = nil } } }
    }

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
        if let art = pending.art("\(world)/\(element)") { return art }
        let url = folder(world: world, element: element).appendingPathComponent("art.json")
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        if let art = SavedFile.read(ElementArt.self, at: url) { return art }
        // 整份都读不出来：笔迹和贴图还在，照着它们补一份，画不会没了
        var art = ElementArt()
        let dir = url.deletingLastPathComponent()
        art.hasBrush = FileManager.default.fileExists(atPath: dir.appendingPathComponent("brush.png").path)
        art.isAwake = FileManager.default.fileExists(atPath: dir.appendingPathComponent("texture.png").path)
        art.look = ElementArt.currentLook
        try? JSONEncoder().encode(art).write(to: url, options: .atomic)
        return art
    }

    func brush(world: String, element: String) -> CGImage? {
        settle(world: world, element: element)
        return UIImage(contentsOfFile: folder(world: world, element: element).appendingPathComponent("brush.png").path)?.cgImage
    }

    /// 上次存下的模型贴图。
    func texture(world: String, element: String) -> CGImage? {
        guard art(world: world, element: element) != nil else { return nil }
        settle(world: world, element: element)
        return UIImage(contentsOfFile: folder(world: world, element: element).appendingPathComponent("texture.png").path)?.cgImage
    }

    /// 缩小的一张，最长边 most 像素。直接从文件缩，不先把整张大图读进内存。
    func thumbnail(world: String, element: String, most: Int) -> CGImage? {
        guard art(world: world, element: element) != nil else { return nil }
        settle(world: world, element: element)
        let url = folder(world: world, element: element).appendingPathComponent("texture.png")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let how: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: most, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, how as CFDictionary)
    }

    /// 要读图，而这一张还在写：等它写完。
    private func settle(world: String, element: String) {
        if pending.art("\(world)/\(element)") != nil { flush() }
    }

    /// 模型贴图。线稿改过以后，用她的填色和笔迹重新合成一次，画一笔不少，只是线换成新的。
    func freshTexture(world: String, element: String, sheet: () -> Sheet?) -> CGImage? {
        let old = texture(world: world, element: element)
        guard old != nil, var art = art(world: world, element: element), art.look != ElementArt.currentLook, let sheet = sheet() else { return old }
        let engine = open(world: world, element: element, sheet: sheet)
        guard let new = engine.textureImage() else { return old }
        art.look = ElementArt.currentLook
        write(world: world, element: element, art: art, brush: engine.hasBrush ? engine.brushImage() : nil, texture: new)
        return new
    }

    /// 打开一个元素的涂色纸，接着上次画。
    func open(world: String, element: String, sheet: Sheet) -> PaperEngine {
        let saved = art(world: world, element: element)
        // 看笔迹那张图在不在，不看记的那一笔：存到一半退出去时，图是先写好的
        return PaperEngine(artID: "\(world)/\(element)", sheet: sheet, fills: saved?.fills ?? [:],
                           brushImage: brush(world: world, element: element),
                           painted: saved?.painted ?? [], log: saved?.log ?? [])
    }

    /// 存画。awake 为 nil 时保留原来的状态。texture 是贴到模型上的整张画。
    func save(world: String, element: String, engine: PaperEngine, awake: Bool? = nil, texture: CGImage? = nil) {
        var art = self.art(world: world, element: element) ?? ElementArt()
        art.fills = engine.fills
        art.painted = Array(engine.painted)
        art.log = engine.log
        art.hasBrush = engine.hasBrush
        if let awake { art.isAwake = awake }
        if awake == true { art.mainColor = engine.mainColor() }
        art.updated = Date()
        if texture != nil { art.look = ElementArt.currentLook }
        let brush = engine.hasBrush ? engine.brushImage() : nil
        write(world: world, element: element, art: art, brush: brush, texture: texture)
    }

    private func write(world: String, element: String, art: ElementArt, brush: CGImage?, texture: CGImage?) {
        let dir = folder(world: world, element: element)
        let json = try? JSONEncoder().encode(art)
        let brushData = brush.flatMap { UIImage(cgImage: $0).pngData() }
        let textureData = texture.flatMap { UIImage(cgImage: $0).pngData() }
        let key = "\(world)/\(element)", id = UUID()
        pending.add(key, id, art)
        queue.async { [pending] in
            defer { pending.done(key, id) }
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if let brushData {
                try? brushData.write(to: dir.appendingPathComponent("brush.png"), options: .atomic)
            } else {
                try? fm.removeItem(at: dir.appendingPathComponent("brush.png"))
            }
            if let textureData { try? textureData.write(to: dir.appendingPathComponent("texture.png"), options: .atomic) }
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
