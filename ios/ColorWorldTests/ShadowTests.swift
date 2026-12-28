import RealityKit
import XCTest
@testable import ColorWorld

/// 脚下叠着的几张薄片：地上的大影子、动物的影子片、没涂时的柔光。不能抢着显示，不然脚下一圈在闪。
@MainActor
final class ShadowTests: XCTestCase {
    private func sheets(_ e: Entity) -> [Entity] {
        (e.name.hasPrefix("shadow_") && e.components.has(ModelComponent.self) ? [e] : []) + e.children.flatMap(sheets)
    }

    private func writes(_ e: Entity) -> Bool {
        (e.components[ModelComponent.self]?.materials ?? []).contains {
            ($0 as? PhysicallyBasedMaterial)?.writesDepth ?? ($0 as? UnlitMaterial)?.writesDepth ?? false
        }
    }

    /// 每个世界、每只动物：影子片不挡别的薄片，离地上的大影子至少 1 厘米；重上一遍色不会越抬越高。
    func testFootShadesStayClearOfTheGround() async throws {
        var seen = 0, raw: Set<String> = []
        for pack in WorldPack.bundled() {
            let scene = try await Entity(contentsOf: pack.url(pack.scene))
            Toon.apply(to: scene)
            let grounds = sheets(scene).filter { $0.name.hasPrefix("shadow_ground") }
            XCTAssertFalse(grounds.isEmpty, pack.id)
            XCTAssertFalse(grounds.contains(where: writes), pack.id)
            let low = grounds.flatMap { ground in
                (ground.components[ModelComponent.self]?.mesh.contents.models.flatMap { $0.parts.flatMap { $0.positions.elements } } ?? []).map { ground.convert(position: $0, to: nil) }
            }
            for element in pack.elements {
                guard let home = element.home, home.count == 3, let file = element.file else { continue }
                let model = try await Entity(contentsOf: pack.url(file)), shades = sheets(model)
                let before = shades.map { $0.visualBounds(relativeTo: nil).center.y }
                for sheet in shades {
                    for m in sheet.components[ModelComponent.self]?.materials ?? [] { raw.insert("\(type(of: m)) 往深度里写：\(writes(sheet))") }
                }
                Toon.apply(to: model)
                for (sheet, old) in zip(shades, before) {
                    let name = "\(pack.id)/\(element.id)", y = sheet.visualBounds(relativeTo: nil).center.y
                    XCTAssertEqual(y - old, Toon.footLift, accuracy: 0.0005, "\(name) 没抬高")
                    XCTAssertFalse(writes(sheet), name)
                    XCTAssertEqual(sheet.components[ModelSortGroupComponent.self]?.order, 0, "\(name) 和柔光的先后没写死")
                    // 平地上的才比：坡上和水里的，影子片本来就不和它平行
                    let near = low.filter { hypot($0.x - home[0], $0.z - home[2]) < 0.3 && abs($0.y - home[1]) < 0.006 }
                    for p in near { XCTAssertGreaterThan(home[1] + y * Float(element.scale ?? 1) - p.y, 0.01, name) }
                    seen += near.isEmpty ? 0 : 1
                    Toon.apply(to: model)
                    XCTAssertEqual(sheet.visualBounds(relativeTo: nil).center.y, y, accuracy: 0.0001, "\(name) 又抬高了一次")
                }
            }
        }
        XCTAssertGreaterThan(seen, 20)
        // 查闪的原因用：没改过的薄片原来往不往深度里写
        var glow = UnlitMaterial(applyPostProcessToneMap: false)
        glow.blending = .transparent(opacity: 1.0)
        print("影子片原样：\(raw.sorted())；柔光原样往深度里写：\(glow.writesDepth)")
    }

    /// 没涂时脚下的柔光：几团在同一高度，叠在一起也不互相切掉。
    func testGlowsDoNotCutEachOther() throws {
        XCTAssertFalse(try XCTUnwrap(Mood.light(.white)).writesDepth)
        let root = Entity(), mood = Mood()
        mood.lightUp("rabbit", isAir: false, in: root)
        let glow = try XCTUnwrap(root.children.first)
        XCTAssertEqual(glow.components[ModelSortGroupComponent.self]?.order, 1)
        // 再高就会盖住脚底的描边，再低就埋进小路和影子片里
        XCTAssertGreaterThan(Mood.lift, Toon.footLift)
        XCTAssertLessThan(Mood.lift, 0.03)
    }
}
