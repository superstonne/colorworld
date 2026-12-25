import RealityKit
import UIKit

/// 惊喜的画纸和立体的样子。
@MainActor
enum DayDress {
    private static var sheets: [String: Sheet] = [:]

    static func sheet(_ shape: DayShape) -> Sheet? {
        if let known = sheets[shape.id] { return known }
        let sheet = Food.sheet(shape.food)
        sheets[shape.id] = sheet
        return sheet
    }

    /// 蛋里出来的小家伙：身子就是那颗蛋，她画在蛋上的每一笔都在它身上，耳朵和脚用她用得最多的颜色。
    /// 只有眼睛、嘴是固定的颜色。
    static func hatched(_ shape: DayShape, from egg: PaperEngine) -> (engine: PaperEngine, picture: CGImage)? {
        guard let sheet = sheet(shape), let context = Paper.makeContext(scale: PaperEngine.scale) else { return nil }
        let engine = PaperEngine(artID: shape.id, sheet: sheet, fills: shape.fills(main: egg.mainColor() ?? Paper.white))
        let all = Paper.bounds(context)
        context.interpolationQuality = .high
        context.setFillColor(UIColor.white.cgColor)
        context.fill(all)
        if let base = engine.fillImage() { context.draw(base, in: all) }
        context.saveGState()
        if let skin = sheet.mask(shape.skin) { context.clip(to: all, mask: skin) }
        let fill = egg.fills.isEmpty ? nil : egg.fillImage()
        for image in [fill, egg.brushImage()].compactMap({ $0 }) { context.draw(image, in: all) }
        context.restoreGState()
        if let lines = engine.lineImage() { context.draw(lines, in: all) }
        guard let picture = context.makeImage() else { return nil }
        return (engine, picture)
    }

    /// 存下来的惊喜重新做成立体的；打开世界时用。
    static func toy(_ shape: DayShape, wearing picture: CGImage?, size: Float, isLush: Bool) -> ModelEntity? {
        guard let sheet = sheet(shape) else { return nil }
        return Toy.make(PaperEngine(artID: shape.id, sheet: sheet), size: size, wearing: picture, isLush: isLush)
    }
}
