import SwiftUI

/// 一面大镜子：里面是她画的那张，点哪里哪里动。点镜子外面就不照了。没有字。
struct MirrorView: View {
    @ObservedObject var play: MirrorPlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if let look = play.look {
                Color.black.opacity(0.28)
                    .contentShape(Rectangle())
                    .onTapGesture { play.stop() }
                    .accessibilityLabel("不照了")
                    .transition(.opacity)
                glass(look).transition(.pop)
            }
        }
        .animation(Ease.pop, value: play.look)
    }

    private func glass(_ look: MirrorPlay.Look) -> some View {
        GeometryReader { geo in
            // 纸是 4:3 的，镜子比它大一圈
            let height = min(geo.size.height * 0.72, geo.size.width * 0.5), size = CGSize(width: height * Paper.size.width / Paper.size.height, height: height)
            paper(look, size: size)
                .padding(.horizontal, 30 * u)
                .padding(.vertical, 22 * u)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: height * 0.3, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: height * 0.3, style: .continuous).strokeBorder(Color.hex("#ffc83d"), lineWidth: 18 * u))
                .shadow(color: .black.opacity(0.25), radius: 24 * u, y: 10 * u)
                .position(x: geo.size.width / 2, y: geo.size.height * 0.47)
        }
    }

    private func paper(_ look: MirrorPlay.Look, size: CGSize) -> some View {
        let k = size.width / Paper.size.width
        return ZStack {
            Image(uiImage: look.picture).resizable().frame(width: size.width, height: size.height)
            if let wiggle = play.wiggle {
                ForEach(Array(wiggle.places.enumerated()), id: \.offset) { _, place in Bounce(picture: look.picture, size: size, place: place, k: k) }
                    .id(wiggle.id)
            }
            ForEach(Array(play.counted.enumerated()), id: \.offset) { _, place in
                Image(systemName: "star.fill")
                    .font(.system(size: 34 * u, weight: .bold))
                    .foregroundStyle(Color.hex("#ffc83d"))
                    .shadow(color: .white, radius: 3 * u)
                    .position(x: place.at.x * k, y: (place.at.y - place.reach) * k)
                    .transition(.pop)
            }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .onTapGesture { p in play.touched(CGPoint(x: p.x / k, y: p.y / k)) }
        .accessibilityLabel("镜子")
    }

    /// 那一处放大弹一下，再回到原样。
    private struct Bounce: View {
        let picture: UIImage
        let size: CGSize
        let place: WorldPack.BodyPart.Place
        let k: CGFloat
        @State private var isBig = true

        var body: some View {
            let at = CGPoint(x: place.at.x * k, y: place.at.y * k), wide = place.reach * 2.2 * k
            Image(uiImage: picture).resizable().frame(width: size.width, height: size.height)
                .mask { Circle().frame(width: wide, height: wide).position(at) }
                .scaleEffect(isBig ? 1.35 : 1, anchor: UnitPoint(x: at.x / size.width, y: at.y / size.height))
                .allowsHitTesting(false)
                .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.35)) { isBig = false } }
        }
    }
}
