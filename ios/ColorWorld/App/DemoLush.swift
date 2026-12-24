import CoreGraphics
import Foundation

/// 和电脑上的样张同一个角度、同一套颜色，方便对比：
///   -demo lush-home                          全部涂上样张「乱涂」的颜色，停在平常的镜头
///   -demo lush-water                         样张协调的那套颜色，水边近景
///   -demo lush                               同 lush-home，可以再加下面几个参数
///   -demo lush -lushColors nice              换成样张协调的那套颜色
///   -demo lush -lushView water               水边近景；walk 是走进草里
/// 前两个是云端截图用的：强制最高档，时间停在同一刻，每次拍的都能对比；长好了会在 Documents 里放一个 lush-ready.txt。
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
        let isShot = screen != "lush", isWater = screen == "lush-water"
        let set = UserDefaults.standard.string(forKey: "lushColors") ?? (isWater ? "nice" : "seed")
        guard let data = try? Data(contentsOf: world.pack.url("lush-demo.json")),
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
        try? note.write(to: URL.documentsDirectory.appendingPathComponent("lush-ready.txt"), atomically: true, encoding: .utf8)
    }
}
