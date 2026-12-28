import RealityKit
import UIKit

extension Food {
    /// 印好线条的画纸；nil 是一张白纸，想画什么都行。
    @MainActor
    static func sheet(_ food: Food?) -> Sheet? {
        guard let lines = lines(food?.parts ?? []) else { return nil }
        let count = (food?.parts.count ?? 0) + 1
        let labels = food?.labels() ?? [UInt16](repeating: 1, count: TracedArt.width * TracedArt.height)
        let art = TracedArt(labels: labels, regionCount: count, lines: lines)
        let sheet = Sheet(id: "wish-" + (food?.word ?? "surprise"), art: art, inside: food == nil ? [1] : Set(2...count))
        sheet.brushOnly = food == nil
        return sheet
    }

    /// 线宽，画纸像素。
    static let line: CGFloat = 11

    /// 透明底的线。后面的一块先把底下的线擦掉，再描自己的边。
    private static func lines(_ parts: [String]) -> CGImage? {
        guard let context = Paper.makeContext(width: TracedArt.width, height: TracedArt.height) else { return nil }
        context.translateBy(x: 0, y: CGFloat(TracedArt.height))
        context.scaleBy(x: 1, y: -1)
        context.setLineWidth(line)
        context.setStrokeColor(Paper.ink)
        for part in parts {
            let path = CGMutablePath()
            path.addLines(between: outline(part).map { CGPoint(x: $0.x, y: $0.y) })
            path.closeSubpath()
            context.setBlendMode(.clear)
            context.addPath(path)
            context.fillPath()
            context.setBlendMode(.normal)
            context.addPath(path)
            context.strokePath()
        }
        return context.makeImage()
    }
}

/// 孩子画好的东西鼓成立体的，正面就是她的画，一笔不少。
@MainActor
enum Toy {
    /// 最长的一边 size 米，底边在 y = 0，正面朝 +Z。白纸上什么都没画时是 nil。wearing：不用纸上的，贴这一张。
    /// isLush：新画面里的样子，印好的线换成暖色，外面套一圈细描边。
    static func make(_ engine: PaperEngine, size: Float, wearing picture: CGImage? = nil, isLush: Bool = false) -> ModelEntity? {
        guard let mask = mask(of: engine), let puff = Puff.make(mask: mask, size: size, skip: skip(engine.sheet)),
              let image = picture.map({ isLush ? relined($0, by: engine) : $0 }) ?? engine.textureImage(ink: isLush ? warm : nil),
              let texture = try? TextureResource.generate(from: image, options: .init(semantic: .color)) else { return nil }
        return body(puff, texture: texture, line: isLush ? size * 0.012 : nil)
    }

    /// 鼓好的形状贴上画。line：细描边多宽（米），nil 是不描。
    static func body(_ puff: Puff, texture: TextureResource, line: Float?) -> ModelEntity? {
        var shape = MeshDescriptor(name: "toy")
        shape.positions = MeshBuffer(puff.positions)
        shape.normals = MeshBuffer(puff.normals)
        shape.textureCoordinates = MeshBuffer(puff.uvs)
        shape.primitives = .triangles(puff.indices)
        guard let mesh = try? MeshResource.generate(from: [shape]) else { return nil }
        let toy = ModelEntity(mesh: mesh, materials: [Toon.material(replacing: PhysicallyBasedMaterial(), texture: texture)])
        toy.name = "toy"
        if let line { Lush.outline(toy, width: line) }
        return toy
    }

    /// 存下来的画里线是墨色的：同一个位置盖上暖色的线，正好盖住，孩子画的一点不动。
    static func relined(_ picture: CGImage, by engine: PaperEngine) -> CGImage {
        guard let line = engine.lineImage(in: warm), let context = Paper.makeContext(width: picture.width, height: picture.height) else { return picture }
        let all = Paper.bounds(context)
        context.interpolationQuality = .high
        context.draw(picture, in: all)
        context.draw(line, in: all)
        return context.makeImage() ?? picture
    }

    /// 新画面里涂好的东西描边的颜色，和 Toon.metal 的 inkSurface 一致。
    static let warm = UIColor(red: 0.36, green: 0.25, blue: 0.23, alpha: 1)

    /// 侧面取色时跳过边上几格：印好的外圈线，加一点余量。白纸上没有线，只避开笔画发虚的边。
    static func skip(_ sheet: Sheet) -> Float {
        sheet.brushOnly ? 0.6 : Float(Food.line) / (Float(TracedArt.width) / Float(Puff.columns)) + 0.7
    }

    /// 画纸上哪些地方是这个东西。印好线条的是整个形状，连外圈的线一起；白纸上是她的笔画，围起来的空白也算。
    static func mask(of engine: PaperEngine) -> [Float]? {
        let cell = CGFloat(TracedArt.width) / CGFloat(Puff.columns)
        guard engine.sheet.brushOnly else {
            return engine.sheet.silhouette?.alphaMask().flatMap { shrink($0, grow: Food.line / 2 / cell) }
        }
        // 细线稍微加粗一点，也鼓得起来
        return engine.brushImage().flatMap { shrink($0, grow: 0.4) }.map(Puff.fillHoles)
    }

    /// 缩到 Puff 的格子里，每格有多不透明（0–1）。grow：往四周加粗几格。
    private static func shrink(_ image: CGImage, grow: CGFloat) -> [Float]? {
        let w = Puff.columns, h = Puff.rows
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        for (x, y) in [(0, 0), (grow, 0), (-grow, 0), (0, grow), (0, -grow)] as [(CGFloat, CGFloat)] {
            context.draw(image, in: CGRect(x: x, y: y, width: CGFloat(w), height: CGFloat(h)))
        }
        guard let data = context.data else { return nil }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (0..<w * h).map { Float(bytes[$0 * 4 + 3]) / 255 }
    }
}
