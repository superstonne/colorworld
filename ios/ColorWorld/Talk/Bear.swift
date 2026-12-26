import SwiftUI

/// 来请教的小熊。用一块块椭圆拼的，和世界里的黏土动物一样圆；画布 200×220，脚在画面下面。
struct Bear: View {
    /// 小熊在每个世界都是同一只，所以脸、嘴、声音登记在 Resources/host.json 的 roles 里，不放在某个世界的 cast.json。
    /// 游乐园里也有一只涂色的 bear，名字要分开，不然头像和声音会认错。
    static let id = "pupil-bear", speaker = Speaker.role(id)
    /// 头像用的画：就是它自己，不另外存一张图。
    @MainActor static let picture: UIImage? = {
        let renderer = ImageRenderer(content: Bear(mood: .thinking, isStill: true, mouth: { 0 }))
        renderer.scale = 2
        return renderer.uiImage
    }()

    typealias Mood = TalkDirector.Class.Mood

    @Environment(\.unit) private var u
    let mood: Mood
    /// 围巾的颜色：刚学会的那个。
    var scarf = "#7b5cf0"
    /// 按钮上的小头像不动，免得一直重画。
    var isStill = false
    /// 嘴张多大，0–1，和声音是同一个数。
    let mouth: () -> Float

    /// 换表情的那一刻，蹦跳从落地开始算，不会突然跳到半空。
    @State private var since = Date()

    private struct Blob {
        let x, y, w, h: CGFloat
        let color: String
    }

    private static let fur = "#c8935f", dark = "#b27d4b", cream = "#f6dfbd", ink = "#3a2a22"
    private static let behind: [Blob] = [
        Blob(x: 46, y: 46, w: 54, h: 54, color: fur), Blob(x: 154, y: 46, w: 54, h: 54, color: fur),
        Blob(x: 46, y: 47, w: 30, h: 30, color: "#f0b9a0"), Blob(x: 154, y: 47, w: 30, h: 30, color: "#f0b9a0"),
        Blob(x: 100, y: 200, w: 128, h: 112, color: fur), Blob(x: 100, y: 208, w: 80, h: 80, color: cream),
    ]
    private static let face: [Blob] = [
        Blob(x: 100, y: 94, w: 156, h: 132, color: fur),
        Blob(x: 48, y: 114, w: 26, h: 17, color: "#f2a08c"), Blob(x: 152, y: 114, w: 26, h: 17, color: "#f2a08c"),
        Blob(x: 100, y: 118, w: 70, h: 52, color: cream), Blob(x: 100, y: 103, w: 24, h: 17, color: ink),
    ]

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: isStill)) { context in
            let t = context.date.timeIntervalSinceReferenceDate, still = UIAccessibility.isReduceMotionEnabled
            let bounce: CGFloat = still || !isGlad ? 0 : CGFloat(abs(sin(max(0, context.date.timeIntervalSince(since)) * 5)) * 12)
            let sway = still ? 0 : sin(t * 1.4) * 3, open = CGFloat(mouth())
            ZStack {
                ForEach(Self.behind.indices, id: \.self) { blob(Self.behind[$0]) }
                ZStack {
                    ForEach(Self.face.indices, id: \.self) { blob(Self.face[$0]) }
                    eyes(blink: !still && t.truncatingRemainder(dividingBy: 3.4) < 0.13)
                    lips(open: open)
                }
                .rotationEffect(.degrees(sway), anchor: UnitPoint(x: 0.5, y: 0.7))
                .rotationEffect(.degrees(mood == .puzzled ? 9 : 0), anchor: UnitPoint(x: 0.5, y: 0.7))
                .animation(Ease.pop, value: mood)
                blob(Blob(x: 100, y: 160, w: 104, h: 26, color: scarf))
                    .animation(Ease.fade, value: scarf)
                blob(Blob(x: 128, y: 178, w: 24, h: 40, color: scarf))
                    .animation(Ease.fade, value: scarf)
                // 想不通时一只手托着脸；高兴时两只手举起来
                paw(x: isGlad ? 26 : 40, y: isGlad ? 128 : 190)
                paw(x: right.x, y: right.y)
            }
            .frame(width: 200, height: 220)
            .offset(y: -bounce)
        }
        .onChange(of: isGlad) { since = Date() }
        .frame(width: 200, height: 220)
        .scaleEffect(1.15 * u, anchor: .bottomTrailing)
        .frame(width: 230 * u, height: 253 * u, alignment: .bottomTrailing)
        .shadow(color: .black.opacity(0.2), radius: 10 * u, y: 4 * u)
        .accessibilityHidden(true)
    }

    private var isGlad: Bool { mood == .happy || mood == .proud }

    /// 右手放哪。
    private var right: CGPoint {
        switch mood {
        case .thinking: return CGPoint(x: 160, y: 190)
        case .puzzled: return CGPoint(x: 138, y: 148)
        case .happy, .proud: return CGPoint(x: 174, y: 128)
        }
    }

    private func blob(_ b: Blob) -> some View {
        Ellipse()
            .fill(Color.hex(b.color))
            .overlay(Ellipse().fill(LinearGradient(colors: [.white.opacity(0.22), .clear, .black.opacity(0.08)], startPoint: .top, endPoint: .bottom)))
            .frame(width: b.w, height: b.h)
            .position(x: b.x, y: b.y)
    }

    private func paw(x: CGFloat, y: CGFloat) -> some View { blob(Blob(x: x, y: y, w: 42, h: 38, color: Self.dark)).animation(Ease.pop, value: mood) }

    /// 睁着的和笑弯的都画着，换表情时一个淡出一个淡入。
    private func eyes(blink: Bool) -> some View {
        let up: CGFloat = mood == .thinking ? -3 : 0
        return ForEach([66.0, 134.0], id: \.self) { x in
            Curve(rise: -1).stroke(Color.hex(Self.ink), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .frame(width: 22, height: 11).position(x: x, y: 86)
                .opacity(isGlad ? 1 : 0)
            ZStack {
                Ellipse().fill(Color.hex(Self.ink)).frame(width: 16, height: blink ? 3 : 20)
                Circle().fill(.white).frame(width: 6, height: 6).offset(x: 3, y: -5 + up).opacity(blink ? 0 : 1)
            }
            .position(x: x, y: 86 + up)
            .opacity(isGlad ? 0 : 1)
        }
        .animation(Ease.fade, value: mood)
    }

    private func lips(open: CGFloat) -> some View {
        let isOpen = open > 0.08
        return ZStack {
            Ellipse().fill(Color.hex("#8c3b34")).frame(width: 20, height: 4 + 14 * open).position(x: 100, y: 126)
                .opacity(isOpen ? 1 : 0)
            Curve(rise: mood == .puzzled ? -0.6 : 1).stroke(Color.hex(Self.ink), style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                .frame(width: isGlad ? 30 : 20, height: 9).position(x: 100, y: 124)
                .opacity(isOpen ? 0 : 1)
        }
        .animation(Ease.quick, value: isOpen)
        .animation(Ease.pop, value: mood)
    }

    /// 一道弧线：rise 是正的往下弯（笑），负的往上弯。
    private struct Curve: Shape {
        var rise: CGFloat
        var animatableData: CGFloat {
            get { rise }
            set { rise = newValue }
        }

        func path(in r: CGRect) -> Path {
            var p = Path()
            // 笑的两头高、不高兴的两头低，中间连着变
            let y = r.midY - rise * r.height / 2
            p.move(to: CGPoint(x: r.minX, y: y))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: y), control: CGPoint(x: r.midX, y: y + rise * r.height * 2))
            return p
        }
    }
}

/// 一滴颜料。
struct PaintDrop: View {
    let hex: String
    let size: CGFloat

    var body: some View {
        Image(systemName: "drop.fill").resizable().scaledToFit()
            .foregroundStyle(Color.hex(hex))
            // 白色、黄色在白底上也看得清
            .shadow(color: .black.opacity(0.35), radius: 1.5)
            .overlay(alignment: .bottomLeading) {
                Ellipse().fill(.white.opacity(0.55)).frame(width: size * 0.13, height: size * 0.22)
                    .rotationEffect(.degrees(24)).offset(x: size * 0.17, y: -size * 0.17)
            }
            .frame(width: size, height: size)
    }
}
