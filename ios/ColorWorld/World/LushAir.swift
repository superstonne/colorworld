import Metal
import RealityKit
import UIKit

/// 新画面用的几张贴图：云、地面图（离岸多远、柔影、多高），和每帧更新的一条「消息」（小动物在哪、眼睛在哪、过了多久）。
/// 都是原始数值，不经过颜色空间转换。
@MainActor
final class LushAir {
    let clouds: TextureResource, shore: TextureResource, news: TextureResource, ink: TextureResource
    private let live: LowLevelTexture, inkLive: LowLevelTexture
    /// 她涂的天空的平均颜色，和涂了几成。
    private var mine = SIMD4<Float>.zero
    /// 天空正在从哪张换到哪张，换了多久。
    private var turning: (from: LushSkyInk, to: LushSkyInk, time: Float, ripple: Ripple?)?
    private var sky: LushSkyInk?
    private static let turnTime: Float = 0.45
    private let queue: MTLCommandQueue
    /// 消息有几个点，每个点 4 个数，见 Lush.metal 的 newsAt。
    static let points = 20, animals = 8
    /// 新增贴图一共多大（字节）。
    let bytes: Int

    /// 在后台读好的原始数据。
    struct Raw: Sendable {
        let clouds: [UInt8], wide: Int, shore: [UInt8], side: Int
    }

    init?(_ raw: Raw) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let clouds = Self.texture(raw.clouds, width: raw.wide, height: raw.wide / 2, format: .rgba8Unorm, pixel: 4, queue: queue),
              let shore = Self.texture(raw.shore, width: raw.side, height: raw.side, format: .rgba8Unorm, pixel: 4, queue: queue),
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

    /// 她改了天空：慢慢变过去，ripple 是从她下笔的地方晕开。第一次直接是那样。
    func dye(_ new: LushSkyInk, as ripple: Ripple? = nil) {
        guard let sky, sky.cells.count == new.cells.count else { return show(new) }
        turning = (sky, new, 0, ripple)
    }

    func step(_ dt: Float) {
        guard var now = turning else { return }
        now.time += dt
        if var ripple = now.ripple {
            ripple.step(dt)
            now.ripple = ripple
            turning = ripple.isOver ? nil : now
            let k = Ease.smooth(ripple.turn / Float(Ripple.steps)), wide = SoftPaint.width
            show(turning == nil ? now.to : LushSkyInk(from: now.from, to: now.to, k) { i in
                let x = (Float(i % wide) + 0.5) / Float(wide)
                let y = (Float(i / wide) + 0.5) / Float(SoftPaint.height)
                return ripple.share(at: SIMD2<Float>(x, y))
            })
            return
        }
        turning = now.time < Self.turnTime ? now : nil
        show(turning == nil ? now.to : LushSkyInk(from: now.from, to: now.to, 1 - LushMix.old(now.time, of: Self.turnTime)))
    }

    private func show(_ sky: LushSkyInk) {
        self.sky = sky
        mine = sky.mine
        sky.bytes.withUnsafeBytes { Self.upload($0, to: inkLive, width: SoftPaint.width, height: SoftPaint.height, row: SoftPaint.width * 4, queue: queue) }
    }

    /// 每帧告诉着色器：小动物在哪（xyz、w 半个身子宽）、多高、是不是在水里，眼睛在哪，过了多久，新画面打开了几成。
    func tell(animals: [(at: SIMD3<Float>, radius: Float, height: Float, swims: Bool)], eye: SIMD3<Float>, clock: Float, opened: Float, ripple: Ripple?) {
        var list = [SIMD4<Float>](repeating: .zero, count: Self.points)
        for i in 0..<Self.animals {
            if i < animals.count {
                list[i * 2] = SIMD4<Float>(animals[i].at, animals[i].radius)
                list[i * 2 + 1] = SIMD4<Float>(animals[i].height, animals[i].swims ? 1 : 0, 0, 0)
            } else {
                list[i * 2] = SIMD4<Float>(0, -99, 0, 0.06)
            }
        }
        list[16] = SIMD4<Float>(eye, Demo.isLushRaw ? 1 : 0)
        // 着色器里读出来只有半精度，2048 以上就不准：拆成三份给，时间久了也不会一顿一顿
        let whole = clock.rounded(.down), block = (whole / 1024).rounded(.down)
        list[17] = SIMD4<Float>(whole - block * 1024, clock - whole, block, opened)
        list[18] = mine
        // 没有在晕开时停在第 0 步：下一次开始的那一帧还是旧画，不会先闪一下新的
        list[19] = SIMD4<Float>(ripple?.told ?? [0.5, 0.5, 0], 0)
        list.withUnsafeBytes { Self.upload($0, to: live, width: Self.points, height: 1, row: Self.points * 16, queue: queue) }
    }

    /// 地面图：lush-ground.png 的红绿蓝挪到绿蓝 a，红换成离岸多远（shore，边长 side，放大到一样大）。在后台做。
    nonisolated static func ground(_ file: URL, shore: [UInt8], side: Int) -> (bytes: [UInt8], side: Int)? {
        guard let image = UIImage(contentsOfFile: file.path)?.cgImage, image.width == image.height, image.width >= 2, let space = image.colorSpace,
              side >= 2, shore.count == side * side else { return nil }
        let wide = image.width
        var bytes = [UInt8](repeating: 255, count: wide * wide * 4)
        let ok = bytes.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: wide, height: wide, bitsPerComponent: 8, bytesPerRow: wide * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: wide))
            return true
        }
        guard ok else { return nil }
        // 大图的一格落在小图的哪两格之间、各占几成
        let spots = (0..<wide).map { i -> (low: Int, part: Float) in
            let p = min(max((Float(i) + 0.5) * Float(side) / Float(wide) - 0.5, 0), Float(side - 1)), low = min(Int(p), side - 2)
            return (low, p - Float(low))
        }
        bytes.withUnsafeMutableBufferPointer { to in
            shore.withUnsafeBufferPointer { from in
                for y in 0..<wide {
                    let v = spots[y], row = v.low * side
                    for x in 0..<wide {
                        let u = spots[x], k = row + u.low, o = (y * wide + x) * 4
                        let a = Float(from[k]) * (1 - u.part) + Float(from[k + 1]) * u.part
                        let b = Float(from[k + side]) * (1 - u.part) + Float(from[k + side + 1]) * u.part
                        to[o + 3] = to[o + 2]
                        to[o + 2] = to[o + 1]
                        to[o + 1] = to[o]
                        to[o] = UInt8(a * (1 - v.part) + b * v.part + 0.5)
                    }
                }
            }
        }
        return (bytes, wide)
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
