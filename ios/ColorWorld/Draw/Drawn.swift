import Foundation

/// 她在白纸上随便画的一样东西。是什么由她选的玩法定：选吃就吃，选坐就坐，不猜，也不说画得像不像。
struct Drawn: Codable, Equatable, Identifiable {
    var id = UUID().uuidString
    let world: String
    var made = Date()
    /// 什么时候画好的；还没画好是 nil，下次接着画。
    var done: Date?
    /// 停在世界里的哪儿 [x, z]；吃掉了、收走了是 nil，画还在「我的创作」里。
    var parked: [Float]?

    /// 世界里最多停几样，多了先收走最早的。
    static let most = 3
}

/// 这时候说的话：都用别处已经在说的词。
@MainActor
enum Drawing {
    static let wow = Wish.Line(en: "Wow! Look!", zh: "哇！快看！", retold: "哇！快看！", key: "draw:wow")
    static let yummy = Tasting.end
    static let go = Balloons.go
    static let thanks = Balloons.thanks
}
