import SwiftUI

/// 头几次来，一只小手在空地上示范：按下、拖过去，就是一排。她碰一下就停；自己拖出过一排，以后不再示范。
@MainActor
final class IslandHint: ObservableObject {
    /// 小手的指尖在画面的哪里；nil 是没在示范。
    @Published private(set) var at: CGPoint?
    private var isStopped = false
    private static let key = "islandRowHint", most = 3

    /// 她自己会了。
    func learned() { UserDefaults.standard.set(Self.most, forKey: Self.key) }

    func stop() {
        isStopped = true
        if at != nil { at = nil }
    }

    func show(_ play: IslandPlay) async {
        let seen = UserDefaults.standard.integer(forKey: Self.key)
        guard seen < Self.most, !isStopped else { return }
        await wait(1.2)
        guard !isStopped, play.tool == .build, play.kind.makesRows, let path = find(play) else { return }
        UserDefaults.standard.set(seen + 1, forKey: Self.key)
        for _ in 0..<2 {
            for k in 0...30 {
                guard !isStopped else { return }
                // 先按住一会儿，再拖
                let t = Float(max(k - 6, 0)) / 24, p = path.from + (path.to - path.from) * t
                at = CGPoint(x: CGFloat(p.x), y: CGFloat(p.y))
                play.rehearse(from: path.hit, to: p)
                await wait(0.05)
            }
            await wait(0.6)
            guard !isStopped else { return }
            at = nil
            play.scene.preview([:])
            await wait(0.5)
        }
    }

    private func wait(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    /// 画面中间找一段拖得出三块以上的空地。
    private func find(_ play: IslandPlay) -> (hit: IslandHit, from: SIMD2<Float>, to: SIMD2<Float>)? {
        let scene = play.scene, wide = Float(scene.viewSize.width), high = Float(scene.viewSize.height)
        guard wide > 0, high > 0 else { return nil }
        for y in [Float(0.55), 0.45, 0.35] {
            for x in [Float(0.35), 0.5, 0.2, 0.6] {
                let from = SIMD2<Float>(x * wide, y * high), to = from + SIMD2<Float>(scene.cellPoints * 3.4, 0)
                guard let hit = scene.hit(at: from), hit.cell == nil, let end = scene.column(at: to, level: 0),
                      scene.grid.row(from: hit.beside, toX: end.x, z: end.z).count >= 3 else { continue }
                return (hit, from, to)
            }
        }
        return nil
    }
}

struct IslandHintHand: View {
    @Environment(\.unit) private var u
    @ObservedObject var hint: IslandHint

    var body: some View {
        let size = max(84 * u, 64)
        ZStack {
            if let at = hint.at {
                Image(systemName: "hand.point.up.left.fill")
                    .font(.system(size: size, weight: .bold))
                    .foregroundStyle(Color.white)
                    .shadow(color: .black.opacity(0.45), radius: 6 * u, y: 3 * u)
                    // 指尖在图的左上角
                    .position(x: at.x + size * 0.42, y: at.y + size * 0.5)
                    .transition(.opacity)
            }
        }
        .animation(Ease.fade, value: hint.at == nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
