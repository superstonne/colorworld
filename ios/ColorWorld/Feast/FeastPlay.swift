import RealityKit
import SwiftUI

/// 水果宴：客人站到桌边，先问好；盖着的盘子露出一点，"What is it?" 她从下面挑一张；
/// 猜对了盖子掀开，一个变三个，"They are pears! Yummy!" 分给大家。猜错了只说点的是什么，再多露一点。
@MainActor
final class FeastPlay: ObservableObject {
    struct Dish: Identifiable, Equatable {
        let fruit: Feast.Fruit
        let zh: String
        let picture: UIImage
        /// 她自己涂的、画的。
        let isMine: Bool
        let toy: Entity
        var id: String { fruit.word }
        static func == (a: Dish, b: Dish) -> Bool { a.id == b.id }
    }

    private static let walk = 14.0, nudge = 7.0
    /// 提醒几次还没人理就散场。
    private static let patience = 4

    /// 下面摆着的几张；空的就是收起来了。
    @Published private(set) var choices: [Dish] = []
    /// 等久了，对的那张跳一下。
    @Published private(set) var hinted: String?

    private unowned let model: AppModel
    private lazy var show = StageShow(.feast, model: model)
    private weak var world: World3D?
    /// 正盖着的那样。
    private var covered: Dish?
    private var looks = 0, nudges = 0
    private var hasMissed = false, isFound = false
    private var idle = 0.0

    init(model: AppModel) { self.model = model }

    var isBusy: Bool { show.isOn }

    // MARK: 进出世界

    func enter(_ world: World3D) {
        leave()
        guard world.pack.feast != nil else { return }
        self.world = world
        world.feast = FeastScene(world: world)
        show.onEnd = { [weak self] in
            self?.choices = []
            self?.hinted = nil
            self?.covered = nil
            self?.world?.feast?.uncover()
        }
    }

    func leave() {
        show.stop()
        world?.feast?.clear()
        world?.feast = nil
        world = nil
    }

    func stop() { show.stop() }

    // MARK: 她点了什么

    /// 点了宴会桌就开始。再点一次是不玩了，照平常那样冒出小画笔。
    func tapped(_ element: WorldPack.Element) -> Bool {
        guard let world, model.world === world, let feast = world.pack.feast, element.id == feast.by else { return false }
        if show.isOn { return show.quit() }
        let guests = show.free(in: world).filter { model.awakeIDs.contains($0) }.shuffled().prefix(feast.seats.count)
        guard show.isFree, model.quest == nil, model.passage == nil, world.feast != nil, model.awakeIDs.contains(element.id), !guests.isEmpty else { return false }
        model.worldTouched()
        show.begin(in: world) { [weak self] now in await self?.play(Array(guests), feast, now, in: world) }
        return true
    }

    /// 挑了一张。
    func pick(_ dish: Dish) {
        guard show.isOn, let covered, !isFound, choices.contains(dish) else { return }
        idle = 0
        nudges = 0
        let isRight = dish == covered
        if isRight || !hasMissed {
            model.book.answered(covered.fruit.word, correct: isRight, firstTry: !hasMissed, hinted: hinted != nil, picked: isRight ? nil : dish.fruit.word, inChallenge: false)
        }
        say(Tasting.one(dish.fruit, dish.zh), picture: dish.picture)
        guard isRight else {
            hasMissed = true
            return lookIn()
        }
        isFound = true
        choices = []
    }

    /// 盖子再抬起一点。
    private func lookIn() {
        looks = min(looks + 1, Feast.peeks.count - 1)
        world?.feast?.peek(Feast.peeks[looks])
        model.sound.tone(659, 0.1, volume: 0.09)
    }

    // MARK: 上菜

    /// 这一样做成立体的。元素没涂过、东西读不出来就是 nil。
    func dish(_ fruit: Feast.Fruit, in world: World3D) -> Dish? {
        if let by = fruit.by {
            guard model.awakeIDs.contains(by), let element = world.pack.element(by), let picture = model.smallPicture(of: by), let toy = world.copy(of: by, size: FeastScene.size) else { return nil }
            return Dish(fruit: fruit, zh: element.chinese, picture: picture, isMine: true, toy: toy)
        }
        guard let food = Food.find(fruit.word), let sheet = Food.sheet(food) else { return nil }
        let fills = Dictionary(uniqueKeysWithValues: (fruit.colors ?? []).enumerated().map { (String($0.offset + 2), $0.element) })
        let engine = PaperEngine(artID: "feast-" + fruit.word, sheet: sheet, fills: fills), mine = model.foodDrawing(fruit.word)
        guard let image = mine?.cgImage ?? engine.textureImage(scale: 0.5), let toy = Toy.make(engine, size: FeastScene.size, wearing: image, isLush: world.lush != nil) else { return nil }
        return Dish(fruit: fruit, zh: food.zh, picture: UIImage(cgImage: image), isMine: mine != nil, toy: toy)
    }

    // MARK: 演

    private func play(_ guests: [String], _ feast: Feast, _ now: Int, in world: World3D) async {
        let box = world.box(feast.by), table = box.center, floor = world.actors[guests[0]]?.home.y ?? 0
        let seats = feast.seats.map { SIMD3<Float>($0[0], floor, $0[1]) }
        show.look(at: seats.map { $0 + SIMD3(0, 1.5, 0) } + [table - SIMD3(box.extents.x / 2, 0, 0), table + SIMD3(box.extents.x / 2, 0, 0)])
        let seated = show.gather(guests, at: feast.seats, in: world) { _, cue in
            [.face(SIMD2(table.x, table.z)), .run { _ in cue.isGiven = true }, .until(always: true) { _ in false }]
        }
        let roles = seated.map { $0.role }
        guard let first = seated.first else { return }
        _ = await show.wait(for: first.cue, first.role, now, most: Self.walk)
        guard show.isGoing(now) else { return }
        // 做水果要一会儿，趁它们走过来时做；一次一样，不卡
        var dishes: [Dish] = []
        for fruit in feast.fruits {
            if let one = dish(fruit, in: world) { dishes.append(one) }
            guard await show.pause(0.05, now) else { return }
        }
        guard dishes.count >= 2 else { return }
        // 先问好
        if let who = roles.first(where: { !$0.isGone })?.actor.element.id {
            say(Tasting.how)
            guard await show.calm(0.4, now) else { return }
            say(Greeting.iAm(.happy), as: who)
            guard await show.calm(0.4, now) else { return }
        }
        for (k, one) in Feast.menu(dishes, isMine: { $0.isMine }).enumerated() {
            // 坐着的客人不挡着盘子；它们自己也留在画面里，分的时候看得到
            let sitting = roles.filter { !$0.isGone }.compactMap { world.thing($0.actor.element.id, least: 0, isLoose: true) }
            show.frame(Self.plates(feast, in: world) + sitting)
            guard await guess(one, on: feast.plates[k % feast.plates.count], among: dishes, now, in: world) else { return }
            world.feast?.open()
            model.sound.tone(1047, 0.25, volume: 0.14)
            guard await show.calm(0.6, now) else { return }
            let here = roles.filter { !$0.isGone }
            world.feast?.share(one.toy, among: here.map { $0.actor })
            say(Tasting.many(one.fruit, one.zh), picture: one.picture)
            guard await show.pause(1.9, now) else { return }
            for role in here where !role.isGone { role.actor.hopForJoy() }
            guard await show.calm(0.8, now) else { return }
            world.feast?.uncover()
        }
        for role in roles where !role.isGone { world.stories.greet(role.actor) }
        say(Tasting.end, as: roles.first { !$0.isGone }?.actor.element.id, symbols: ["heart.fill"])
        _ = await show.calm(1, now)
    }

    /// 盘子连同上面盖着的，都要看得清。
    static func plates(_ feast: Feast, in world: World3D) -> [Framing.Thing] {
        feast.plates.map { id in
            let b = world.box(id), floor = b.center.y - b.extents.y / 2
            return Framing.Thing(id: id, center: SIMD3<Float>(b.center.x, floor + 0.25, b.center.z), wide: 0.55, tall: 0.5, least: Framing.goal)
        }
    }

    /// 盖着露一点，等她猜。
    private func guess(_ one: Dish, on plate: String, among all: [Dish], _ now: Int, in world: World3D) async -> Bool {
        covered = one
        looks = 0
        nudges = 0
        idle = 0
        hasMissed = false
        isFound = false
        hinted = nil
        world.feast?.cover(plate, over: one.toy.clone(recursive: true), keeps: world.pack.feast?.keepsPlates == true)
        guard await show.pause(0.7, now) else { return false }
        world.feast?.peek(Feast.peeks[0])
        say(Tasting.what, symbols: ["questionmark"])
        guard await show.calm(0.5, now) else { return false }
        choices = (all.filter { $0 != one }.shuffled().prefix(Feast.choices - 1) + [one]).shuffled()
        while !isFound {
            guard await show.pause(0.1, now) else { return false }
            idle += model.voice.isBusy ? 0 : 0.1
            guard idle > Self.nudge else { continue }
            idle = 0
            nudges += 1
            // 不想猜了：散场
            if nudges >= Self.patience { return false }
            if nudges >= 2 { hinted = one.id }
            say(Tasting.what, symbols: ["questionmark"])
            lookIn()
        }
        return true
    }

    private func say(_ line: Wish.Line, as who: String? = nil, symbols: [String] = [], picture: UIImage? = nil) {
        model.say(line.en, symbols: symbols, picture: picture, word: line.key, chinese: line.zh,
                  told: who.flatMap { world?.pack.element($0) }.map { line.told(by: $0.chinese) }, waits: false, as: who.map { .role($0) } ?? .host)
        model.book.heard(line.key, in: "feast")
    }

    // MARK: 录像用

    func demoPick(wrong: Bool = false) {
        guard let covered, let one = choices.first(where: { ($0 == covered) != wrong }) else { return }
        pick(one)
    }
}
