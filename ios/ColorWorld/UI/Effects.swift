import SwiftUI

/// 「画好了」以后画板化成一团光点，向四周飘散（唤醒仪式的第一拍，约 0.7 秒）。
struct SparkleBurst: View {
    @Environment(\.unit) private var u
    @State private var open = false
    private let dots: [(angle: Double, distance: CGFloat, size: CGFloat, color: Color)] = (0..<36).map { i -> (angle: Double, distance: CGFloat, size: CGFloat, color: Color) in
        let colors = [Color.hex("#fff3a3"), Color.hex("#ffd60a"), Color.white, Color.hex("#ffb3c7"), Color.hex("#a5e1ff")]
        return (Double(i) / 36 * 2 * .pi + .random(in: -0.1...0.1), .random(in: 180...420), .random(in: 6...16), colors[i % colors.count])
    }

    var body: some View {
        ZStack {
            ForEach(dots.indices, id: \.self) { i in
                let dot = dots[i]
                Circle()
                    .fill(dot.color)
                    .frame(width: dot.size * u, height: dot.size * u)
                    .shadow(color: dot.color, radius: 6 * u)
                    .offset(x: open ? cos(dot.angle) * dot.distance * u : 0, y: open ? sin(dot.angle) * dot.distance * u : 0)
                    .opacity(open ? 0 : 1)
                    .scaleEffect(open ? 0.3 : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            withAnimation(.easeOut(duration: 0.7)) { open = true }
        }
        .opacity(UIAccessibility.isReduceMotionEnabled ? 0 : 1)
        .accessibilityHidden(true)
    }
}

/// 世界创造进度：一个随涂色慢慢长满的圆环，没有数字（SPEC 5.4）。
struct CreationRing: View {
    @Environment(\.unit) private var u
    let value: Double

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.5), lineWidth: 6 * u)
            Circle()
                .trim(from: 0, to: max(0.02, value))
                .stroke(AngularGradient(colors: [Color.hex("#ff8fa3"), Color.hex("#ffd60a"), Color.hex("#34c759"),
                                                 Color.hex("#5ac8fa"), Color.hex("#a259e6"), Color.hex("#ff8fa3")],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 6 * u, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "leaf.fill")
                .font(.system(size: 14 * u, weight: .bold))
                .foregroundStyle(Style.ink.opacity(value > 0 ? 0.7 : 0.35))
        }
        .padding(9 * u)
        .frame(width: Style.secondary * u, height: Style.secondary * u)
        .glass(Circle())
        .accessibilityElement()
        .accessibilityLabel("世界创造进度")
        .accessibilityValue("\(Int(value * 100))%")
    }
}
