import SwiftUI

/// 右下角的白纸：点一下，想画什么就画什么。
struct DrawButton: View {
    @Environment(\.unit) private var u
    let action: () -> Void

    var body: some View {
        let size = max(84 * u, 76)
        PressButton(name: "随便画", action: action) {
            Image(systemName: "scribble.variable")
                .font(.system(size: size * 0.44, weight: .bold))
                .foregroundStyle(LinearGradient(colors: [Color.hex("#ff6fae"), Color.hex("#ff8a1f")], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).stroke(Color.hex("#ffb3d1"), lineWidth: 4 * u))
                .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                .contentShape(Rectangle())
        }
        .demoFrame("draw")
    }
}

/// 吃，还是坐。两个一样大、一样的底色，不分对错。
struct DrawTray: View {
    @ObservedObject var play: DrawPlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !play.choices.isEmpty { buttons.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.choices)
    }

    private var buttons: some View {
        HStack(spacing: 40 * u) {
            ForEach(play.choices, id: \.self) { button($0) }
        }
        .padding(.horizontal, 28 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }

    private func button(_ use: DrawnShape.Use) -> some View {
        let size = max(124 * u, 88)
        return PressButton(name: use == .eat ? "吃" : "坐", action: { play.pick(use) }) {
            Image(systemName: use == .eat ? "fork.knife" : "car.fill")
                .font(.system(size: size * 0.44))
                .foregroundColor(.orange)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white))
                .contentShape(Circle())
        }
        .scaleEffect(play.hinted == use ? 1.16 : 1)
        .animation(Ease.pop, value: play.hinted)
    }
}
