import RealityKit
import UIKit

/// 她随便画的东西在世界里的样子：放哪儿、谁站哪儿吃、绕哪一圈、停在哪儿。什么时候做什么在 DrawPlay.swift。
/// 地方都从「能走的地图」里现找，所以每个有小动物走路的世界都能玩，内容包不用写。
@MainActor
final class DrawScene {
    /// 摆东西的地方，和两边坐着吃的。
    struct Table {
        let middle: SIMD2<Float>
        /// 画面的右边朝哪（和 Geo.heading 一样算）。
        let turn: Float
        let eaters: [Eater]
        var right: SIMD2<Float> { SIMD2(cos(turn), -sin(turn)) }
    }

    /// 停着时缩小一点，不挡路。
    static let small: Float = 0.7

    private unowned let world: World3D
    private let root = Entity()
    private var toys: [DrawnToy] = []
    private var time: Float = 0

    init(world: World3D) {
        self.world = world
        root.name = "drawings"
        world.root.addChild(root)
    }

    func leave() {
        root.removeFromParent()
        toys = []
    }

    var parked: [DrawnToy] { toys.filter { $0.isParked && !$0.isLeaving } }
    /// 停着的占着地方，小动物绕着走；正玩着的不算，不然走不到它跟前。
    var presences: [Presence] { parked.map(\.presence) }

    func update(dt: Float) {
        time += dt
        for toy in toys { toy.update(dt: dt, time: time, eye: world.eye) }
        for toy in toys where toy.isGone { toy.holder.removeFromParent() }
        toys.removeAll { $0.isGone }
    }

    func add(_ toy: DrawnToy) {
        toys.append(toy)
        root.addChild(toy.holder)
        toy.dress(in: world.lush)
    }

    /// 点中了哪一样停着的。actor 是同时点到的动物：动物离手指更近就算动物的。
    func touched(at point: CGPoint, over actor: Actor?) -> DrawnToy? {
        parked.first { toy in
            guard let p = world.screenPoint(toy.center, in: world.viewSize),
                  let top = world.screenPoint(toy.center + SIMD3<Float>(0, toy.height / 2, 0), in: world.viewSize) else { return false }
            let far = hypot(p.x - point.x, p.y - point.y)
            guard far < max(hypot(top.x - p.x, top.y - p.y), 40) else { return false }
            guard let actor, let q = world.screenPoint(actor.center, in: world.viewSize) else { return true }
            return far <= hypot(q.x - point.x, q.y - point.y)
        }
    }

    // MARK: 找地方

    private var land: NavGrid? { world.pack.nav?.land }
    private var crowd: [Crowd] { parked.map { Crowd(at: $0.spot, radius: $0.width * 0.45) } }
    /// 画面的右边朝哪；镜头正看着地上哪儿。
    private var turn: Float { atan2(-world.right.z, world.right.x) }
    private var focus: SIMD2<Float> { SIMD2(world.target.x, world.target.z) }
    var eye: SIMD2<Float> { let eye = world.destination.eye; return SIMD2(eye.x, eye.z) }

    private func cells(for actor: Actor) -> [Int] { land?.reachable(from: actor.spot, radius: actor.body) ?? [] }

    /// 在镜头看着的地方附近，找一处两边都站得下的。wide：东西多宽。
    func table(for ids: [String], wide: Float) -> Table? {
        let guests = ids.compactMap { id in world.actors[id].map { (id: id, actor: $0) } }
        guard let land, let first = guests.first else { return nil }
        let near = focus, base = turn, others = crowd
        /// 站的地方离中间多远。
        func gap(_ actor: Actor) -> Float { wide / 2 + actor.reach * 0.85 + 0.03 }
        func side(_ k: Int) -> Float { k == 0 ? -1 : 1 }
        var open: [(cost: Float, middle: SIMD2<Float>, turn: Float)] = []
        for i in cells(for: first.actor) where i % land.width % 2 == 0 && i / land.width % 2 == 0 {
            let p = land.center(i)
            guard land.clearance(p) >= 0.25, !others.contains(where: { Geo.distance($0.at, p) < $0.radius + 0.7 }) else { continue }
            for slant in [0, 0.35, -0.35, 0.7, -0.7] as [Float] {
                let axis = SIMD2<Float>(cos(base + slant), -sin(base + slant))
                let fits = guests.enumerated().allSatisfy { k, one in
                    let q = p + axis * (side(k) * gap(one.actor))
                    return land.clearance(q) >= max(one.actor.body, 0.15) && !others.contains { Geo.distance($0.at, q) < $0.radius + one.actor.reach }
                }
                if fits { open.append((Geo.distance(p, near) + abs(slant) * 1.4, p, base + slant)) }
            }
        }
        for one in open.sorted(by: { $0.cost < $1.cost }).prefix(150) {
            let axis = SIMD2<Float>(cos(one.turn), -sin(one.turn))
            // 站的地方换成它真走得到的那一格
            let feet = guests.enumerated().map { k, guest in guest.actor.footing(near: one.middle + axis * (side(k) * gap(guest.actor)), within: 0.12) }
            guard !feet.contains(where: { $0 == nil }) else { continue }
            let eaters = guests.enumerated().compactMap { k, guest in
                feet[k].map { Eater(id: guest.id, actor: guest.actor, spot: $0, side: side(k), from: one.middle) }
            }
            return Table(middle: one.middle, turn: one.turn, eaters: eaters)
        }
        return nil
    }

    /// 地上这一点。陆地上走的都站在一样高的地方。
    func floor(_ p: SIMD2<Float>) -> SIMD3<Float> {
        let low = world.actors.values.filter { $0.medium == .land && (land?.clearance(SIMD2($0.home.x, $0.home.z)) ?? 0) > 0 }.map(\.home.y).min()
        return SIMD3(p.x, low ?? 0, p.y)
    }

    /// 镜头正看着的地方附近，宽敞的一处。
    var center: SIMD2<Float>? {
        land.flatMap { grid in grid.nearestOpen(focus, radius: 0.4).map { grid.center($0) } }
    }

    /// 站在 p 时，正面朝着镜头是朝哪。
    func facing(from p: SIMD2<Float>) -> Float {
        let away = eye - p
        return atan2(away.x, away.y)
    }

    /// 看着它时收进画面的几处。前面多留一块地：下面那排按钮不盖住她的画。
    func view(of p: SIMD2<Float>) -> [SIMD3<Float>] {
        let away = eye - p, front = p + away / max(simd_length(away), 0.01) * 1.2
        return [floor(p), floor(p) + SIMD3<Float>(0, 1, 0), floor(front)]
    }

    /// 这一只的嘴在哪。
    func mouth(of eater: Eater, at table: Table) -> SIMD3<Float> {
        floor(table.middle + table.right * (eater.side * eater.reach)) + SIMD3<Float>(0, eater.mouth, 0)
    }

    /// 坐着绕哪一圈。
    func lap(for id: String) -> Lap? {
        guard let land, let actor = world.actors[id] else { return nil }
        return Lap.find(in: land, cells: cells(for: actor), near: focus, turn: turn, avoiding: crowd)
    }

    /// 看的站到圈外面去：不在镜头和圈之间，也不在路上。
    func stand(for id: String, watching lap: Lap, taken: [SIMD2<Float>]) -> SIMD2<Float>? {
        guard let actor = world.actors[id] else { return nil }
        let way = eye - lap.center, ahead = way / max(simd_length(way), 0.01)
        var best: (cost: Float, at: SIMD2<Float>)?
        for k in 0..<16 {
            let a = Float(k) / 16 * 2 * .pi, out = SIMD2<Float>(cos(a), sin(a))
            guard simd_dot(out, ahead) < 0.35 else { continue }
            for far in [1.6, 2.2, 2.8] as [Float] {
                guard let foot = actor.footing(near: lap.center + out * far, within: 0.3) else { continue }
                let road = lap.points.map { Geo.distance($0, foot) }.min() ?? 0
                guard road > actor.reach + 0.4, !taken.contains(where: { Geo.distance($0, foot) < actor.reach + 0.6 }) else { continue }
                let cost = Geo.distance(foot, actor.spot) + road
                if cost < best?.cost ?? .infinity { best = (cost, foot) }
            }
        }
        return best?.at
    }

    /// 能不能画：这个世界里有没有醒着的、在陆地上走的。
    static func canDraw(in world: World3D, awake: Set<String>) -> Bool {
        guard let land = world.pack.nav?.land else { return false }
        return world.actors.contains { awake.contains($0.key) && $0.value.medium == .land && land.clearance(SIMD2($0.value.home.x, $0.value.home.z)) > 0 }
    }

    /// 谁站在这些地方旁边会挡着。
    func inTheWay(of places: [SIMD2<Float>], among ids: [String]) -> [String] {
        ids.filter { id in
            guard let actor = world.actors[id] else { return false }
            return places.contains { Geo.distance($0, actor.spot) < actor.reach + 0.6 }
        }
    }

    /// 玩完停在哪：宽敞、不堵路、不挤着别的，离中间不远。
    func lot(for toy: DrawnToy) -> SIMD2<Float>? {
        guard let land else { return nil }
        let half = toy.form.wide * Self.small / 2, near = toy.spot
        var busy = parked.filter { $0 !== toy }.map(\.spot)
        if let door = world.doorPosition { busy.append(SIMD2(door.x, door.z)) }
        let homes = world.actors.values.filter { $0.medium == .land }.map { SIMD2<Float>($0.home.x, $0.home.z) }
        var best: (cost: Float, at: SIMD2<Float>)?
        for i in land.clear.indices where i % land.width % 2 == 0 && i / land.width % 2 == 0 {
            guard land.clear[i] + 0.0005 >= 0.4 else { continue }
            let p = land.center(i), far = Geo.distance(p, near)
            guard far > 1.2, far < 5 else { continue }
            guard !busy.contains(where: { Geo.distance($0, p) < half + 0.9 }), !homes.contains(where: { Geo.distance($0, p) < half + 0.35 }) else { continue }
            let cost = far + Geo.distance(p, .zero) * 0.3
            if cost < best?.cost ?? .infinity { best = (cost, p) }
        }
        return best?.at
    }

    /// 停过的老地方还空着吗。
    func isFree(_ p: SIMD2<Float>) -> Bool {
        (land?.clearance(p) ?? 0) > 0.2 && !parked.contains { Geo.distance($0.spot, p) < 0.9 }
    }

    // MARK: 演

    func sparkle(_ toy: DrawnToy, size: Float) { world.sparkle(at: toy.center, size: size, colors: toy.colors) }
    func sparkle(at p: SIMD3<Float>, size: Float, _ toy: DrawnToy) { world.sparkle(at: p, size: size, colors: toy.colors) }

    /// 高低：嘴对着它的上半截；很矮的小动物就让它站在地上。
    func height(of toy: DrawnToy, for eaters: [Eater]) -> Float {
        let mouth = eaters.map(\.mouth).reduce(0, +) / Float(max(eaters.count, 1))
        return max(0, mouth - toy.form.puff.height * 0.6)
    }

    /// 把它递到这一只的嘴边。
    func offer(_ toy: DrawnToy, to eater: Eater, at table: Table, lift: Float) {
        guard let edge = toy.shape.edge(eater.side, near: eater.mouth - lift) else { return }
        let along = eater.side * (eater.reach - 0.03) - edge.x, near = SIMD2<Float>(sin(table.turn), cos(table.turn))
        // 它往后仰着：往前、往上挪一点，咬的地方还在嘴边
        let p = table.middle + table.right * along + near * (edge.y * sin(toy.back))
        toy.glide(to: floor(p) + SIMD3<Float>(0, lift + edge.y * (1 - cos(toy.back)), 0))
    }

    /// 停到一边去；没地方停就收走。返回停在哪。
    func park(_ toy: DrawnToy) -> SIMD2<Float>? {
        guard let there = lot(for: toy) else {
            toy.leave()
            return nil
        }
        toy.still()
        toy.grow(to: Self.small)
        toy.hop(to: floor(there), yaw: facing(from: there))
        toy.isParked = true
        return there
    }
}
