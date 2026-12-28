import RealityKit
import UIKit

/// 从画纸上读出她画了什么。画得小的先放大到差不多占满，贴图不用整张纸那么大，也不糊。
struct DrawnInk {
    /// Puff 的格子，每格有多不透明。
    let ink: [Float]
    /// 白底上她的画，和格子对得上。
    let picture: CGImage
    /// 用得最多的几种颜色，撒小星星用。
    let colors: [SIMD3<Float>]

    private static let width = 1024, height = 768
    /// 画占满几成，四周留给白边。
    private static let fill: CGFloat = 0.66

    @MainActor
    init?(_ engine: PaperEngine) {
        guard let image = engine.brushImage(), let small = Self.pixels(image, in: CGRect(x: 0, y: 0, width: Puff.columns, height: Puff.rows)) else { return nil }
        let w = Puff.columns, h = Puff.rows
        var x0 = w, x1 = -1, y0 = h, y1 = -1
        for i in 0..<w * h where small[i * 4 + 3] > 5 {
            x0 = min(x0, i % w)
            x1 = max(x1, i % w)
            y0 = min(y0, i / w)
            y1 = max(y1, i / w)
        }
        guard x1 >= 0 else { return nil }
        // 看纸上的哪一块（按格子算，左上角是原点），宽高比和纸一样
        let across = CGFloat(x1 - x0 + 1), down = CGFloat(y1 - y0 + 1), wide = max(across / Self.fill, down / Self.fill * CGFloat(w) / CGFloat(h), 4)
        let tall = wide * CGFloat(h) / CGFloat(w), left = CGFloat(x0) + across / 2 - wide / 2, bottom = CGFloat(y0) + down / 2 + tall / 2
        /// 整张纸放大以后画在哪，正好让那一块占满 width 宽的图。
        func whole(_ width: Int) -> CGRect {
            let k = CGFloat(width) / wide
            return CGRect(x: -left * k, y: -(CGFloat(h) - bottom) * k, width: CGFloat(w) * k, height: CGFloat(h) * k)
        }
        guard let grid = Self.pixels(image, in: whole(w)), let paper = Paper.makeContext(width: Self.width, height: Self.height) else { return nil }
        ink = (0..<w * h).map { Float(grid[$0 * 4 + 3]) / 255 }
        colors = Self.inks(grid)
        paper.interpolationQuality = .high
        paper.setFillColor(UIColor.white.cgColor)
        paper.fill(Paper.bounds(paper))
        paper.draw(image, in: whole(Self.width))
        guard let picture = paper.makeImage() else { return nil }
        self.picture = picture
    }

    /// 画到 Puff 那么大的格子里，红绿蓝和不透明度，第一行是最上面。
    private static func pixels(_ image: CGImage, in rect: CGRect) -> [UInt8]? {
        let w = Puff.columns, h = Puff.rows
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: rect)
        guard let data = context.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: w * h * 4))
    }

    private static func inks(_ grid: [UInt8]) -> [SIMD3<Float>] {
        var counts: [Int: Int] = [:]
        for i in stride(from: 0, to: grid.count, by: 4) where grid[i + 3] > 200 {
            let red = Int(grid[i] >> 5), green = Int(grid[i + 1] >> 5), blue = Int(grid[i + 2] >> 5)
            counts[red * 64 + green * 8 + blue, default: 0] += 1
        }
        let best = counts.sorted { $0.value > $1.value }.prefix(3).map(\.key)
        return best.map { key in
            let red = Float(key / 64), green = Float(key / 8 % 8), blue = Float(key % 8)
            return SIMD3(red, green, blue) / 7
        }
    }
}

/// 世界里她画出来的一样东西：冒出来、挪过去、被咬、载着小动物走、停在一边。
/// 只说要去哪、要多大，每帧自己慢慢过去。
@MainActor
final class DrawnToy {
    /// 自己蹦过去：远的多蹦几下。
    private struct Trip {
        let from: SIMD3<Float>, to: SIMD3<Float>, turn: Float, turned: Float, hops: Float
        var time: Float = 0
    }

    private static let growTime: Float = 0.6
    /// 一颠多久（秒）、多高（米）；跑得最快多快（米/秒）。
    private static let beat: Float = 0.44, high: Float = 0.05, fast: Float = 0.95
    private static let shade = Mood.light(UIColor(white: 0.1, alpha: 0.42))

    let id: String
    let colors: [SIMD3<Float>]
    /// 她的笔画，换一种样子时重新鼓。
    let ink: [Float]
    let holder = Entity()
    private let body = Entity(), foot = Entity()
    /// 地面有多高：影子一直贴着地。
    private let ground: Float
    private let texture: TextureResource
    private let isLush: Bool
    private var model: ModelEntity?
    private(set) var form: DrawnForm
    /// 现在剩下的形状。
    private(set) var shape: DrawnShape

    private(set) var at: SIMD3<Float>
    private(set) var yaw: Float = 0
    private var goal: SIMD3<Float>?
    private var trip: Trip?
    /// 一开始看不见，叫了 grow 才冒出来。
    private var scale: Float = 0, from: Float = 0, wanted: Float = 0, grown = DrawnToy.growTime
    /// 走到这一圈的多远、多快、颠了几下。
    private var lap: Lap?
    private var gone: Float = 0, speed: Float = 0, beats: Float = 0
    private var up: Float = 0, tilt: Float = 0, press: Float = 0
    /// 往后仰了多少（弧度），正面、背面都是顶上离镜头远一点；朝着镜头几成（-1 是背对着）。
    private(set) var back: Float = 0
    private var facing: Float = 1
    /// 颠到地上的那一下，第几下。
    var onLand: (Int) -> Void = { _ in }
    /// 停好了，没人在玩。
    var isParked = false
    private(set) var isLeaving = false

    init?(id: String, ink: DrawnInk, form: DrawnForm, at: SIMD3<Float>, yaw: Float, isLush: Bool) {
        guard let texture = try? TextureResource.generate(from: ink.picture, options: .init(semantic: .color)) else { return nil }
        self.id = id
        colors = ink.colors
        self.ink = ink.ink
        self.texture = texture
        self.isLush = isLush
        self.form = form
        shape = form.shape
        self.at = at
        self.yaw = yaw
        ground = at.y
        holder.name = "drawn"
        holder.addChild(body)
        if let shade = Self.shade {
            let patch = ModelEntity(mesh: .generatePlane(width: 0.75, depth: 0.45), materials: [shade])
            patch.name = "shadow_drawn"
            foot.addChild(patch)
            holder.addChild(foot)
        }
        guard show(form.puff) else { return nil }
        apply()
    }

    @discardableResult
    private func show(_ puff: Puff) -> Bool {
        guard let new = Toy.body(puff, texture: texture, line: isLush ? 0.008 : nil) else { return false }
        model?.removeFromParent()
        model = new
        body.addChild(new)
        return true
    }

    /// 用花园里小动物那样的画法。换了形状以后要再叫一次。
    func dress(in lush: Lush?) { if let model { lush?.adoptFriend(model) } }

    var spot: SIMD2<Float> { SIMD2(at.x, at.z) }
    var isMoving: Bool { trip != nil || grown < Self.growTime }
    var isGone: Bool { isLeaving && grown >= Self.growTime }
    var height: Float { form.puff.height * wanted }
    var width: Float { form.wide * wanted }
    var center: SIMD3<Float> { holder.position + SIMD3<Float>(0, form.puff.height * scale / 2, 0) }
    var presence: Presence { Presence(id: "drawn-" + id, at: spot, reach: max(width * 0.42, 0.2), low: at.y, high: at.y + height, isAir: false) }
    /// 坐垫现在在世界里的哪儿，跟着它一起颠。
    var saddle: SIMD3<Float> { body.convert(position: SIMD3(form.seat.x, form.seat.y - 0.02, 0), to: holder.parent) }
    var lean: Float { tilt }

    // MARK: 要做什么

    func grow(to size: Float) {
        guard wanted != size else { return }
        from = scale
        wanted = size
        grown = 0
    }

    func leave() {
        isLeaving = true
        grow(to: 0)
    }

    /// 换成另一种样子（吃的小，坐的大），从现在这么大接着长。
    func wear(_ new: DrawnForm, in lush: Lush?) {
        guard show(new.puff) else { return }
        let was = form.puff.height * scale
        form = new
        shape = new.shape
        scale = min(was / max(new.puff.height, 0.01), 1)
        from = scale
        wanted = 1
        grown = 0
        dress(in: lush)
    }

    /// 咬过以后的样子，已经在后台鼓好了。
    func wear(bitten next: DrawnShape, _ puff: Puff, in lush: Lush?) {
        guard show(puff) else { return }
        shape = next
        dress(in: lush)
    }

    /// 慢慢挪到那儿。
    func glide(to there: SIMD3<Float>) { goal = there }

    /// 直接放在那儿。
    func place(at there: SIMD3<Float>) {
        at = there
        goal = nil
        trip = nil
        apply()
    }

    /// 原地蹦一下。
    func bump() {
        guard trip == nil else { return }
        hop(to: at, yaw: yaw)
    }

    /// 蹦到那儿，边蹦边转过去。
    func hop(to there: SIMD3<Float>, yaw turned: Float) {
        goal = nil
        let far = Geo.distance(spot, SIMD2(there.x, there.z))
        trip = Trip(from: at, to: there, turn: yaw, turned: turned, hops: max(1, (far / 0.45).rounded()))
    }

    /// 站到这一圈的起点上，等着出发。
    func line(up lap: Lap) {
        self.lap = lap
        gone = 0
        speed = 0
        beats = 0
    }

    /// 载着它往前走一点，走完一圈返回 true。画上去的轮子不会转，所以整个蹦着走：车、马、石头都说得通。
    func roll(_ dt: Float) -> Bool {
        guard let lap else { return true }
        let isGentle = UIAccessibility.isReduceMotionEnabled, rest = lap.length - gone
        speed = min(Self.fast, speed + dt * 0.9, 0.18 + max(0, rest) * 1.1)
        let before = beats.rounded(.down)
        beats += dt / Self.beat * min(max(speed / 0.7, 0.6), 1.15)
        if beats.rounded(.down) > before { onLand(Int(beats)) }
        let share = beats - beats.rounded(.down), rise = sin(share * .pi)
        // 蹦在空中时往前多一点
        gone += speed * (0.45 + 0.85 * rise) * dt
        up = isGentle ? 0 : rise * Self.high
        tilt = isGentle ? 0 : cos(share * .pi) * 0.07
        press = isGentle ? 0 : share < 0.12 ? (0.12 - share) * 0.5 : share > 0.92 ? (share - 0.92) * 0.6 : 0
        let isOver = gone >= lap.length, now = lap.at(isOver ? 0 : gone)
        at = SIMD3(now.spot.x, at.y, now.spot.y)
        yaw = now.heading
        if isOver { still() }
        apply()
        return isOver
    }

    /// 不走了，不颠了，站平。
    func still() {
        lap = nil
        up = 0
        tilt = 0
        press = 0
    }

    /// 走了几成；没在走是 nil。
    var share: Float? { lap.map { min(gone / $0.length, 1) } }

    /// 镜头从多高看下来（弧度），它就往后仰多少：她画的下半边才看得见。仰一大半就够，还像是立着的。
    nonisolated static func back(under height: Float) -> Float { min(max(height, 0) * 0.6, 0.8) }

    private func leanBack(from eye: SIMD3<Float>, dt: Float) {
        let away = eye - at, far = max((away.x * away.x + away.z * away.z).squareRoot(), 0.01)
        // 载着小动物时少仰一点，坐得稳
        let wanted = Self.back(under: atan2(away.y - height / 2, far)) * (lap == nil ? 1 : 0.5)
        back = scale < 0.05 ? wanted : back + (wanted - back) * min(1, dt * 5)
        facing = (sin(yaw) * away.x + cos(yaw) * away.z) / far
    }

    // MARK: 每帧

    func update(dt: Float, time: Float, eye: SIMD3<Float>) {
        if grown < Self.growTime {
            grown = min(grown + dt, Self.growTime)
            let k = grown / Self.growTime - 1
            // 冒出来时稍微过头一点再缩回来；缩小时直直地缩
            let share = wanted > from ? 1 + 2.2 * k * k * k + 1.2 * k * k : Ease.smooth(k + 1)
            scale = from + (wanted - from) * share
        }
        if var now = trip {
            now.time += dt
            let k = min(1, now.time / (now.hops * 0.3))
            at = now.from + (now.to - now.from) * k
            up = UIAccessibility.isReduceMotionEnabled ? 0 : abs(sin(k * now.hops * .pi)) * 0.14
            yaw = now.turn + Geo.difference(now.turn, now.turned) * k
            trip = k < 1 ? now : nil
            if k >= 1 { still() }
        } else if let goal {
            at += (goal - at) * (1 - exp(-dt * 7))
        } else if isParked {
            // 一直把画好的那面给她看，轻轻地呼吸
            let away = eye - at
            yaw += Geo.difference(yaw, atan2(away.x, away.z)) * min(1, dt * 3)
            press = UIAccessibility.isReduceMotionEnabled ? 0 : sin(time * 1.9 + at.x) * 0.012
        }
        leanBack(from: eye, dt: dt)
        apply()
    }

    private func apply() {
        holder.position = at
        foot.position.y = (ground + 0.012 - at.y) / max(scale, 0.001)
        holder.scale = SIMD3(repeating: max(scale, 0.001))
        holder.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0])
        body.position = SIMD3(0, up, 0)
        body.orientation = simd_quatf(angle: -back * facing, axis: [1, 0, 0]) * simd_quatf(angle: tilt, axis: [0, 0, 1])
        body.scale = SIMD3(1 + press * 0.5, 1 - press, 1 + press * 0.5)
    }
}
