import RealityKit

/// 每天的惊喜里的一件：门口的、种下的花、住下来的新朋友。怎么长、怎么跳在 World/Thing.swift。
@MainActor
final class DayThing: Thing {
    var gift: DayGift

    init(gift: DayGift, toy: Entity, size: Float, at: SIMD3<Float>, scale: Float) {
        self.gift = gift
        super.init(id: gift.id, toy: toy, size: size, at: at, scale: scale)
    }
}
