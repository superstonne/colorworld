import Foundation

// 实景（会长的草、花、叶子，水和云）的规矩：分几档、每档画多少、太卡了怎么降。只有纯计算，单元测试直接测。

/// 一档比一档密。最低一档只有天空、云、水，没有草、花、叶。
enum LushLevel: Int, CaseIterable, Comparable {
    case skyOnly, low, middle, high, top

    static func < (a: LushLevel, b: LushLevel) -> Bool { a.rawValue < b.rawValue }
    var lower: LushLevel? { LushLevel(rawValue: rawValue - 1) }

    /// 给家长页和调试记录看的名字。
    var name: String { ["只有天空和水", "低", "中", "高", "最高"][rawValue] }

    /// 按机器挑一档。memory 是内存（字节）；chip 是苹果显卡第几代：A12 是 5，A14 和 M1 是 7，A15 和 M2 是 8，M3、M4 是 9。
    static func fit(memory: UInt64, chip: Int) -> LushLevel {
        let gigabytes = Double(memory) / 1_073_741_824     // 系统报的比标称略小：8 GB 的机器约 7.5
        if gigabytes < 3.2 || chip < 5 { return .low }
        if gigabytes > 7, chip >= 7 { return .top }
        return chip >= 8 ? .high : .middle
    }
}

/// 一档画多少、怎么画。
struct LushPlenty {
    /// 新增的三角形和绘制次数最多这么多。
    let triangles: Int, draws: Int
    /// 种几成：1 是和样张一样密。
    let grass: Float, bloom: Float, leaf: Float
    /// 一丛草几片；一片草是 3 个三角形（弯得顺）还是 1 个；草叶加宽几倍补上稀的地方；一片叶子 2 个三角形还是 1 个。
    let blades: Int, isSmooth: Bool, thick: Float, isFoldedLeaf: Bool
    /// 完整画法：阵风、动物让草和影子、水里映着云。省着画时只有一条正弦的风。
    let isRich: Bool
    /// 草按地块分开画（看不见的不画），还是合成一片（绘制次数少）。
    let isTiled: Bool
    /// 云图多宽（像素）。
    let clouds: Int

    static func of(_ level: LushLevel) -> LushPlenty {
        switch level {
        case .top: return LushPlenty(triangles: 640_000, draws: 30, grass: 1, bloom: 1, leaf: 1, blades: 5, isSmooth: true, thick: 1, isFoldedLeaf: true, isRich: true, isTiled: true, clouds: 3072)
        case .high: return LushPlenty(triangles: 300_000, draws: 30, grass: 1, bloom: 1, leaf: 1, blades: 5, isSmooth: false, thick: 1.3, isFoldedLeaf: true, isRich: true, isTiled: true, clouds: 3072)
        case .middle: return LushPlenty(triangles: 150_000, draws: 30, grass: 0.75, bloom: 0.8, leaf: 1, blades: 3, isSmooth: false, thick: 1.9, isFoldedLeaf: true, isRich: true, isTiled: true, clouds: 2048)
        case .low: return LushPlenty(triangles: 60_000, draws: 15, grass: 0.32, bloom: 0.15, leaf: 1, blades: 3, isSmooth: false, thick: 2.6, isFoldedLeaf: false, isRich: false, isTiled: false, clouds: 2048)
        case .skyOnly: return LushPlenty(triangles: 0, draws: 0, grass: 0, bloom: 0, leaf: 0, blades: 0, isSmooth: false, thick: 1, isFoldedLeaf: false, isRich: false, isTiled: false, clouds: 2048)
        }
    }

    func share(_ kind: LushKind) -> Float {
        switch kind {
        case .grass: return grass
        case .bloom: return bloom
        case .leaf: return leaf
        }
    }

    /// 一丛草、一朵花、一片叶子是几个三角形。
    func triangles(_ kind: LushKind) -> Int {
        switch kind {
        case .grass: return blades * (isSmooth ? 3 : 1)
        case .bloom: return 22
        case .leaf: return isFoldedLeaf ? 2 : 1
        }
    }

    /// 已经按 built 这一档种好了，降到 now 时还画前面的几成。种的时候打乱过，少画一些也是匀的。
    static func shown(_ kind: LushKind, built: LushLevel, now: LushLevel) -> Float {
        guard now < built else { return 1 }
        let had = of(built), has = of(now)
        let most = had.share(kind) * Float(had.triangles(kind))
        return most > 0 ? min(1, has.share(kind) * Float(has.triangles(kind)) / most) : 0
    }
}

enum LushKind: String, Decodable { case grass, bloom, leaf }

/// 量每秒几帧。平稳的时候连着慢好几秒，才降一档。
struct LushPace {
    /// 平稳了这么久才开始量；降完一档也要重新等这么久。
    static let settle: Float = 10
    /// 比该有的帧率慢到这么多才算慢；连着慢这么多秒就降。
    static let slow: Float = 0.7, patience: Float = 8
    /// 低档再往下就没有草和花了：真的很卡、卡得更久才降。
    static let last: (fps: Float, patience: Float) = (20, 15)
    /// 多久记一次。
    static let period: Float = 5

    private var second: (time: Float, frames: Int) = (0, 0)
    private var bad: Float = 0
    private var wait: Float = LushPace.settle
    private var span: (time: Float, frames: Int, worst: Float) = (0, 0, 0)
    /// 最近 5 秒：平均每秒几帧，最慢的一帧折合每秒几帧。
    private(set) var recent: (average: Float, worst: Float)?

    /// 从头等：画板打开、镜头在飞、从后台回来、草还在长，这些时候慢都不算数。
    mutating func unsettle() {
        second = (0, 0)
        span = (0, 0, 0)
        bad = 0
        wait = Self.settle
    }

    /// 每帧叫一次，返回要不要降一档。target 是现在该有每秒几帧：省电时系统只给 30，不能怪画得慢。
    mutating func tick(_ dt: Float, target: Float, level: LushLevel) -> Bool {
        guard dt > 0, dt < 2 else {
            unsettle()
            return false
        }
        span = (span.time + dt, span.frames + 1, max(span.worst, dt))
        if span.time >= Self.period {
            recent = (Float(span.frames) / span.time, 1 / span.worst)
            span = (0, 0, 0)
        }
        if wait > 0 {
            wait -= dt
            return false
        }
        second = (second.time + dt, second.frames + 1)
        guard second.time >= 1 else { return false }
        let isLast = level <= .low, line = isLast ? min(Self.last.fps, target * Self.slow) : target * Self.slow
        bad = Float(second.frames) / second.time < line ? bad + second.time : 0
        second = (0, 0)
        guard bad >= (isLast ? Self.last.patience : Self.patience) else { return false }
        unsettle()
        return true
    }
}

/// 新画面开不开。家长能关；上次开着它时异常退出了，这次就先用旧画面。
struct LushSwitch {
    static let key = "lushOn", mark = "lushRunning"
    let defaults: UserDefaults
    /// 这一次装的是哪一份：每装一次，系统都换一个文件夹。装新版会打断正开着的旧版，那不算出事。
    var install = Bundle.main.bundlePath

    var isWanted: Bool { defaults.object(forKey: Self.key) as? Bool ?? true }

    /// App 打开后问一次：上次的记号还在，说明没有正常离开。问完就清掉，再下一次照常打开新画面。
    func crashedLastTime() -> Bool {
        let was = defaults.string(forKey: Self.mark) == install
        defaults.removeObject(forKey: Self.mark)
        return was
    }

    /// 新画面正在前台跑时留个记号；切到后台、关掉都算正常离开。
    func running(_ on: Bool) {
        if on { defaults.set(install, forKey: Self.mark) } else { defaults.removeObject(forKey: Self.mark) }
    }
}

/// 进世界时等新画面准备好再揭开，孩子看不到旧画面换成新画面。
enum LushWait {
    /// 最多等几秒，再久就先揭开，新画面好了再慢慢长出来。云端的模拟器慢，多等一会。
    static let most: Double = 12, mostInDemo: Double = 100

    /// 都换好以后还要稳几帧；第一次多等一会，绘制程序在编，编好以前是不画的。一直卡着也不死等。
    static func isSettled(time: Double, frames: Int, isFirst: Bool) -> Bool {
        time > 0 && (time >= 4 || frames >= 12 && (!isFirst || time >= 1.5))
    }
}

/// 系统说内存不够时怎么办：第一次先退回旧画面，下回打开世界时低一档再试；再不够，这次打开 App 期间就不用了。
struct LushMemory {
    private(set) var warnings = 0
    private(set) var isResting = false
    var isDone: Bool { warnings >= 2 }

    mutating func warn() {
        warnings += 1
        isResting = true
    }

    /// 重新打开一个世界。
    mutating func enter() { if !isDone { isResting = false } }

    func level(_ usual: LushLevel) -> LushLevel { warnings > 0 ? min(usual, max(.low, usual.lower ?? .low)) : usual }
}

/// 她在天空上涂了哪里、什么颜色。天空涂好以后是柔柔的色带（SoftPaint），和没涂时的底图比一比就知道。
struct LushSkyInk {
    /// 每格她的颜色（已经乘过涂了几成），w 是涂了几成。没涂的地方是 0。
    let cells: [SIMD4<Float>]
    /// 涂过的地方平均是什么颜色，w 是整片天涂了几成。
    let mine: SIMD4<Float>
    /// 和底图差这么多就算涂满了；差不到 least 的是缩放的误差。
    private static let full: Float = 0.25, least: Float = 0.012

    init(painted: [SIMD4<Float>], base: [SIMD4<Float>]) {
        var sum = SIMD4<Float>.zero
        cells = zip(painted, base).map { now, was in
            let d = now - was, far = max(abs(d.x), max(abs(d.y), abs(d.z)))
            guard far > Self.least else { return .zero }
            let a = min((far - Self.least) / (Self.full - Self.least), 1)
            // 只盖了薄薄一层时，把底图的浅色去掉，剩下她用的颜色：边上才不会有一圈发白
            var c = (was + d / max(a, 0.05)).clamped(lowerBound: .zero, upperBound: SIMD4<Float>(repeating: 1)) * a
            c.w = a
            sum += c
            return c
        }
        let share = sum.w / Float(max(cells.count, 1))
        mine = sum.w > 0 ? SIMD4<Float>(sum.x / sum.w, sum.y / sum.w, sum.z / sum.w, share) : .zero
    }

    /// 从一张慢慢变成另一张，k 是变了几成；share 是每一格各变了几成，不写就都一样。颜色都乘过厚度，直接按比例混。
    init(from a: LushSkyInk, to b: LushSkyInk, _ k: Float, share: ((Int) -> Float)? = nil) {
        cells = a.cells.indices.map { a.cells[$0] + (b.cells[$0] - a.cells[$0]) * (share?($0) ?? k) }
        let w = a.mine.w + (b.mine.w - a.mine.w) * k
        var c = a.mine * a.mine.w * (1 - k) + b.mine * b.mine.w * k
        c = w > 0 ? c / w : .zero
        c.w = w
        mine = c
    }

    var bytes: [UInt8] { cells.flatMap { c in [c.x, c.y, c.z, c.w].map { UInt8($0 * 255 + 0.5) } } }
}

enum Waves {
    /// 河面上下起伏多少米：只往下沉，不高过静止时。不然会和旁边的池塘抢着盖住对方，颜色来回闪。
    static func river(_ time: Float) -> Float { (sin(time * 1.4) - 1) * 0.008 }
}
