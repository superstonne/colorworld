import SwiftUI

/// 猜帐篷里是谁：下面一排她自己的画，点一张。没有字。
struct TentTray: View {
    @ObservedObject var play: TentPlay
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
                PressButton(name: one.name, action: { play.pick(one.id) }) {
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
