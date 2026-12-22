import UIKit

/// 画画时记下的一步。回放时照着重新画一遍，所以不用存视频。
struct DrawStep: Codable, Equatable {
    let tool: String
    let color: String
    var size: CGFloat = 26
    var stay = true
    var magic: String?
    var seed: UInt32?
    /// 走过的点，每三个数一组：x、y 乘 4，粗细乘 100。
    var path: [Int] = []

    static func pack(_ p: CGPoint, _ width: CGFloat) -> [Int] {
        func whole(_ value: CGFloat) -> Int { Int(min(max(value, -10_000), 10_000).rounded()) }
        return [whole(p.x * 4), whole(p.y * 4), whole(width * 100)]
    }

    var points: [(at: CGPoint, width: CGFloat)] {
        var list: [(at: CGPoint, width: CGFloat)] = []
        for i in stride(from: 0, to: path.count - 2, by: 3) {
            let x = CGFloat(path[i]) / 4, y = CGFloat(path[i + 1]) / 4
            let width = CGFloat(path[i + 2]) / 100
            list.append((at: CGPoint(x: x, y: y), width: width))
        }
        return list
    }
}

/// 把画画的过程快放一遍。画得再久也在十几秒里放完。
@MainActor
final class Replay {
    private enum Beat {
        case fill(DrawStep), begin(DrawStep), move(CGPoint, CGFloat), end

        /// 正常速度下要多少秒。
        var cost: Double {
            switch self {
            case .fill: return 0.45
            case .begin: return 0.06
            case .move: return 0.012
            case .end: return 0.12
            }
        }
    }

    static let longest = 14.0
    let engine: PaperEngine
    var onEnd: (() -> Void)?
    private var beats: ArraySlice<Beat>
    private let speed: Double
    private var budget = 0.0
    private var task: Task<Void, Never>?

    /// 没有记录的旧作品返回 nil。
    init?(_ source: PaperEngine) {
        let steps = source.log
        guard !steps.isEmpty else { return nil }
        engine = PaperEngine(artID: "replay", sheet: source.sheet)
        engine.isReplaying = true
        let all = steps.flatMap { Self.split($0) }
        beats = all[...]
        speed = max(1, all.reduce(0.0) { $0 + $1.cost } / Self.longest)
    }

    nonisolated private static func split(_ step: DrawStep) -> [Beat] {
        if step.tool == Tool.fill.rawValue { return [.fill(step)] }
        var beats = [Beat.begin(step)]
        for point in step.points.dropFirst() { beats.append(.move(point.at, point.width)) }
        beats.append(.end)
        return beats
    }

    func start() {
        task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            var last = Date()
            while !Task.isCancelled {
                let now = Date()
                guard let self, self.advance(min(0.1, now.timeIntervalSince(last))) else { break }
                last = now
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000) // 画完停一下，看清楚
            guard !Task.isCancelled else { return }
            self?.onEnd?()
        }
    }

    func stop() {
        task?.cancel()
        onEnd = nil
    }

    /// 往前放一小段，返回后面还有没有。
    @discardableResult
    func advance(_ seconds: Double) -> Bool {
        budget += seconds * speed
        var moved = false
        while let beat = beats.first, budget >= beat.cost {
            budget -= beat.cost
            beats.removeFirst()
            switch beat {
            case .fill(let step):
                guard let p = step.points.first else { continue }
                engine.color = step.color
                engine.fill(at: p.at)
            case .begin(let step):
                guard let p = step.points.first, let tool = Tool(rawValue: step.tool) else { continue }
                engine.tool = tool
                engine.color = step.color
                engine.size = step.size
                engine.stayInside = step.stay
                engine.magic = step.magic.flatMap(MagicKind.init(rawValue:)) ?? .rainbow
                engine.begin(at: p.at, width: p.width, seed: step.seed ?? 0)
            case .move(let p, let width):
                engine.move(to: p, width: width)
                moved = true
            case .end:
                engine.end()
            }
        }
        if moved { engine.flush() }
        return !beats.isEmpty
    }
}
