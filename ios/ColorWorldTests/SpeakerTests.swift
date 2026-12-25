import XCTest
@testable import ColorWorld

/// 说话人：声音、头像、嘴、泡泡是一整套，被打断、两个角色接着说都不能错位。
@MainActor
final class SpeakerTests: XCTestCase {
    /// 假的声音：由测试决定什么时候出声、什么时候说完。
    private final class FakeSource: LineSource {
        var lines: [SpokenLine] = []
        var starts: [@MainActor () -> Void] = [], ends: [@MainActor () -> Void] = []
        var stops = 0
        var knows: (SpokenLine) -> Bool = { _ in true }
        var mouth: Float = 0.8

        func play(_ line: SpokenLine, onStart: @escaping @MainActor () -> Void, onEnd: @escaping @MainActor () -> Void) -> Bool {
            guard knows(line) else { return false }
            lines.append(line)
            starts.append(onStart)
            ends.append(onEnd)
            return true
        }

        func stop() { stops += 1 }
    }

    /// 等到条件成立，最多 3 秒。
    private func until(_ isReady: () -> Bool) async {
        for _ in 0..<300 where !isReady() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    private func make() -> (voice: Voice, source: FakeSource, seen: () -> [Speaker?]) {
        let voice = Voice(), source = FakeSource()
        voice.sources = [source]
        final class Box { var all: [Speaker?] = [] }
        let box = Box()
        voice.onTurn = { box.all.append($0?.speaker) }
        return (voice, source, { box.all })
    }

    func testAvatarChangesOnlyWhenTheSoundReallyStarts() async {
        let (voice, source, seen) = make()
        voice.say("Hello!", as: .role("rabbit"))
        await until { source.lines.count == 1 }
        XCTAssertEqual(seen(), [], "还没出声，头像先不换")
        XCTAssertEqual(voice.mouth, 0)
        source.starts[0]()
        XCTAssertEqual(seen(), [.role("rabbit")])
        XCTAssertEqual(voice.mouth, 0.8)
        source.ends[0]()
        XCTAssertEqual(seen(), [.role("rabbit"), nil], "说完换回主播")
        XCTAssertEqual(voice.mouth, 0)
    }

    /// 兔子说到一半，点了别的：兔子闭嘴，主播一出声就直接换过去；兔子那边晚到的「说完了」不算。
    func testInterruptedSpeakerNeverComesBack() async {
        let (voice, source, seen) = make()
        voice.say("I want an apple!", chinese: "我想吃苹果！", as: .role("rabbit"))
        await until { source.lines.count == 1 }
        source.starts[0]()
        voice.say("Tree!")
        XCTAssertEqual(source.stops, 1)
        XCTAssertEqual(voice.mouth, 0, "被打断的马上闭嘴")
        await until { source.lines.count == 2 }
        XCTAssertEqual(source.lines[1].text, "Tree!", "兔子没说的中文不要了")
        source.ends[0]()
        source.starts[0]()
        XCTAssertEqual(seen(), [.role("rabbit")])
        source.starts[1]()
        XCTAssertEqual(seen(), [.role("rabbit"), .host], "直接换人，中间不空")
        source.ends[1]()
        XCTAssertEqual(seen(), [.role("rabbit"), .host, nil])
    }

    func testTwoRolesTakeTurns() async {
        let (voice, source, seen) = make()
        voice.say("Hello, cat!", as: .role("dog"))
        voice.say("Hello, dog!", as: .role("cat"), interrupts: false)
        await until { source.lines.count == 1 }
        source.starts[0]()
        source.ends[0]()
        XCTAssertEqual(seen(), [.role("dog")], "后面还有人要说，先不换回主播")
        await until { source.lines.count == 2 }
        source.starts[1]()
        source.ends[1]()
        XCTAssertEqual(seen(), [.role("dog"), .role("cat"), nil])
    }

    /// 没换人说中文时，英文和后面的中文是同一个人、同一次开口。
    func testChineseKeepsTheSameSpeaker() async {
        let (voice, source, _) = make()
        voice.say("Yummy!", chinese: "真好吃！", as: .role("dog"))
        await until { source.lines.count == 1 }
        source.starts[0]()
        voice.addChinese("谢谢！", as: .role("dog"))
        source.ends[0]()
        await until { source.lines.count == 2 }
        source.ends[1]()
        await until { source.lines.count == 3 }
        XCTAssertEqual(Set(source.lines.map(\.cue)).count, 1)
        XCTAssertEqual(Set(source.lines.map(\.speaker)), [.role("dog")])
        XCTAssertEqual(source.lines.map(\.language), [.english, .chinese, .chinese])
    }

    /// 动物说英文，主播接着说中文：主播出声时头像换过去，中间不空。
    func testHostRetellsInChinese() async {
        let (voice, source, seen) = make()
        voice.say("I want an apple!", chinese: "兔子想吃苹果！", as: .role("rabbit"), helper: (.host, UUID()))
        await until { source.lines.count == 1 }
        source.starts[0]()
        source.ends[0]()
        await until { source.lines.count == 2 }
        XCTAssertEqual(seen(), [.role("rabbit")], "主播还没出声，头像先不换")
        source.starts[1]()
        source.ends[1]()
        XCTAssertEqual(source.lines.map(\.speaker), [.role("rabbit"), .host])
        XCTAssertEqual(source.lines.map(\.language), [.english, .chinese])
        XCTAssertEqual(Set(source.lines.map(\.cue)).count, 2)
        XCTAssertEqual(seen(), [.role("rabbit"), .host, nil])
    }

    /// 等着转述时离开了小动物：不用说了。
    func testLeavingCancelsTheRetelling() async {
        let (voice, source, _) = make()
        voice.say("I want an apple!", chinese: "兔子想吃苹果！", after: 0.2, as: .role("rabbit"), helper: (.host, UUID()))
        await until { source.lines.count == 1 }
        source.starts[0]()
        source.ends[0]()
        voice.stopRoles()
        try? await Task.sleep(nanoseconds: 700_000_000)
        XCTAssertEqual(source.lines.count, 1)
    }

    /// 主播正在转述时离开了小动物：马上停。
    func testLeavingStopsTheRetelling() async {
        let (voice, source, seen) = make()
        voice.say("Teacher! Help me!", chinese: "小熊说：小老师，帮帮我！", as: .role("bear"), helper: (.host, UUID()))
        await until { source.lines.count == 1 }
        source.starts[0]()
        source.ends[0]()
        await until { source.lines.count == 2 }
        source.starts[1]()
        voice.stopRoles()
        XCTAssertFalse(voice.isBusy)
        XCTAssertEqual(seen(), [.role("bear"), .host, nil])
    }

    /// 离开画面：小动物的话停下，主播的照说。
    func testLeavingStopsRolesButNotTheHost() async {
        let (voice, source, seen) = make()
        voice.say("Tree!")
        await until { source.lines.count == 1 }
        voice.stopRoles()
        XCTAssertEqual(source.stops, 0)
        source.starts[0]()
        voice.say("Hi!", as: .role("cat"))
        await until { source.lines.count == 2 }
        source.starts[1]()
        voice.stopRoles()
        XCTAssertEqual(seen(), [.host, .role("cat"), nil])
        voice.say("Hi!", as: .role("cat"))
        voice.enabled = false
        try? await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(source.lines.count, 2, "关掉声音，还没出声的也不说了")
    }

    /// 没有预录这句，就用后面的来源说。
    func testFallsBackToTheNextSource() async {
        let (voice, recorded, _) = make()
        let system = FakeSource()
        system.mouth = 0.3
        recorded.knows = { $0.text == "Hello!" }
        voice.sources = [recorded, system]
        voice.say("Apple!")
        await until { system.lines.count == 1 }
        system.starts[0]()
        XCTAssertEqual(recorded.lines.count, 0)
        XCTAssertEqual(voice.mouth, 0.3, "嘴跟着真的在说的那个")
    }

    func testEveryoneSoundsDifferentFromTheHost() {
        let cast = Cast()
        XCTAssertEqual(cast.sound(of: .role("rabbit")), cast.sound(of: .role("rabbit")))
        for id in ["rabbit", "cat", "dog", "a-new-friend"] {
            XCTAssertGreaterThan(cast.sound(of: .role(id)).pitch, cast.sound(of: .host).pitch + 0.1)
        }
    }

    func testMouthOpensAndCloses() {
        XCTAssertEqual(Lips.open(at: -1, letters: 5), 0)
        XCTAssertEqual(Lips.open(at: 9, letters: 5), 0, "念完就合上")
        let line = SpokenLine(cue: UUID(), text: "I want an apple!", language: .english, speaker: .host, sound: Cast.hostSound)
        let all = stride(from: 0.0, to: line.seconds, by: 0.01).map { Lips.open(at: $0, in: line) }
        XCTAssertTrue(all.allSatisfy { (0...1).contains($0) })
        XCTAssertGreaterThan(all.max() ?? 0, 0.9)
        XCTAssertGreaterThan(all.filter { $0 < 0.1 }.count, 5, "词和词之间要合上")
    }

    func testBadCastNumbersAreIgnored() throws {
        let json = #"{"roles": {"cat": {"face": [0.5, 0.4], "mouth": [0.5, 0.5, 0.1, 2], "voice": {"pitch": 9, "rate": 0.4}}, "dog": {"voice": {"pitch": 1, "rate": 0.4, "name": "dog-1"}}}}"#
        let cast = try JSONDecoder().decode(Cast.self, from: Data(json.utf8))
        XCTAssertEqual(cast.look(of: .role("cat")), Cast.Role())
        XCTAssertEqual(cast.sound(of: .role("dog")).name, "dog-1")
        XCTAssertEqual(Cast(host: Cast.Role(mouth: [0.5, 0.5, 0.1, 0.1])).adding(cast).look(of: .host)?.mouth?.count, 4, "世界没写主播就用共用的")
    }

    func testMouthStaysOnTheFaceAfterCropping() {
        let box = Portrait.crop(face: [0.2, 0.4, 0.6], width: 1600, height: 1200)
        XCTAssertEqual(box, CGRect(x: 0, y: 120, width: 720, height: 720), "脸靠边时方块推回画里")
        let mouth = Portrait.Mouth([0.1, 0.4, 0.09, 0.06], in: box, width: 1600, height: 1200)
        XCTAssertEqual(mouth.x, 160.0 / 720, accuracy: 0.001)
        XCTAssertEqual(mouth.y, 0.5, accuracy: 0.001)
    }

    /// 每个世界的每只动物都有脸、有嘴，嘴在脸里面，声音和主播不一样，彼此也不一样。
    func testBundledCastIsComplete() {
        XCTAssertNotNil(Cast.bundled.look(of: .host)?.mouth)
        for pack in WorldPack.bundled() {
            let cast = Cast.bundled.adding(Cast.load(pack.url("cast.json")))
            let actors = pack.elements.filter { $0.kind == .actor }.map(\.id)
            for id in actors {
                let look = cast.look(of: .role(id))
                guard let face = look?.face, let m = look?.mouth else { XCTFail("\(pack.id) 的 \(id) 没写脸和嘴"); continue }
                let mouth = Portrait.Mouth(m, in: Portrait.crop(face: face, width: 1600, height: 1200), width: 1600, height: 1200)
                XCTAssertTrue((0.05...0.95).contains(mouth.x) && (0.05...0.95).contains(mouth.y), "\(id) 的嘴在头像外面")
                XCTAssertNotEqual(cast.sound(of: .role(id)), cast.sound(of: .host), id)
            }
            XCTAssertEqual(Set(actors.map { "\(cast.sound(of: .role($0)))" }).count, actors.count, "\(pack.id) 里有两只声音一样")
        }
    }
}
