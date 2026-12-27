import Foundation
import RealityKit

/// 临时：查去了别的世界以后，旧世界放掉没有。不进正式版。
@MainActor
final class Probe {
    private weak var world: World3D?
    private weak var root: Entity?
    private weak var lush: Lush?
    private weak var relay: Relay?
    private weak var stories: Stories?
    private weak var gate: DoorScene?
    private weak var part: Entity?
    private var models: [Weak] = []
    private struct Weak { weak var entity: Entity? }
    private let name: String

    /// 启动参数 -probeSkip abc：这几样这次不要，看少了谁旧世界就放得掉。
    static func skips(_ one: String) -> Bool { (UserDefaults.standard.string(forKey: "probeSkip") ?? "").contains(one) }

    static func run(_ model: AppModel) async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        let skip = UserDefaults.standard.string(forKey: "probeSkip") ?? "-"
        model.unlockAll()
        for (k, next) in ["rainbow", "farm"].enumerated() {
            while !model.worldVisible { await wait(0.3) }
            await wait(3)
            if k == 1 {
                Demo.paintAll(model)
                await wait(8)
            }
            let probe = model.world.map { Probe($0) }
            guard let pack = model.packs.first(where: { $0.id == next }) else { return }
            model.travel(to: pack)
            await wait(1)
            while model.world?.pack.id != next || !model.worldVisible { await wait(0.3) }
            await wait(6)
            if let probe { log("【不要 \(skip)】\(probe.name)\(k == 1 ? "（涂过）" : "")：世界 \(probe.world.map { "\(CFGetRetainCount($0))" } ?? "放掉了") 根 \(probe.root != nil) 实景 \(probe.lush != nil)") }
        }
        log("【不要 \(skip)】完")
    }

    init(_ world: World3D) {
        name = world.pack.id
        self.world = world
        root = world.root
        lush = world.lush
        relay = world.relay
        stories = world.stories
        gate = world.gate
        part = world.entities.values.first
        var all: [Weak] = []
        Self.walk(world.root) { all.append(Weak(entity: $0)) }
        models = all
        Self.log("要离开 \(name)，\(all.count) 个实体，引用 \(CFGetRetainCount(world))")
    }

    func report() async {
        func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
        func state(_ step: String) {
            let left = models.filter { $0.entity != nil }.count
            let held = world.map { "\(CFGetRetainCount($0))" } ?? "没了"
            Self.log("\(name) \(step)：世界 \(held) 根 \(root != nil) 根有父亲 \(root?.parent != nil) 场景 \(root?.scene != nil) 实景 \(lush != nil) 接龙 \(relay != nil) 故事 \(stories != nil) 门 \(gate != nil) 部件 \(part != nil) 实体剩 \(left)")
        }
        state("离开以后")
        lush?.close()
        await wait(4)
        state("收掉实景")
        root?.removeFromParent()
        await wait(4)
        state("根摘下来")
        for one in models { one.entity?.components.remove(ModelComponent.self) }
        await wait(4)
        state("模型都拿掉")
        if let root { for child in Array(root.children) { child.removeFromParent() } }
        await wait(4)
        state("孩子都摘掉")
    }

    private static func walk(_ entity: Entity, _ body: (Entity) -> Void) {
        body(entity)
        for child in entity.children { walk(child, body) }
    }

    static func log(_ text: String) {
        let line = "\(memory()) MB  \(text)\n"
        print(line)
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("probe.txt")
        let old = (try? Data(contentsOf: url)) ?? Data()
        try? (old + Data(line.utf8)).write(to: url)
    }

    private static func memory() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { p in
            p.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint / 1_048_576) : -1
    }
}
