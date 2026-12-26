import SwiftUI

extension Demo {
    /// 截图用：feedwhat 它自己说想吃什么，feedwho 听给谁，feed 两样一起听，whojump 看谁在跳。
    /// 每次先停 12 秒，再替孩子答：先喂错一次，再喂对。
    @MainActor
    static func play(_ model: AppModel) {
        Task { @MainActor in
            func wait(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000)) }
            while !model.worldVisible { await wait(0.2) }
            paintAll(model)
            await wait(3)
            guard let world = model.world, let pack = model.pack else { return }
            while !Task.isCancelled {
                let who = "rabbit", thing = "apple", tray = ["banana", "apple", "orange"]
                func give(_ stage: Give.Stage) -> Quest.Question {
                    let give = Give(stage: stage, food: thing, who: [who], tray: stage == .who ? [thing] : tray)
                    return Quest.Question(word: stage.key, prompt: stage == .what ? "I want an apple, please!" : "Give the rabbit an apple.", targets: give.answers,
                                          phrase: "apple", rung: .give, chinese: stage == .what ? "我想吃苹果！" : "把苹果给兔子。", play: .give(give), cheer: "An apple for the rabbit!")
                }
                let question: Quest.Question
                switch screen {
                case "feedwhat": question = give(.what)
                case "feedwho": question = give(.who)
                case "feed": question = give(.both)
                default:
                    question = Quest.Question(word: "say:jump", prompt: "Who is jumping?", targets: [who], phrase: "jumping", rung: .act,
                                              chinese: "谁在跳？", play: .act(command: "jump", who: who), cheer: "The rabbit is jumping!")
                }
                model.demoTask(question)
                guard model.quest != nil else {
                    await wait(1)
                    continue
                }
                await wait(12)
                @MainActor func drop(_ food: String, _ id: String) { if let p = world.circle(around: id)?.center { _ = model.dropFood(food, at: p) } }
                if question.give != nil {
                    drop(screen == "feedwho" ? thing : "banana", screen == "feedwho" ? "cat" : who)
                    await wait(8)
                    drop(thing, who)
                } else {
                    for id in ["cat", who] {
                        if let e = pack.element(id).flatMap({ world.entities[$0.id] }) { model.tapped(e) }
                        await wait(6)
                    }
                }
                await wait(8)
                model.leaveQuest()
                await wait(4)
            }
        }
    }
}
