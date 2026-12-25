import Foundation

/// 晚上小动物一只接一只打哈欠、睡着，陪孩子自然收尾。不锁东西，不催她走：
/// 点一下它就醒来看看她，过一会儿又困了；画笔照样能用。
@MainActor
final class DayBedtime {
    /// 两只之间隔几秒；被叫醒以后几秒又困了；头几只开口说困。
    private static let every: ClosedRange<Float> = 5...9, again: Float = 75, talkers = 2
    private static let yawnTime: Float = 1.8

    private unowned let world: World3D
    private let grace: Double
    /// 到点以后她又玩了几秒。
    private var played = 0.0
    private var next: Float = 2
    private var clock: Float = 0
    private var asleep: Set<String> = []
    private var awakeUntil: [String: Float] = [:]
    private var said = 0
    private var hasSaidNight = false
    /// 开始收尾了：新的愿望、小任务、小故事都先不来。
    private(set) var isOn = false
    /// 谁困了，要开口；大家都睡着了。
    var onSleepy: ((String) -> Void)?
    var onNight: (() -> Void)?

    /// grace：到点以后再玩几分钟才开始困。
    init(world: World3D, grace: Double) {
        self.world = world
        self.grace = grace
    }

    /// isDue：到睡觉的钟点了。isFree：她手上没有别的事。now：不等那几分钟（家长预览）。
    func update(dt: Float, isDue: Bool, isFree: Bool, now: Bool) {
        clock += dt
        guard isDue else {
            // 天亮了：睡着的自己起来（见 rest 里的 isOn）
            isOn = false
            played = 0
            asleep = []
            said = 0
            hasSaidNight = false
            return
        }
        played += Double(dt)
        if !isOn, now || played >= grace * 60, isFree {
            isOn = true
            next = 2
        }
        guard isOn, isFree, !world.stories.isPlaying, !world.isAwakening else { return }
        next -= dt
        guard next <= 0 else { return }
        next = .random(in: Self.every)
        let drowsy = world.actors.filter { id, actor in actor.canPlay() && actor.element.seconds(of: "sleep") > 0 && awakeUntil[id, default: 0] <= clock }
        if let who = drowsy.keys.sorted().randomElement(), let actor = drowsy[who] {
            sleep(actor)
        } else if !hasSaidNight, !asleep.isEmpty, !world.actors.values.contains(where: { $0.canPlay() && $0.element.seconds(of: "sleep") > 0 }) {
            hasSaidNight = true
            onNight?()
        }
    }

    private func sleep(_ actor: Actor) {
        let id = actor.element.id, speaks = said < Self.talkers
        said += 1
        let role = Role(actor: actor, stories: world.stories, haste: 1)
        actor.enterStage(role)
        role.then(.face(nil), yawn(), .run { [weak self] _ in if speaks { self?.onSleepy?(id) } }, .wait(speaks ? 2.4 : 0.3, always: true), rest(id))
    }

    /// 打哈欠：慢慢仰起头，停一下，再低下来。
    private func yawn() -> Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            let k = min(role.memo.time / Self.yawnTime, 1)
            role.actor.lean(toward: 0.26 * Ease.smooth(k < 0.5 ? k * 2 : (1 - k) * 2), limit: dt * 1.5)
            guard k >= 1 else { return false }
            role.actor.lean(toward: 0, limit: .infinity)
            return true
        }
    }

    /// 睡到天亮，一会儿冒一个泡泡。孩子点它就醒来，过一会儿又困。
    private func rest(_ id: String) -> Step {
        Step { [weak self] role, dt, _ in
            guard let self, self.isOn else { return true }
            if role.memo.puff == nil {
                role.isTouched = false
                self.asleep.insert(id)
            }
            if role.isTouched {
                self.asleep.remove(id)
                self.awakeUntil[id] = self.clock + Self.again
                return true
            }
            role.actor.doze()
            let left = (role.memo.puff ?? .random(in: 1...2)) - dt
            role.memo.puff = left > 0 ? left : 1.9
            if left <= 0 { role.stories.bubble(over: role.actor) }
            return false
        }
    }
}
