import Foundation
import simd

/// 一只动物在小故事里的角色：一串步骤，一步做完做下一步。
/// 走路、转身、睡觉这些身体动作在 Actor.swift 最后的「小故事」一段；谁演、演什么在 Stories.swift。
/// 数字和浏览器试玩版 playground/src/stories.js 一致。
@MainActor
final class Role {
    /// 走不过去时试几秒；等一个信号最多几秒；排队时两只之间多留几米。
    static let tries: Float = 26, patience: Float = 30, gap: Float = 0.08
    /// 旁边站着等的队友，离它平时要让开的几成远就能过。
    static let slim: Float = 0.8
    /// 在草地上绕过站好的队友，要留几成远（再近转身时会碰到）。
    static let still: Float = 0.92
    /// 几秒没走近就请路上的闲客让开；再久一点，也从还在走的队友旁边贴着过；还不行就挤过去。
    static let jam: Float = 0.8, tight: Float = 2, push: Float = 7
    /// 被挡住让开时，走偏几秒就回头。
    static let stray: Float = 1
    /// 小鱼跳多高、几秒。
    static let leapHigh: Float = 0.62, leapTime: Float = 1.05
    /// 落点上有别的动物时，最多等几秒；还没空出来，这次就不跳。
    static let landingWait: Float = 6

    /// 一步里要记住的事，换下一步时清空。
    struct Memo {
        var time: Float = 0
        /// 沿着路走到第几个点；被挡住多久了；是不是正停着等。
        var index = 0
        var held: Float = 0
        var isHalted = false
        /// 找过几次路，过多久再找；现在这条路是不是绕开大家的。
        var trips = 0
        var nextTry: Float = 0
        var isRound = false
        /// 这条路不是去要去的地方，走了多久了。
        var astray: Float = 0
        /// 离要去的地方最近到过多近，多久没更近了；还过多久再请人让一次。
        var nearest: Float = .infinity
        var jam: Float = 0
        var call: Float = 0
        /// 起跳的地方。
        var from: SIMD3<Float>?
        /// 还过多久冒一个泡泡。
        var puff: Float?
        /// 让她等太久了：走到哪就停在哪，接着做后面的。
        var isHurried = false
        /// 后面的都换掉了：手上这一下（跳、转圈、摇摆）落稳就算完。
        var isCut = false
    }

    unowned let actor: Actor
    unowned let stories: Stories
    /// 走路快几倍。
    var haste: Float
    /// 正在跑：身子一蹿一蹿的，和走路一眼分得开（Actor.bound）。
    var isRunning = false
    var memo = Memo()
    /// 正走过去的、走到了站着的地方。
    var goal: SIMD2<Float>?
    /// 站在桥上、跳在半空、飞在外面：不能随便放它走。
    var isAway = false
    var isLeaping = false
    /// 正跳过去的落点：半空中先占着，别的不游进来。
    var landing: SIMD2<Float>?
    /// 沿着路走到头、站定了：后面的不用再排队等它，它可能正停在路边等大家到齐。
    var isParked = false
    /// 走到自己的位置站好了：别人身子不碰着它就能过。
    var isStill = false
    /// 过桥时从这头到对岸停的地方整条路，散场时沿它倒着走回来。
    var track: [SIMD3<Float>] = []
    /// 演着演着被孩子点到了。
    var isTouched = false
    /// 来不了，退出了；演完了，已经接着过日子。
    private(set) var isMissing = false
    private(set) var isOver = false
    private var steps: [Step] = []

    var isGone: Bool { isMissing || isOver }

    init(actor: Actor, stories: Stories, haste: Float) {
        self.actor = actor
        self.stories = stories
        self.haste = haste
    }

    func then(_ more: Step...) { steps += more }

    /// Actor.update 每帧先问这里；返回 false 是「让它自己来」：正在开心、正在回应孩子、正在醒来。
    func run(dt: Float, among others: [Crowd]) -> Bool {
        if actor.inCeremony { return false }
        if !isLeaping, actor.isAnswering {
            if actor.isCalled { isTouched = true }
            actor.lean(toward: 0, limit: dt * 6)
            return false
        }
        guard let step = steps.first else {
            leave()
            return false
        }
        memo.time += dt
        if step.act(self, dt, others) {
            if !steps.isEmpty { steps.removeFirst() }
            memo = Memo()
        }
        return true
    }

    /// 演完了，接着过日子。
    func leave() {
        guard !isOver else { return }
        isOver = true
        steps = []
        actor.leaveStage()
    }

    /// 手上的和后面的都不做了，重新安排。正跳在半空、转到一半的先落稳：硬断开会一直记着「还在半空」，再也请不动它。
    func restart() {
        if isLeaping, let now = steps.first {
            steps = [now]
            memo.isCut = true
        } else {
            steps = []
            memo = Memo()
        }
        // 马上要走了：后面的要排队等它
        isParked = false
    }

    /// 后面的都不演了，这一步完了就走。
    func skipRest() {
        if steps.count > 1 { steps.removeSubrange(1...) }
    }

    /// 走不过去：退出，别的照演。
    func giveUp() {
        isMissing = true
        skipRest()
    }

    /// 别的事要用它（跟着回到门边）：站在地上就放它走，在桥上、半空时返回 false。
    func yield() -> Bool {
        guard !isAway else { return false }
        leave()
        return true
    }
}

/// 故事里的一步。每帧叫一次，返回 true 就是做完了。只记数据，不抓住动物，换世界时才放得掉。
@MainActor
struct Step {
    typealias Act = @MainActor (Role, Float, [Crowd]) -> Bool
    let act: Act

    // MARK: 等

    /// always：早点散场时也要等（桥上排队的次序乱了，会头对头堵住）。
    static func wait(_ seconds: Float, always: Bool = false) -> Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            return role.memo.time >= seconds || !always && role.stories.isClosing
        }
    }

    /// 等到一件事发生；太久没等到就不等了。always：一直等，也不管散不散场。
    static func until(always: Bool = false, _ isReady: @escaping @MainActor (Role) -> Bool) -> Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            return isReady(role) || !always && (role.memo.time > Role.patience || role.stories.isClosing)
        }
    }

    /// 难过：低着头一直站着，等人来。
    static var gloom: Step {
        Step { role, dt, _ in
            role.actor.stand(dt: dt)
            role.actor.lean(toward: -0.17, limit: dt * 0.6)
            return false
        }
    }

    static func run(_ body: @escaping @MainActor (Role) -> Void) -> Step {
        Step { role, _, _ in
            body(role)
            return true
        }
    }

    /// 开心一跳。aloud：叫一声，头上冒爱心。
    static func hop(aloud: Bool = false) -> Step {
        run { role in
            guard !role.stories.isClosing else { return }
            role.actor.hopForJoy()
            if aloud { role.stories.greet(role.actor) }
        }
    }

    // MARK: 走

    /// 转过去。spot 是 nil 时看着孩子。
    static func face(_ spot: SIMD2<Float>?) -> Step { watch { role in spot ?? role.stories.child } }

    static func watch(_ spot: @escaping @MainActor (Role) -> SIMD2<Float>) -> Step {
        Step { role, dt, _ in role.actor.faceSlowly(spot(role), dt: dt) || role.memo.time >= 4 }
    }

    /// 在能走的地方自己找路过去，和平时出门一样会让路、绕路。去不了就退出这个故事。
    /// within：走这么多秒还没到，就在原地停下接着做后面的；不给就一直走，走不到才退出。
    static func go(_ spot: SIMD2<Float>, within most: Float? = nil) -> Step {
        Step { role, dt, _ in
            if role.stories.isHolding, role.actor.medium == .land {
                role.memo.time -= dt      // 站着的时候不算它走不到
                role.actor.stand(dt: dt)
                return false
            }
            role.goal = spot
            if let most, role.memo.time > most || role.memo.isHurried {
                role.actor.stop()
                role.goal = role.actor.spot
                return true
            }
            if role.memo.time > Role.tries, Geo.distance(role.actor.spot, spot) > 0.06 {
                role.actor.stop()
                role.giveUp()
                return true
            }
            role.isStill = role.actor.travel(to: spot, memo: &role.memo, dt: dt)
            return role.isStill
        }
    }

    static func goHome() -> Step {
        Step { role, dt, others in
            let home = SIMD2<Float>(role.actor.home.x, role.actor.home.z)
            return go(home).act(role, dt, others)
        }
    }

    /// 沿着写好的路走（桥上没有能走的地图）。front：排在谁后面。
    static func along(_ way: [SIMD3<Float>], behind front: @escaping @MainActor (Role) -> Actor?) -> Step {
        Step { role, dt, others in
            role.isStill = false
            role.isParked = role.actor.tread(way, behind: front(role), memo: &role.memo, dt: dt, among: others)
            return role.isParked
        }
    }

    // MARK: 水里

    /// 小鱼从一处跳出水面，落到另一处。落点上有别的动物就请它让开、等一等；一直不空就不跳了，照样算跳过，故事接着演。
    static func leap(to spot: SIMD2<Float>, landed: @escaping @MainActor (Role) -> Void = { _ in }) -> Step {
        Step { role, dt, _ in
            let actor = role.actor
            guard let from = role.memo.from else {
                // 上次没跳成，本来就在这儿
                if Geo.distance(actor.spot, spot) < 0.06 {
                    landed(role)
                    return true
                }
                guard actor.canLand(at: spot) else {
                    if role.memo.time > Role.landingWait {
                        landed(role)
                        return true
                    }
                    actor.stand(dt: dt)
                    role.memo.call -= dt
                    if role.memo.call <= 0 {
                        role.memo.call = 0.5
                        actor.clearLanding(at: spot)
                    }
                    return false
                }
                guard actor.aim(at: spot, dt: dt) else { return false }
                role.memo.from = actor.entity.position
                role.memo.time = 0
                role.isLeaping = true
                role.landing = spot
                role.isAway = true
                role.stories.splash(at: actor.spot, big: 0.8)
                return false
            }
            let k = min(1, role.memo.time / Role.leapTime)
            actor.soar(from: from, to: spot, share: k, high: Role.leapHigh)
            guard k >= 1 else { return false }
            role.isLeaping = false
            role.landing = nil
            role.isAway = false
            role.stories.splash(at: actor.spot, big: 1.15)
            landed(role)
            return true
        }
    }

    /// 小鸭子头朝下、尾巴朝天，在水里找东西吃。
    static func dabble(_ seconds: Float) -> Step {
        Step { role, dt, _ in
            let t = role.memo.time, k = min(1, min(t, max(0, seconds - t)) / 0.5), e = k * k * (3 - 2 * k)
            role.actor.paddle()
            role.actor.lean(toward: -1.15 * e + sin(t * 9) * 0.05 * e, limit: dt * 6)
            guard t >= seconds else { return false }
            role.actor.lean(toward: 0, limit: .infinity)
            role.stories.splash(at: role.actor.spot, big: 0.5)
            return true
        }
    }

    // MARK: 睡觉

    /// 睡到被叫醒，一会儿冒一个泡泡。孩子叫醒的：起来过日子，不再躺回去。
    static func sleep(until isMorning: @escaping @MainActor (Role) -> Bool) -> Step {
        Step { role, dt, _ in
            let actor = role.actor
            if role.memo.puff == nil { role.isTouched = false }
            if role.isTouched {
                role.skipRest()
                return true
            }
            actor.doze()
            let left = (role.memo.puff ?? .random(in: 1...2)) - dt
            role.memo.puff = left
            if left <= 0 {
                role.memo.puff = 1.7
                role.stories.bubble(over: actor)
            }
            return isMorning(role) || role.memo.time > Role.patience
        }
    }

    // MARK: 飞

    /// 会飞的飞到一处停下。spot 每帧重新问，那里的东西在动也停得准。
    static func fly(to spot: @escaping @MainActor (Role) -> SIMD3<Float>) -> Step {
        Step { role, dt, _ in
            role.isAway = true
            return role.actor.drift(to: spot(role), dt: dt)
        }
    }

    /// 停在那儿歇几秒。
    static func perch(on spot: @escaping @MainActor (Role) -> SIMD3<Float>, seconds: Float) -> Step {
        Step { role, dt, _ in
            role.actor.ride(spot(role), dt: dt)
            return role.memo.time > seconds
        }
    }
}
