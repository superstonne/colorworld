import SwiftUI

/// 猜盘子里是什么。
struct FeastTray: View {
    @ObservedObject var play: FeastPlay
    var body: some View { FruitRow(choices: play.choices, hinted: play.hinted) { play.pick($0) } }
}

/// 小故事里挑一样给它。
struct TaleTray: View {
    @ObservedObject var play: TalePlay
    var body: some View { FruitRow(choices: play.choices, hinted: play.hinted) { play.pick($0) } }
}

/// 下面一排水果，点一张。没有字。
struct FruitRow: View {
    let choices: [FeastPlay.Dish]
    let hinted: String?
    let pick: (FeastPlay.Dish) -> Void
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !choices.isEmpty { row.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: choices)
    }

    private var row: some View {
        let size = max(124 * u, 88)
        return HStack(spacing: 20 * u) {
            ForEach(choices) { one in
                PressButton(name: one.zh, action: { pick(one) }) {
                    Image(uiImage: one.picture)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.1)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
                .scaleEffect(hinted == one.id ? 1.16 : 1)
                .animation(Ease.pop, value: hinted)
            }
        }
        .padding(.horizontal, 20 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }
}
