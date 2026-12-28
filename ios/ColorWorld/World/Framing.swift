import Foundation
import simd

/// 说话的那只、她要看的、要点的，都得在画面里、够大、没被挡。小故事每一幕都按这个找镜头，测试也按这个查。
/// 只有计算，不碰模型。
struct Framing {
    /// 要看清的一样：一只小动物、一个元素、台上的一样东西。
    struct Thing {
        let id: String
        var center: SIMD3<Float>
        var wide: Float
        var tall: Float
        /// 最长的一边至少占画面高度的几成。
        var least: Float
        /// 离它不到这么远的布景是它自己，或者贴着它，不算挡。
        var slack: Float = 0.3
        /// 在谁手上：两个不算互相挡着。
        var owner: String?
        /// 收进画面就行，挡住一点没关系。
        var isLoose = false

        /// 在岛外面的，凑不近，画大一点补上（见 growth）。
        var isFar: Bool { max(abs(center.x), abs(center.z)) > CameraRules.reach }
        /// 给旁边那条道用的：正中和上下。
        var spots: [SIMD3<Float>] { [center, center - SIMD3<Float>(0, tall * 0.2, 0), center + SIMD3<Float>(0, tall * 0.35, 0)] }
    }

    /// 说话的、要点的、陪着的主角，至少占画面高度的几成。
    static let speaker: Float = 0.18, goal: Float = 0.07, hero: Float = 0.06
    /// 为了把主角也收进来，最远退到几米。
    static let afar: Float = 14
    /// 远处的东西最多画大几倍；画到占几成。
    static let most: Float = 3, wanted: Float = 0.09

    let rules: CameraRules
    let around: Surroundings
    /// 会挡住镜头的：台上的、天上水里的小动物，台上的东西。
    let bodies: [Thing]
    /// 正面朝哪边：门、脸都是朝这边摆的。写了就只在它左右找，不绕到背后去；没写就从现在的方向找。
    var front: Float?
    /// 离正面多少弧度以内都算正面（差不多 50 度）。
    static let side: Float = 0.9

    private var spread: Float { tan(rules.halfView) }
    private var aspect: Float { rules.width / max(rules.height, 1) }

    /// 从 pose 看，哪里不好；都好是空的。isQuick：在不在画面里、够不够大不行，就不往下查挡没挡住。
    func faults(of things: [Thing], from pose: CameraPose, isQuick: Bool = false) -> [String] {
        let eye = pose.eye, right = SIMD3<Float>(cos(pose.yaw), 0, -sin(pose.yaw))
        var all: [String] = []
        if around.room(eye) < 0 || bodies.contains(where: { simd_distance(eye, $0.center) < max($0.wide, $0.tall) / 2 + 0.15 }) { all.append("镜头贴着东西") }
        for thing in things {
            if !isInside(thing, eye, right, pose) { all.append("\(thing.id) 出画") }
            let part: Float = share(of: thing, from: pose) * (thing.isFar ? Self.most : 1)
            if part < thing.least { all.append("\(thing.id) 只占 \(part)") }
        }
        if isQuick, !all.isEmpty { return all }
        for thing in things where !thing.isLoose {
            let up = SIMD3<Float>(0, thing.tall, 0), side = right * thing.wide * 0.35
            let points: [SIMD3<Float>] = [thing.center, thing.center + side, thing.center - side, thing.center + up * 0.35, thing.center - up * 0.2]
            // 五处里最多挡住一处
            if points.filter({ isSeen($0, of: thing, from: eye) }).count < 4 { all.append("\(thing.id) 被挡") }
        }
        return all
    }

    /// 最长的一边占画面高度的几成。
    func share(of thing: Thing, from pose: CameraPose) -> Float {
        max(thing.wide, thing.tall) / (2 * spread * max(depth(of: thing.center, from: pose), 0.1))
    }

    /// 远处的东西要画大几倍才看得清。
    func growth(of thing: Thing, from pose: CameraPose) -> Float {
        thing.isFar ? min(max(Self.wanted / max(share(of: thing, from: pose), 0.001), 1), Self.most) : 1
    }

    /// 偏出正面多少，没偏是 0。
    func aside(_ yaw: Float) -> Float { front.map { max(0, abs(Geo.difference($0, yaw)) - Self.side) } ?? 0 }

    /// 从 now 开始找：现在就好的不动；要动就尽量少转。现在在背后的，不算好。
    /// hero：故事的主角，收得进来就一起收，太远了就不管它。
    func pose(for things: [Thing], with hero: Thing? = nil, from now: CameraPose) -> CameraPose {
        let all = things + [hero].compactMap { $0 }
        let isFront = aside(now.yaw) == 0
        if isFront, faults(of: all, from: now).isEmpty { return now }
        let wide = best(for: all, from: now)
        if hero == nil || wide.faults == 0 && wide.pose.distance <= Self.afar && aside(wide.pose.yaw) == 0 { return wide.pose }
        if isFront, faults(of: things, from: now).isEmpty { return now }
        let near = best(for: things, from: now)
        return (near.faults, aside(near.pose.yaw)) <= (wide.faults, aside(wide.pose.yaw)) ? near.pose : wide.pose
    }

    private func best(for things: [Thing], from now: CameraPose) -> (pose: CameraPose, faults: Int) {
        guard let first = things.first else { return (pose: now, faults: 0) }
        var low = first.center, high = first.center
        for thing in things {
            let half = SIMD3<Float>(thing.wide / 2, thing.tall / 2, thing.wide / 2)
            low = simd_min(low, thing.center - half)
            high = simd_max(high, thing.center + half)
        }
        let middle = (low + high) / 2, span = simd_distance(low, high)
        let targets: [SIMD3<Float>] = [middle, middle * 0.65 + first.center * 0.35]
        let ways: [Float] = [1, 0.8, 1.3, 1.7, 0.62, 2.2], pitches: [Float] = [-0.3, -0.45, -0.62, -0.85, -1.1, -0.18]
        // 已经偏到背后去了，就从正面重新找
        let start: Float = aside(now.yaw) == 0 ? now.yaw : front ?? now.yaw
        var choices: [(pose: CameraPose, cost: Float)] = []
        for way in ways {
            let far = min(1.5 + span * way, 20)
            for (k, target) in targets.enumerated() {
                for pitch in pitches {
                    for turn in 0..<24 {
                        let yaw: Float = start + Float(turn) * .pi / 12
                        let pose = rules.tamed(CameraPose(target: target, distance: far, pitch: pitch, yaw: yaw), on: around.field)
                        let turned: Float = abs(Geo.difference(start, pose.yaw)) + aside(pose.yaw) * 4, tipped: Float = abs(pitch + 0.38) * 1.2, moved: Float = abs(log(way)) * 0.8
                        choices.append((pose: pose, cost: turned + tipped + moved + Float(k) * 0.1))
                    }
                }
            }
        }
        choices.sort { $0.cost < $1.cost }
        var best = choices[0].pose, least = Int.max
        for one in choices {
            let count = faults(of: things, from: one.pose, isQuick: true).count
            if count < least {
                least = count
                best = one.pose
            }
            if count == 0 { break }
        }
        return (pose: best, faults: least)
    }

    // MARK: 一处一处查

    private func depth(of spot: SIMD3<Float>, from pose: CameraPose) -> Float {
        let eye = pose.eye
        return simd_dot(spot - eye, simd_normalize(pose.target - eye))
    }

    private func isInside(_ thing: Thing, _ eye: SIMD3<Float>, _ right: SIMD3<Float>, _ pose: CameraPose) -> Bool {
        let ahead = simd_normalize(pose.target - eye), up = simd_cross(right, ahead)
        let side = right * thing.wide * 0.45, half = SIMD3<Float>(0, thing.tall / 2, 0)
        let edges: [SIMD3<Float>] = [thing.center + side, thing.center - side, thing.center + half, thing.center - half]
        return edges.allSatisfy { edge in
            let way = edge - eye, far = simd_dot(way, ahead)
            guard far > 0.1 else { return false }
            let x = simd_dot(way, right) / far / spread / aspect, y = simd_dot(way, up) / far / spread
            return abs(x) <= 0.9 && y >= -0.85 && y <= 0.8
        }
    }

    private func isSeen(_ spot: SIMD3<Float>, of thing: Thing, from eye: SIMD3<Float>) -> Bool {
        let isCovered = bodies.contains { body in
            body.id != thing.id && body.id != thing.owner && body.owner != thing.id && Self.crosses(body, from: eye, to: spot)
        }
        return !isCovered && around.sees(from: eye, spot, slack: thing.slack)
    }

    /// 从 eye 看 spot，穿不穿过这个身体（椭球，比外框瘦一点）。
    static func crosses(_ body: Thing, from eye: SIMD3<Float>, to spot: SIMD3<Float>) -> Bool {
        let half = SIMD3<Float>(max(body.wide * 0.42, 0.01), max(body.tall / 2, 0.01), max(body.wide * 0.42, 0.01))
        let a = (eye - body.center) / half, way = (spot - body.center) / half - a
        let k = min(max(-simd_dot(a, way) / max(simd_length_squared(way), 1e-6), 0), 1)
        return simd_length(a + way * k) < 1
    }
}
