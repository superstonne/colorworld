import SwiftUI

/// 说话人的脸：一张图，嘴在哪、张到最大多大（都是这张图的几成）。
struct Portrait {
    struct Mouth: Equatable {
        /// 中心和大小
        let x, y, width, height: Double
        /// 露出来时最小张到几成。
        var least = 0.0

        /// 内容文件里的数（Cast.Role.checked 已经查过个数）。box 是取出来的那块脸，w、h 是整张画的大小。
        init(_ m: [Double], in box: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), width w: Double = 1, height h: Double = 1) {
            let side = Double(box.width)
            x = (m[0] * w - Double(box.minX)) / side
            y = (m[1] * h - Double(box.minY)) / side
            width = m[2] * w / side
            height = m[3] * h / side
            least = m.count > 4 ? m[4] : 0
        }
    }

    let image: UIImage?
    var mouth: Mouth?

    /// 从整张画里取出脸，嘴的位置跟着换算过去。没写脸在哪的，用整张画正中间的方块，嘴不动。
    static func of(_ picture: UIImage?, look: Cast.Role?) -> Portrait {
        guard let whole = picture?.cgImage else { return Portrait(image: picture) }
        let w = Double(whole.width), h = Double(whole.height)
        let box = crop(face: look?.face, width: w, height: h)
        guard let cut = whole.cropping(to: box) else { return Portrait(image: picture) }
        return Portrait(image: UIImage(cgImage: cut), mouth: look?.face == nil ? nil : look?.mouth.map { Mouth($0, in: box, width: w, height: h) })
    }

    /// 脸的方块（像素），整个留在画里面。
    static func crop(face: [Double]?, width w: Double, height h: Double) -> CGRect {
        guard let face else {
            let side = min(w, h)
            return CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
        }
        let side = min(face[2] * h, w, h)
        return CGRect(x: min(max(face[0] * w - side / 2, 0), w - side), y: min(max(face[1] * h - side / 2, 0), h - side), width: side, height: side)
    }
}

/// 左下角的头像：平时是主播；谁开口就换成谁，嘴跟着声音张合、头轻轻点，说完换回主播。
/// 看的是 AppModel.cue，和气泡、世界里它的身体是同一个，所以一起换、一起停。
struct SpeakerAvatar: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    var size: CGFloat = 104
    @State private var hops: CGFloat = 0

    var body: some View {
        let who = model.cue?.speaker ?? .host
        ZStack {
            // 换人：旧的缩下去，新的从下面蹦出来
            SpeakerFace(portrait: model.cue?.portrait ?? model.portrait(of: .host), side: size * u, isTalking: model.isTalking, mouth: { model.voice.mouth })
                .id(who)
                .transition(UIAccessibility.isReduceMotionEnabled ? AnyTransition.opacity
                    : AnyTransition.asymmetric(insertion: .scale(scale: 0.3, anchor: .bottom).combined(with: .opacity), removal: .scale(scale: 0.6, anchor: .bottom).combined(with: .opacity)))
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.62), value: who)
        .frame(width: size * u, height: size * u)
        .breathing()
        .beat(.hop, hops)
        // 同一个人又说一句：跳一下；换人时自己会蹦出来，不再跳
        .onChange(of: model.cue) { old, now in
            if let now, now.speaker == old?.speaker ?? .host { playBeat($hops, seconds: 0.5) }
        }
        .accessibilityHidden(true)
    }
}

/// 一张会说话的圆脸。
struct SpeakerFace: View {
    @Environment(\.unit) private var u
    let portrait: Portrait
    let side: CGFloat
    let isTalking: Bool
    let mouth: () -> Float

    var body: some View {
        // 没人说话时不用每帧都画
        TimelineView(.animation(paused: !isTalking)) { context in
            let open = isTalking ? CGFloat(mouth()) : 0
            let t = context.date.timeIntervalSinceReferenceDate, still = UIAccessibility.isReduceMotionEnabled || !isTalking
            ZStack {
                Circle().fill(Color.white)
                if let image = portrait.image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Circle().fill(Color.hex("#ffd6e0"))
                }
                if let m = portrait.mouth { TalkingMouth(open: open, least: m.least).frame(width: m.width * side, height: m.height * side).position(x: m.x * side, y: m.y * side) }
            }
            .frame(width: side, height: side)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 4 * u))
            .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
            // 张嘴时整张脸轻轻拉长；没有嘴的（河、花、新朋友）就靠这个看出在说话
            .scaleEffect(x: still ? 1 : 1 - open * 0.03, y: still ? 1 : 1 + open * 0.06, anchor: .bottom)
            .rotationEffect(.degrees(still ? 0 : sin(t * 3.1) * 3), anchor: .bottom)
            .animation(.easeOut(duration: 0.2), value: isTalking)
        }
    }
}

/// 张开的嘴：盖在画上的嘴的位置，合上时看不见，露出原来画的。
struct TalkingMouth: View {
    let open: CGFloat
    var least = 0.0

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, size = least + (1 - least) * open, h = g.size.height * size
            ZStack(alignment: .bottom) {
                Ellipse().fill(Color.hex("#7a2a3a"))
                Ellipse().fill(Color.hex("#ff8fa3")).frame(width: w * 0.62, height: h * 0.45)
            }
            .frame(width: w * (0.75 + 0.25 * size), height: h)
            .clipShape(Ellipse())
            .overlay(Ellipse().stroke(Color.hex("#3a2a35"), lineWidth: max(1, w * 0.06)))
            .position(x: g.size.width / 2, y: g.size.height / 2)
            .opacity(open > 0.08 ? 1 : 0)
        }
    }
}

/// 气泡的形状：圆头长条，左边伸出一个小尖，指着说话的人。
struct TalkBubble: Shape {
    /// 小尖多长；内容要让开这么多。
    let tail: CGFloat

    func path(in whole: CGRect) -> Path {
        let rect = CGRect(x: whole.minX + tail, y: whole.minY, width: max(whole.width - tail, 0), height: whole.height)
        let body = Path(roundedRect: rect, cornerRadius: rect.height / 2)
        // 尖在左下，朝着头像
        let y = rect.minY + rect.height * 0.62
        var tip = Path()
        tip.move(to: CGPoint(x: rect.minX + rect.height * 0.14, y: y - 13))
        tip.addQuadCurve(to: CGPoint(x: whole.minX, y: y + 12), control: CGPoint(x: rect.minX - 2, y: y + 4))
        tip.addQuadCurve(to: CGPoint(x: rect.minX + rect.height * 0.34, y: y + 16), control: CGPoint(x: rect.minX + 6, y: y + 18))
        tip.closeSubpath()
        return body.union(tip)
    }
}

/// 世界里正在说话的那只，头顶上冒三道小声波：头像换成它时，一眼找得到是谁在说。
struct TalkMark: View {
    @Environment(\.unit) private var u
    let world: World3D
    let who: String
    let mouth: () -> Float

    var body: some View {
        TimelineView(.animation) { context in
            if let circle = world.circle(around: who) {
                let t = context.date.timeIntervalSinceReferenceDate, open = CGFloat(mouth())
                HStack(spacing: 5 * u) {
                    ForEach(0..<3, id: \.self) { i in
                        // 中间的最高；不出声时缩成三个小点
                        let sway = UIAccessibility.isReduceMotionEnabled ? 0.5 : (sin(t * 14 + Double(i) * 1.9) + 1) / 2
                        Capsule().fill(Style.accent)
                            .frame(width: 6 * u, height: (6 + open * (i == 1 ? 20 : 13) * (0.55 + 0.45 * sway)) * u)
                    }
                }
                .frame(width: 58 * u, height: 40 * u)
                .background(Capsule().fill(Color.white))
                .shadow(color: .black.opacity(0.18), radius: 8 * u, y: 3 * u)
                .popIn(from: .bottom)
                .position(x: min(max(circle.center.x, 40 * u), max(40 * u, world.viewSize.width - 40 * u)),
                          y: min(max(circle.center.y - circle.radius * 0.9 - 26 * u, 110 * u), max(110 * u, world.viewSize.height - 40 * u)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
