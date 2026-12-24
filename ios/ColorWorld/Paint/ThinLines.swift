import Accelerate
import UIKit

/// 把线稿里又粗又黑的轮廓改细：交付的线是压在色块交界上、约 28 像素宽的黑线，孩子涂的时候嫌粗。
/// 色块编号本来就铺满线下面，所以轮廓直接按「离色块交界多远」重画，留原来一半多一点的宽度，颜色怎么填都不会露白边。
/// 眼睛、嘴、胡子这些单独的线原样保留；同一块颜色里的粗线（例如两条腿中间）按同样的量削细。
/// 算法先在 ios/tools/thin-lines.py 里试好，再照着搬过来，改的时候两边一起改。
enum ThinLines {
    /// 偏紫的深灰，不是纯黑；世界里的主角是白的，线要看得清。
    private static let red: UInt32 = 0x33, green: UInt32 = 0x2e, blue: UInt32 = 0x3d
    private static let ratio: Float = 0.55
    /// 距离只算到这么远（像素），再远都当成一样。
    private static let reach = 24
    private static let farthest = 25 * 25

    /// 整张纸每个像素的线有多浓（0–255）。认不出轮廓时就是原来的线。
    static func alpha(labels: [UInt16], source: CGImage) -> [UInt8]? {
        let paperW = TracedArt.width, paperH = TracedArt.height
        guard source.width == paperW, source.height == paperH, labels.count == paperW * paperH,
              var page = original(source) else { return nil }
        labels.withUnsafeBufferPointer { labels in
            page.withUnsafeMutableBufferPointer { page in
                if let l = labels.baseAddress, let p = page.baseAddress { thin(l, p) }
            }
        }
        return page
    }

    /// 原来的线有多浓。
    static func original(_ source: CGImage) -> [UInt8]? {
        let w = TracedArt.width, h = TracedArt.height
        guard let context = Paper.makeContext(width: w, height: h), let data = context.data else { return nil }
        context.draw(source, in: Paper.bounds(context))
        var page = [UInt8](repeating: 0, count: w * h)
        withExtendedLifetime(context) {
            for y in 0..<h {
                let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
                for x in 0..<w { page[y * w + x] = UInt8(truncatingIfNeeded: row[x] >> 24) }
            }
        }
        return page
    }

    private static func thin(_ labels: UnsafePointer<UInt16>, _ page: UnsafeMutablePointer<UInt8>) {
        let paperW = TracedArt.width, paperH = TracedArt.height
        // 只算有东西的那一块
        var x0 = paperW, x1 = -1, y0 = paperH, y1 = -1
        for y in 0..<paperH {
            let i = y * paperW
            for x in 0..<paperW {
                let label = labels[i + x]
                var used = page[i + x] != 0
                if !used, x > 0 { used = labels[i + x - 1] != label }
                if !used, y > 0 { used = labels[i + x - paperW] != label }
                guard used else { continue }
                if x < x0 { x0 = x }
                if x > x1 { x1 = x }
                if y < y0 { y0 = y }
                y1 = y
            }
        }
        guard x1 >= x0 else { return }
        x0 = max(0, x0 - reach - 2)
        y0 = max(0, y0 - reach - 2)
        x1 = min(paperW, x1 + reach + 3)
        y1 = min(paperH, y1 + reach + 3)
        let w = x1 - x0, h = y1 - y0, n = w * h
        guard w > reach * 2, h > 4 else { return }

        let old = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        let flags = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        let stroke = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        let fine = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        let attached = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
        let edge = UnsafeMutablePointer<Int16>.allocate(capacity: n)
        let other = UnsafeMutablePointer<Int16>.allocate(capacity: n)
        let scratch = UnsafeMutablePointer<Int16>.allocate(capacity: n)
        defer {
            for p in [old, flags, stroke, fine, attached] { p.deallocate() }
            for p in [edge, other, scratch] { p.deallocate() }
        }
        fine.initialize(repeating: 0, count: n)
        attached.initialize(repeating: 0, count: n)

        // 离色块交界多远（交界两边的像素都算 0）
        for y in 0..<h {
            let from = (y + y0) * paperW + x0, to = y * w
            for x in 0..<w {
                let i = from + x, label = labels[i], px = x + x0, py = y + y0
                old[to + x] = page[i]
                var border = px > 0 && labels[i - 1] != label
                if !border, px < paperW - 1 { border = labels[i + 1] != label }
                if !border, py > 0 { border = labels[i - paperW] != label }
                if !border, py < paperH - 1 { border = labels[i + paperW] != label }
                flags[to + x] = border ? 1 : 0
            }
        }
        distances(to: flags, w, h, scratch, edge)
        let root: [Float] = (0...farthest).map { Float($0).squareRoot() }
        func table(_ f: (Float) -> Float) -> [UInt8] {
            root.map { UInt8(min(max(f($0), 0), 1) * 255) }
        }

        // 原来的线有多粗：从交界往外，一直到大半不是线为止
        var all = [Int](repeating: 0, count: 27), dark = [Int](repeating: 0, count: 27)
        for i in 0..<n {
            let bin = Int(root[Int(edge[i])] + 0.5)
            all[bin] += 1
            if old[i] > 127 { dark[bin] += 1 }
        }
        var half = 0
        while half < reach - 6, all[half] > 0, dark[half] * 2 > all[half] { half += 1 }
        guard half >= 2 else { return }
        let wide = Float(half), target = min(wide, max(2.4, wide * ratio))
        let far = wide + 1, far2 = Int16(far * far)

        // 1. 轮廓：按距离重画
        let outline = table { target - $0 }
        for i in 0..<n { stroke[i] = outline[Int(edge[i])] }

        // 2. 和轮廓连在一起的线；没连着的是眼睛、嘴、胡子
        var stack: [Int] = []
        stack.reserveCapacity(n / 8)
        let near2 = Int16(half * half)
        for i in 0..<n where old[i] > 12 && edge[i] < near2 {
            attached[i] = 1
            stack.append(i)
        }
        var inner = false
        while let i = stack.popLast() {
            if edge[i] > far2 { inner = true }
            let x = i % w, y = i / w
            for ny in max(0, y - 1)...min(h - 1, y + 1) {
                for nx in max(0, x - 1)...min(w - 1, x + 1) {
                    let j = ny * w + nx
                    if attached[j] == 0, old[j] > 12 {
                        attached[j] = 1
                        stack.append(j)
                    }
                }
            }
        }

        // 3. 一块颜色里面、和轮廓连着的线：粗的削细，本来就细的留着，再接到新轮廓上
        if inner {
            for i in 0..<n { flags[i] = old[i] > 127 ? 0 : 1 }
            distances(to: flags, w, h, scratch, other)
            let cut = wide - target
            let eroded = table { $0 - cut + 0.5 }
            for i in 0..<n where edge[i] > far2 && attached[i] != 0 { stroke[i] = eroded[Int(other[i])] }
            let core: Float = max(2, wide * 0.6), core2 = Int16(core * core)
            for i in 0..<n { flags[i] = other[i] > core2 ? 1 : 0 }
            distances(to: flags, w, h, scratch, other)
            let away2 = Int16((core + 2) * (core + 2))
            for i in 0..<n where edge[i] > far2 && attached[i] != 0 && other[i] > away2 { fine[i] = old[i] }
            let start: Float = max(0, target - 1.5), start2 = Int16(start * start)
            for y in 0..<h {
                for x in 0..<w {
                    let i = y * w + x
                    guard edge[i] <= far2, edge[i] > start2 else { continue }
                    // 顺着离开交界的方向走到带子外面，看那里有没有线
                    let right = root[Int(edge[y * w + min(x + 2, w - 1)])], left = root[Int(edge[y * w + max(x - 2, 0)])]
                    let down = root[Int(edge[min(y + 2, h - 1) * w + x])], up = root[Int(edge[max(y - 2, 0) * w + x])]
                    let gx = right - left, gy = down - up
                    let length = (gx * gx + gy * gy).squareRoot()
                    guard length > 1 else { continue }
                    let go = (wide + 3 - root[Int(edge[i])]) / length
                    let tx = min(max(x + Int((gx * go).rounded()), 0), w - 1)
                    let ty = min(max(y + Int((gy * go).rounded()), 0), h - 1)
                    let j = ty * w + tx
                    guard edge[j] > far2 else { continue }
                    stroke[i] = max(stroke[i], stroke[j])
                    fine[i] = fine[j]
                }
            }
        }

        // 4. 磨掉毛刺：模糊一下再收紧
        let r = Int((target * 0.6).rounded())
        if r >= 2 {
            let soft = UnsafeMutablePointer<UInt8>.allocate(capacity: n)
            defer { soft.deallocate() }
            var from = vImage_Buffer(data: stroke, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            var to = vImage_Buffer(data: soft, height: vImagePixelCount(h), width: vImagePixelCount(w), rowBytes: w)
            let size = UInt32(4 * r + 1)
            if vImageTentConvolve_Planar8(&from, &to, nil, 0, 0, size, size, 0, vImage_Flags(kvImageEdgeExtend)) == kvImageNoError {
                let k = Float(r) * 1.3
                var sharp = [UInt8](repeating: 0, count: 256)
                for v in 0..<256 {
                    let level: Float = (Float(v) / 255 - 0.5) * k + 0.5
                    sharp[v] = UInt8(min(max(level, 0), 1) * 255)
                }
                for i in 0..<n { stroke[i] = sharp[Int(soft[i])] }
            }
        }

        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                let own: UInt8 = attached[i] == 0 && edge[i] > far2 ? old[i] : 0
                page[(y + y0) * paperW + x + x0] = max(stroke[i], fine[i], own)
            }
        }
    }

    /// 每个像素到最近一个标记（非 0）的距离的平方，封顶 farthest。
    /// 先竖着扫一遍，再横着在 reach 以内取最小；内层都是整行的简单运算，编译器能并行着算。
    private static func distances(to marks: UnsafeMutablePointer<UInt8>, _ w: Int, _ h: Int,
                                  _ g: UnsafeMutablePointer<Int16>, _ out: UnsafeMutablePointer<Int16>) {
        let top: Int16 = 99
        for x in 0..<w { g[x] = marks[x] != 0 ? 0 : top }
        for y in 1..<h {
            let row = g + y * w, above = g + (y - 1) * w, m = marks + y * w
            for x in 0..<w { row[x] = m[x] != 0 ? 0 : min(above[x] &+ 1, top) }
        }
        for y in (0..<(h - 1)).reversed() {
            let row = g + y * w, below = g + (y + 1) * w
            for x in 0..<w { row[x] = min(row[x], below[x] &+ 1) }
        }
        let cap = Int16(farthest)
        for y in 0..<h {
            let row = g + y * w, o = out + y * w
            var closest = top
            for x in 0..<w {
                closest = min(closest, row[x])
                row[x] = row[x] &* row[x]
                o[x] = min(row[x], cap)
            }
            guard closest <= Int16(reach) else { continue }
            for k in 1...reach {
                let kk = Int16(k * k), right = row + k, shifted = o + k
                for x in 0..<(w - k) { o[x] = min(o[x], right[x] &+ kk) }
                for x in 0..<(w - k) { shifted[x] = min(shifted[x], row[x] &+ kk) }
            }
        }
    }

    // MARK: 图片和缓存

    /// 一个元素的线稿图。第一次要算几十毫秒，结果压缩后放进 Caches，以后直接读。
    static func lines(in folder: URL, labels: [UInt16]) -> CGImage? {
        let file = cacheFile(for: folder), total = TracedArt.width * TracedArt.height
        if let packed = NSData(contentsOf: file), let raw = try? packed.decompressed(using: .lz4), raw.length == total {
            return image([UInt8](raw as Data))
        }
        guard let source = UIImage(contentsOfFile: folder.appendingPathComponent("lines.png").path)?.cgImage else { return nil }
        guard let thinned = alpha(labels: labels, source: source) else { return source }
        if let packed = try? NSData(data: Data(thinned)).compressed(using: .lz4) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? (packed as Data).write(to: file, options: .atomic)
        }
        return image(thinned)
    }

    /// 进世界之前，在后台用所有核心把还没算过的线稿都算好，主线程加载时直接读。
    static func warm(_ folders: [URL]) async {
        await withTaskGroup(of: Void.self) { group in
            for folder in folders where !FileManager.default.fileExists(atPath: cacheFile(for: folder).path) {
                group.addTask(priority: .userInitiated) {
                    autoreleasepool { _ = TracedArt.read(from: folder) }
                }
            }
        }
    }

    /// 文件名里带上原文件的大小和算法版本，内容包更新后不会读到旧的。
    private static func cacheFile(for folder: URL) -> URL {
        func size(_ name: String) -> Int {
            let info = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path)
            return (info?[.size] as? NSNumber)?.intValue ?? 0
        }
        let name = folder.pathComponents.suffix(3).joined(separator: "-")
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lines", isDirectory: true)
            .appendingPathComponent("\(name)-\(size("lines.png"))-\(size("labels.bin"))-v1")
    }

    /// 透明底、墨色的线（预乘）。
    static func image(_ alpha: [UInt8]) -> CGImage? {
        let w = TracedArt.width, h = TracedArt.height
        guard alpha.count == w * h, let context = Paper.makeContext(width: w, height: h), let data = context.data else { return nil }
        var shades = [UInt32](repeating: 0, count: 256)
        for v in 0..<256 {
            let a = UInt32(v)
            let r = red * a / 255, g = green * a / 255, b = blue * a / 255
            shades[v] = (a << 24) | (r << 16) | (g << 8) | b
        }
        for y in 0..<h {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in 0..<w { row[x] = shades[Int(alpha[y * w + x])] }
        }
        return context.makeImage()
    }
}
