import CBridge
@testable import Core
import RealityKit
import Foundation
#if canImport(Android)
import Android
#endif

// 给 Kotlin 用的几个口。都只在安卓的主线程上叫，还回一段 JSON。

/// 安卓打开一个世界要知道的：从哪看、有哪些东西、小动物站哪。都由共用的规则读出来，Kotlin 不自己解析内容包。
struct WorldLook: Encodable {
    struct Thing: Encodable {
        let id: String, label: String, isActor: Bool, isHero: Bool, isBackdrop: Bool, isSky: Bool, sheet: String, keepsLook: Bool, swims: Bool, isGround: Bool, isWorn: Bool
        let entity: String?, scale: Float?
    }
    let name: String, en: String
    let target: [Float], distance: Float, pitch: Float, yaw: Float
    let things: [Thing]
    /// 守护者的门在哪。
    let door: [Float]?
    /// 镂空的栏杆是哪样：点到它时，后面看得见的小动物也算。
    let rail: String?
    /// 翻好的菜地，[左, 后, 右, 前]，里面不长草；没有菜地是 null。
    let plot: [Float]?

    init(_ pack: WorldPack) {
        name = pack.name
        en = pack.en
        (target, distance, pitch, yaw) = (pack.camera.target, pack.camera.distance, pack.camera.pitch, pack.camera.yaw)
        door = pack.door
        plot = pack.garden?.plot
        rail = StoryPlan.load(folder: pack.folder)?.bridge?.rail
        things = pack.elements.map {
            Thing(id: $0.id, label: $0.label, isActor: $0.kind == .actor, isHero: pack.isHero($0.id), isBackdrop: $0.isBackdrop, isSky: $0.place == .sky,
                  sheet: $0.sheet, keepsLook: $0.blank == "model",
                  swims: $0.kind == .actor && ($0.behavior == "swim" || $0.behavior == "float"), isGround: $0.isBackdrop && $0.place == .ground, isWorn: $0.wear != nil,
                  entity: $0.entity, scale: $0.scale)
        }
    }
}

@MainActor private var teacher: Teacher?

/// 安卓的主线程就是规则说的主线程，Swift 自己认不出来，这里替它担保。
private func onMain<T>(_ body: @MainActor () -> T) -> T {
    withoutActuallyEscaping(body) { unsafeBitCast($0, to: (() -> T).self)() }
}

private func json(_ value: (some Encodable)?) -> UnsafeMutablePointer<CChar>? {
    strdup(value.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) } ?? "null")
}

/// 先叫这个：内容文件夹，和学习记录存在哪。
@_cdecl("cw_start")
public func start(_ content: UnsafePointer<CChar>, _ book: UnsafePointer<CChar>) {
    let content = URL(fileURLWithPath: String(cString: content), isDirectory: true), book = URL(fileURLWithPath: String(cString: book))
    Bundle.main = Bundle(root: content)      // 动作词表、吃的这些，规则自己去里面读
    onMain {
        UserDefaults.standard.open(book.deletingLastPathComponent().appendingPathComponent("choices.json"))
        ChatDesk.folder = book.deletingLastPathComponent()
        teacher = Teacher(content: content, book: book)
    }
}

@_cdecl("cw_worlds")
public func worlds() -> UnsafeMutablePointer<CChar>? {
    struct One: Encodable { let id: String, level: Int, name: String, en: String }
    return json(onMain { teacher?.all().map { One(id: $0.id, level: $0.level, name: $0.name, en: $0.en) } })
}

@_cdecl("cw_world")
public func world(_ world: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let world = String(cString: world)
    return json(onMain { teacher?.pack(world).map(WorldLook.init) })
}

/// 已经打开的世界。
@_cdecl("cw_unlocked")
public func unlocked() -> UnsafeMutablePointer<CChar>? { json(onMain { teacher?.progress.progress.unlocked }) }

/// 点到（waking 0）或刚涂好（waking 1）时念什么；color 空着是没涂过。
@_cdecl("cw_name")
public func name(_ world: UnsafePointer<CChar>, _ id: UnsafePointer<CChar>, _ color: UnsafePointer<CChar>, _ waking: Int32, _ again: Int32) -> UnsafeMutablePointer<CChar>? {
    let world = String(cString: world), id = String(cString: id), color = String(cString: color)
    return json(onMain { teacher?.name(id, in: world, color: color.isEmpty ? nil : color, waking: waking != 0, again: again != 0) })
}

@_cdecl("cw_color")
public func color(_ hex: UnsafePointer<CChar>, _ again: Int32) -> UnsafeMutablePointer<CChar>? {
    let hex = String(cString: hex)
    return json(onMain { teacher?.name(color: hex, again: again != 0) })
}

@_cdecl("cw_opened")
public func opened(_ world: UnsafePointer<CChar>, _ id: UnsafePointer<CChar>) {
    let world = String(cString: world), id = String(cString: id)
    onMain { teacher?.opened(id, in: world) }
}

/// 画板上的几盒颜色，和 iPad 是同一张表。
@_cdecl("cw_colors")
public func colors() -> UnsafeMutablePointer<CChar>? {
    struct Box: Encodable { let name: String, colors: [Pot] }
    struct Pot: Encodable { let name: String, hex: String }
    return json(ColorBox.all.map { Box(name: $0.name, colors: $0.colors.map { Pot(name: $0.name, hex: $0.hex) }) })
}

// MARK: 世界里会动的（Port/Life.swift），一次只有一个世界

@MainActor private var life: Life?
@MainActor private var play: Play?

/// 模型都装好了。seen 是量出来的大小和位置；还回一份名单，cw_life_step 每帧照这个次序给数。
@_cdecl("cw_life_open")
public func lifeOpen(_ world: UnsafePointer<CChar>, _ seen: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let world = String(cString: world), seen = Data(String(cString: seen).utf8)
    return json(onMain { () -> [String]? in
        guard let teacher, let pack = teacher.pack(world), let seen = try? JSONDecoder().decode(Life.Measured.self, from: seen) else { return nil }
        let new = Life(pack, seen)
        play = Play(pack, teacher: teacher, life: new)
        life = new
        teacher.progress.entered(world)
        stage = Stage()
        return new.names
    })
}

@_cdecl("cw_life_close")
public func lifeClose() {
    onMain {
        play?.games.leave()
        (play, life) = (nil, nil)
    }
}

/// 走一帧，数写进 out，还回写了几个；装不下就不写。
@_cdecl("cw_life_step")
public func lifeStep(_ dt: Float, _ out: UnsafeMutablePointer<Float>, _ room: Int32) -> Int32 {
    onMain {
        guard let all = life?.step(dt: dt), all.count <= Int(room) else { return 0 }
        out.update(from: all, count: all.count)
        play?.step(dt)
        return Int32(all.count)
    }
}

/// 点到了（waking 0）、画好活过来（waking 1）。
@_cdecl("cw_life_poke")
public func lifePoke(_ id: UnsafePointer<CChar>, _ waking: Int32) {
    let id = String(cString: id)
    onMain { waking != 0 ? life?.awaken(id) : life?.tapped(id) }
}

@_cdecl("cw_life_size")
public func lifeSize(_ width: Float, _ height: Float) { onMain { life?.resize(width: width, height: height) } }

@_cdecl("cw_life_touch")
public func lifeTouch(_ kind: Int32, _ finger: Int32, _ x: Float, _ y: Float, _ time: Double) -> Int32 {
    onMain { Life.Touch(rawValue: kind).flatMap { life?.touch($0, finger: finger, at: SIMD2(x, y), time: time) } ?? 0 }
}

// MARK: 小任务（Port/Play.swift）

/// 下一件要给她看、给她听的；没有就是 null。
@_cdecl("cw_play_next")
public func playNext() -> UnsafeMutablePointer<CChar>? { onMain { play?.next() }.flatMap { json($0) } }

/// 点到一样东西；返回 1 就是正问着，算回答。
@_cdecl("cw_play_tap")
public func playTap(_ id: UnsafePointer<CChar>) -> Int32 {
    let id = String(cString: id)
    return onMain { play?.tapped(id) == true ? 1 : 0 }
}

/// 没在问的时候点到涂好的小动物；返回 1 就是它自己做动作去了，不用再招呼她。
@_cdecl("cw_play_acts")
public func playActs(_ id: UnsafePointer<CChar>) -> Int32 {
    let id = String(cString: id)
    return onMain { play?.acts(id) == true ? 1 : 0 }
}

/// what：0 忙完了，1 正忙着，2 再听一遍，3 马上出一题、4 马上出一道看动作的（自动试玩）、5 点了门、6 门别自己冒出来（自动试玩）、7 点了许愿的泡泡、8 没画完就回来了、9 去涂别的，愿望先放下、10 马上许一个愿、11 马上喂一次（自动试玩）、12 正拖着吃的、13 小动物会自己演小故事、14 不演、15 演下一个小故事（自动试玩）、16 每天的惊喜会来、17 不来、18 马上来一个惊喜、19 把信收起来、20 她点了「对它说话」、21 点了「教小熊」、22 不想说，它自己做、23 再听一遍、24 不玩了、25 正在出声、26 说完了、27 麦克风能用、28 不能用、29 不邀请她开口、30 不来许愿（自动试玩）。
@_cdecl("cw_play_tell")
public func playTell(_ what: Int32) {
    onMain {
        switch what {
        case 0, 1: play?.busy(what == 1)
        case 2: play?.again()
        case 3: play?.tryNow()
        case 4: play?.tryAct()
        case 5: play?.enterDoor()
        case 6: play?.hidesDoor = true
        case 7: play?.acceptWish()
        case 8: play?.keepWish()
        case 9: play?.dropWish()
        case 10: play?.tryWish()
        case 11: play?.tryFeed()
        case 13, 14: play?.tellsStories(what == 13)
        case 15: play?.tryStory()
        case 16, 17: play?.gifts?.isOn = what == 16
        case 18: play?.rehearseGift()
        case 19: play?.gifts?.closeCard()
        case 20, 21: play?.startTalk(teaching: what == 21)
        case 22: play?.talking.skip()
        case 23: play?.talking.again()
        case 24: play?.talking.leave()
        case 25, 26:
            play?.talking.isVoiceBusy = what == 25
            play?.wearing.isVoiceBusy = what == 25
            play?.farm?.isVoiceBusy = what == 25
            play?.games.speaking(what == 25)
        case 27, 28: play?.talking.canListen = what == 27
        case 29: play?.talking.isOn = false
        case 30: play?.wishesCome = false
        default: play?.holdsFood()
        }
    }
}

/// 天色：hour 现在几点（0 到 24），isDay 不是 0 就一直白天，bed 几点开始困（0 不睡，负数照内容里的），preview 0 现在、1 先看傍晚、2 先看晚上。
@_cdecl("cw_hours")
public func setHours(_ hour: Double, _ isDay: Int32, _ bed: Double, _ preview: Int32) {
    onMain { (Hours.hour, Hours.isDay, Hours.bed, Hours.preview) = (hour, isDay != 0, bed, Hours.Preview(rawValue: preview) ?? .now) }
}

/// 没有月亮的世界，夜里在哪亮一轮（x y z）；自己有月亮的是 null。
@_cdecl("cw_moon")
public func moon(_ world: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    DayContent.bundled?.moon[String(cString: world)].flatMap { json($0) }
}

/// 许愿的画好了，color 是用得最多的颜色，没有就空着。
@_cdecl("cw_play_serve")
public func playServe(_ color: UnsafePointer<CChar>) {
    let color = String(cString: color)
    onMain { play?.serve(color: color.isEmpty ? nil : color) }
}

/// 把一张画的剪影鼓成立体的。mask 是 200×150 格；还回 点数、角数、高、每个点的位置、朝向、贴图，再是三角形，用完要 free。什么都没画是 null。
/// thin：每这么多小格合成一个点，0 是不合。在后台线上叫也可以。
@_cdecl("cw_puff")
public func puff(_ mask: UnsafePointer<Float>, _ size: Float, _ skip: Float, _ thin: Float, _ count: UnsafeMutablePointer<Int32>) -> UnsafeMutablePointer<Float>? {
    let mask = Array(UnsafeBufferPointer(start: mask, count: Puff.columns * Puff.rows))
    guard var p = Puff.make(mask: mask, size: size, skip: skip) else { return nil }
    if thin > 0 { p = p.thinned(by: thin) }
    var all: [Float] = [Float(p.positions.count), Float(p.indices.count), p.height]
    for v in p.positions { all += [v.x, v.y, v.z] }
    for v in p.normals { all += [v.x, v.y, v.z] }
    for v in p.uvs { all += [v.x, v.y] }
    all += p.indices.map { Float($0) } // 写成 map(Float.init) 会挑中按二进制位读的那个，全是 0
    count.pointee = Int32(all.count)
    let out = UnsafeMutableRawPointer(malloc(all.count * 4)!).bindMemory(to: Float.self, capacity: all.count)
    out.update(from: all, count: all.count)
    return out
}

/// 她给一样东西涂的颜色：用得最多的（还没活过来就空着），和用到的每一种，逗号隔开。
@_cdecl("cw_play_paint")
public func playPaint(_ id: UnsafePointer<CChar>, _ color: UnsafePointer<CChar>, _ used: UnsafePointer<CChar>) {
    let id = String(cString: id), color = String(cString: color), used = String(cString: used)
    onMain { play?.paint(id, main: color.isEmpty ? nil : color, used: used.split(separator: ",").map(String.init)) }
}

/// 喂食：把 food 拖到 who 身上；who 空着是在盘子里点了它。
@_cdecl("cw_play_feed")
public func playFeed(_ food: UnsafePointer<CChar>, _ who: UnsafePointer<CChar>) {
    let food = String(cString: food), who = String(cString: who)
    onMain { who.isEmpty ? play?.pick(food) : play?.drop(food, on: who) }
}

/// 点了空地（dp）：返回 1 就是有小动物过去了。
@_cdecl("cw_play_call")
public func playCall(_ x: Float, _ y: Float) -> Int32 { onMain { play?.call(to: SIMD2(x, y)) == true ? 1 : 0 } }

/// 点到了第 slot 格的那件，先是惊喜的 GiftStage.room 格，后面是菜地的：返回 1 就是办了，不用再管。
@_cdecl("cw_gift_tap")
public func giftTap(_ slot: Int32) -> Int32 {
    let slot = Int(slot)
    return onMain { (slot < GiftStage.room ? play?.tappedGift(slot) : play?.tappedFarm(slot - GiftStage.room)) == true ? 1 : 0 }
}

/// 第 slot 格的模型做好了，可以动了。
@_cdecl("cw_gift_made")
public func giftMade(_ slot: Int32) {
    let slot = Int(slot)
    onMain { slot < GiftStage.room ? play?.gifts?.isMade(slot) : play?.farm?.isMade(slot - GiftStage.room) }
}

/// 惊喜画好了，也存好了、贴上了：打开它。
@_cdecl("cw_gift_painted")
public func giftPainted(_ id: UnsafePointer<CChar>) {
    let id = String(cString: id)
    onMain { play?.gifts?.painted(id) }
}

// MARK: 种菜（Port/Farm.swift）

/// 种子盘子里点了 word。
@_cdecl("cw_farm_choose")
public func farmChoose(_ word: UnsafePointer<CChar>) {
    let word = String(cString: word)
    onMain { play?.farm?.choose(word) }
}

/// 种的画好了，也存好了；color 是用得最多的颜色，没有就空着。
@_cdecl("cw_farm_painted")
public func farmPainted(_ id: UnsafePointer<CChar>, _ color: UnsafePointer<CChar>) {
    let id = String(cString: id), color = String(cString: color)
    onMain { play?.farm?.painted(id, color: color.isEmpty ? nil : color) }
}

/// 自动试玩用：地里能摘的、正被要的在第几格；wrong 不是 0 就故意拿别的。没有是 -1。
@_cdecl("cw_farm_demo")
public func farmDemo(_ wrong: Int32) -> Int32 { onMain { Int32(play?.farm?.demoSlot(wrong: wrong != 0).map { $0 + GiftStage.room } ?? -1) } }

// MARK: 开口说、教小熊（Port/Talking.swift）

/// 点了二选一里的一样、包裹、一滴颜料。
@_cdecl("cw_talk_choose")
public func talkChoose(_ word: UnsafePointer<CChar>) {
    let word = String(cString: word)
    onMain { play?.talking.choose(word) }
}

/// 麦克风听到的：几种听写结果，一行一种，没有就是空的；这一小段多大声（0–1）、几秒。
@_cdecl("cw_talk_hear")
public func talkHear(_ lines: UnsafePointer<CChar>, _ loud: Float, _ seconds: Double) {
    let lines = String(cString: lines).split(separator: "\n").map(String.init)
    onMain { if play?.games.talk.hear(lines) != true { play?.talking.hear(lines, loud: loud, seconds: seconds) } }
}

/// 自动试玩用：马上演 what（jump、call、choose、guess、teach）。
@_cdecl("cw_talk_try")
public func talkTry(_ what: UnsafePointer<CChar>) {
    let what = String(cString: what)
    onMain { play?.tryTalk(what) }
}

// MARK: 穿衣服（Port/Wearing.swift）

/// 世界装好了。have 是有哪些衣服的模型："rabbit/cap,rabbit/dress"。
@_cdecl("cw_wear_enter")
public func wearEnter(_ have: UnsafePointer<CChar>) {
    let have = Set(String(cString: have).split(separator: ",").map(String.init))
    onMain { play?.wearing.enter(have) }
}

/// 正在改这一件。
@_cdecl("cw_wear_edit")
public func wearEdit(_ garment: UnsafePointer<CChar>) {
    let garment = String(cString: garment)
    onMain { play?.wearing.edited(garment) }
}

/// 画好了一件，print 是新编的号。返回 1 就把这张画存成这一版。
@_cdecl("cw_wear_painted")
public func wearPainted(_ garment: UnsafePointer<CChar>, _ print: UnsafePointer<CChar>, _ color: UnsafePointer<CChar>, _ isNew: Int32) -> Int32 {
    let garment = String(cString: garment), print = String(cString: print), color = String(cString: color)
    return onMain { play?.wearing.painted(garment, print: print, color: color.isEmpty ? nil : color, isNew: isNew != 0) == true ? 1 : 0 }
}

/// 点了挂着的一件。返回 1 就把现在的画存成 print 这一版。
@_cdecl("cw_wear_tap")
public func wearTap(_ garment: UnsafePointer<CChar>, _ print: UnsafePointer<CChar>) -> Int32 {
    let garment = String(cString: garment), print = String(cString: print)
    return onMain { play?.tappedGarment(garment, print: print) == true ? 1 : 0 }
}

/// 衣柜里点了一版，空的是脱下来。
@_cdecl("cw_wear_choose")
public func wearChoose(_ print: UnsafePointer<CChar>) {
    let print = String(cString: print)
    onMain { play?.wearing.choose(print) }
}

// MARK: 涂色时陪聊（Port/PaintTalk.swift）

@MainActor private var paintTalk: PaintTalk?
/// 两句隔多久，换一张画也接着用。
@MainActor private var paintWait: Double?

/// 打开画板；element 空着就是不陪了。
@_cdecl("cw_chat_start")
public func chatStart(_ world: UnsafePointer<CChar>, _ element: UnsafePointer<CChar>) {
    let world = String(cString: world), element = String(cString: element)
    onMain {
        if let old = paintTalk { paintWait = old.wait }
        paintTalk = element.isEmpty ? nil : teacher.flatMap { PaintTalk($0, world: world, element: element, wait: paintWait) }
    }
}

/// 她涂完一下；region -1：擦了、撤销了。
@_cdecl("cw_chat_painted")
public func chatPainted(_ region: Int32, _ color: UnsafePointer<CChar>) {
    let color = String(cString: color)
    onMain { paintTalk?.painted(region < 0 ? nil : Int(region), color: color) }
}

/// 有话说就给一句。fills：{"哪一块": "#颜色"}。
@_cdecl("cw_chat_next")
public func chatNext(_ isDrawing: Int32, _ isTalking: Int32, _ fills: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let fills = (try? JSONDecoder().decode([String: String].self, from: Data(String(cString: fills).utf8))) ?? [:]
    return json(onMain { paintTalk?.next(isDrawing: isDrawing != 0, isTalking: isTalking != 0, fills: fills) })
}

/// 镜头要躲开的：一样布景的三角形（世界里的坐标，九个数一个），一样样给；id 空着就算出来，要一秒左右。这两步都在后台叫。
private final class Pieces: @unchecked Sendable {
    let lock = NSLock()
    var all: [(id: String, corners: [SIMD3<Float>])] = [], made: CameraField?
}
private let pieces = Pieces()

@_cdecl("cw_field_add")
public func fieldAdd(_ id: UnsafePointer<CChar>, _ corners: UnsafePointer<Float>, _ count: Int32) {
    let points = stride(from: 0, to: Int(count) - 2, by: 3).map { SIMD3<Float>(corners[$0], corners[$0 + 1], corners[$0 + 2]) }
    pieces.lock.withLock { pieces.all.append((String(cString: id), points)) }
}

/// grounds：哪几样是地面，逗号隔开。
@_cdecl("cw_field_make")
public func fieldMake(_ grounds: UnsafePointer<CChar>) {
    let grounds = Set(String(cString: grounds).split(separator: ",").map(String.init))
    let all = pieces.lock.withLock { () -> [(id: String, corners: [SIMD3<Float>])] in
        defer { pieces.all = [] }
        return pieces.all
    }
    let field = CameraField(all.map { CameraField.Piece(corners: $0.corners, isGround: grounds.contains($0.id)) })
    pieces.lock.withLock { pieces.made = field }
}

/// 算好的给正开着的世界用。
@_cdecl("cw_field_use")
public func fieldUse() {
    let field = pieces.lock.withLock { () -> CameraField? in
        defer { pieces.made = nil }
        return pieces.made
    }
    onMain { life?.field = field }
}

/// 量哪几样：不在天上、不飘的布景；后面是哪几样是地面。
@_cdecl("cw_field_what")
public func fieldWhat() -> UnsafeMutablePointer<CChar>? {
    json(onMain { () -> [[String]]? in
        life.map { life in
            let all = life.acting.world.pack.elements.filter { $0.kind == .scenery && $0.motion != "drift" && !$0.isInTheSky }
            return [all.map(\.id), all.filter { $0.place == .ground }.map(\.id)]
        }
    })
}

// MARK: 小玩法（Port/Games.swift、Port/Stage.swift）

@MainActor private var stage = Stage()

/// 台上看得见的东西，每件 Stage.width 个数，写进 out；还回一共几个数，装不下是负的（要这么大）。每帧在 cw_life_step 后面叫。
@_cdecl("cw_stage")
public func stageStep(_ out: UnsafeMutablePointer<Float>, _ room: Int32) -> Int32 {
    onMain {
        guard let root = life?.acting.world.root, !root.children.isEmpty else { return 0 }
        let all = stage.frame(root)
        guard all.count <= Int(room) else { return -Int32(all.count) }
        out.update(from: all, count: all.count)
        return Int32(all.count)
    }
}

/// 第一次见到的形状是什么样。
@_cdecl("cw_stage_shape")
public func stageShape(_ id: Int32) -> UnsafeMutablePointer<CChar>? { json(onMain { stage.shape(Int(id)) }) }

/// 各个世界里涂好的（JSON："世界/元素" 到颜色）。
@_cdecl("cw_painted")
public func setPainted(_ all: UnsafePointer<CChar>) {
    let all = (try? JSONDecoder().decode([String: String].self, from: Data(String(cString: all).utf8))) ?? [:]
    onMain { teacher?.painted = all }
}

/// 一张画（Stage.swift 的 key）竖着占最长一边的几成。
@_cdecl("cw_tall")
public func setTall(_ key: UnsafePointer<CChar>, _ share: Float) {
    let key = String(cString: key)
    onMain { Toy.tall[key] = share }
}

/// 点在画面上哪一处（dp），底下是哪样东西（没有就空着）。返回 1 就是台上的，办了。
@_cdecl("cw_game_touch")
public func gameTouch(_ x: Float, _ y: Float, _ id: UnsafePointer<CChar>) -> Int32 {
    let id = String(cString: id)
    return onMain { play?.games.touched(at: CGPoint(x: CGFloat(x), y: CGFloat(y)), over: id.isEmpty ? nil : id) == true ? 1 : 0 }
}

/// 下面那一排点了 id。
@_cdecl("cw_game_pick")
public func gamePick(_ id: UnsafePointer<CChar>) {
    let id = String(cString: id)
    onMain { play?.games.pick(id) }
}

/// 第 piece 块拼图松手在 x y（板子边长算 1）。返回 1 是放对了。
@_cdecl("cw_game_drop")
public func gameDrop(_ piece: Int32, _ x: Double, _ y: Double) -> Int32 {
    onMain { play?.games.drop(Int(piece), at: SIMD2(x, y)) == true ? 1 : 0 }
}

/// 随便画的：take 0 拿一张白纸，还回编号；1 是 id 那张画好了；2 是停在这儿的有哪些；3 是那些的墨迹都给了。
@_cdecl("cw_draw")
public func draw(_ what: Int32, _ id: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let id = String(cString: id)
    return json(onMain { () -> [String]? in
        guard let games = play?.games else { return nil }
        switch what {
        case 0: return games.draft().map { [$0] }
        case 1: games.drawn(id)
        case 2: return games.parked
        default: games.world?.hasRendered = true
        }
        return []
    })
}

/// 她随便画的一张的墨迹：Puff 那么多格，每格 0 到 1；colors 是用得最多的几种颜色，三个数一种。
@_cdecl("cw_ink")
public func setInk(_ id: UnsafePointer<CChar>, _ ink: UnsafePointer<Float>, _ count: Int32, _ colors: UnsafePointer<Float>, _ many: Int32) {
    let id = String(cString: id), ink = Array(UnsafeBufferPointer(start: ink, count: Int(count)))
    let numbers = Array(UnsafeBufferPointer(start: colors, count: Int(many)))
    let all = stride(from: 0, to: numbers.count - 2, by: 3).map { SIMD3<Float>(numbers[$0], numbers[$0 + 1], numbers[$0 + 2]) }
    onMain { DrawnInk.known[id] = DrawnInk(id: id, ink: ink, colors: all) }
}

/// 她涂的一样东西（"art:世界/元素"）抽的点：四个数一个，第几块、红、绿、蓝（0 到 255）。照镜子时说颜色用。
@_cdecl("cw_dots")
public func setDots(_ key: UnsafePointer<CChar>, _ dots: UnsafePointer<Int32>, _ count: Int32) {
    let key = String(cString: key)
    var all: [Int: [SIMD3<Int>]] = [:]
    for i in stride(from: 0, to: Int(count) - 3, by: 4) { all[Int(dots[i]), default: []].append(SIMD3(Int(dots[i + 1]), Int(dots[i + 2]), Int(dots[i + 3]))) }
    let made = all
    onMain { MirrorPlay.known[key] = made }
}

/// 自动试玩用：what 空着是替她做一步（wrong 不是 0 就故意做错），不空是开始玩这一样；返回 1 是正玩着。
@_cdecl("cw_game_demo")
public func gameDemo(_ what: UnsafePointer<CChar>, _ wrong: Int32) -> Int32 {
    let what = String(cString: what)
    return onMain {
        guard let games = play?.games else { return 0 }
        if what.isEmpty { games.demoStep(wrong: wrong != 0) } else { _ = games.demoStart(what) }
        return games.isPlaying ? 1 : 0
    }
}

// MARK: 和小动物聊天（Port/Chatting.swift）

/// 现在什么样、要 Kotlin 做什么。
@_cdecl("cw_buddy_news")
public func buddyNews() -> UnsafeMutablePointer<CChar>? { json(onMain { ChatDesk.shared.news() }) }

/// 她按了、Kotlin 做完了、家长选了；body 是 ChatDesk.Told。
@_cdecl("cw_buddy_tell")
public func buddyTell(_ what: UnsafePointer<CChar>, _ body: UnsafePointer<CChar>) {
    let what = String(cString: what), body = Data(String(cString: body).utf8)
    guard let told = try? JSONDecoder().decode(ChatDesk.Told.self, from: body) else { return }
    onMain { ChatDesk.shared.tell(what, told) }
}

/// 家长中心那一栏。
@_cdecl("cw_buddy_page")
public func buddyPage() -> UnsafeMutablePointer<CChar>? { json(onMain { ChatDesk.shared.page() }) }

// MARK: 家长中心（Port/Parent.swift）

@_cdecl("cw_report")
public func report(_ awake: Int32) -> UnsafeMutablePointer<CChar>? { json(onMain { teacher?.report(awake: Int(awake)) }) }

/// 「我的创作」里一个世界多出来的那些画。
@_cdecl("cw_works")
public func works(_ world: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let world = String(cString: world)
    return json(onMain { teacher.flatMap { teacher in teacher.pack(world).map(teacher.works) } })
}

/// 什么时候说中文（off、needed、always），朗读关没关。
@_cdecl("cw_choose")
public func choose(_ chinese: UnsafePointer<CChar>, _ silent: Int32) {
    let chinese = ChineseHelp(rawValue: String(cString: chinese)) ?? .needed
    onMain {
        teacher?.help = chinese
        teacher?.isSilent = silent != 0
    }
}

@_cdecl("cw_unlock_all")
public func unlockAll() { onMain { teacher?.unlockAll() } }

@_cdecl("cw_forget")
public func forget() {
    onMain {
        teacher?.forget()
        ChatDesk.shared.buddy.forget()
    }
}

// MARK: 我的小岛（Port/Isle.swift）

@MainActor private var isle: Isle?

/// 打开小岛。painted 是她涂好的东西 "世界/元素" 和用得最多的颜色（JSON）；taught 是小手示范过几次。还回要准备的画纸、小动物、带来的东西。
@_cdecl("cw_isle_open")
public func isleOpen(_ painted: UnsafePointer<CChar>, _ taught: Int32) -> UnsafeMutablePointer<CChar>? {
    let painted = (try? JSONDecoder().decode([String: String].self, from: Data(String(cString: painted).utf8))) ?? [:]
    return json(onMain { () -> Isle.Opening? in
        guard let teacher else { return nil }
        let folder = teacher.closets?.deletingLastPathComponent().appendingPathComponent("_island", isDirectory: true)
        isle = Isle(teacher: teacher, folder: folder, painted: painted, taught: Int(taught))
        return isle?.opening
    })
}

@_cdecl("cw_isle_close")
public func isleClose() {
    onMain {
        isle?.close()
        isle = nil
    }
}

/// 一只小动物的模型装好了，box 是量出来的最小、最大三个数。返回 1 就是住下了，每帧照住下的次序给数。
@_cdecl("cw_isle_welcome")
public func isleWelcome(_ key: UnsafePointer<CChar>, _ box: UnsafePointer<Float>) -> Int32 {
    let key = String(cString: key)
    let box = BoundingBox(min: SIMD3<Float>(box[0], box[1], box[2]), max: SIMD3<Float>(box[3], box[4], box[5]))
    return onMain { isle?.welcome(key, box: box) == true ? 1 : 0 }
}

@_cdecl("cw_isle_size")
public func isleSize(_ width: Float, _ height: Float) { onMain { isle?.scene.resize(width, height) } }

/// 走一帧，见 Isle.step。
@_cdecl("cw_isle_step")
public func isleStep(_ dt: Float, _ out: UnsafeMutablePointer<Float>, _ room: Int32) -> Int32 {
    onMain {
        guard let all = isle?.step(dt), all.count <= Int(room) else { return 0 }
        out.update(from: all, count: all.count)
        return Int32(all.count)
    }
}

@_cdecl("cw_isle_next")
public func isleNext() -> UnsafeMutablePointer<CChar>? { onMain { isle?.next() }.flatMap { json($0) } }

/// 第 id 件的网格，只给一次：点数、角数、位置、朝向、贴图，再是三角形。用完要 free。
@_cdecl("cw_isle_shape")
public func isleShape(_ id: Int32, _ count: UnsafeMutablePointer<Int32>) -> UnsafeMutablePointer<Float>? {
    onMain { () -> [Float]? in
        guard let s = isle?.scene.shape(Int(id)) else { return nil }
        var all: [Float] = [Float(s.positions.count), Float(s.indices.count)]
        all.reserveCapacity(2 + s.positions.count * 8 + s.indices.count)
        for v in s.positions { all += [v.x, v.y, v.z] }
        for v in s.normals { all += [v.x, v.y, v.z] }
        for v in s.uvs { all += [v.x, v.y] }
        for i in s.indices { all.append(Float(i)) }
        return all
    }.map { all in
        count.pointee = Int32(all.count)
        let out = UnsafeMutableRawPointer(malloc(all.count * 4)!).bindMemory(to: Float.self, capacity: all.count)
        out.update(from: all, count: all.count)
        return out
    }
}

@_cdecl("cw_isle_touch")
public func isleTouch(_ kind: Int32, _ finger: Int32, _ x: Float, _ y: Float, _ time: Double) {
    onMain { if let kind = Life.Touch(rawValue: kind) { isle?.touch(kind, finger: finger, at: SIMD2(x, y), time: time) } }
}

/// 从托盘拖：what 0 跟着手指，1 松手放好，2 不要了。
@_cdecl("cw_isle_carry")
public func isleCarry(_ kind: UnsafePointer<CChar>, _ x: Float, _ y: Float, _ what: Int32) {
    let kind = String(cString: kind)
    onMain { isle?.carry(kind, to: SIMD2(x, y), what: what) }
}

/// what：0 她忙完了，1 正忙着，2 锤子，3 看看屋里，4 看整座岛，5 转到另一边，6 撤销，7 画一张新花纹，8 给草地画，9 转、10 换颜色、11 敲掉（浮着的三个按钮），
/// 12 再听一遍要什么，13 选 text 这种，14 拿 text 这张花纹（空的是白的），15 拿 text 这样带来的，16 画了第一笔，
/// 17 画板收起来了（text 是用得最多的颜色）、18 收起来了但一笔也没画，19 手里的不算了，20 马上来要东西（自动试玩）。
@_cdecl("cw_isle_tell")
public func isleTell(_ what: Int32, _ text: UnsafePointer<CChar>) {
    let text = String(cString: text)
    onMain {
        guard let isle else { return }
        switch what {
        case 0, 1: isle.isBusy = what == 1
        case 2: isle.hammer()
        case 3: isle.peek()
        case 4: isle.toggleWide()
        case 5: isle.scene.walkAround()
        case 6: isle.undo()
        case 7: isle.paintNew()
        case 8: isle.paintGround()
        case 9: isle.turnRing()
        case 10: isle.brushRing()
        case 11: isle.removeRing()
        case 12: isle.repeatWish()
        case 13: isle.choose(text)
        case 14: isle.hold(skin: text.isEmpty ? nil : text)
        case 15: isle.hold(thing: text)
        case 16: isle.drew()
        case 17, 18: isle.painted(color: text.isEmpty ? nil : text, isBlank: what == 18)
        case 19: isle.letGo()
        default: isle.makeWish()
        }
    }
}

/// 托盘里的小图。dots 是 256 见方的花纹，每个点四个字节（红绿蓝和多实）；写回 192 见方的一张。在后台线上叫也可以。返回 0 是没画成。
@_cdecl("cw_isle_icon")
public func isleIcon(_ kind: UnsafePointer<CChar>, _ dots: UnsafePointer<UInt8>, _ out: UnsafeMutablePointer<UInt8>) -> Int32 {
    guard let kind = IslandKind(rawValue: String(cString: kind)) else { return 0 }
    let picture = Array(UnsafeBufferPointer(start: dots, count: IslandIcon.grain * IslandIcon.grain * 4))
    guard let icon = IslandIcon.paint(kind, picture, side: 192) else { return 0 }
    out.update(from: icon, count: icon.count)
    return 1
}
