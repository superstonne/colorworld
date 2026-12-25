import UIKit

/// 小人的样子存在 Documents/worlds/_kid/，和别的作品放在一起，家长清空作品时一起清掉。只存在这台 iPad 里。
///   look.json     发型、衣服、每一块的颜色
///   now.png       现在这一身上的笔迹，每画一笔存一次
///   <零件>.png    身体、每种发型、每套衣服各自的笔迹：换下来时收好，换回来还在，一笔不少
@MainActor
final class KidStore {
    private static let bodyName = "body"
    private let folder: URL
    private let content: KidContent
    private let queue = DispatchQueue(label: "kid-store", qos: .utility)
    private(set) var look: KidLook

    init(works: ArtStore, content: KidContent) {
        folder = works.root.appendingPathComponent("_kid", isDirectory: true)
        self.content = content
        let saved = (try? Data(contentsOf: folder.appendingPathComponent("look.json"))).flatMap { try? JSONDecoder().decode(KidLook.self, from: $0) }
        look = saved.flatMap { content.piece($0.hair) != nil && content.piece($0.outfit) != nil ? $0 : nil } ?? Self.fresh(content)
    }

    /// 第一次见面：随便来一身，不替她决定该是什么样。
    private static func fresh(_ content: KidContent) -> KidLook {
        let hair = Demo.isOn ? content.hairs.first : content.hairs.randomElement(), outfit = Demo.isOn ? content.outfits.first : content.outfits.randomElement()
        return KidLook(hair: hair?.id ?? "", outfit: outfit?.id ?? "")
    }

    /// 什么都没画过。
    var isBlank: Bool { look.fills.isEmpty && !FileManager.default.fileExists(atPath: url("now").path) }

    // MARK: 画纸

    private func sheet() -> Sheet? {
        KidContent.folder.flatMap { Sheet.load(id: "kid-" + look.name, folder: $0.appendingPathComponent("sheets/" + look.name, isDirectory: true)) }
    }

    /// 现在这一身的涂色纸，接着上次画。
    func open() -> PaperEngine? {
        queue.sync {}
        guard let sheet = self.sheet() else { return nil }
        let here = Set(sheet.inside.map(String.init)), fills = look.fills.filter { here.contains($0.key) }
        return PaperEngine(artID: "_kid/" + look.name, sheet: sheet, fills: fills, brushImage: image("now"), painted: Array(fills.keys))
    }

    /// 每画一步存一次。
    func save(_ engine: PaperEngine, isReady: Bool = false) {
        look.take(engine.fills, on: engine.sheet.inside)
        if isReady { look.isReady = true }
        write(engine.hasBrush ? engine.brushImage() : nil, to: "now")
        writeLook()
    }

    /// 换发型或者衣服：身上的笔迹拆开收好，再把新的一身拼起来。
    func change(_ engine: PaperEngine, hair: String? = nil, outfit: String? = nil) -> PaperEngine? {
        save(engine)
        let old = look
        var new = look
        if let hair { new.hair = hair }
        if let outfit { new.outfit = outfit }
        guard new != old else { return engine }
        look = new
        guard let sheet = self.sheet() else {
            look = old
            return nil
        }
        // 收好
        let worn = engine.hasBrush ? engine.brushImage() : nil
        queue.sync {}
        for part in parts(of: old, on: engine.sheet) { write(Self.merge(image(part.name), with: worn, inside: part.mask), to: part.name) }
        queue.sync {}
        // 拼起来
        let pieces = parts(of: new, on: sheet).compactMap { part in image(part.name).map { (image: $0, mask: part.mask) } }
        write(Self.join(pieces), to: "now")
        writeLook()
        return open()
    }

    /// 身体、头发、衣服，各占纸上哪里。
    private func parts(of look: KidLook, on sheet: Sheet) -> [(name: String, mask: CGImage?)] {
        let hair = Set(content.piece(look.hair)?.regions ?? []), outfit = Set(content.piece(look.outfit)?.regions ?? [])
        return [(Self.bodyName, sheet.mask(sheet.inside.subtracting(hair).subtracting(outfit))),
                (look.hair, sheet.mask(hair)), (look.outfit, sheet.mask(outfit))]
    }

    /// 旧的笔迹里，这次露在外面的换成新的；这次被盖住的（比如长裙下面的腿）还是原来的。
    static func merge(_ old: CGImage?, with new: CGImage?, inside mask: CGImage?) -> CGImage? {
        guard old != nil || new != nil, let mask, let context = Paper.makeContext(scale: PaperEngine.scale) else { return old }
        let all = Paper.bounds(context)
        if let old { context.draw(old, in: all) }
        context.clip(to: all, mask: mask)
        context.setBlendMode(.clear)
        context.fill(all)
        context.setBlendMode(.normal)
        if let new { context.draw(new, in: all) }
        return context.makeImage()
    }

    /// 几块笔迹拼成一张，各在各的地方。
    static func join(_ pieces: [(image: CGImage, mask: CGImage?)]) -> CGImage? {
        guard !pieces.isEmpty, let context = Paper.makeContext(scale: PaperEngine.scale) else { return nil }
        let all = Paper.bounds(context)
        for piece in pieces {
            context.saveGState()
            if let mask = piece.mask { context.clip(to: all, mask: mask) }
            context.draw(piece.image, in: all)
            context.restoreGState()
        }
        return context.makeImage()
    }

    // MARK: 文件

    private func url(_ name: String) -> URL { folder.appendingPathComponent(name + ".png") }
    private func image(_ name: String) -> CGImage? { UIImage(contentsOfFile: url(name).path)?.cgImage }

    private func write(_ image: CGImage?, to name: String) {
        let url = self.url(name), folder = self.folder, data = image.flatMap { UIImage(cgImage: $0).pngData() }
        queue.async {
            guard let data else {
                try? FileManager.default.removeItem(at: url)
                return
            }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do { try data.write(to: url, options: .atomic) } catch { print("小人的画没存上：\(error)") }
        }
    }

    private func writeLook() {
        guard let data = try? JSONEncoder().encode(look) else { return }
        let folder = self.folder
        queue.async {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do { try data.write(to: folder.appendingPathComponent("look.json"), options: .atomic) } catch { print("小人的样子没存上：\(error)") }
        }
    }

    /// 作品清空以后（文件由 ArtStore 一起删）。
    func forget() {
        queue.sync {}
        look = Self.fresh(content)
        try? FileManager.default.removeItem(at: folder)
    }
}
