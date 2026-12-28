import SwiftUI

/// 玩具房下面的一排玩具，和正中的拼图。没有字。
struct ToysTray: View {
    @ObservedObject var play: ToysPlay

    var body: some View {
        ZStack {
            FruitRow(choices: play.choices, hinted: nil) { play.pick($0) }
            if let jigsaw = play.jigsaw, let picture = play.picture { JigsawBoard(play: play, jigsaw: jigsaw, picture: picture).transition(.pop) }
        }
        .animation(Ease.pop, value: play.jigsaw == nil)
    }
}

/// 两行两列的板子，四块放在两边，拖过去。放近了自己吸进格子，放偏了回到原处。
private struct JigsawBoard: View {
    @ObservedObject var play: ToysPlay
    let jigsaw: Jigsaw
    let picture: UIImage
    @State private var held: Int?
    @State private var move: CGSize = .zero
    @Environment(\.unit) private var u

    var body: some View {
        let side = max(400 * u, 260)
        return ZStack {
            RoundedRectangle(cornerRadius: side * 0.05).fill(Color.white)
            painting(side).opacity(0.16)
            ForEach(0..<Jigsaw.pieces, id: \.self) { slot($0, side) }
            // 拿着的画在最上面
            ForEach(0..<Jigsaw.pieces, id: \.self) { piece($0, side).zIndex(held == $0 ? 2 : jigsaw.placed.contains($0) ? 0 : 1) }
        }
        .frame(width: side, height: side)
        .padding(.horizontal, side * 0.66)
        .padding(.vertical, side * 0.07)
        .glass(RoundedRectangle(cornerRadius: side * 0.12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func painting(_ side: CGFloat) -> some View {
        Image(uiImage: picture).resizable().scaledToFit().padding(side * 0.04).frame(width: side, height: side)
    }

    private func slot(_ k: Int, _ side: CGFloat) -> some View {
        Rectangle().stroke(Color.gray.opacity(0.35), lineWidth: 2).frame(width: side / 2, height: side / 2).position(point(Jigsaw.home(k), side))
    }

    private func piece(_ k: Int, _ side: CGFloat) -> some View {
        let isPlaced = jigsaw.placed.contains(k), half = side / 2
        let at = point(isPlaced ? Jigsaw.home(k) : jigsaw.start(k), side), pulled = held == k ? move : .zero
        return painting(side)
            .background(Color.white)
            .offset(x: k % 2 == 0 ? half / 2 : -half / 2, y: k < 2 ? half / 2 : -half / 2)
            .frame(width: half, height: half)
            .clipShape(RoundedRectangle(cornerRadius: isPlaced ? 0 : side * 0.03))
            .shadow(radius: isPlaced ? 0 : 5)
            .contentShape(Rectangle())
            .scaleEffect(held == k ? 1.06 : play.hinted == k ? 1.12 : 1)
            .gesture(drag(k, from: at, side))
            .allowsHitTesting(!isPlaced)
            .position(x: at.x + pulled.width, y: at.y + pulled.height)
            .animation(held == k ? nil : Ease.pop, value: jigsaw)
            .animation(Ease.pop, value: play.hinted)
    }

    private func drag(_ k: Int, from at: CGPoint, _ side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { touch in
                guard held == nil || held == k else { return }
                held = k
                move = touch.translation
            }
            .onEnded { touch in
                guard held == k else { return }
                let spot = SIMD2<Double>(Double((at.x + touch.translation.width) / side), Double((at.y + touch.translation.height) / side))
                withAnimation(Ease.pop) {
                    _ = play.drop(k, at: spot)
                    held = nil
                    move = .zero
                }
            }
    }

    private func point(_ p: SIMD2<Double>, _ side: CGFloat) -> CGPoint { CGPoint(x: CGFloat(p.x) * side, y: CGFloat(p.y) * side) }
}
