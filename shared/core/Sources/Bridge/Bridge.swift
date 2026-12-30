import CBridge
@testable import Core
import Foundation
#if canImport(Android)
import Android
#endif

// 给 Kotlin 用的几个口。都只在安卓的主线程上叫，还回一段 JSON。

/// 安卓打开一个世界要知道的：从哪看、有哪些东西、小动物站哪。都由共用的规则读出来，Kotlin 不自己解析内容包。
struct WorldLook: Encodable {
    struct Thing: Encodable {
        let id: String, isActor: Bool, isHero: Bool, isBackdrop: Bool, isSky: Bool, sheet: String, keepsLook: Bool
        let home: [Float]?, heading: Float?, scale: Float?, idle: [Int]?, happy: [Int]?
    }
    let name: String, en: String
    let target: [Float], distance: Float, pitch: Float, yaw: Float
    let things: [Thing]

    init(_ pack: WorldPack) {
        name = pack.name
        en = pack.en
        (target, distance, pitch, yaw) = (pack.camera.target, pack.camera.distance, pack.camera.pitch, pack.camera.yaw)
        things = pack.elements.map {
            Thing(id: $0.id, isActor: $0.kind == .actor, isHero: pack.isHero($0.id), isBackdrop: $0.isBackdrop, isSky: $0.place == .sky,
                  sheet: $0.sheet, keepsLook: $0.blank == "model",
                  home: $0.home, heading: $0.heading, scale: $0.scale, idle: $0.anims?["idle"], happy: $0.anims?["happy"])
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
    onMain { teacher = Teacher(content: content, book: book) }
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
