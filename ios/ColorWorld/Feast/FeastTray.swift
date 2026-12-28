import SwiftUI

/// 猜盘子里是什么：下面一排水果，点一张。没有字。
struct FeastTray: View {
    @ObservedObject var play: FeastPlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !play.choices.isEmpty { row.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.choices)
    }

    private var row: some View {
        let size = max(124 * u, 88)
        return HStack(spacing: 20 * u) {
            ForEach(play.choices) { one in
                PressButton(name: one.zh, action: { play.pick(one) }) {
                    Image(uiImage: one.picture)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.1)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .scaleEffect(play.hinted == one.id ? 1.16 : 1)
                .animation(Ease.pop, value: play.hinted)
            }
        }
        .padding(.horizontal, 20 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }
}
