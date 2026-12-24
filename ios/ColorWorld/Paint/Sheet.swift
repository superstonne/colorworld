import UIKit

/// 一个世界元素的涂色纸：线稿处理后的色块编号（TracedArt）+ 线条。
/// 哪些块属于这个元素写在 sheet.json 里（例如天空里嵌着的太阳不属于天空）；
/// 没有 sheet.json 时，碰到纸边的块算外面，其余都算元素的。
final class Sheet {
    let id: String
    let art: TracedArt
    /// 属于元素的块，编号从 1 开始。
    let inside: Set<Int>
    /// 元素在纸上占的范围，纸面坐标。
    let frame: CGRect

    init(id: String, art: TracedArt, inside listed: Set<Int>? = nil) {
        self.id = id
        self.art = art
        let w = TracedArt.width, h = TracedArt.height
        var outside = Set<Int>()
        for x in 0..<w {
            outside.insert(Int(art.labels[x]))
            outside.insert(Int(art.labels[(h - 1) * w + x]))
        }
        for y in 0..<h {
            outside.insert(Int(art.labels[y * w]))
            outside.insert(Int(art.labels[y * w + w - 1]))
        }
        let inside = listed?.filter { $0 >= 1 && $0 <= art.regionCount } ?? Set(1...max(1, art.regionCount)).subtracting(outside)
        self.inside = inside
        // 逐个像素查 Set 太慢，先摊成一张表
        var isInside = [Bool](repeating: false, count: Int(UInt16.max) + 1)
        for r in inside where isInside.indices.contains(r) { isInside[r] = true }
        var minX = w, minY = h, maxX = 0, maxY = 0
        art.labels.withUnsafeBufferPointer { labels in
            for y in 0..<h {
                for x in 0..<w where isInside[Int(labels[y * w + x])] {
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
        }
        let k = Paper.size.width / CGFloat(w)
        frame = maxX >= minX
            ? CGRect(x: CGFloat(minX) * k, y: CGFloat(minY) * k,
                     width: CGFloat(maxX - minX + 1) * k, height: CGFloat(maxY - minY + 1) * k)
            : .zero
    }

    /// 彩虹的色带（从外到内的色块编号），只有彩虹有。
    private(set) var bands: [Int] = []

    /// 没涂时的样子（一张小图），只有天空这种有：她的画化成柔和的颜色染在上面，见 SoftPaint。
    var base: CGImage?

    /// 一张白纸，没有线稿：只能用画笔画，不能整张填色。小动物说「随便画」时用，见 Wish/Toy.swift。
    var brushOnly = false

    private struct Info: Decodable {
        let inside: [Int]
        let bands: [Int]?
    }

    /// 内容包里的一个文件夹：labels.bin + lines.png + sheet.json，天空还有 base.png。
    static func load(id: String, folder: URL) -> Sheet? {
        guard let art = TracedArt.read(from: folder), art.regionCount >= 2 else { return nil }
        let info = (try? Data(contentsOf: folder.appendingPathComponent("sheet.json")))
            .flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
        let sheet = Sheet(id: id, art: art, inside: info.map { Set($0.inside) })
        sheet.bands = info?.bands ?? []
        sheet.base = UIImage(contentsOfFile: folder.appendingPathComponent("base.png").path)?.cgImage
        return sheet
    }

    /// 点到元素的哪一块；点在元素外面返回 nil。
    func region(at p: CGPoint) -> Int? {
        let r = art.region(at: p)
        return inside.contains(r) ? r : nil
    }

    /// 只让这些块透过的蒙版，位图大小和 TracedArt 一样。
    func mask(_ regions: Set<Int>) -> CGImage? {
        var lookup = [UInt8](repeating: 0, count: art.regionCount + 1)
        for r in regions where lookup.indices.contains(r) { lookup[r] = 255 }
        let bytes = art.labels.map { lookup[Int($0)] }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: TracedArt.width, height: TracedArt.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: TracedArt.width, space: CGColorSpaceCreateDeviceGray(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 整个元素的轮廓，笔迹永远不会画到元素外面。
    private(set) lazy var silhouette: CGImage? = mask(inside)
}
