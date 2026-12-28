import ImageIO
import UIKit

/// 衣柜：每件衣服她画过的每一版，和谁穿着哪几件。存在 Documents/worlds/_wardrobe/<世界>/：
///   wardrobe.json        有哪几版、谁穿着什么
///   <衣服>/<编号>.png     那一版的整张画
/// 放在作品文件夹里面，家长清空作品时一起清掉。画过的一版都不删。
@MainActor
final class WearStore {
    /// 画过的一版。
    struct Print: Codable, Equatable, Identifiable {
        let id: String
        /// 用得最多的颜色。
        var color: String?
    }

    /// 往后加字段一律可选，旧存档才读得出来。
    struct Closet: Codable, Equatable {
        var prints: [String: [Print]]?
        var outfits: [String: Wear.Outfit]?
        /// 又改过、还没点「画好了」的衣服：点了就收一版新的，哪怕是下次打开才点。
        var edited: [String]?
    }

    private let root: URL
    private var known: [String: Closet] = [:]
    /// 衣柜里的小图，读过的留着，点开就有。
    private let small = NSCache<NSString, UIImage>()
    private let queue = DispatchQueue(label: "wear-store", qos: .utility)

    init(works: ArtStore) { root = works.root.appendingPathComponent("_wardrobe", isDirectory: true) }

    private func folder(_ world: String) -> URL { root.appendingPathComponent(world, isDirectory: true) }
    private func file(_ world: String) -> URL { folder(world).appendingPathComponent("wardrobe.json") }
    private func file(_ world: String, _ garment: String, _ print: String) -> URL {
        folder(world).appendingPathComponent(garment, isDirectory: true).appendingPathComponent(print + ".png")
    }

    func closet(_ world: String) -> Closet {
        if let closet = known[world] { return closet }
        let closet = SavedFile.read(Closet.self, at: file(world)) ?? Closet()
        known[world] = closet
        return closet
    }

    /// 新的在前。
    func prints(of garment: String, in world: String) -> [Print] { closet(world).prints?[garment] ?? [] }
    func outfit(of who: String, in world: String) -> Wear.Outfit { closet(world).outfits?[who] ?? Wear.Outfit() }

    /// 又画好了一版。
    @discardableResult
    func add(_ image: CGImage, color: String?, of garment: String, in world: String) -> Print {
        let new = Print(id: UUID().uuidString, color: color), url = file(world, garment, new.id)
        var closet = self.closet(world)
        closet.prints = (closet.prints ?? [:]).merging([garment: [new] + prints(of: garment, in: world)]) { $1 }
        closet.edited?.removeAll { $0 == garment }
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? UIImage(cgImage: image).pngData()?.write(to: url, options: .atomic)
        }
        save(closet, world)
        return new
    }

    func isEdited(_ garment: String, in world: String) -> Bool { closet(world).edited?.contains(garment) == true }

    func edit(_ garment: String, in world: String) {
        guard !isEdited(garment, in: world) else { return }
        var closet = self.closet(world)
        closet.edited = (closet.edited ?? []) + [garment]
        save(closet, world)
    }

    func wear(_ outfit: Wear.Outfit, by who: String, in world: String) {
        var closet = self.closet(world)
        closet.outfits = (closet.outfits ?? [:]).merging([who: outfit]) { $1 }
        save(closet, world)
    }

    func picture(_ print: String, of garment: String, in world: String) -> CGImage? {
        flush()
        return UIImage(contentsOfFile: file(world, garment, print).path)?.cgImage
    }

    /// 衣柜里一格的小图。
    func thumbnail(_ print: String, of garment: String, in world: String) -> UIImage? {
        if let known = small.object(forKey: print as NSString) { return known }
        flush()
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file(world, garment, print) as CFURL, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let picture = UIImage(cgImage: image)
        small.setObject(picture, forKey: print as NSString)
        return picture
    }

    private func save(_ closet: Closet, _ world: String) {
        known[world] = closet
        let url = file(world)
        guard let data = try? JSONEncoder().encode(closet) else { return }
        // 图先写完，再写记着它的那一份
        queue.async {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// 等后台写完。
    func flush() { queue.sync {} }

    func forget() {
        flush()
        known = [:]
        small.removeAllObjects()
        try? FileManager.default.removeItem(at: root)
    }
}
