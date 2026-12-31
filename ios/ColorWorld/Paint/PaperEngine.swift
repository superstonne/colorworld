import UIKit

enum Tool: String, CaseIterable, Identifiable {
    case fill, pen, crayon, magic, eraser
    var id: String { rawValue }
    var name: String {
        switch self {
        case .fill: return "填色"
        case .pen: return "画笔"
        case .crayon: return "蜡笔"
        case .magic: return "魔法笔"
        case .eraser: return "橡皮"
        }
    }
}

/// 一个元素正在画的样子：填色、笔迹、撤销、回放记录。和界面无关，可以单独测试。
/// 改自小画家的 PaperEngine：只用图片线稿；笔迹永远裁在元素轮廓以内；去掉了贴纸、对称画和描线。
@MainActor
final class PaperEngine {
    nonisolated static let scale: CGFloat = 2

    let artID: String
    let sheet: Sheet
    var tool: Tool = .fill
    var color = PaintColor.all[0].hex
    var size: CGFloat = 26
    var stayInside = true
    var magic = MagicKind.rainbow

    private(set) var fills: [String: String]
    private(set) var hasBrush: Bool
    /// 碰过哪些块，填色和画笔都算。
    private(set) var painted: Set<String>
    var isDrawing: Bool { stroke != nil }
    var isBlank: Bool { fills.isEmpty && !hasBrush }

    /// 填色变了；带坐标时从那个点晕开。
    var onFill: ((CGPoint?) -> Void)?
    var onBrush: (() -> Void)?
    /// 就要退回上一步了，画面可以慢慢换过去。
    var onUndo: (() -> Void)?
    /// 完成了一次操作，该存了。
    var onEdit: (() -> Void)?

    /// 从空白开始的每一步，回放用。
    private(set) var log: [DrawStep]
    /// 正在回放：不记录，也不留撤销。
    var isReplaying = false
    private var path: [Int] = []

    /// 第一次用到时才建：只要线稿的（没涂过的贴图）不占这块内存。
    private lazy var brush: CGContext? = Paper.makeContext(scale: PaperEngine.scale)
    let history: UndoHistory
    private var stroke: Stroke?

    private struct Stroke {
        let key: String
        let before: CGImage?
        /// 这一笔的范围：不出线时是下笔的那一块，否则是整个元素。
        var mask: CGImage?
        /// 这一笔碰过的范围，纸面坐标。
        var touched: CGRect
        var last: CGPoint
        var mid: CGPoint
        var distance: CGFloat = 0
        let seed: UInt32
        var pen: MagicPen?
    }

    init(artID: String, sheet: Sheet, fills: [String: String] = [:], brushImage: CGImage? = nil,
         history: UndoHistory? = nil, painted: [String] = [], log: [DrawStep] = []) {
        self.artID = artID
        self.sheet = sheet
        self.fills = fills
        self.painted = Set(painted)
        self.log = log
        hasBrush = brushImage != nil
        self.history = history ?? UndoHistory()
        if let brushImage, let brush { brush.draw(brushImage, in: Paper.bounds(brush)) }
    }

    // MARK: 图像

    func fillImage() -> CGImage? { sheet.art.fillImage(fills) }
    func brushImage() -> CGImage? { hasBrush || isDrawing ? brush?.makeImage() : nil }
    func lineImage() -> CGImage? { sheet.art.lines }

    /// 合成完整作品（纸面大小 × scale）。元素外面是透明的。
    func composed(scale: CGFloat = PaperEngine.scale) -> CGImage? {
        guard let context = Paper.makeContext(scale: scale) else { return nil }
        context.interpolationQuality = .high
        let all = Paper.bounds(context)
        if let silhouette = sheet.silhouette { context.clip(to: all, mask: silhouette) }
        for image in [fillImage(), brushImage(), lineImage()].compactMap({ $0 }) { context.draw(image, in: all) }
        return context.makeImage()
    }

    /// 模型贴图：白纸 + 填色 + 笔迹 + 线条，不透明。孩子的画按涂色视角直接贴在 3D 模型上。
    /// 天空这种有底图的，化成柔和的颜色，不贴原始笔迹（见 SoftPaint）。
    /// ink：印好的线换成这个颜色（孩子自己画的不动）；不写就是原来的墨色。
    /// coat：印好的线整张换成这一张（长毛的动物只留鼻子和嘴），孩子自己画的不动。
    func textureImage(scale: CGFloat = PaperEngine.scale, ink: UIColor? = nil, coat: CGImage? = nil) -> CGImage? {
        if let base = sheet.base { return softImage(on: base, scale: scale) }
        guard let context = Paper.makeContext(scale: scale) else { return nil }
        context.interpolationQuality = .high
        let all = Paper.bounds(context)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(all)
        // 一块都没填时底色本来就是白的，不用再盖一层
        let fill = fills.isEmpty ? nil : fillImage()
        for image in [fill, brushImage(), coat ?? (ink == nil ? lineImage() : nil)].compactMap({ $0 }) { context.draw(image, in: all) }
        if coat == nil, let ink, let image = lineImage(in: ink, scale: scale) { context.draw(image, in: all) }
        return context.makeImage()
    }

    /// 印好的线单独染成这个颜色，再盖上去就不碰底下孩子画的。
    func lineImage(in ink: UIColor, scale: CGFloat = PaperEngine.scale) -> CGImage? {
        guard let line = lineImage(), let dyed = Paper.makeContext(scale: scale) else { return nil }
        let all = Paper.bounds(dyed)
        dyed.interpolationQuality = .high
        dyed.draw(line, in: all)
        dyed.setBlendMode(.sourceIn)
        dyed.setFillColor(ink.cgColor)
        dyed.fill(all)
        return dyed.makeImage()
    }

    /// 画跳走以后剩下的那张纸：白的，印着淡淡的线。
    func emptyPage() -> CGImage? {
        guard let context = Paper.makeContext(scale: 1) else { return nil }
        let all = Paper.bounds(context)
        context.setFillColor(UIColor.white.cgColor)
        context.fill(all)
        if let lines = lineImage(in: UIColor(hex: "#d5d9e4"), scale: 1) { context.draw(lines, in: all) }
        return context.makeImage()
    }

    private func softImage(on base: CGImage, scale: CGFloat) -> CGImage? {
        guard let silhouette = sheet.silhouette, let ground = SoftPaint.cells(of: base),
              let inside = SoftPaint.cells(of: silhouette) else { return nil }
        var layers: [SoftPaint.Layer] = []
        // fillImage 没填的块是白的，只取填过的
        let filled = Set(fills.keys.compactMap { Int($0) }).intersection(sheet.inside)
        if !filled.isEmpty, let fill = fillImage(), let inks = SoftPaint.inks(of: fill, mask: sheet.mask(filled)) {
            layers.append(.init(inks: inks, strength: 1, lift: 0.08))
        }
        if let brush = brushImage(), let inks = SoftPaint.inks(of: brush) {
            layers.append(.init(inks: inks, strength: 0.85, lift: 0.3))
        }
        return SoftPaint.image(SoftPaint.blend(base: ground, inside: inside.map(\.x), layers: layers), scale: scale)
    }

    // MARK: 填色

    /// 返回是否真的改变了颜色。点在元素外面什么也不做。
    @discardableResult
    func fill(at p: CGPoint) -> Bool {
        guard let region = sheet.region(at: p) else { return false }
        let key = String(region)
        guard (fills[key] ?? Paper.white) != color else { return false }
        if !isReplaying { history.push(.init(fills: [(key, fills[key])], painted: painted)) }
        record(DrawStep(tool: Tool.fill.rawValue, color: color, path: DrawStep.pack(p, 1)))
        painted.insert(key)
        fills[key] = color == Paper.white ? nil : color
        if color == Paper.white, !hasBrush { painted.remove(key) }
        onFill?(p)
        onEdit?()
        return true
    }

    // MARK: 画线

    /// seed 决定魔法笔的随机花样，回放时用同一个就画得一样。
    func begin(at p: CGPoint, width: CGFloat = 1, seed: UInt32 = .random(in: 0...UInt32.max)) {
        guard stroke == nil, tool != .fill, let brush else { return }
        let hit = sheet.region(at: p)
        // 不出线：留在下笔的那一块里；从元素外面下笔，或者不出线关着，就只限在元素轮廓以内
        let mask = stayInside && tool != .eraser ? hit.flatMap { sheet.mask([$0]) } ?? sheet.silhouette : sheet.silhouette
        stroke = Stroke(key: hit.map(String.init) ?? "bg", before: hasBrush && !isReplaying ? brush.makeImage() : nil,
                        mask: mask, touched: reach(p), last: p, mid: p, seed: seed)
        path = DrawStep.pack(p, width)
        brush.saveGState()
        if let mask { brush.clip(to: Paper.bounds(brush), mask: mask) }
        Paper.usePaperSpace(brush, scale: Self.scale)
        if tool == .eraser { brush.setBlendMode(.clear) }
        if tool == .magic { stroke?.pen = MagicPen(kind: magic, color: color, size: size, seed: seed) }
        segment(from: p, control: p, to: CGPoint(x: p.x + 0.01, y: p.y), width: width)
        onBrush?()
    }

    /// width 是手写笔压感带来的粗细倍数，手指固定为 1。
    func move(to p: CGPoint, width: CGFloat = 1) {
        guard var s = stroke else { return }
        let d = hypot(p.x - s.last.x, p.y - s.last.y)
        guard d > 0 else { return }
        let mid = CGPoint(x: (p.x + s.last.x) / 2, y: (p.y + s.last.y) / 2)
        let from = s.mid, control = s.last
        s.distance += d
        s.touched = s.touched.union(reach(p))
        s.last = p
        s.mid = mid
        stroke = s
        if !isReplaying { path += DrawStep.pack(p, width) }
        segment(from: from, control: control, to: mid, width: width)
    }

    /// 一批 move 之后调用一次，刷新画面。
    func flush() { onBrush?() }

    func end() {
        guard let s = stroke, let brush else { return }
        segment(from: s.mid, control: s.mid, to: s.last, width: 1)
        stroke?.pen?.finish(in: brush)
        brush.restoreGState()
        stroke = nil
        var step = UndoHistory.Step(brush: (BrushPatch(image: s.before, rect: pixels(s.touched)), hasBrush), painted: painted)
        if tool != .eraser, s.key != "bg" { painted.insert(s.key) }
        // 橡皮轻点一下：清掉这一块的填色，撤销时一步恢复
        if tool == .eraser, s.distance < 8, let region = sheet.region(at: s.last) {
            let key = String(region)
            if let previous = fills[key] {
                step.fills.append((key, previous))
                fills[key] = nil
                painted.remove(key)
                onFill?(nil)
            }
        }
        if !isReplaying { history.push(step) }
        record(DrawStep(tool: tool.rawValue, color: color, size: size, stay: stayInside,
                        magic: tool == .magic ? magic.rawValue : nil, seed: tool == .magic ? s.seed : nil, path: path))
        path = []
        if tool != .eraser { hasBrush = true }
        onBrush?()
        onEdit?()
    }

    /// 放弃正在画的一笔，例如手掌先碰到屏幕、手写笔随后落下。
    func cancel() {
        guard let s = stroke, let brush else { return }
        stroke = nil
        path = []
        brush.restoreGState()
        brush.clear(Paper.bounds(brush))
        if let before = s.before { brush.draw(before, in: Paper.bounds(brush)) }
        onBrush?()
    }

    /// 一个点上最粗的笔触能碰到的范围，宁大勿小。
    private func reach(_ p: CGPoint) -> CGRect {
        let r = size * 1.5 + 8
        return CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
    }

    /// 纸面坐标换成位图坐标（原点在左下角），并裁到纸以内。
    private func pixels(_ r: CGRect) -> CGRect {
        let k = Self.scale
        let flipped = CGRect(x: r.minX * k, y: (Paper.size.height - r.maxY) * k, width: r.width * k, height: r.height * k)
        return flipped.integral.intersection(CGRect(x: 0, y: 0, width: Paper.size.width * k, height: Paper.size.height * k))
    }

    // MARK: 撤销，不限步数

    @discardableResult
    func undo() -> Bool {
        guard stroke == nil, let step = history.pop() else { return false }
        onUndo?()
        if !log.isEmpty { log.removeLast() }
        painted = step.painted
        if let old = step.brush, let brush {
            old.patch.restore(to: brush)
            hasBrush = old.hadBrush
            onBrush?()
        }
        if !step.fills.isEmpty {
            for old in step.fills { fills[old.key] = old.previous }
            onFill?(nil)
        }
        onEdit?()
        return true
    }

    private func record(_ step: DrawStep) {
        if !isReplaying { log.append(step) }
    }

    // MARK: 笔触

    private func segment(from: CGPoint, control: CGPoint, to: CGPoint, width: CGFloat) {
        guard let brush else { return }
        switch tool {
        case .crayon:
            crayon(in: brush, from: from, to: to, width: size * width)
            return
        case .magic:
            stroke?.pen?.segment(in: brush, from: from, control: control, to: to, width: width)
            return
        case .eraser:
            brush.setLineWidth(size * 1.5)
            brush.setStrokeColor(Paper.ink)
        default:
            brush.setLineWidth(size * width)
            brush.setStrokeColor(UIColor(hex: color).cgColor)
        }
        brush.move(to: from)
        brush.addQuadCurve(to: to, control: control)
        brush.strokePath()
    }

    /// 蜡笔：沿路径撒半透明的小颗粒。
    private func crayon(in brush: CGContext, from: CGPoint, to: CGPoint, width: CGFloat) {
        let steps = max(1, Int(hypot(to.x - from.x, to.y - from.y) / (width / 5)))
        let base = UIColor(hex: color)
        for k in 1...steps {
            let t = CGFloat(k) / CGFloat(steps)
            let x = from.x + (to.x - from.x) * t, y = from.y + (to.y - from.y) * t
            for _ in 0..<Int(width * 0.9) {
                let angle = CGFloat.random(in: 0..<(2 * .pi)), r = CGFloat.random(in: 0...1).squareRoot() * width / 2
                brush.setFillColor(base.withAlphaComponent(.random(in: 0.35...0.8)).cgColor)
                brush.fill(CGRect(x: x + cos(angle) * r, y: y + sin(angle) * r, width: 2.4, height: 2.4))
            }
        }
    }

    // MARK: 颜色统计

    /// 孩子用得最多的颜色（按填色块的面积 + 笔迹像素粗略估计），唤醒时念 "A pink rabbit!"。
    func mainColor() -> String? {
        var area: [String: Int] = [:]
        var regionArea = [Int](repeating: 0, count: sheet.art.regionCount + 1)
        for label in sheet.art.labels { regionArea[Int(label)] += 1 }
        for (key, hex) in fills { if let r = Int(key), sheet.inside.contains(r) { area[hex, default: 0] += regionArea[r] } }
        if let image = brushImage() { for (hex, n) in Self.brushColors(image) { area[hex, default: 0] += n } }
        return area.max { $0.value < $1.value }?.key
    }

    /// 笔迹里每种画笔颜色大约有多少像素，隔 4 个像素取一个点。
    private static func brushColors(_ image: CGImage) -> [String: Int] {
        guard let context = Paper.makeContext(width: image.width, height: image.height), let data = context.data else { return [:] }
        context.draw(image, in: Paper.bounds(context))
        let palette = ColorBox.all.flatMap(\.colors).map { ($0.hex, UInt32($0.hex.dropFirst(), radix: 16) ?? 0) }
        var counts: [String: Int] = [:]
        for y in stride(from: 0, to: image.height, by: 4) {
            let row = (data + y * context.bytesPerRow).assumingMemoryBound(to: UInt32.self)
            for x in stride(from: 0, to: image.width, by: 4) {
                let px = row[x], a = px >> 24
                guard a > 200 else { continue }
                let rgb = px & 0x00ff_ffff
                // 找最接近的画笔颜色
                var best = palette[0].0, bestD = Int.max
                for (hex, value) in palette {
                    let dr = Int(rgb >> 16 & 0xff) - Int(value >> 16 & 0xff)
                    let dg = Int(rgb >> 8 & 0xff) - Int(value >> 8 & 0xff)
                    let db = Int(rgb & 0xff) - Int(value & 0xff)
                    let d = dr * dr + dg * dg + db * db
                    if d < bestD { bestD = d; best = hex }
                }
                counts[best, default: 0] += 16
            }
        }
        return counts
    }
}
