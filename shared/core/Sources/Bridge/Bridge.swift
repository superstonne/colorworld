import CBridge
@testable import Core
import Foundation
#if canImport(Android)
import Android
#endif

/// 安卓打开一个世界要知道的：从哪看、有哪些东西、小动物站哪。都由共用的规则读出来，Kotlin 不自己解析内容包。
struct WorldLook: Encodable {
    struct Thing: Encodable {
        let id: String, isActor: Bool, sheet: String, keepsLook: Bool
        let home: [Float]?, heading: Float?, scale: Float?, idle: [Int]?
    }
    let name: String, en: String
    let target: [Float], distance: Float, pitch: Float, yaw: Float
    let things: [Thing]

    init(_ pack: WorldPack) {
        name = pack.name
        en = pack.en
        (target, distance, pitch, yaw) = (pack.camera.target, pack.camera.distance, pack.camera.pitch, pack.camera.yaw)
        things = pack.elements.map {
            Thing(id: $0.id, isActor: $0.kind == .actor, sheet: $0.sheet, keepsLook: $0.blank == "model",
                  home: $0.home, heading: $0.heading, scale: $0.scale, idle: $0.anims?["idle"])
        }
    }
}

@_cdecl("cw_world")
public func world(_ folder: UnsafePointer<CChar>, _ world: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let root = URL(fileURLWithPath: String(cString: folder), isDirectory: true).appendingPathComponent("worlds/" + String(cString: world), isDirectory: true)
    do {
        // 模型在 APK 里、不在这个文件夹，所以只读不查文件齐不齐
        let pack = try JSONDecoder().decode(WorldPack.self, from: Data(contentsOf: root.appendingPathComponent("world.json")))
        return strdup(String(decoding: try JSONEncoder().encode(WorldLook(pack)), as: UTF8.self))
    } catch {
        return strdup("{\"error\":\"world\"}")
    }
}

/// 画板上的几盒颜色，和 iPad 是同一张表。
@_cdecl("cw_colors")
public func colors() -> UnsafeMutablePointer<CChar>? {
    struct Box: Encodable { let name: String, colors: [Pot] }
    struct Pot: Encodable { let name: String, hex: String }
    let boxes = ColorBox.all.map { Box(name: $0.name, colors: $0.colors.map { Pot(name: $0.name, hex: $0.hex) }) }
    return strdup((try? JSONEncoder().encode(boxes)).map { String(decoding: $0, as: UTF8.self) } ?? "[]")
}
