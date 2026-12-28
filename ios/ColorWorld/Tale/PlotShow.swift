import RealityKit
import SwiftUI

/// 有几幕的小故事怎么演（Plot.swift）。TalePlay 管开始、点到什么、收场。
extension TalePlay {
    /// 能来的有谁。少了要紧的，返回 nil。
    func ready(for plot: Plot, in world: World3D) -> Set<String>? {
        let here = Set(plot.cast.keys.filter { id -> Bool in
            guard let actor = world.actors[id], model.awakeIDs.contains(id) else { return false }
            return world.canCome(id, flying: actor.medium != .land)
        })
        guard plot.needs.allSatisfy({ here.contains($0) || plot.cast[$0] == nil && model.awakeIDs.contains($0) }) else { return nil }
        // 每一幕要点的，至少有一个在
        for shot in plot.playable(by: here) {
            if let tap = shot.tap, targets(tap, in: world, here).isEmpty { return nil }
        }
        return here
    }

    /// 要点的里面，会动的得来了才算。
    private func targets(_ tap: [String], in world: World3D, _ here: Set<String>) -> Set<String> {
        Set(tap.filter { $0 == Plot.prop || here.contains($0) || world.actors[$0] == nil && world.entities[$0] != nil })
    }

    func perform(_ plot: Plot, _ who: String, _ here: Set<String>, _ now: Int, in world: World3D) async {
        var cues: [(role: Role, cue: TalkCue)] = []
        for id in here.sorted() {
            guard let spot = plot.cast[id], let role = show.call(id, in: world, flying: true, to: spot.count == 2 ? spot : nil) else { continue }
            let cue = TalkCue()
            // 飞着的先飞下来停好
            if role.actor.medium == .air, !role.actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
            settle(role, to: spot, cue)
            cues.append((role: role, cue: cue))
        }
        let floor = show.roles.first { $0.actor.medium == .land }?.actor.home.y ?? 0
        show.look(at: here.compactMap { id -> SIMD3<Float>? in
            guard let spot = plot.cast[id], let actor = world.actors[id] else { return nil }
            return spot.count == 2 ? SIMD3<Float>(spot[0], floor + actor.height, spot[1]) : actor.home
        })
        // 大家走过来的时候先打个招呼，不让她干等
        say(Telling.hello, as: who, symbols: ["hand.wave.fill"])
        for one in cues {
            _ = await show.wait(for: one.cue, one.role, now, most: Double(StageShow.walk) * 1.5 + 6)
            guard show.isGoing(now) else { return }
        }
        guard await show.calm(0.3, now) else { return }
        for shot in plot.playable(by: here) {
            guard await play(shot, here, now, in: world) else { return }
        }
        _ = await show.calm(1.5, now)
    }

    /// 走到 spot 站好，给个信号，等着。
    private func settle(_ role: Role, to spot: [Float], _ cue: TalkCue?) {
        if spot.count == 2, role.actor.medium == .land { role.then(.go(SIMD2(spot[0], spot[1]), within: StageShow.walk)) }
        role.then(.face(nil), .run { _ in cue?.isGiven = true }, .until(always: true) { _ in false })
    }

    private func play(_ shot: Plot.Shot, _ here: Set<String>, _ now: Int, in world: World3D) async -> Bool {
        // 刚才点到的那只
        let picked = chosen, real: (String) -> String = { $0 == Plot.chosen ? picked ?? $0 : $0 }
        if let look = shot.look { show.look(at: look.map { SIMD3<Float>($0[0], $0[1], $0[2]) }) }
        if let thing = shot.thing { bring(thing, real, in: world) }
        for (id, act) in shot.act ?? [:] {
            guard let role = self.role(real(id)) else { continue }
            role.restart()
            role.then(.run { $0.actor.lean(toward: 0, limit: .infinity) })
            steps(act).forEach { role.then($0) }
            role.then(.until(always: true) { _ in false })
        }
        var walks: [(role: Role, cue: TalkCue)] = []
        for (id, spot) in shot.go ?? [:] {
            guard let role = self.role(id) else { continue }
            let cue = TalkCue()
            role.restart()
            role.then(.run { $0.actor.lean(toward: 0, limit: .infinity) })
            settle(role, to: spot, cue)
            walks.append((role: role, cue: cue))
        }
        let speaker = shot.who.map { real($0) }, told = line(shot, in: world)
        if let told { say(told, as: speaker, symbols: shot.tap == nil ? [] : ["hand.point.up.left.fill"]) }
        for one in walks {
            // 它半路走了也接着演
            _ = await show.wait(for: one.cue, one.role, now, most: Double(StageShow.walk) * 1.5 + 6)
            guard show.isGoing(now) else { return false }
        }
        guard let tap = shot.tap else { return await show.calm(0.45, now) }
        let goals = targets(tap, in: world, here)
        guard !goals.isEmpty else { return true }
        world.tale?.isWaiting = goals.contains(Plot.prop)
        defer { world.tale?.isWaiting = false }
        return await waitForTap(among: goals, now) { [weak self] in
            if let told { self?.say(told, as: speaker, symbols: ["hand.point.up.left.fill"]) }
            goals.filter { $0 != Plot.prop }.forEach { world.glitter($0) }
        }
    }

    private func steps(_ act: Plot.Act) -> [Step] {
        switch act {
        case .hop: return [.hop(aloud: true)]
        case .whirl: return [.whirl(2, seconds: 1.4), .hop(aloud: true)]
        case .dance: return [.sway(2.7), .hop(aloud: true)]
        case .gloom: return [.gloom]
        case .eat: return [.eat(4)]
        case .sleep: return [.sleep { _ in false }]
        }
    }

    private func line(_ shot: Plot.Shot, in world: World3D) -> Wish.Line? {
        guard let en = shot.en, let zh = shot.zh, let key = shot.key else { return nil }
        let color = subject.flatMap { Voice.english(model.store.art(world: world.pack.id, element: $0)?.mainColor) }
        let name = color.flatMap { one in PaintColor.all.last { $0.en == one }?.spokenName }.map { $0 + "的" }
        let told = Plot.colored(zh, name)
        return Wish.Line(en: Plot.colored(en, color), zh: told, retold: "{}说：" + told, key: key)
    }

    private func bring(_ thing: Plot.Thing, _ real: (String) -> String, in world: World3D) {
        guard let scene = world.tale else { return }
        if thing.gone == true { return scene.rest() }
        // 没写 of、food 就是台上那样接着飞
        if let id = thing.of {
            let box = world.box(id), long = box.extents.max(), size = thing.size ?? long
            guard let toy = world.copy(of: id, size: size) else { return }
            subject = id
            let scale = size / max(long, 0.01), start = box.center - SIMD3<Float>(0, box.extents.y / 2, 0)
            scene.bring(toy, scale: 1, tall: box.extents.y * scale, from: thing.size == nil ? start : spot(thing, real, in: world) ?? start, hiding: thing.size == nil ? id : nil)
        } else if let food = thing.food {
            let fruit = Feast.Fruit(by: nil, word: food, isMany: nil, colors: thing.colors)
            guard let dish = model.feast.dish(fruit, in: world) else { return }
            let size = thing.size ?? 0.45, start: SIMD3<Float> = thing.from.map { world.box($0).center } ?? spot(thing, real, in: world) ?? .zero
            scene.bring(dish.toy, scale: size / FeastScene.size, tall: size, from: start, hiding: nil)
        }
        guard scene.isOut else { return }
        if let on = thing.on, let actor = world.actors[real(on)] {
            scene.move(to: actor)
        } else if let at = thing.at {
            scene.move(to: SIMD3<Float>(at[0], at[1], at[2]))
        }
    }

    private func spot(_ thing: Plot.Thing, _ real: (String) -> String, in world: World3D) -> SIMD3<Float>? {
        if let at = thing.at { return SIMD3<Float>(at[0], at[1], at[2]) }
        return thing.on.flatMap { world.actors[real($0)] }?.center
    }
}
