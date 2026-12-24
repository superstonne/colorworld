import Foundation

/// 家长选的中文帮助。英文永远先说，中文只跟在后面。
enum ChineseHelp: String, CaseIterable {
    /// 只说英文
    case off
    /// 新词和卡住时才说
    case needed
    /// 每次都说
    case always
}

/// 说完一个英文词以后，中文什么时候说。
enum ChineseTiming: Equatable {
    /// 不说
    case silent
    /// 紧跟在英文后面
    case now
    /// 停几秒，孩子没反应再说
    case later
}

extension WordRecord {
    /// 新词头几次紧跟着说中文。
    static let introductions = 2

    /// 最近一次点错了，或者靠提示才点对：以前会，现在可能忘了。
    var isShaky: Bool {
        misses > 0 || (trials.last.map { !$0.correct || $0.hinted } ?? false)
    }

    /// again：孩子又点了一下同一个东西，是在问「这是什么」。
    static func chinese(for record: WordRecord?, help: ChineseHelp, again: Bool) -> ChineseTiming {
        if help == .off { return .silent }
        if help == .always || again { return .now }
        let r = record ?? WordRecord()
        if r.level >= .m4 { return r.isShaky ? .later : .silent }
        return (r.introduced ?? 0) < introductions ? .now : .later
    }
}
