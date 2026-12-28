import SwiftUI

/// 挑画的一排，和「是、不是」两个按钮。没有字。
struct MovieTray: View {
    @ObservedObject var play: MoviePlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !play.cards.isEmpty { row.transition(.pop) }
            if play.isAsking { buttons.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.cards)
        .animation(Ease.pop, value: play.isAsking)
        .animation(Ease.pop, value: play.isHearing)
    }

    private var row: some View {
        let size = max(112 * u, 80)
        return HStack(spacing: 14 * u) {
            ForEach(play.cards) { one in
                let isChosen = play.chosen.contains(one)
                PressButton(name: one.star.zh, isSelected: isChosen, action: { play.pick(one) }) {
                    Image(uiImage: one.picture)
                        .resizable()
                        .scaledToFit()
                        .padding(size * 0.08)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().stroke(Color.yellow, lineWidth: isChosen ? 6 * u : 0))
                        .contentShape(Circle())
                }
                .offset(y: isChosen ? -14 * u : 0)
                .animation(Ease.pop, value: isChosen)
            }
        }
        .padding(.horizontal, 20 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }

    /// 是：竖起大拇指；不是：摆摆手。两个一样大、一样的底色，不分对错。
    private var buttons: some View {
        HStack(spacing: 40 * u) {
            // 正听着：中间一个小麦克风，她知道可以说出来
            button(true, "hand.thumbsup.fill", "是")
            if play.isHearing {
                Image(systemName: "mic.fill")
                    .font(.system(size: 44 * u))
                    .foregroundColor(.green)
                    .symbolEffect(.pulse, options: .repeating)
                    .transition(.pop)
            }
            button(false, "hand.raised.fill", "不是")
        }
        .padding(.horizontal, 28 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }

    private func button(_ isYes: Bool, _ symbol: String, _ name: String) -> some View {
        let size = max(124 * u, 88)
        return PressButton(name: name, action: { play.reply(isYes) }) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.48))
                .foregroundColor(.orange)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white))
                .contentShape(Circle())
        }
        .scaleEffect(play.hinted == isYes ? 1.16 : 1)
        .animation(Ease.pop, value: play.hinted)
    }
}
