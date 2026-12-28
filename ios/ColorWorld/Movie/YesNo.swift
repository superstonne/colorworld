import Foundation

/// 她说的是「是」还是「不是」。听不清就是 nil，不猜。和界面无关，可以单独测试。
enum YesNo {
    static let yes: Set<String> = ["yes", "yeah", "yep", "yup", "yea"]
    static let no: Set<String> = ["no", "nope", "nah", "isn't", "isnt", "not"]
    /// 告诉耳朵可能会听到什么。
    static let words = ["Yes", "Yes, it is", "No", "No, it isn't"]

    /// 几种听写结果，靠前的更像。同一句里两边都有就当没听清。
    static func heard(_ lines: [String]) -> Bool? {
        for line in lines {
            let said = Set(line.lowercased().replacingOccurrences(of: "\u{2019}", with: "'").components(separatedBy: CharacterSet.letters.union(CharacterSet(charactersIn: "'")).inverted))
            let isYes = !said.isDisjoint(with: yes), isNo = !said.isDisjoint(with: no)
            if isYes != isNo { return isYes }
        }
        return nil
    }
}
