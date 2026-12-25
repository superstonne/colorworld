import SwiftUI

/// 「开口说」和「教小熊」盖在世界上面的东西。没在玩的时候，画笔旁边有两个按钮，孩子随时可以自己来。
/// 没有字、没有分数、没有红叉。
struct TalkLayer: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.unit) private var u
    @ObservedObject var talk: TalkDirector
    let world: World3D

    var body: some View {
        ZStack {
            switch talk.stage {
            case .none:
                if model.isFreeToTalk { buttons.transition(.pop) }
            case .turn(let turn):
                EarBubble(world: world, turn: turn, loudness: talk.loudness, action: talk.skip).transition(.pop)
                guide(turn)
                back
            case .teach(let now):
                // 主播转述中文时，小熊的嘴不动
                BearClass(now: now, learned: learned, mouth: { model.cue?.speaker == Bear.speaker ? model.voice.mouth : 0 }, pick: talk.pick)
                    .transition(UIAccessibility.isReduceMotionEnabled ? AnyTransition.opacity : AnyTransition.move(edge: .bottom).combined(with: .opacity))
                guide(nil)
                back
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Ease.pop, value: talk.offersTalk)
        .animation(Ease.pop, value: talk.offersTeach)
    }

    private var learned: [String] {
        PaintColor.all.filter { c in c.en.map { talk.store.record.lessons[$0, default: 0] >= BearLesson.learned } ?? false }
            .reduce(into: [PaintColor]()) { list, c in if !list.contains(where: { $0.en == c.en }) { list.append(c) } }.map(\.hex)
    }

    private var buttons: some View {
        HStack(spacing: 14 * u) {
            if talk.offersTeach {
                PressButton(name: "教小熊认颜色", action: { talk.teach() }) {
                    Bear(mood: .thinking, isStill: true, mouth: { 0 }).scaleEffect(0.3).frame(width: 76 * u, height: 76 * u)
                        .offset(y: 5 * u)
                        .background(Circle().fill(Color.white))
                        .clipShape(Circle())
                        .overlay(Circle().stroke(Color.hex("#ffc04d"), lineWidth: 4 * u))
                        .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                }
                .demoFrame("teach")
            }
            if talk.offersTalk {
                PressButton(name: "对小动物说英语", action: { talk.talk() }) {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 34 * u, weight: .bold))
                        .foregroundStyle(LinearGradient(colors: [Color.hex("#ff8fa3"), Color.hex("#ff5f8f")], startPoint: .top, endPoint: .bottom))
                        .frame(width: 76 * u, height: 76 * u)
                        .background(Circle().fill(Color.white))
                        .overlay(Circle().stroke(Color.hex("#ff8fa3"), lineWidth: 4 * u))
                        .shadow(color: .black.opacity(0.18), radius: 10 * u, y: 4 * u)
                }
                .demoFrame("talk")
            }
        }
        .padding(.trailing, (Style.margin + 96 + 22) * u)      // 右下角是画笔
        .padding(.bottom, (Style.margin + 10) * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// 左下角：谁在说话；请她开口时，点气泡再听一遍。教小熊时没有 turn，只看谁在说。
    private func guide(_ turn: TalkDirector.Turn?) -> some View {
        HStack(alignment: .bottom, spacing: 4 * u) {
            SpeakerAvatar().allowsHitTesting(false)
            Group {
                if let cue = model.cue, turn == nil || cue.speaker != .host {
                    // 小动物自己说的时候，头像和气泡都是它的
                    SpeechBubble(text: cue.text, symbols: cue.symbols, picture: cue.picture, isTalking: model.isTalking).id(cue.id)
                        .allowsHitTesting(false)
                } else if let turn, turn.phase != .answering {
                    PressButton(name: "再听一遍", action: talk.again) {
                        SpeechBubble(text: turn.line, symbols: TalkDirector.Turn.symbols, isTalking: model.isTalking)
                    }
                }
            }
            .transition(.bubble)
            .padding(.bottom, 18 * u)
        }
        .animation(Ease.settle, value: model.cue)
        .animation(Ease.settle, value: turn?.phase)
        .padding(Style.margin * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private var back: some View {
        RoundButton(name: "回到世界", symbol: "chevron.backward", tint: Style.violet, action: talk.leave)
            .padding(Style.margin * u)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// 小动物头上的耳朵：亮起来就是在听，她说得越大声圈越大。点它也行，不想说就点一下，小动物照样做。
private struct EarBubble: View {
    @Environment(\.unit) private var u
    let world: World3D
    let turn: TalkDirector.Turn
    let loudness: Float
    let action: () -> Void

    var body: some View {
        let size = max(118 * u, 100), isListening = turn.phase == .listening
        // 一直都在，只是变大变小、变色：出现、在听、听到了、收起，中间都接得上
        let isShown = turn.phase == .asking || isListening, isGreen = isListening || turn.phase == .answering
        let light = Color.hex(turn.isHeard ? "#ff6fae" : "#34c759")
        TimelineView(.animation) { context in
            if let circle = world.circle(around: turn.who) {
                let t = context.date.timeIntervalSinceReferenceDate
                let pulse: Double = UIAccessibility.isReduceMotionEnabled ? 0 : (sin(t * 3.4) + 1) / 2
                let x = min(max(circle.center.x, size), max(size, world.viewSize.width - size))
                let y = min(max(circle.center.y - circle.radius * 0.85 - size * 0.7, size * 0.75), world.viewSize.height - size)
                PressButton(name: "点一下，它自己做", action: action) {
                    Image(systemName: isGreen ? (turn.isHeard ? "heart.fill" : "ear.fill") : "speaker.wave.2.fill")
                        .font(.system(size: size * 0.44, weight: .bold))
                        .foregroundStyle(isGreen ? Color.white : Style.accent)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: size, height: size)
                        .background(Circle().fill(isGreen ? light : Color.white))
                        .overlay(Circle().stroke(Color.white, lineWidth: 5 * u))
                        .background {
                            Circle().fill(light.opacity(0.3))
                                .scaleEffect(isListening ? 1.12 + pulse * 0.1 + Double(loudness) * 0.7 : 0.9)
                                .animation(Ease.quick, value: loudness)
                        }
                        .shadow(color: .black.opacity(0.18), radius: 12 * u, y: 5 * u)
                        .contentShape(Circle())
                        .animation(Ease.fade, value: isGreen)
                        .animation(Ease.fade, value: isListening)
                        .animation(Ease.pop, value: turn.isHeard)
                }
                .scaleEffect(isShown ? (turn.isHeard ? 1.12 : 1) : 0.3)
                .opacity(isShown ? 1 : 0)
                .animation(Ease.pop, value: isShown)
                .animation(Ease.pop, value: turn.isHeard)
                .allowsHitTesting(isShown)
                .position(x: x, y: y)
            }
        }
    }
}

/// 右下角的小熊，头上想着它以为的颜色；旁边几滴颜料，孩子点一滴教它。
private struct BearClass: View {
    @Environment(\.unit) private var u
    let now: TalkDirector.Class
    /// 小熊已经记住的颜色。
    let learned: [String]
    let mouth: () -> Float
    let pick: (BearLesson.Choice) -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 26 * u) {
            if now.isOpen {
                ForEach(now.lesson.choices) { choice in drop(choice) }
                    .transition(.pop)
            }
            VStack(spacing: 2 * u) {
                thought
                Bear(mood: now.mood, scarf: now.got?.hex ?? "#7b5cf0", mouth: mouth)
                if !learned.isEmpty {
                    HStack(spacing: 5 * u) {
                        ForEach(learned, id: \.self) { Circle().fill(Color.hex($0)).overlay(Circle().stroke(.white, lineWidth: 2 * u)).frame(width: 18 * u, height: 18 * u) }
                    }
                    .padding(.horizontal, 12 * u).padding(.vertical, 7 * u)
                    .glass(Capsule())
                }
            }
            .allowsHitTesting(false)
        }
        .padding(.trailing, Style.margin * u)
        .padding(.bottom, 14 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    /// 它心里想的颜色：先是认错的那个和问号，学会了换成对的和星星。
    private var thought: some View {
        let wrong = now.lesson.choices.first { $0.en == now.lesson.mistake }
        return HStack(spacing: 8 * u) {
            if let hex = now.got?.hex ?? wrong?.hex { PaintDrop(hex: hex, size: 50 * u) }
            Image(systemName: now.got == nil ? "questionmark" : "star.fill")
                .font(.system(size: 32 * u, weight: .heavy))
                .foregroundStyle(now.got == nil ? Style.violet : Color.hex("#ffc83d"))
                .contentTransition(.symbolEffect(.replace))
            if now.isListening {
                Image(systemName: "ear.fill").font(.system(size: 28 * u, weight: .bold)).foregroundStyle(Color.hex("#34c759"))
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .padding(.horizontal, 18 * u).padding(.vertical, 10 * u)
        .background(Capsule().fill(Color.white))
        .shadow(color: .black.opacity(0.15), radius: 8 * u, y: 3 * u)
        .accessibilityHidden(true)
    }

    private func drop(_ choice: BearLesson.Choice) -> some View {
        let isRight = now.isHinted && choice.en == now.lesson.item.color
        return PressButton(name: choice.en, action: { pick(choice) }) {
            PaintDrop(hex: choice.hex, size: 76 * u)
                .frame(width: 120 * u, height: 120 * u)
                .background(Circle().fill(Color.white))
                .overlay(Circle().stroke(isRight ? Color.hex("#ffc83d") : Color.white, lineWidth: 6 * u))
                .shadow(color: isRight ? Color.hex("#ffb020").opacity(0.9) : .black.opacity(0.18), radius: (isRight ? 20 : 10) * u, y: isRight ? 0 : 4 * u)
                .phaseAnimator([1.0, isRight && !UIAccessibility.isReduceMotionEnabled ? 1.12 : 1.0]) { view, k in view.scaleEffect(k) } animation: { _ in .easeInOut(duration: 0.55) }
        }
        .padding(.bottom, 26 * u)
        .demoFrame("drop-" + choice.en)
    }
}

/// 家长中心里的开关和说明。
struct TalkSettings: View {
    @ObservedObject var talk: TalkDirector

    var body: some View {
        Section {
            Toggle("让孩子对小动物说英语（用麦克风）", isOn: Binding(get: { talk.isMicOn && talk.canListen }, set: { talk.setMic($0) }))
            if let trouble = talk.trouble { Text(trouble).font(.footnote).foregroundStyle(.orange) }
            LabeledContent("对小动物开口说过", value: "\(talk.store.record.spoken.values.reduce(0, +)) 次")
            if !said.isEmpty { LabeledContent("说过的口令", value: said.joined(separator: "、")) }
            LabeledContent("教会小熊的颜色", value: "\(talk.store.record.lessons.values.filter { $0 >= BearLesson.learned }.count) 种")
        } header: {
            Text("开口说英语")
        } footer: {
            Text("打开后，小动物头上亮起绿色耳朵时才会听，听完就关。声音只在这台 iPad 上识别，不上传，不保存录音，也不保存识别出的字。\n系统对幼儿的发音常常听不准，所以这里不打分：听到孩子出声就算开口，听不清、不想说，小动物也会照做。上面的次数只表示开过口，不表示说得准不准。\n「教小熊」不用麦克风也能玩。")
        }
    }

    private var said: [String] { (talk.content?.commands ?? []).filter { talk.store.record.spoken[$0.id, default: 0] > 0 }.map(\.say) }
}

extension Demo {
    /// 截图用：talk 对小动物说话，teach 教小熊。演完歇两秒再来一遍。
    @MainActor
    static func talk(_ model: AppModel) {
        for en in PaintColor.all.compactMap(\.en) { for context in ["paint", "wake", "tap"] { model.book.heard(Ladder.color(en), in: context) } }
        let isTeaching = screen == "teach"
        model.talk.use(PretendEars(isTeaching ? [] : ["Jump"], after: 8))
        Task { @MainActor in
            while !model.worldVisible { try? await Task.sleep(nanoseconds: 200_000_000) }
            paintAll(model)
            while !Task.isCancelled {
                if isTeaching { model.talk.teach() } else { model.talk.talk(only: "rabbit", command: "jump") }
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }
}
