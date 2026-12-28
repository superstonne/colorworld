import SwiftUI

/// 气球摊：下面一排不同颜色的气球，点一个就飘过去一个。没有字。
struct BalloonTray: View {
    @ObservedObject var play: ParadePlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !play.shelf.isEmpty { row.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.shelf)
    }

    private var row: some View {
        let size = max(104 * u, 76)
        return HStack(spacing: 18 * u) {
            ForEach(play.shelf, id: \.self) { hex in
                PressButton(name: (PaintColor.find(hex)?.spokenName ?? "") + "气球", action: { play.pick(hex) }) {
                    Image(systemName: "balloon.fill")
                        .font(.system(size: size * 0.62, weight: .bold))
                        .foregroundStyle(Color.hex(hex))
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .scaleEffect(play.hinted == hex ? 1.16 : 1)
                .animation(Ease.pop, value: play.hinted)
            }
        }
        .padding(.horizontal, 18 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }
}
