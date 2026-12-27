import SwiftUI

/// 右下的小叶子：走进草里看。没有文字，只有图标；已经离开全景时收起来，那时左下有「回家」。
struct WalkButton: View {
    @Environment(\.unit) private var u
    let world: World3D

    var body: some View {
        let isShown = world.lushWatch.canWalk && !world.away
        ZStack {
            if isShown {
                PressButton(name: "走进草里看", action: { world.walkIn() }) {
                    let size = max(84 * u, 76)
                    Image(systemName: "leaf.fill")
                        .font(.system(size: size * 0.44, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color.hex("#8fd14f"), Color.hex("#34c759")], startPoint: .top, endPoint: .bottom))
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().stroke(Color.hex("#8fd14f"), lineWidth: 4 * u))
                        .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                        .contentShape(Circle())
                }
                .demoFrame("walk")
                .transition(.pop)
            }
        }
        .animation(Ease.pop, value: isShown)
    }
}

/// 家长设置里的开关：精致的模型，还是原来的。孩子的画两边都一样。
struct FineToggle: View {
    @AppStorage(FineModels.key) private var isOn = FineModels.fits()

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("精致的模型")
                Text("关掉就用原来的模型，画好的颜色都在；下次进世界时换")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 家长设置里的开关：动物长毛，还是原来光滑的样子。孩子的画两边都一样。
struct FurToggle: View {
    @AppStorage(FurryAnimals.key) private var isOn = FineModels.fits()

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("毛茸茸的动物")
                Text("关掉就变回原来光滑的样子，画好的颜色都在；下次进世界时换")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// 家长设置里的开关，下面一行小字是这台 iPad 跑得怎么样。
struct LushToggle: View {
    @AppStorage(LushSwitch.key) private var isOn = true
    let world: World3D?

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("实景画面")
                Text(LushGate.shared.report ?? "涂好的地方会长出草、小花和树叶，每个世界都一样；卡的时候可以关掉")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: isOn) { world?.refreshLush() }
    }
}
