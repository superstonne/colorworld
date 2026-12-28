import RealityKit
import UIKit

/// 宴会桌上的盖子和水果：盖上、抬起一点、掀开、一个变三个、飞到客人面前。什么时候做什么在 FeastPlay.swift。
@MainActor
final class FeastScene {
    private final class Piece {
        let holder = Entity()
        var from = SIMD3<Float>.zero, to = SIMD3<Float>.zero, small: Float = 0.001, big: Float = 1
        var time: Float = 0, long: Float = 0.5, arc: Float = 0
        /// 到了就吃掉。
        var isEaten = false
        var isDone: Bool { time >= long }
    }

    static let size: Float = 0.62
    private unowned let world: World3D
    private let lid = Entity()
    private var hidden: [Entity] = []
    private var pieces: [Piece] = []
    private var plate = SIMD3<Float>.zero
    /// 盖子抬多高（几成），要抬到多高；大于 1 就是拿开了。
    private var lift: Float = 2, goal: Float = 2

    init?(world: World3D) {
        guard let dome = Self.dome() else { return nil }
        self.world = world
        var silver = PhysicallyBasedMaterial(), gold = PhysicallyBasedMaterial()
        silver.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: "#dfe5ef"))
        gold.baseColor = PhysicallyBasedMaterial.BaseColor(tint: UIColor(hex: "#ffcf4a"))
        let body = ModelEntity(mesh: dome, materials: [Toon.convert(silver)]), knob = ModelEntity(mesh: .generateSphere(radius: 0.07), materials: [Toon.convert(gold)])
        body.scale = [0.42, 0.88, 0.4]
        knob.position.y = 0.93
        lid.addChild(body)
        lid.addChild(knob)
        lid.name = "lid"
        lid.isEnabled = false
        world.root.addChild(lid)
    }

    /// 盖住一只盘子。原来摆着的先藏起来，toy 放在盖子底下。
    func cover(_ id: String, over toy: Entity, keeps: Bool = false) {
        uncover()
        guard let entity = world.entities[id] else { return }
        let box = world.box(id)
        plate = box.center - SIMD3<Float>(0, box.extents.y / 2, 0)
        if keeps {
            plate.y += box.extents.y * 0.6
        } else {
            entity.isEnabled = false
            hidden.append(entity)
        }
        let piece = Piece()
        piece.holder.addChild(toy)
        piece.from = plate
        piece.to = plate
        piece.small = 1
        add(piece)
        lift = 0
        goal = 0
        lid.isEnabled = true
    }

    func peek(_ share: Float) { goal = share }

    /// 盖子拿走，一个变成好几个，分给客人。
    func open() { goal = 2 }

    /// 不上桌，从一处飞给一只吃。
    func send(_ toy: Entity, from: SIMD3<Float>, to actor: Actor) { serve(toy, from: from, to: actor, late: 0) }

    func share(_ toy: Entity, among actors: [Actor]) {
        guard !actors.isEmpty else { return }
        // 说的是好几个，来一位客人也要看见三个
        for k in 0..<max(3, actors.count) {
            serve(toy, from: plate + SIMD3(0, 0.1, 0), to: actors[k % actors.count], late: Float(k) * 0.25)
        }
    }

    private func serve(_ toy: Entity, from: SIMD3<Float>, to actor: Actor, late: Float) {
        let piece = Piece(), ahead = actor.upright.act(SIMD3<Float>(1, 0, 0))
        piece.holder.addChild(toy.clone(recursive: true))
        piece.from = from
        piece.to = actor.entity.position + ahead * actor.size * 0.4 + SIMD3(0, actor.height * 0.45, 0)
        piece.big = 0.62
        piece.long = 0.9 + late
        piece.arc = 0.6
        piece.isEaten = true
        add(piece)
    }

    private func add(_ piece: Piece) {
        piece.holder.name = "fruit"
        piece.holder.position = piece.from
        piece.holder.scale = SIMD3(repeating: piece.small)
        world.root.addChild(piece.holder)
        pieces.append(piece)
    }

    /// 盘子上原来的水果摆回来，上一样收走。
    func uncover() {
        hidden.forEach { $0.isEnabled = true }
        hidden = []
        pieces.forEach { $0.holder.removeFromParent() }
        pieces = []
        lift = 2
        goal = 2
        lid.isEnabled = false
    }

    func clear() {
        uncover()
        lid.removeFromParent()
    }

    func update(dt: Float) {
        if lid.isEnabled {
            lift += min(max(goal - lift, -dt * 1.6), dt * 1.6)
            // 抬起一点时往后仰，正面露出来；拿走时飘上去变小
            let peek = min(lift, 1), gone = max(0, lift - 1)
            lid.position = plate + SIMD3<Float>(0, peek * 0.55 + gone * 0.9, -peek * 0.12)
            lid.orientation = simd_quatf(angle: -peek * 0.5, axis: [1, 0, 0])
            lid.scale = SIMD3(repeating: max(0.001, 1 - gone))
            if lift >= 2 { lid.isEnabled = false }
        }
        guard !pieces.isEmpty else { return }
        for one in pieces {
            one.time += dt
            let k = min(1, one.time / one.long), e = k * k * (3 - 2 * k)
            one.holder.position = one.from + (one.to - one.from) * e + SIMD3<Float>(0, 4 * one.arc * e * (1 - e), 0)
            // 吃掉的到了嘴边再待一小会儿，一口一口变小
            let eaten = one.isEaten ? min(1, max(0, one.time - one.long - 0.4) / 0.6) : 0
            one.holder.scale = SIMD3(repeating: max(0.001, (one.small + (one.big - one.small) * e) * (1 - eaten)))
        }
        for one in pieces where one.isEaten && one.time > one.long + 1 { one.holder.removeFromParent() }
        pieces.removeAll { $0.isEaten && $0.time > $0.long + 1 }
    }

    /// 半个球壳，底边在 y = 0，半径 1；里外两面都看得见。
    private static func dome() -> MeshResource? {
        let n = 28, m = 9
        var points: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = [], faces: [UInt32] = []
        for side in [Float(1), -1] {
            let start = UInt32(points.count)
            for j in 0...m {
                let up = Float(j) / Float(m) * .pi / 2
                for i in 0...n {
                    let a = Float(i) / Float(n) * 2 * .pi, p = SIMD3<Float>(cos(up) * cos(a), sin(up), cos(up) * sin(a))
                    points.append(p * (side > 0 ? 1 : 0.97))
                    normals.append(p * side)
                }
            }
            let row = UInt32(n + 1)
            for j in 0..<UInt32(m) {
                for i in 0..<UInt32(n) {
                    let a = start + j * row + i, b = a + 1, c = a + row, d = c + 1
                    faces += side > 0 ? [a, c, b, b, c, d] : [a, b, c, b, d, c]
                }
            }
        }
        var shape = MeshDescriptor(name: "dome")
        shape.positions = MeshBuffer(points)
        shape.normals = MeshBuffer(normals)
        shape.primitives = .triangles(faces)
        return try? MeshResource.generate(from: [shape])
    }
}
