import SwiftUI

/// 衣柜：下面一排是她画过的每一版，点一版就换上；最左边的衣架是脱下来。没有字。
struct WardrobeTray: View {
    @ObservedObject var wardrobe: Wardrobe
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if let rack = wardrobe.rack, !rack.items.isEmpty {
                row(rack).transition(.pop)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: wardrobe.rack)
    }

    private func row(_ rack: Wardrobe.Rack) -> some View {
        let size = max(104 * u, 84)
        return HStack(spacing: 14 * u) {
            if rack.worn != nil {
                PressButton(name: "脱下来", action: wardrobe.hangUp) {
                    Image(systemName: "hanger")
                        .font(.system(size: size * 0.4, weight: .bold))
                        .foregroundStyle(Style.violet)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .contentShape(Circle())
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14 * u) {
                    ForEach(rack.items) { item in tile(item, isWorn: item.id == rack.worn, size: size) }
                }
                .padding(8 * u)
            }
            .frame(maxWidth: (size + 14 * u) * CGFloat(min(rack.items.count, 4)) + 16 * u)
        }
        .padding(.horizontal, 18 * u)
        .padding(.vertical, 8 * u)
        .glass(Capsule())
    }

    private func tile(_ item: Wardrobe.Rack.Item, isWorn: Bool, size: CGFloat) -> some View {
        PressButton(name: "换上这一版", action: { wardrobe.choose(item.id) }) {
            Group {
                if let picture = item.picture { Image(uiImage: picture).resizable().scaledToFit() } else { Image(systemName: "tshirt.fill").font(.system(size: size * 0.4)) }
            }
            .frame(width: size * 0.86, height: size * 0.86)
            .frame(width: size, height: size)
            .background(Color.white)
            .clipShape(Circle())
            .overlay(Circle().stroke(isWorn ? Color.hex("#ffc83d") : Color.white, lineWidth: 6 * u))
            .contentShape(Circle())
        }
    }
}
