import RealityKit
import UIKit

/// 小动物接下来想干什么：进屋睡觉、爬到最高的地方看看、随便走走。只有规则，可以单独测试。
struct IslandPlan: Equatable {
    enum Aim { case sleep, look, stroll }
    let aim: Aim
    let goal: IslandCell

    /// dice 是 0–1 的两个随机数：想干什么、去哪一格。
    static func make(in grid: IslandGrid, from here: IslandCell, taken: Set<IslandCell>, dice: (Float, Float)) -> IslandPlan? {
        let open = grid.reach(from: here).keys.filter { $0 != here && !taken.contains($0) && grid[$0] == nil }
            .sorted { ($0.y, $0.z, $0.x) < ($1.y, $1.z, $1.x) }
        guard !open.isEmpty else { return nil }
        func pick(_ list: [IslandCell]) -> IslandCell { list[min(Int(dice.1 * Float(list.count)), list.count - 1)] }
        let homes = grid.rooms().reduce(into: Set<IslandCell>()) { $0.formUnion($1.inside) }
        let beds = open.filter(homes.contains)
        if dice.0 < 0.45, !beds.isEmpty { return IslandPlan(aim: .sleep, goal: pick(beds)) }
        if dice.0 < 0.7, let top = open.last?.y, top > here.y { return IslandPlan(aim: .look, goal: pick(open.filter { $0.y == top })) }
        return IslandPlan(aim: .stroll, goal: pick(open))
    }

    /// 两格之间走到 t（0–1）时在哪：先走到交界，再走到下一格中间；楼梯上是斜的。
    static func spot(from a: IslandCell, to b: IslandCell, _ t: Float, in grid: IslandGrid) -> SIMD3<Float> {
        func middle(_ c: IslandCell) -> SIMD3<Float> { grid.floor(c) + SIMD3(0, grid[c]?.kind == .stairs ? 0.5 : 0, 0) }
        let from = middle(a), to = middle(b)
        var edge = (from + to) / 2
        // 交界处的高低：从楼梯的高头走出去就高一层，别的都和脚下一样平
        if let stairs = grid[a], stairs.kind == .stairs {
            let top = a.next(stairs.turn)
            edge.y = Float(top.x == b.x && top.z == b.z ? a.y + 1 : a.y)
        } else { edge.y = from.y }
        var p = t < 0.5 ? from + (edge - from) * (t * 2) : edge + (to - edge) * (t * 2 - 1)
        // 台阶是一级一级的，脚抬高一点才不会陷进去
        let on = t < 0.5 ? a : b
        if grid[on]?.kind == .stairs { p.y += 0.17 * min(abs(t - 0.5) * 5, 1) }
        return p
    }
}

/// 住在小岛上的一只小动物：骨骼动作用它自己的，颜色是她涂的那张画。
@MainActor
final class IslandWalker {
    let id: String
    let word: String
    let name: String
    let holder = Entity()
    /// 有多高（米），头上的泡泡用。
    let height: Float
    private let model: Entity
    private var clips: [String: AnimationResource] = [:]
    private var playing: String?
    private let speed: Float
    private let rate: Float

    private(set) var cell: IslandCell
    private(set) var next: IslandCell?
    private var path: [IslandCell] = []
    private var along: Float = 0
    private var yaw: Float = .random(in: 0...(2 * .pi))
    private var pitch: Float = 0
    private var aim = IslandPlan.Aim.stroll
    /// 停着还要多久；在做什么。
    private var rest: Float = .random(in: 1...4)
    private var blocked: Float = 0
    /// 交代它去做的事：半路上被叫住、被挡住，都记着，回头接着去。
    private var errand: IslandPlan?
    private var tries = 0
    private var leap: (from: SIMD3<Float>, to: SIMD3<Float>, high: Float, time: Float)?
    /// 正朝着孩子站着（说话、被点到）。
    private var facing: Float = 0
    private(set) var isAsleep = false

    /// 占着哪几格，别的动物不走进来。
    var claims: [IslandCell] { [cell] + (next.map { [$0] } ?? []) }

    init?(element: WorldPack.Element, model: Entity, id: String, at cell: IslandCell, in grid: IslandGrid) {
        guard let word = element.spoken else { return nil }
        self.id = id
        self.word = word
        name = element.chinese
        self.model = model
        self.cell = cell
        holder.addChild(model)
        let box = Self.bounds(of: model, in: holder)
        guard !box.isEmpty else { return nil }
        // 转身时不碰到旁边的墙，门洞里过得去
        let x = max(abs(box.min.x), abs(box.max.x)), z = max(abs(box.min.z), abs(box.max.z))
        let round = (x * x + z * z).squareRoot(), tall = max(box.max.y, 0.05)
        let scale = min(0.46 / max(round, 0.05), 0.82 / tall, 0.32 / max(z, 0.02), 1.6)
        holder.scale = SIMD3(repeating: scale)
        height = tall * scale
        let natural = max((element.speed ?? 0.3) * scale, 0.05)
        speed = min(max(natural * 2, 0.32), 0.6)
        rate = min(max(speed / natural, 0.7), 2.6)
        holder.position = grid.floor(cell)
        guard let timeline = model.availableAnimations.first ?? model.findAnimated()?.availableAnimations.first else { return nil }
        for (name, range) in element.anims ?? [:] where range.count == 2 {
            let view = AnimationView(source: timeline.definition, repeatMode: name == "happy" ? .none : .repeat,
                                     trimStart: Double(range[0] - 1) / 24, trimEnd: Double(range[1]) / 24)
            clips[name] = try? AnimationResource.generate(with: view)
        }
        play("idle")
    }

    private static func bounds(of model: Entity, in holder: Entity) -> BoundingBox {
        var box = BoundingBox.empty
        func visit(_ e: Entity) {
            if e.components.has(ModelComponent.self), !Toon.isShadow(e) { box = box.union(e.visualBounds(recursive: false, relativeTo: holder)) }
            for child in e.children { visit(child) }
        }
        visit(model)
        return box
    }

    /// 换上她涂的画。
    func wear(_ texture: TextureResource) {
        func visit(_ e: Entity) {
            if var component = e.components[ModelComponent.self], !Toon.isShadow(e) {
                component.materials = component.materials.map { Toon.retexture($0, texture: texture) }
                e.components.set(component)
            }
            for child in e.children { visit(child) }
        }
        visit(model)
    }

    private func play(_ name: String, speed: Float = 1) {
        let name = clips[name] == nil ? "idle" : name
        guard playing != name, let clip = clips[name] else { return }
        playing = name
        (model.findAnimated() ?? model).playAnimation(clip, transitionDuration: 0.25, startsPaused: false).speed = speed
    }

    // MARK: 她做了什么

    /// 岛上变了：站的地方没了就跳开，路断了就重新想。
    func rethink(_ grid: IslandGrid, taken: Set<IslandCell>) {
        path = []
        if let to = next, !grid.steps(from: cell).contains(to) {
            next = nil
            along = 0
            jump(to: grid.canStand(cell) && grid[cell] == nil ? cell : grid.refuge(near: cell, besides: taken), in: grid)
        } else if next == nil, !grid.canStand(cell) {
            jump(to: grid.refuge(near: cell, besides: taken), in: grid)
        } else if next == nil, leap == nil {
            // 楼梯转了方向之类的：站到现在该站的高度
            holder.position = IslandPlan.spot(from: cell, to: cell, 0, in: grid)
        }
        // 屋子没了就不睡了
        if isAsleep, !grid.rooms().contains(where: { $0.inside.contains(cell) }) { wake() }
    }

    private func jump(to: IslandCell?, in grid: IslandGrid) {
        guard let to else { return }
        cell = to
        let from = holder.position, end = grid.floor(to)
        leap = (from, end, max(from.y, end.y) + 0.7, 0)
        isAsleep = false
        rest = 1.2
        playing = nil
        play("happy")
    }

    private func wake() {
        isAsleep = false
        rest = 0.6
        play("idle")
    }

    /// 被点到，或者要开口：转过来对着孩子。
    func face(for seconds: Float, with clip: String) {
        isAsleep = false
        facing = seconds
        if next == nil, leap == nil {
            playing = nil
            play(clip)
        }
        rest = max(rest, seconds)
    }

    // MARK: 每一帧

    func update(dt: Float, grid: IslandGrid, taken: Set<IslandCell>, eye: SIMD3<Float>) {
        if var l = leap {
            l.time += dt / 0.45
            let t = min(l.time, 1), flat = l.from + (l.to - l.from) * t
            // 先高高跳起来，再落下去，不从墙里穿过去
            let y = t < 0.5 ? l.from.y + (l.high - l.from.y) * (1 - (1 - t * 2) * (1 - t * 2)) : l.to.y + (l.high - l.to.y) * (1 - (t * 2 - 1) * (t * 2 - 1))
            holder.position = SIMD3(flat.x, y, flat.z)
            leap = t < 1 ? l : nil
            return
        }
        if let to = next {
            let a = grid.floor(cell), b = grid.floor(to), want = atan2(-(b.z - a.z), b.x - a.x)
            yaw = Geo.turn(yaw, toward: want, limit: dt * 7)
            let off = abs(Geo.difference(yaw, want))
            // 先转过去再走，不横着蹭
            if off < 0.25 || along > 0 { along += dt * speed }
            let now = holder.position, there = IslandPlan.spot(from: cell, to: to, min(along, 1), in: grid)
            holder.position = there
            let run = ((there.x - now.x) * (there.x - now.x) + (there.z - now.z) * (there.z - now.z)).squareRoot()
            let lean = run > 1e-5 ? min(max(atan2(there.y - now.y, run), -0.6), 0.6) * 0.7 : pitch
            pitch += (lean - pitch) * min(1, dt * 8)
            if along >= 1 {
                cell = to
                along = 0
                next = nil
                if facing <= 0 { advance(grid, taken) }
                if next == nil { arrive() }
            }
        } else {
            pitch += (0 - pitch) * min(1, dt * 8)
            if grid[cell]?.kind == .stairs || grid[cell]?.kind == .door, facing <= 0 { rest = min(rest, 0.4) }     // 不堵在门口和楼梯上
            if facing > 0 {
                facing -= dt
                let at = holder.position
                yaw = Geo.turn(yaw, toward: atan2(-(eye.z - at.z), eye.x - at.x), limit: dt * 5)
                if facing <= 0 { play("idle") }
            }
            rest -= dt
            if rest <= 0 {
                if isAsleep { wake() } else if !path.isEmpty { advance(grid, taken, waited: dt) } else { think(grid, taken) }
            }
        }
        holder.orientation = simd_quatf(angle: yaw, axis: [0, 1, 0]) * simd_quatf(angle: pitch, axis: [0, 0, 1])
    }

    /// 走下一格；有别的动物就等一等，等久了换个地方去。
    private func advance(_ grid: IslandGrid, _ taken: Set<IslandCell>, waited: Float = 0) {
        guard let to = path.first else { return }
        guard grid.steps(from: cell).contains(to) else {
            path = []
            return
        }
        if taken.contains(to) {
            blocked += waited
            if blocked > 1.6 { path = [] }
            play("idle")
            return
        }
        blocked = 0
        path.removeFirst()
        next = to
        play("move", speed: rate)
    }

    private func arrive() {
        guard path.isEmpty else {
            rest = 0.1
            return play("idle")
        }
        if let errand, errand.goal != cell {
            rest = 0
            return play("idle")
        }
        if let errand { aim = errand.aim }
        errand = nil
        switch aim {
        case .sleep:
            isAsleep = true
            rest = .random(in: 12...20)
            play("sleep")
        case .look:
            rest = .random(in: 3...5)
            play("happy")
        case .stroll:
            rest = .random(in: 1.5...4.5)
            play(["idle", "idle2", "idle3"].randomElement() ?? "idle")
        }
    }

    private func think(_ grid: IslandGrid, _ taken: Set<IslandCell>) {
        rest = 1.5
        if let errand {
            tries += 1
            if tries < 5, errand.goal != cell, grid.path(from: cell, to: errand.goal) != nil { return set(errand, grid, taken) }
            self.errand = nil
        }
        guard let plan = IslandPlan.make(in: grid, from: cell, taken: taken, dice: (.random(in: 0..<1), .random(in: 0..<1))) else { return play("idle") }
        set(plan, grid, taken)
    }

    private func set(_ plan: IslandPlan, _ grid: IslandGrid, _ taken: Set<IslandCell>) {
        guard let way = grid.path(from: cell, to: plan.goal) else { return }
        aim = plan.aim
        path = way
        blocked = 0
        rest = 0
        advance(grid, taken)
    }

    /// 现在就去；正走在两格中间就走完这一步再去。
    func go(_ plan: IslandPlan, grid: IslandGrid) {
        isAsleep = false
        facing = 0
        errand = plan
        tries = 0
        path = []
        rest = 0
        if next == nil, leap == nil { set(plan, grid, []) }
    }
}
