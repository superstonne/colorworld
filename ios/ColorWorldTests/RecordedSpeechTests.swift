import XCTest
@testable import ColorWorld

@MainActor
final class RecordedSpeechTests: XCTestCase {
    /// 文件名要和 tools/voice-lines.py 算的一样，不然录好了也找不到。test_voice_lines.py 里是同样两个数。
    func testNumberMatchesTheTool() {
        XCTAssertEqual(RecordedSpeech.number("Find the rabbit.", language: .english), "8de3249b1f78963e")
        XCTAssertEqual(RecordedSpeech.number("rabbit", language: .english, slow: true), "8db77b2a32cd5cfd")
    }

    /// 没录的句子要让给系统朗读，不能不出声。
    func testMissingLineIsHandedOn() {
        let speech = RecordedSpeech(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let line = SpokenLine(cue: UUID(), text: "Not recorded!", language: .english, speaker: .role("rabbit"), sound: Cast.Sound(pitch: 1, rate: 0.4))
        XCTAssertFalse(speech.play(line, onStart: { XCTFail("没有录音不该出声") }, onEnd: { XCTFail("没有录音不该报说完") }))
        XCTAssertEqual(speech.mouth, 0)
    }

    /// 同一句话，每个人找自己的文件夹；cast.json 写了 name 就用 name。
    func testEverySpeakerHasTheirOwnVoice() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = RecordedSpeech.number("Yummy!", language: .english) + ".m4a"
        for who in ["host", "rabbit", "bear-voice"] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent(who), withIntermediateDirectories: true)
            try Data().write(to: folder.appendingPathComponent(who).appendingPathComponent(name))
        }
        let speech = RecordedSpeech(folder: folder)
        func voice(_ who: Speaker, _ named: String? = nil) -> String? {
            let line = SpokenLine(cue: UUID(), text: "Yummy!", language: .english, speaker: who, sound: Cast.Sound(pitch: 1, rate: 0.4, name: named))
            return speech.file(for: line)?.deletingLastPathComponent().lastPathComponent
        }
        XCTAssertEqual(voice(.host), "host")
        XCTAssertEqual(voice(.role("rabbit")), "rabbit")
        XCTAssertEqual(voice(.role("bear"), "bear-voice"), "bear-voice")
        XCTAssertNil(voice(.role("cat")))
        // 大家共用的声音录过这句：自己有的先用自己的，没有的用共用的
        try FileManager.default.createDirectory(at: folder.appendingPathComponent(RecordedSpeech.shared), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent(RecordedSpeech.shared).appendingPathComponent(name))
        XCTAssertEqual(voice(.role("cat")), RecordedSpeech.shared)
        XCTAssertEqual(voice(.role("rabbit")), "rabbit")
    }

    /// 整句没录就拆开放；test_voice_lines.py 里拆的是同样几句。
    func testUnrecordedSentenceIsPlayedInPieces() throws {
        XCTAssertEqual(RecordedSpeech.pieces("Look! A blue cat!"), ["Look!", "A blue cat!"])
        XCTAssertEqual(RecordedSpeech.pieces("Red, yellow, blue!"), ["Red!", "Yellow!", "Blue!"])
        XCTAssertEqual(RecordedSpeech.pieces("I'm a cat!"), [])
        XCTAssertEqual(RecordedSpeech.pieces("Put it in the box, please"), [])

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), shared = folder.appendingPathComponent(RecordedSpeech.shared)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        for text in ["Look!", "A blue cat!"] { try Data().write(to: shared.appendingPathComponent(RecordedSpeech.number(text, language: .english) + ".m4a")) }
        let speech = RecordedSpeech(folder: folder)
        func count(_ text: String) -> Int {
            speech.files(for: SpokenLine(cue: UUID(), text: text, language: .english, speaker: .host, sound: Cast.Sound(pitch: 1, rate: 0.4))).count
        }
        XCTAssertEqual(count("A blue cat!"), 1)
        XCTAssertEqual(count("Look! A blue cat!"), 2)
        XCTAssertEqual(count("Look! A red cat!"), 0, "差一段就整句交给系统朗读，不能一半一半")
    }

    /// 每天来的新朋友编号每次不同，也要找得到它那一种的录音；同一种每次声音一样。
    func testVisitorUsesTheVoiceOfItsKind() {
        var cast = Cast(roles: ["bear": Cast.Role(voice: Cast.Sound(pitch: 0.68, rate: 0.34))])
        for id in ["friend:1", "friend:2"] { cast.add(id, cast.visitor("bear")) }
        XCTAssertEqual(cast.sound(of: .role("friend:1")), Cast.Sound(pitch: 0.68, rate: 0.34, name: "bear"))
        XCTAssertEqual(cast.sound(of: .role("friend:1")), cast.sound(of: .role("friend:2")))
        XCTAssertEqual(cast.visitor("owl").voice?.name, "owl")
    }

    func testMouthFollowsLoudness() {
        XCTAssertEqual(RecordedSpeech.open(decibels: -60), 0)
        XCTAssertEqual(RecordedSpeech.open(decibels: -26), 0.5, accuracy: 0.01)
        XCTAssertEqual(RecordedSpeech.open(decibels: -5), 1)
    }
}
