import Metal
import RealityKit
import UIKit

/// 地上晕开的颜色：一张从正上方看的小图，没涂的东西照着它染一点淡淡的颜色（见 Toon.metal）。
/// 颜色全部取自孩子自己的画。数字和试玩版 playground/src/relay.js 一致。
struct WashInk {
    /// 盖住岛的哪一块：size 米见方，中心在原点；pixels 是图有多细。
    static let size: Float = 15, pixels = 160
    /// 每秒散多远、一滴晕开几秒、一次几滴。
    static let speed: Float = 2.6, soak: Float = 0.8, count = 22

    struct Drop {
        let at: SIMD2<Float>
        let radius: Float
        let color: SIMD3<Float>
        var time: Float
    }

    /// 每一格的颜色（sRGB，预乘），w 是染了几成。
    private(set) var ink = [SIMD4<Float>](repeating: .zero, count: pixels * pixels)
    private(set) var drops: [Drop] = []

    /// 滴一滴：wait 秒后开始，慢慢晕到 radius 米大。
    mutating func drop(at: SIMD2<Float>, radius: Float, color: SIMD3<Float>, wait: Float = 0) {
        drops.append(Drop(at: at, radius: radius, color: color, time: -wait))
    }

    /// 从中心一圈一圈往外滴，像水波散开。
    mutating func spread(at center: SIMD2<Float>, reach: Float, colors: [SIMD3<Float>]) {
        guard !colors.isEmpty else { return }
        for k in 0..<Self.count {
            let far = (Float(k) / Float(Self.count)).squareRoot() * reach, a = Float(k) * 2.39996
            let pick = k % 3 == 2 ? 2 : k % 5 == 1 ? 1 : 0
            drop(at: center + SIMD2<Float>(cos(a), sin(a)) * far, radius: reach * 0.5, color: colors[pick % colors.count], wait: far / Self.speed)
        }
    }

    /// 走一步，返回图有没有变。
    mutating func step(_ dt: Float) -> Bool {
        guard !drops.isEmpty else { return false }
        let n = Self.pixels, k = Float(n) / Self.size
        var wet = false
        for i in drops.indices {
            drops[i].time += dt
            let d = drops[i]
            guard d.time > 0 else { continue }
            wet = true
            let r = d.radius * k * min(1, 0.35 + d.time / Self.soak)
            let x = (d.at.x + Self.size / 2) * k - 0.5, y = (d.at.y + Self.size / 2) * k - 0.5
            let a = min(1, dt * 2.2), full = SIMD4<Float>(d.color, 1)
            let top = max(0, Int((y - r).rounded(.up))), bottom = min(n - 1, Int((y + r).rounded(.down)))
            let left = max(0, Int((x - r).rounded(.up))), right = min(n - 1, Int((x + r).rounded(.down)))
            guard top <= bottom, left <= right else { continue }
            for v in top...bottom {
                for u in left...right {
                    let dx = Float(u) - x, dy = Float(v) - y, far = (dx * dx + dy * dy) / (r * r)
                    if far >= 1 { continue }
                    let w = a * (1 - far) * (1 - far)
                    ink[v * n + u] += (full - ink[v * n + u]) * w
                }
            }
        }
        drops.removeAll { $0.time >= Self.soak }
        return wet
    }

    /// 这个地方（米）染成了什么样，测试用。
    func sample(_ p: SIMD2<Float>) -> SIMD4<Float> {
        let k = Float(Self.pixels) / Self.size
        let u = min(max(Int((p.x + Self.size / 2) * k), 0), Self.pixels - 1), v = min(max(Int((p.y + Self.size / 2) * k), 0), Self.pixels - 1)
        return ink[v * Self.pixels + u]
    }

    /// 这张画里用得最多的几种颜色，最多 3 种；全白的画用暖黄色。
    static func colors(of image: CGImage) -> [SIMD3<Float>] {
        let w = 64, h = 48
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return [warm] }
        pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        var count = [Int](repeating: 0, count: palette.count)
        for i in 0..<(w * h) {
            let p = SIMD3<Float>(Float(pixels[i * 4]), Float(pixels[i * 4 + 1]), Float(pixels[i * 4 + 2])) / 255
            if p.max() - p.min() < 0.157 { continue }      // 白纸、墨线、灰色不算
            var best = 0, far = Float.infinity
            for (k, c) in palette.enumerated() {
                let d = c - p, e = (d * d).sum()
                if e < far { far = e; best = k }
            }
            count[best] += 1
        }
        let all = count.reduce(0, +)
        let order = count.indices.filter { count[$0] > 0 && Double(count[$0]) > Double(all) * 0.08 }.sorted { count[$0] > count[$1] }
        return order.isEmpty ? [warm] : order.prefix(3).map { palette[$0] }
    }

    private static let warm = rgb("#ffd60a")
    private static let palette: [SIMD3<Float>] = ColorBox.all.flatMap(\.colors).map { rgb($0.hex) }.filter { $0.max() - $0.min() >= 0.157 }

    static func rgb(_ hex: String) -> SIMD3<Float> {
        let v = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return SIMD3<Float>(Float((v >> 16) & 255), Float((v >> 8) & 255), Float(v & 255)) / 255
    }
}

/// 把 WashInk 传给显卡。所有卡通材质共用同一张图，图变了材质不用动。
@MainActor
enum Wash {
    private static let gpu: (texture: LowLevelTexture, queue: MTLCommandQueue, resource: TextureResource)? = {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        var plan = LowLevelTexture.Descriptor()
        plan.textureType = .type2D
        plan.pixelFormat = .rgba8Unorm
        plan.width = WashInk.pixels
        plan.height = WashInk.pixels
        plan.mipmapLevelCount = 1
        plan.textureUsage = [.shaderRead]
        guard let texture = try? LowLevelTexture(descriptor: plan), let resource = try? TextureResource(from: texture) else { return nil }
        return (texture, queue, resource)
    }()

    /// 贴在每个卡通材质的 custom 贴图上。
    static let resource: TextureResource? = {
        if let gpu {
            upload(WashInk())
            return gpu.resource
        }
        // 做不出来时给一张全透明的，画面和没有这个效果一样
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let image = context.makeImage() else { return nil }
        return try? TextureResource.generate(from: image, options: .init(semantic: .raw))
    }()

    static func upload(_ wash: WashInk) {
        guard let gpu else { return }
        let n = WashInk.pixels
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        for (i, c) in wash.ink.enumerated() where c.w > 0 {
            bytes[i * 4] = UInt8(min(255, c.x * 255 + 0.5))
            bytes[i * 4 + 1] = UInt8(min(255, c.y * 255 + 0.5))
            bytes[i * 4 + 2] = UInt8(min(255, c.z * 255 + 0.5))
            bytes[i * 4 + 3] = UInt8(min(255, c.w * 255 + 0.5))
        }
        guard let commands = gpu.queue.makeCommandBuffer(),
              let source = gpu.queue.device.makeBuffer(bytes: bytes, length: bytes.count, options: .storageModeShared) else { return }
        let target = gpu.texture.replace(using: commands)
        guard let blit = commands.makeBlitCommandEncoder() else { return }
        blit.copy(from: source, sourceOffset: 0, sourceBytesPerRow: n * 4, sourceBytesPerImage: n * n * 4, sourceSize: MTLSize(width: n, height: n, depth: 1),
                  to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        commands.commit()
    }
}
