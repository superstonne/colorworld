import SwiftUI

/// 屏幕有多大、界面按多大画。只有纯计算。
/// iPad 按 1194×834 的设计图等比缩放；手机屏幕矮，照着缩按钮会小到孩子点不准，所以用自己的比例，再换几处摆法。
struct Screen: Equatable {
    var isPhone = false
    /// 按钮、气泡、托盘的比例。
    var unit: CGFloat = 1
    /// 「我的宇宙」里小岛的比例：手机上十座岛要摆得下，比按钮缩得多。
    var map: CGFloat = 1
    /// 涂色画板的比例：手机上两列颜色从上排到下，正好一屏。
    var board: CGFloat = 1
    /// 左右两边再让开多少，躲开灵动岛和圆角。iPad 是 0。
    var side: CGFloat = 0

    init() {}

    /// size 是整块屏幕（含安全区以外）；inset 是左右安全区里大的那个。
    init(size: CGSize, inset: CGFloat, isPhone: Bool) {
        let whole = min(size.width / 1194, size.height / 834)
        self.isPhone = isPhone
        guard isPhone else {
            unit = whole
            map = whole
            board = whole
            return
        }
        unit = min(size.width / 930, size.height / 500)
        map = whole * 1.1
        board = size.height / 680
        side = max(0, inset + 8 - Style.margin * unit)
    }
}

private struct ScreenKey: EnvironmentKey { static let defaultValue = Screen() }

extension EnvironmentValues {
    var screen: Screen {
        get { self[ScreenKey.self] }
        set { self[ScreenKey.self] = newValue }
    }
}

/// 界面离屏幕边的距离。
private struct EdgeMargin: ViewModifier {
    @Environment(\.unit) private var u
    @Environment(\.screen) private var screen
    let edges: Edge.Set

    func body(content: Content) -> some View {
        content
            .padding(edges, Style.margin * u)
            .padding(edges.intersection(.horizontal), screen.side)
    }
}

extension View {
    /// 贴着屏幕边的界面都用它：边距按设计图，手机上再躲开灵动岛。
    func edgeMargin(_ edges: Edge.Set = .all) -> some View { modifier(EdgeMargin(edges: edges)) }
}
