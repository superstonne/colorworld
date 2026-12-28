import SwiftUI

/// 种什么：下面一排线稿，点一样就去画它。没有字。
struct SeedTray: View {
    @ObservedObject var gardener: Gardener
    let garden: Garden
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if gardener.isTrayOpen { row.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: gardener.isTrayOpen)
    }

    private var row: some View {
        let size = max(104 * u, 76)
        return HStack(spacing: 12 * u) {
            ForEach(garden.crops, id: \.self) { word in
                PressButton(name: Food.find(word)?.zh ?? word, action: { gardener.choose(word) }) {
                    Group {
                        if let picture = gardener.pictures[word] { Image(uiImage: picture).resizable().scaledToFit() } else { Image(systemName: "leaf.fill").font(.system(size: size * 0.4)) }
                    }
                    .frame(width: size * 0.86, height: size * 0.86)
                    .frame(width: size, height: size)
                    .background(Color.white)
                    .clipShape(Circle())
                    .contentShape(Circle())
                }
            }
        }
        .padding(.horizontal, 18 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }
}
