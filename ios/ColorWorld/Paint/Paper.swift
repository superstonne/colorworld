import UIKit

/// 涂色纸的坐标固定是 800×600，原点在左上角；位图是它的两倍（1600×1200），和 TracedArt 一样大。
/// 每个世界元素都画在这样一张纸上，元素在纸上的位置由内容包里的 sheet.json 说明。
enum Paper {
    static let size = CGSize(width: 800, height: 600)
    static let ink = UIColor(hex: "#1c1c1e").cgColor
    static let white = "#ffffff"

    static func makeContext(scale: CGFloat) -> CGContext? {
        makeContext(width: Int(size.width * scale), height: Int(size.height * scale))
    }

    static func makeContext(width: Int, height: Int) -> CGContext? {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        context?.setLineCap(.round)
        context?.setLineJoin(.round)
        return context
    }

    /// 位图的原点在左下角，翻转后就能直接用纸面坐标。
    static func usePaperSpace(_ context: CGContext, scale: CGFloat) {
        context.translateBy(x: 0, y: size.height * scale)
        context.scaleBy(x: scale, y: -scale)
    }

    static func bounds(_ context: CGContext) -> CGRect {
        CGRect(x: 0, y: 0, width: context.width, height: context.height)
    }
}

extension UIColor {
    convenience init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0
        self.init(red: CGFloat(value >> 16 & 0xff) / 255, green: CGFloat(value >> 8 & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255, alpha: 1)
    }

    /// 红绿蓝，0–1。
    var rgb: SIMD3<Float> {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: nil)
        return SIMD3(Float(r), Float(g), Float(b))
    }
}
