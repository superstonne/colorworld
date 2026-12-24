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
                .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.6), value: isShown)
    }
}

/// 家长设置里的开关，下面一行小字是这台 iPad 跑得怎么样。
struct LushToggle: View {
    @AppStorage(LushSwitch.key) private var isOn = true
    let world: World3D?

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text("森林新画面")
                Text(LushGate.shared.report ?? "草、小花、树叶、水和云；卡的时候可以关掉")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: isOn) { world?.refreshLush() }
    }
}
