import RealityKit
import SwiftUI

/// 「本领大集合」：涂好的小动物都站住，下面摆出几个动作。她点一个，会的一起做，说 "I can swim!"；有不会的，它也说一句 "I can't swim!"。
/// 没有对错，都看过一遍就散场。会什么、不会什么写在内容包的 can、cannot 里。
extension TalePlay {
    /// 至少来几只才开。
    static let crowd = 3

    /// 哪些动作有得看：来的里面至少一只会，而且做得出来。
    nonisolated static func skills(of animals: [WorldPack.Element], among commands: [Command]) -> [Command] {
        commands.filter { c in animals.contains { $0.can?.contains(c.id) == true && c.fits($0.behavior) } }
    }

    static func can(_ c: Command) -> Wish.Line { Wish.Line(en: "I can \(c.say.lowercased())!", zh: "我会\(c.zh)！", retold: "{}说：我会\(c.zh)！", key: c.key) }
    static func cannot(_ c: Command) -> Wish.Line { Wish.Line(en: "I can't \(c.say.lowercased())!", zh: "我不会\(c.zh)！", retold: "{}说：我不会\(c.zh)！", key: c.key) }
    static func who(_ c: Command) -> Wish.Line { Wish.Line(en: "Who can \(c.say.lowercased())?", zh: "谁会\(c.zh)？", retold: "{}问：谁会\(c.zh)？", key: c.key) }
    static let what = Wish.Line(en: "What can you do?", zh: "你们会做什么呀？", retold: "{}问：你们会做什么呀？", key: "tale:can")
    static let great = Wish.Line(en: "Great!", zh: "真棒！", retold: "{}说：真棒！", key: "tale:great")

    func startSkills(in world: World3D) -> Bool {
        let here = world.actors.filter { model.awakeIDs.contains($0.key) && world.canCome($0.key, flying: $0.value.medium != .land) }.map { $0.key }.sorted()
        let animals = here.compactMap { world.pack.element($0) }.filter { $0.can != nil }
        let all = Self.skills(of: animals, among: Command.all)
        guard animals.count >= Self.crowd, !all.isEmpty else { return false }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in await self?.gather(animals, all, now, in: world) }
        return true
    }

    private func gather(_ animals: [WorldPack.Element], _ all: [Command], _ now: Int, in world: World3D) async {
        for one in animals {
            guard let role = show.call(one.id, in: world, flying: true) else { continue }
            if role.actor.medium == .air, !role.actor.isPerched { role.then(.fly { $0.actor.home }, .run { $0.isAway = false }) }
            role.then(.face(nil), .until(always: true) { _ in false })
        }
        see(animals.map { $0.id }, in: world)
        say(Self.what, symbols: ["questionmark"])
        skills = all
        var left = Set(all.map { $0.id }), round = 0
        while !left.isEmpty {
            asked = nil
            guard await waitForSkill(now, left), let c = asked else { return }
            left.remove(c.id)
            round += 1
            say(Self.who(c), symbols: ["questionmark"])
            guard await show.calm(0.2, now) else { return }
            let able = animals.filter { $0.can?.contains(c.id) == true && c.fits($0.behavior) }.compactMap { role($0.id) }
            var places: [SIMD3<Float>] = []
            for role in able {
                // 先算好去哪，镜头再过去
                places += c.move.places(for: role.actor, in: world)
                role.restart()
                c.move.steps(for: role.actor, in: world).forEach { role.then($0) }
                role.then(.until(always: true) { _ in false })
            }
            see(able.map { $0.actor.element.id }, in: world, and: places)
            // 会的不止一只：轮着说，最多两只，不然太长
            for role in able.shuffled().prefix(2) {
                say(Self.can(c), as: role.actor.element.id)
                guard await show.calm(0.3, now) else { return }
            }
            guard await show.pause(1.6, now) else { return }
            let unable = animals.filter { $0.cannot?.contains(c.id) == true }.compactMap { role($0.id) }
            if let one = unable.isEmpty ? nil : unable[round % unable.count] {
                see([one.actor.element.id], in: world)
                say(Self.cannot(c), as: one.actor.element.id)
                guard await show.calm(0.5, now) else { return }
            }
            see(animals.map { $0.id }, in: world)
        }
        skills = []
        say(Self.great, symbols: ["star.fill"])
        for role in show.roles where !role.isGone {
            role.restart()
            role.then(.hop(aloud: true), .until(always: true) { _ in false })
        }
        _ = await show.calm(1.5, now)
    }

    /// 镜头把这几只都收进来。
    private func see(_ ids: [String], in world: World3D, and more: [SIMD3<Float>] = []) {
        let spots = ids.compactMap { world.actors[$0] }.flatMap { actor -> [SIMD3<Float>] in
            let at = actor.medium == .air ? actor.home : actor.entity.position
            return [at, at + SIMD3<Float>(0, actor.height, 0)]
        }
        guard !spots.isEmpty else { return }
        show.look(at: spots + more)
    }
}

/// 几个动作的图标，没有字。
struct SkillTray: View {
    @ObservedObject var play: TalePlay
    @Environment(\.unit) private var u

    var body: some View {
        ZStack {
            if !play.skills.isEmpty { row.transition(.pop) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .padding(.bottom, Style.margin * u)
        .animation(Ease.pop, value: play.skills)
    }

    private var row: some View {
        let size = max(108 * u, 80)
        return HStack(spacing: 18 * u) {
            ForEach(play.skills, id: \.id) { one in
                PressButton(name: one.zh, action: { play.pick(one) }) {
                    Image(systemName: Self.symbol(one))
                        .font(.system(size: size * 0.46))
                        .foregroundColor(.orange)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().stroke(Color.yellow, lineWidth: play.asked == one ? 6 * u : 0))
                        .contentShape(Circle())
                }
                .scaleEffect(play.nudged == one.id ? 1.16 : 1)
                .animation(Ease.pop, value: play.nudged)
            }
        }
        .padding(.horizontal, 24 * u)
        .padding(.vertical, 12 * u)
        .glass(Capsule())
    }

    static func symbol(_ c: Command) -> String {
        switch c.move {
        case .swim: return "figure.pool.swim"
        case .fly: return "bird.fill"
        case .run: return "figure.run"
        case .walk: return "figure.walk"
        case .jump: return "hare.fill"
        default: return "star.fill"
        }
    }
}
