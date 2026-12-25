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

    /// 蓝和透明两格存现在几点（见 ToonShared.h 的 toonHour），整张图都是同一个数，所以要改就得重传一遍。
    private struct Sheet {
        var bytes: [UInt8]
        let texture: LowLevelTexture
        let queue: MTLCommandQueue
    }
    private static var sheet: Sheet?
    private static var hour: (day: UInt8, plain: UInt8) = (255, 255)

    static func use(_ file: URL) {
        // 没有光照图的世界也要有白天黑夜：用一张全亮的
        current = make(bytes(of: file) ?? [UInt8](repeating: 255, count: width * height * 4)) ?? open
    }

    /// 现在几点：night 夜里几成，glow 晚霞几成。所有卡通材质共用这张图，材质不用动。返回有没有变。
    @discardableResult
    static func shine(night: Double, glow: Double) -> Bool {
        func part(_ x: Double) -> UInt8 { UInt8(((1 - min(max(x, 0), 1)) * 255).rounded()) }
        let now = (day: part(night), plain: part(glow))
        guard now != hour else { return false }
        hour = now
        guard var s = sheet else { return true }
        sheet = nil         // 不留第二份，改的时候才不会整张复制
        stamp(&s.bytes)
        send(s)
        sheet = s
        return true
    }

    private static func stamp(_ bytes: inout [UInt8]) {
        let now = hour
        bytes.withUnsafeMutableBufferPointer { p in
            var i = 2
            while i < p.count {
                p[i] = now.day
                p[i + 1] = now.plain
                i += 4
            }
        }
    }

    /// 到处都亮的一张，永远是白天。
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

    private static func make(_ raw: [UInt8]) -> TextureResource? {
        sheet = nil
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        var plan = LowLevelTexture.Descriptor()
        plan.textureType = .type2D
        plan.pixelFormat = .rgba8Unorm
        plan.width = width
        plan.height = height
        plan.mipmapLevelCount = 1
        plan.textureUsage = [.shaderRead]
        guard let texture = try? LowLevelTexture(descriptor: plan), let resource = try? TextureResource(from: texture) else { return nil }
        var s = Sheet(bytes: raw, texture: texture, queue: queue)
        stamp(&s.bytes)
        guard send(s) else { return nil }
        sheet = s
        return resource
    }

    @discardableResult
    private static func send(_ s: Sheet) -> Bool {
        guard let commands = s.queue.makeCommandBuffer(),
              let source = s.queue.device.makeBuffer(bytes: s.bytes, length: s.bytes.count, options: .storageModeShared) else { return false }
        let target = s.texture.replace(using: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { return false }
        blit.copy(from: source, sourceOffset: 0, sourceBytesPerRow: width * 4, sourceBytesPerImage: s.bytes.count,
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.commit()
        return true
    }
}
