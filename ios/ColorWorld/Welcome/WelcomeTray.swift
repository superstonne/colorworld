import SwiftUI

/// 迎接客人时下面那一排：三张脸，或者能送的东西。没有字。
struct WelcomeTray: View {
    @ObservedObject var play: WelcomePlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            switch play.tray {
            case .faces: row { faces }.transition(.pop)
            case .gifts: row { gifts }.transition(.pop)
            case nil: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.tray)
    }

    private var size: CGFloat { max(116 * u, 84) }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 20 * u) { content() }
            .padding(.horizontal, 20 * u)
            .padding(.vertical, 12 * u)
            .glass(Capsule())
    }

    private var faces: some View {
        ForEach(Feel.allCases) { feel in
            PressButton(name: feel.zh, action: { play.pick(feel) }) {
                FeelFace(feel: feel).frame(width: size, height: size).contentShape(Circle())
            }
            .scaleEffect(play.hinted == feel ? 1.16 : 1)
            .animation(Ease.pop, value: play.hinted)
        }
    }

    private var gifts: some View {
        ForEach(play.choices) { one in
            PressButton(name: one.name, action: { play.give(one) }) {
                Group {
                    if let picture = one.picture {
                        Image(uiImage: picture).resizable().scaledToFit().padding(size * 0.1)
                    } else {
                        Image(systemName: "music.note").font(.system(size: size * 0.5, weight: .bold)).foregroundStyle(Color.hex("#0a84ff"))
                    }
                }
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white))
                .contentShape(Circle())
            }
        }
    }
}

/// 一张脸：开心大笑，难过撇嘴掉眼泪，挺好的抿嘴笑。
struct FeelFace: View {
    let feel: Feel

    var body: some View {
        Canvas { context, box in
            let s = min(box.width, box.height), ink = Color.hex("#3a2a1a")
            func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * s, y: y * s) }
            context.fill(Path(ellipseIn: CGRect(x: 0.02 * s, y: 0.02 * s, width: 0.96 * s, height: 0.96 * s)), with: .color(Color.hex(feel == .sad ? "#a9d3f5" : "#ffd84d")))
            for x in [0.34, 0.66] as [CGFloat] {
                context.fill(Path(ellipseIn: CGRect(x: (x - 0.05) * s, y: 0.33 * s, width: 0.1 * s, height: 0.14 * s)), with: .color(ink))
            }
            var mouth = Path()
            switch feel {
            case .happy:
                mouth.move(to: at(0.25, 0.56))
                mouth.addQuadCurve(to: at(0.75, 0.56), control: at(0.5, 0.62))
                mouth.addQuadCurve(to: at(0.25, 0.56), control: at(0.5, 1.02))
                context.fill(mouth, with: .color(Color.hex("#d9483b")))
            case .fine:
                mouth.move(to: at(0.34, 0.63))
                mouth.addQuadCurve(to: at(0.66, 0.63), control: at(0.5, 0.72))
            case .sad:
                mouth.move(to: at(0.32, 0.74))
                mouth.addQuadCurve(to: at(0.68, 0.74), control: at(0.5, 0.56))
                var tear = Path()
                tear.move(to: at(0.29, 0.49))
                tear.addQuadCurve(to: at(0.29, 0.66), control: at(0.18, 0.64))
                tear.addQuadCurve(to: at(0.29, 0.49), control: at(0.4, 0.64))
                context.fill(tear, with: .color(Color.hex("#0a84ff")))
            }
            context.stroke(mouth, with: .color(ink), style: StrokeStyle(lineWidth: 0.045 * s, lineCap: .round, lineJoin: .round))
        }
    }
}
