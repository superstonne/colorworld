import Metal
import RealityKit
import UIKit

/// 提前算好的光：岛上空每个小格晒不晒得到太阳（红）、看得到多少天（绿），一层一层铺在内容包的 light.png 里。
/// RealityKit 不给自定义材质提供影子，所以树荫、屋檐下的暗都从这里查（见 Toon.metal 的 stored）。
/// 由 playground/tools/bake-light.mjs 算出来；格子怎么铺和 playground/src/volume.js 一致。
@MainActor
enum LightVolume {
    static let width = 120 * 8, height = 120 * 7

    /// 加载世界时换上，之后做的卡通材质都用它。没有这张图时到处都晒得到太阳。
    private(set) static var current: TextureResource?

    static func use(_ file: URL) { current = load(file) ?? open }

    /// 到处都亮的一张。
    private static let open: TextureResource? = {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        return context.makeImage().flatMap { try? TextureResource.generate(from: $0, options: .init(semantic: .raw)) }
    }()

    /// 图里的原始数值，不经过颜色空间转换。
    static func bytes(of file: URL) -> [UInt8]? {
        guard let image = UIImage(contentsOfFile: file.path)?.cgImage, image.width == width, image.height == height,
              let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? bytes : nil
    }

    private static func load(_ file: URL) -> TextureResource? {
        guard let bytes = bytes(of: file), let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        var plan = LowLevelTexture.Descriptor()
        plan.textureType = .type2D
        plan.pixelFormat = .rgba8Unorm
        plan.width = width
        plan.height = height
        plan.mipmapLevelCount = 1
        plan.textureUsage = [.shaderRead]
        guard let texture = try? LowLevelTexture(descriptor: plan), let resource = try? TextureResource(from: texture),
              let commands = queue.makeCommandBuffer(),
              let source = device.makeBuffer(bytes: bytes, length: bytes.count, options: .storageModeShared) else { return nil }
        let target = texture.replace(using: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: source, sourceOffset: 0, sourceBytesPerRow: width * 4, sourceBytesPerImage: bytes.count,
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.commit()
        return resource
    }
}
