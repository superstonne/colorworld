import SwiftUI

/// 喂食的盘子：右边一列吃的，是她自己画过的那张。拖到小动物身上就喂给它；不会拖的，点一样吃的，再点小动物。
/// 没有对错的样子：喂给谁，谁都吃得高兴。
struct FeedTray: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var quest: Quest
    let give: Give

    var body: some View {
        VStack(spacing: 20 * u) {
            ForEach(give.tray, id: \.self) { food in
                FoodTile(food: food, picture: model.foods[food], isPicked: model.pickedFood == food, isLit: isLit(food))
            }
        }
        .padding(Style.margin * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
    }

    /// 提示到出图那一层：该给的那样发金光。只有一样时不用指。
    private func isLit(_ food: String) -> Bool { quest.help >= .picture && food == give.food && give.stage != .who }
}

private struct FoodTile: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    let food: String
    let picture: UIImage?
    let isPicked: Bool
    let isLit: Bool
    @State private var moved = CGSize.zero
    /// 喂出去了，正缩进它嘴里。
    @State private var isEaten = false
    @GestureState private var isHeld = false

    private var size: CGFloat { max(124 * u, 96) }
    private var scale: CGFloat {
        if isEaten { return 0.05 }
        if isHeld { return 1.15 }
        return isLit || isPicked ? 1.08 : 1
    }

    var body: some View {
        plate
            .contentShape(Circle())
            .scaleEffect(scale)
            .opacity(isEaten ? 0 : 1)
            .offset(moved)
            .gesture(drag)
            // 手势被系统打断时没有 onEnded：放回盘子
            .onChange(of: isHeld) { _, held in
                if !held, !isEaten { withAnimation(Ease.settle) { moved = .zero } }
            }
            .animation(Ease.pop, value: scale)
            .zIndex(isHeld ? 1 : 0)
            .accessibilityElement()
            .accessibilityLabel(food)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.pickFood(food) }
            .demoFrame("food-" + food)
    }

    private var plate: some View {
        let rim: Color = isLit || isPicked ? Color.hex("#ffc83d") : Color.white
        let glow: Color = isLit ? Color.hex("#ffb020").opacity(0.9) : Color.black.opacity(0.2)
        let blur: CGFloat = isLit ? 20 * u : 10 * u
        return image
            .frame(width: size * 0.84, height: size * 0.84)
            .frame(width: size, height: size)
            .background(Color.white)
            .clipShape(Circle())
            .overlay(Circle().stroke(rim, lineWidth: 6 * u))
            .shadow(color: glow, radius: blur)
    }

    @ViewBuilder private var image: some View {
        if let picture {
            Image(uiImage: picture).resizable().scaledToFit()
        } else {
            Image(systemName: "fork.knife").font(.system(size: 40 * u))
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isHeld) { _, state, _ in state = true }
            .onChanged { value in
                moved = value.translation
                model.holdsFood()
            }
            .onEnded { value in end(value) }
    }

    private func end(_ value: DragGesture.Value) {
        // 几乎没动就是点了一下
        if hypot(value.translation.width, value.translation.height) <= 24 {
            putBack()
            return model.pickFood(food)
        }
        // 盘子在最右边，没拖出这一列就是放回来了，不喂给后面的小动物
        guard value.translation.width < -size * 0.7, model.dropFood(food, at: value.location) else { return putBack() }
        withAnimation(.easeIn(duration: 0.25)) { isEaten = true }
        // 还没答对时，盘子里再长出一样新的
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 900_000_000)
            moved = .zero
            withAnimation(Ease.pop) { isEaten = false }
        }
    }

    private func putBack() { withAnimation(Ease.settle) { moved = .zero } }
}
