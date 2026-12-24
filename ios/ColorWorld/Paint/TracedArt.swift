import UIKit

/// 把一张图片变成能填色的画纸：提取黑线，并给每一块封闭区域编号。
/// 所有计算都在 1600×1200 的网格上，和画笔的位图一样大。
struct TracedArt {
    static let width = 1600
    static let height = 1200

    /// 每个像素属于哪一块，从 1 开始。线条下面的像素归到最近的一块，填色时不会留白边。
    let labels: [UInt16]
    let regionCount: Int
    /// 透明底的线。
    let lines: CGImage

    // MARK: 提取

    /// 认不出线条（例如彩色照片、全黑或空白）时返回 nil。比较耗时，放在后台调用。
    static func trace(_ image: UIImage) -> TracedArt? {
        guard let (gray, area) = grayscale(image) else { return nil }
        var darkness = self.darkness(gray, area: area)
        removeSpecks(&darkness)
        let wall = darkness.map { $0 >= wallLevel }
        let share = Double(wall.lazy.filter { $0 }.count) / Double(max(1, Int(area.width * area.height)))
        guard share > 0.002, share < 0.55 else { return nil }
        guard let (labels, count) = label(wall: wall), count >= 2, let lines = lineImage(darkness) else { return nil }
        return TracedArt(labels: labels, regionCount: count, lines: lines)
    }

    private static let wallLevel: UInt8 = 96

    /// 等比缩放到画纸中间，返回灰度和图片所在的范围（原点在左上角）。
    private static func grayscale(_ image: UIImage) -> ([UInt8], CGRect)? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let w = CGFloat(width), h = CGFloat(height), margin: CGFloat = 30
        let k = min((w - margin * 2) / image.size.width, (h - margin * 2) / image.size.height)
        let size = CGSize(width: image.size.width * k, height: image.size.height * k)
        let area = CGRect(x: (w - size.width) / 2, y: (h - size.height) / 2, width: size.width, height: size.height).integral

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        // UIImage.draw 会处理照片的旋转方向
        let flat = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: w, height: h))
            image.draw(in: area)
        }
        var gray = [UInt8](repeating: 255, count: width * height)
        let ok = gray.withUnsafeMutableBytes { buffer -> Bool in
            guard let cg = flat.cgImage, let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (gray, area) : nil
    }

    /// 和附近的纸比有多黑。按局部估计纸的亮度，所以拍照时的阴影和发黄的纸都不会变成线。
    private static func darkness(_ gray: [UInt8], area: CGRect) -> [UInt8] {
        let cell = 40, columns = width / cell, rows = height / cell
        let x0 = max(0, Int(area.minX)), x1 = min(width, Int(area.maxX))
        let y0 = max(0, Int(area.minY)), y1 = min(height, Int(area.maxY))

        // 每个小格里较亮的那部分（第 90 百分位）就是纸
        var paper = [Int](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var histogram = [Int](repeating: 0, count: 256), total = 0
                for y in max(y0, row * cell)..<max(max(y0, row * cell), min(y1, (row + 1) * cell)) {
                    for x in max(x0, column * cell)..<max(max(x0, column * cell), min(x1, (column + 1) * cell)) {
                        histogram[Int(gray[y * width + x])] += 1
                        total += 1
                    }
                }
                guard total > 0 else { continue }
                var left = total / 10, level = 255
                while level > 0, left >= histogram[level] {
                    left -= histogram[level]
                    level -= 1
                }
                paper[row * columns + column] = level
            }
        }
        // 取周围最亮的一格，大块的黑色才不会被当成纸
        var local = paper
        for row in 0..<rows {
            for column in 0..<columns {
                var best = 0
                for r in max(0, row - 2)...min(rows - 1, row + 2) {
                    for c in max(0, column - 2)...min(columns - 1, column + 2) { best = max(best, paper[r * columns + c]) }
                }
                local[row * columns + column] = max(best, 60)
            }
        }

        var result = [UInt8](repeating: 0, count: width * height)
        for y in y0..<y1 {
            let fy = min(max((Float(y) + 0.5) / Float(cell) - 0.5, 0), Float(rows - 1))
            let r0 = Int(fy), r1 = min(rows - 1, r0 + 1), ty = fy - Float(r0)
            for x in x0..<x1 {
                let fx = min(max((Float(x) + 0.5) / Float(cell) - 0.5, 0), Float(columns - 1))
                let c0 = Int(fx), c1 = min(columns - 1, c0 + 1), tx = fx - Float(c0)
                let top = Float(local[r0 * columns + c0]) * (1 - tx) + Float(local[r0 * columns + c1]) * tx
                let bottom = Float(local[r1 * columns + c0]) * (1 - tx) + Float(local[r1 * columns + c1]) * tx
                let ratio = Float(gray[y * width + x]) / (top * (1 - ty) + bottom * ty)
                result[y * width + x] = UInt8(min(max((0.8 - ratio) / 0.3, 0), 1) * 255)
            }
        }
        return result
    }

    /// 去掉纸上的小麻点。
    private static func removeSpecks(_ darkness: inout [UInt8]) {
        var seen = [Bool](repeating: false, count: darkness.count)
        var stack: [Int] = [], blob: [Int] = []
        for start in darkness.indices where darkness[start] > 40 && !seen[start] {
            stack = [start]
            blob.removeAll(keepingCapacity: true)
            seen[start] = true
            while let i = stack.popLast() {
                blob.append(i)
                let x = i % width, y = i / width
                for ny in max(0, y - 1)...min(height - 1, y + 1) {
                    for nx in max(0, x - 1)...min(width - 1, x + 1) {
                        let n = ny * width + nx
                        if !seen[n], darkness[n] > 40 {
                            seen[n] = true
                            stack.append(n)
                        }
                    }
                }
            }
            if blob.count < 60 { for i in blob { darkness[i] = 0 } }
        }
    }

    /// 给封闭区域编号。线条先加粗 1 像素，堵上细小的缺口；太小的碎块并给旁边。
    private static func label(wall: [Bool]) -> ([UInt16], Int)? {
        let total = width * height
        var blocked = wall
        for y in 0..<height {
            for x in 0..<width where wall[y * width + x] {
                let i = y * width + x
                if x > 0 { blocked[i - 1] = true }
                if x < width - 1 { blocked[i + 1] = true }
                if y > 0 { blocked[i - width] = true }
                if y < height - 1 { blocked[i + width] = true }
            }
        }

        var labels = [UInt16](repeating: 0, count: total)
        var seen = blocked
        var count = 0
        var region: [Int] = []
        region.reserveCapacity(total)
        for start in 0..<total where !seen[start] {
            region.removeAll(keepingCapacity: true)
            region.append(start)
            seen[start] = true
            var head = 0
            while head < region.count {
                let i = region[head], x = i % width
                head += 1
                if x > 0, !seen[i - 1] { seen[i - 1] = true; region.append(i - 1) }
                if x < width - 1, !seen[i + 1] { seen[i + 1] = true; region.append(i + 1) }
                if i >= width, !seen[i - width] { seen[i - width] = true; region.append(i - width) }
                if i < total - width, !seen[i + width] { seen[i + width] = true; region.append(i + width) }
            }
            guard region.count >= 80, count < Int(UInt16.max) else { continue }
            count += 1
            for i in region { labels[i] = UInt16(count) }
        }
        guard count > 0 else { return nil }

        // 从各块同时向外扩，直到线条下面也都有归属
        var queue = (0..<total).filter { labels[$0] != 0 }
        var head = 0
        while head < queue.count {
            let i = queue[head], x = i % width, value = labels[i]
            head += 1
            if x > 0, labels[i - 1] == 0 { labels[i - 1] = value; queue.append(i - 1) }
            if x < width - 1, labels[i + 1] == 0 { labels[i + 1] = value; queue.append(i + 1) }
            if i >= width, labels[i - width] == 0 { labels[i - width] = value; queue.append(i - width) }
            if i < total - width, labels[i + width] == 0 { labels[i + width] = value; queue.append(i + width) }
        }
        return (labels, count)
    }

    private static func lineImage(_ darkness: [UInt8]) -> CGImage? {
        image { i in
            let a = UInt32(darkness[i]) // 预乘过的 #1c1c1e
            let dark: UInt32 = 0x1c * a / 255, blue: UInt32 = 0x1e * a / 255
            let high: UInt32 = (a << 24) | (dark << 16)
            return high | (dark << 8) | blue
        }
    }

    // MARK: 使用

    private static func image(_ pixel: (Int) -> UInt32) -> CGImage? {
        guard let context = Paper.makeContext(width: width, height: height), let data = context.data else { return nil }
        for y in 0..<height {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<width { row[x] = pixel(y * width + x) }
        }
        return context.makeImage()
    }

    func region(at p: CGPoint) -> Int {
        let x = Int(p.x / Paper.size.width * CGFloat(Self.width)), y = Int(p.y / Paper.size.height * CGFloat(Self.height))
        return Int(labels[min(max(y, 0), Self.height - 1) * Self.width + min(max(x, 0), Self.width - 1)])
    }

    func fillImage(_ fills: [String: String]) -> CGImage? {
        var palette = [UInt32](repeating: 0xffff_ffff, count: regionCount + 1)
        for (key, hex) in fills {
            guard let region = Int(key), palette.indices.contains(region),
                  let value = UInt32(hex.dropFirst(), radix: 16) else { continue }
            palette[region] = 0xff00_0000 | value
        }
        return labels.withUnsafeBufferPointer { labels in
            palette.withUnsafeBufferPointer { palette in
                Self.image { palette[Int(labels[$0])] }
            }
        }
    }

    /// 只让一块区域透过的蒙版，给“不出线”用。
    func mask(_ region: Int) -> CGImage? {
        let target = UInt16(region)
        let bytes = labels.map { $0 == target ? UInt8(255) : 0 }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        return CGImage(width: Self.width, height: Self.height, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: Self.width,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    // MARK: 存取

    func write(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let raw = labels.withUnsafeBytes { NSData(bytes: $0.baseAddress!, length: $0.count) }
        try (raw.compressed(using: .zlib) as Data).write(to: folder.appendingPathComponent("labels.bin"), options: .atomic)
        guard let png = UIImage(cgImage: lines).pngData() else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: folder.appendingPathComponent("lines.png"), options: .atomic)
    }

    static func read(from folder: URL) -> TracedArt? {
        guard let packed = NSData(contentsOf: folder.appendingPathComponent("labels.bin")),
              let raw = try? packed.decompressed(using: .zlib), raw.length == width * height * 2
        else { return nil }
        var labels = [UInt16](repeating: 0, count: width * height)
        labels.withUnsafeMutableBytes { raw.getBytes($0.baseAddress!, length: $0.count) }
        // 细线在打包时就算好了（ios/tools/thin-lines.py）
        guard let lines = UIImage(contentsOfFile: folder.appendingPathComponent("lines.png").path)?.cgImage else { return nil }
        return TracedArt(labels: labels, regionCount: Int(labels.max() ?? 0), lines: lines)
    }
}
