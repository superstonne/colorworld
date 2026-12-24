import Metal
import RealityKit
import UIKit

/// 新画面用的几张贴图：云、水面离岸多远，和每帧更新的一条「消息」（小动物在哪、眼睛在哪、过了多久）。
/// 都是原始数值，不经过颜色空间转换。
@MainActor
final class LushAir {
    let clouds: TextureResource, shore: TextureResource, news: TextureResource, ink: TextureResource
    private let live: LowLevelTexture, inkLive: LowLevelTexture
    /// 她涂的天空的平均颜色，和涂了几成。
    private var mine = SIMD4<Float>.zero
    private let queue: MTLCommandQueue
    /// 消息有几个点，每个点 4 个数，见 Lush.metal 的 newsAt。
    static let points = 19, animals = 8
    /// 新增贴图一共多大（字节）。
    let bytes: Int

    /// 在后台读好的原始数据。
    struct Raw: Sendable {
        let clouds: [UInt8], wide: Int, shore: [UInt8], side: Int
    }

    init?(_ raw: Raw) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let clouds = Self.texture(raw.clouds, width: raw.wide, height: raw.wide / 2, format: .rgba8Unorm, pixel: 4, queue: queue),
              let shore = Self.texture(raw.shore, width: raw.side, height: raw.side, format: .r8Unorm, pixel: 1, queue: queue),
              let news = Self.texture([UInt8](repeating: 0, count: Self.points * 16), width: Self.points, height: 1, format: .rgba32Float, pixel: 16, queue: queue),
              let ink = Self.texture([UInt8](repeating: 0, count: SoftPaint.width * SoftPaint.height * 4), width: SoftPaint.width, height: SoftPaint.height, format: .rgba8Unorm, pixel: 4, queue: queue)
        else { return nil }
        self.queue = queue
        self.clouds = clouds.resource
        self.shore = shore.resource
        self.news = news.resource
        self.ink = ink.resource
        live = news.texture
        inkLive = ink.texture
        bytes = raw.clouds.count + raw.shore.count
    }

    private static func texture(_ bytes: [UInt8], width: Int, height: Int, format: MTLPixelFormat, pixel: Int, queue: MTLCommandQueue)
        -> (texture: LowLevelTexture, resource: TextureResource)? {
        guard bytes.count == width * height * pixel else { return nil }
        var plan = LowLevelTexture.Descriptor()
        plan.textureType = .type2D
        plan.pixelFormat = format
        plan.width = width
        plan.height = height
        plan.mipmapLevelCount = 1
        plan.textureUsage = [.shaderRead]
        guard let texture = try? LowLevelTexture(descriptor: plan), let resource = try? TextureResource(from: texture) else { return nil }
        bytes.withUnsafeBytes { upload($0, to: texture, width: width, height: height, row: width * pixel, queue: queue) }
        return (texture, resource)
    }

    private static func upload(_ bytes: UnsafeRawBufferPointer, to texture: LowLevelTexture, width: Int, height: Int, row: Int, queue: MTLCommandQueue) {
        guard let base = bytes.baseAddress, let commands = queue.makeCommandBuffer(),
              let source = queue.device.makeBuffer(bytes: base, length: bytes.count, options: .storageModeShared) else { return }
        let target = texture.replace(using: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: source, sourceOffset: 0, sourceBytesPerRow: row, sourceBytesPerImage: bytes.count,
                  sourceSize: MTLSize(width: width, height: height, depth: 1),
                  to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.commit()
    }

    /// 她改了天空。
    func dye(_ sky: LushSkyInk) {
        mine = sky.mine
        sky.bytes.withUnsafeBytes { Self.upload($0, to: inkLive, width: SoftPaint.width, height: SoftPaint.height, row: SoftPaint.width * 4, queue: queue) }
    }

    /// 每帧告诉着色器：小动物在哪（xyz、w 半个身子宽）、多高，眼睛在哪，过了多久。
    func tell(animals: [(at: SIMD3<Float>, radius: Float, height: Float)], eye: SIMD3<Float>, clock: Float) {
        var list = [SIMD4<Float>](repeating: .zero, count: Self.points)
        for i in 0..<Self.animals {
            if i < animals.count {
                list[i * 2] = SIMD4<Float>(animals[i].at, animals[i].radius)
                list[i * 2 + 1] = SIMD4<Float>(animals[i].height, 0, 0, 0)
            } else {
                list[i * 2] = SIMD4<Float>(0, -99, 0, 0.06)
            }
        }
        list[16] = SIMD4<Float>(eye, 0)
        // 着色器里读出来只有半精度，2048 以上就不准：拆成三份给，时间久了也不会一顿一顿
        let whole = clock.rounded(.down), block = (whole / 1024).rounded(.down)
        list[17] = SIMD4<Float>(whole - block * 1024, clock - whole, block, 0)
        list[18] = mine
        list.withUnsafeBytes { Self.upload($0, to: live, width: Self.points, height: 1, row: Self.points * 16, queue: queue) }
    }

    /// 云图：上半张是颜色（已经乘过厚度），下半张是多厚，合成一张带厚度的。在后台做。
    nonisolated static func clouds(_ file: URL, wide: Int) -> [UInt8]? {
        guard let image = UIImage(contentsOfFile: file.path)?.cgImage, let space = image.colorSpace else { return nil }
        let row = wide * 4, half = row * (wide / 2)
        var bytes = [UInt8](repeating: 255, count: row * wide)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: wide, height: wide, bitsPerComponent: 8, bytesPerRow: row, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: wide))
            return true
        }
        guard ok else { return nil }
        bytes.withUnsafeMutableBufferPointer { p in
            var i = 3
            while i < half {
                p[i] = p[half + i - 2]
                i += 4
            }
        }
        bytes.removeLast(bytes.count - half)
        return bytes
    }
}
