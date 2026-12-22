import UIKit

/// 切好的一块：图像和它在纸上的位置。
struct PartImage {
    let id: String
    let image: CGImage
    /// 图像在纸上占的矩形，纸面坐标。
    let frame: CGRect
}

/// 把孩子画好的元素切成会动的部件，每一笔都留在它落在的那个部件上。
///
/// 做法（移植自小画家英语游戏 play.js）：
/// 1. 合成整张画：填色 + 笔迹 + 线条，元素外面透明。
/// 2. 每个部件只取属于它的那几个色块。
/// 3. 父部件在子部件根部多铺一圈自己的主色，子部件转动时就不会露出空洞。
enum Cutout {
    /// 父部件往子部件里铺多宽（位图像素，位图是纸面的两倍）。
    static let joint = 14

    /// 角色：按部件切。outputScale 是输出图像相对纸面的倍数（纸面 1 单位 = outputScale 像素）。
    @MainActor
    static func parts(of engine: PaperEngine, parts: [WorldPack.Part], outputScale: CGFloat) -> [PartImage] {
        guard let full = engine.composed(scale: PaperEngine.scale) else { return [] }
        let art = engine.sheet.art
        let w = TracedArt.width, h = TracedArt.height
        // 每个色块属于哪个部件；不属于任何部件的色块并给根部件
        let root = parts.firstIndex { $0.parent == nil } ?? 0
        var owner = [Int](repeating: -1, count: art.regionCount + 1)
        for r in engine.sheet.inside { owner[r] = root }
        for (i, part) in parts.enumerated() {
            for r in part.regions where owner.indices.contains(r) { owner[r] = i }
        }
        let pixelOwner = art.labels.map { Int8(truncatingIfNeeded: owner[Int($0)]) }

        var result: [PartImage] = []
        for (i, part) in parts.enumerated() {
            var own = [UInt8](repeating: 0, count: w * h)
            for k in 0..<(w * h) where Int(pixelOwner[k]) == i { own[k] = 255 }
            // 子部件根部的那一圈
            let children = Set(parts.indices.filter { parts[$0].parent == part.id })
            var band = [UInt8](repeating: 0, count: w * h)
            if !children.isEmpty {
                let grown = dilate(own, width: w, height: h, radius: joint)
                for k in 0..<(w * h) where grown[k] != 0 && own[k] == 0 && children.contains(Int(pixelOwner[k])) {
                    band[k] = 255
                }
            }
            guard let box = bounds(own, band, width: w, height: h) else { continue }
            let color = mainColor(of: part.regions, fills: engine.fills, art: art)
            guard let image = render(full: full, own: own, band: band, bandColor: color, box: box,
                                     outputScale: outputScale / PaperEngine.scale) else { continue }
            let k = Paper.size.width / CGFloat(w)
            result.append(PartImage(id: part.id, image: image,
                                    frame: CGRect(x: CGFloat(box.minX) * k, y: CGFloat(box.minY) * k,
                                                  width: CGFloat(box.width) * k, height: CGFloat(box.height) * k)))
        }
        return result
    }

    /// 环境元素：整块，裁到元素范围。
    @MainActor
    static func whole(of engine: PaperEngine, outputScale: CGFloat) -> PartImage? {
        guard let full = engine.composed(scale: PaperEngine.scale) else { return nil }
        let frame = engine.sheet.frame.insetBy(dx: -2, dy: -2).intersection(CGRect(origin: .zero, size: Paper.size))
        let k = PaperEngine.scale
        let crop = CGRect(x: frame.minX * k, y: frame.minY * k, width: frame.width * k, height: frame.height * k).integral
        guard let piece = full.cropping(to: crop) else { return nil }
        let out = CGSize(width: max(1, frame.width * outputScale), height: max(1, frame.height * outputScale))
        guard let image = resize(piece, to: out) else { return nil }
        return PartImage(id: engine.sheet.id, image: image, frame: frame)
    }

    // MARK: 像素工具

    /// 方形膨胀，先横后竖。
    static func dilate(_ src: [UInt8], width w: Int, height h: Int, radius r: Int) -> [UInt8] {
        var tmp = [UInt8](repeating: 0, count: w * h)
        for y in 0..<h {
            var last = -r - 1 // 最近一个非零像素的位置
            for x in 0..<w {
                if src[y * w + x] != 0 { last = x }
                if x - last <= r { tmp[y * w + x] = 255 }
            }
            last = w + r + 1
            for x in stride(from: w - 1, through: 0, by: -1) {
                if src[y * w + x] != 0 { last = x }
                if last - x <= r { tmp[y * w + x] = 255 }
            }
        }
        var out = [UInt8](repeating: 0, count: w * h)
        for x in 0..<w {
            var last = -r - 1
            for y in 0..<h {
                if tmp[y * w + x] != 0 { last = y }
                if y - last <= r { out[y * w + x] = 255 }
            }
            last = h + r + 1
            for y in stride(from: h - 1, through: 0, by: -1) {
                if tmp[y * w + x] != 0 { last = y }
                if last - y <= r { out[y * w + x] = 255 }
            }
        }
        return out
    }

    /// 两张蒙版合起来的范围，位图坐标、原点在左上角。
    private static func bounds(_ a: [UInt8], _ b: [UInt8], width w: Int, height h: Int) -> CGRect? {
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            for x in 0..<w where a[y * w + x] != 0 || b[y * w + x] != 0 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// 部件里面积最大的填色；都没填就是白色。
    private static func mainColor(of regions: [Int], fills: [String: String], art: TracedArt) -> String {
        var area: [String: Int] = [:]
        let wanted = Set(regions)
        var count = [Int](repeating: 0, count: art.regionCount + 1)
        for label in art.labels where wanted.contains(Int(label)) { count[Int(label)] += 1 }
        for r in regions where count.indices.contains(r) { area[fills[String(r)] ?? Paper.white, default: 0] += count[r] }
        return area.max { $0.value < $1.value }?.key ?? Paper.white
    }

    private static func grayImage(_ bytes: [UInt8], width w: Int, height h: Int) -> CGImage? {
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 在 box（位图坐标，原点左上）范围里：先铺 band 的主色，再叠部件自己的像素；再缩放 scale 倍。
    private static func render(full: CGImage, own: [UInt8], band: [UInt8], bandColor: String, box: CGRect,
                               outputScale: CGFloat) -> CGImage? {
        let w = TracedArt.width, h = TracedArt.height
        guard let ownMask = grayImage(own, width: w, height: h), let bandMask = grayImage(band, width: w, height: h),
              let context = Paper.makeContext(width: w, height: h) else { return nil }
        let all = Paper.bounds(context)
        context.saveGState()
        context.clip(to: all, mask: bandMask)
        context.setFillColor(UIColor(hex: bandColor).cgColor)
        context.fill(all)
        context.restoreGState()
        context.saveGState()
        context.clip(to: all, mask: ownMask)
        context.draw(full, in: all)
        context.restoreGState()
        // CGImage 的裁剪用原点在左上的坐标
        guard let piece = context.makeImage()?.cropping(to: box) else { return nil }
        let out = CGSize(width: max(1, box.width * outputScale), height: max(1, box.height * outputScale))
        return resize(piece, to: out)
    }

    static func resize(_ image: CGImage, to size: CGSize) -> CGImage? {
        let w = Int(size.width.rounded()), h = Int(size.height.rounded())
        if w == image.width, h == image.height { return image }
        guard let context = Paper.makeContext(width: w, height: h) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }
}
