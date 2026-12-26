import CoreGraphics
import Foundation
import Metal
import RealityKit
import UIKit

/// 和电脑上的样张同一个角度、同一套颜色，方便对比：
///   -demo lush-home                          全部涂上样张「乱涂」的颜色，停在平常的镜头
///   -demo lush-water                         样张协调的那套颜色，水边近景
///   -demo lush-solid                         同 lush-home，岛下的云用不透明的画法（慢的机器看到的）
///   -demo lush-chart                         色卡，量画面上的颜色准不准
/// 真机上也能开；再加 -lushRaw YES，新画面的颜色就不换成 P3，左上那组和右下比，哪种更像哪种就对。
///   -demo lush-nice                          全景，协调的那套颜色
/// 后面都可以再加世界的 id，例如 lush-nice-rainbow、lush-water-farm；不加是第一个世界。
///   -demo lush                               同 lush-home，可以再加下面几个参数
///   -demo lush -lushColors nice              换成样张协调的那套颜色
///   -demo lush -lushView water               近景（每个世界在 lush.json 的 demoViews 里自己定）；walk 是走进草里
/// 名字带横线的是云端截图用的：强制最高档，时间停在同一刻，动物站在家里不动，按钮和小手藏起来，每次拍的都能对比；长好了会在 Documents 里放一个 lush-ready.txt。
/// 颜色和镜头写在内容包的 lush-demo.json、lush.json 里。加 -lushLog YES 每 5 秒记一次帧率。
extension Demo {
    private struct Dab: Decodable {
        /// 纸上的一点，0 到 1，从左上角数。
        let at: [Double]
        let color: String
    }

    @MainActor
    static func lush(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        guard let world = model.world else { return }
        if lushWords.contains("chart") {
            while !model.worldVisible { await wait(0.2) }
            let note = chart(in: world)
            await wait(3)
            ready(note)
            return
        }
        let isShot = screen != "lush", isWater = lushWords.contains("water")
        let set = UserDefaults.standard.string(forKey: "lushColors") ?? (isWater || lushWords.contains("nice") ? "nice" : "seed")
        guard let data = try? Data(contentsOf: world.pack.model("lush-demo.json", isFine: world.isFine)),
              let dabs = (try? JSONDecoder().decode([String: [String: [Dab]]].self, from: data))?[set] else { return }
        for element in world.pack.elements {
            guard let list = dabs[element.id], let sheet = world.pack.sheet(for: element) else { continue }
            let engine = model.store.open(world: world.pack.id, element: element.id, sheet: sheet)
            engine.tool = .fill
            for dab in list where dab.at.count == 2 {
                engine.color = dab.color
                _ = engine.fill(at: CGPoint(x: dab.at[0] * Paper.size.width, y: dab.at[1] * Paper.size.height))
            }
            guard let image = engine.textureImage() else { continue }
            model.store.save(world: world.pack.id, element: element.id, engine: engine, awake: true, texture: image)
            world.wakeNow(element.id, image: image)
        }
        model.updateCreated()
        while !model.worldVisible { await wait(0.2) }
        if let name = UserDefaults.standard.string(forKey: "lushView") ?? (isWater ? "water" : nil), let view = world.lush?.view(name) {
            world.setCamera(yaw: view.yaw, pitch: view.pitch, distance: view.distance, target: view.target.vec3)
        }
        guard isShot else { return }
        // 云端的模拟器慢：等种好、长完再拍，最多等 4 分钟
        for _ in 0..<480 where world.lush?.isGrown != true { await wait(0.5) }
        world.lush?.frozen = 4
        await wait(2)
        let note = (world.lush?.isGrown == true ? "长好了：" : "没有长出来：") + (LushGate.shared.report ?? "")
        ready(note)
    }

    private static func ready(_ note: String) {
        try? note.write(to: URL.documentsDirectory.appendingPathComponent("lush-ready.txt"), atomically: true, encoding: .utf8)
    }

    /// 色卡：镜头正前方 1 米，四组一样的 36 种颜色（每组 6×6，一格 5 厘米，从左上角往右数），右边一列是半透明的白盖在蓝天色上（0、25、50、75、100%）。
    /// 左上：新画面现在的办法；右上：旧画面的办法；左下：一点不补（试过，自定义材质关不掉色调映射）；右下：普通的纯色材质关掉色调映射，当标准。
    @MainActor
    private static func chart(in world: World3D) -> String {
        guard let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(),
              let usual = try? CustomMaterial(surfaceShader: .init(named: "lushChartSurface", in: library), geometryModifier: nil, lightingModel: .unlit) else { return "色卡做不出来" }
        let plain = UnlitMaterial(applyPostProcessToneMap: false)
        let direct = try? CustomMaterial(from: plain, surfaceShader: .init(named: "lushChartSurface", in: library), geometryModifier: nil)
        let grey: [SIMD3<Float>] = (0..<12).map { SIMD3<Float>(repeating: Float($0) / 11) }
        let pure: [SIMD3<Float>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [0, 1, 1], [1, 0, 1], [1, 1, 0]]
        let used: [SIMD3<Float>] = [[0.52, 0.79, 0.98], [0.17, 0.5, 0.9], [0.86, 0.94, 0.99], [1, 0.985, 0.965], [0.7, 0.79, 0.93], [0.945, 0.935, 0.91],
                                    [0.56, 0.82, 0.31], [0.2, 0.78, 0.35], [0.35, 0.78, 0.98], [1, 0.62, 0.04], [1, 0.23, 0.19], [1, 0.84, 0.04],
                                    [0.64, 0.52, 0.37], [1, 0.44, 0.68], [0.64, 0.35, 0.9], [0.04, 0.52, 1], [0.25, 0.82, 0.76], [0.42, 0.26, 0.15]]
        let mesh = MeshResource.generatePlane(width: 0.05, height: 0.05), card = Entity()
        func put(_ x: Float, _ y: Float, _ z: Float, _ material: any Material) {
            let patch = ModelEntity(mesh: mesh, materials: [material])
            patch.position = [x, y, z]
            card.addChild(patch)
        }
        for (i, c) in (grey + pure + used).enumerated() {
            let x = Float(i % 6) * 0.05 - 0.375, y = 0.3 - Float(i / 6) * 0.05
            for way in 0..<3 {
                guard var m = way == 2 ? direct : usual else { continue }
                m.custom.value = SIMD4<Float>(c, Float(way))
                m.roughness = .init(scale: way == 0 && isLushRaw ? 1 : 0, texture: nil)
                put(x + (way == 1 ? 0.325 : 0), y - (way == 2 ? 0.325 : 0), -1, m)
            }
            var flat = plain
            flat.color = .init(tint: UIColor(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1))
            put(x + 0.325, y - 0.325, -1, flat)
        }
        var sky = plain
        sky.color = .init(tint: UIColor(red: 0.52, green: 0.79, blue: 0.98, alpha: 1))
        for i in 0..<5 {
            put(0.35, 0.3 - Float(i) * 0.05, -1, sky)
            var m = usual
            m.blending = .transparent(opacity: .init(scale: 1, texture: nil))
            m.writesDepth = false
            m.custom.value = [Float(i) / 4, 0, 0, 3]
            put(0.35, 0.3 - Float(i) * 0.05, -0.99, m)
        }
        world.camera.addChild(card)
        return "色卡：关色调映射的材质\(direct == nil ? "做不出来" : "做出来了")"
    }
}
