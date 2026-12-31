import SwiftUI

/// 聊天时盖在世界上面的东西：大圆钮（轮到她说时变绿、一呼一吸，跟着她的声音变大；也可以按住说）、「没听懂」、返回。没有字。
struct BuddyLayer: View {
    @Environment(\.unit) private var u
    @ObservedObject var buddy: Buddy
    @GestureState private var isDown = false

    var body: some View {
        ZStack {
            if buddy.isActive {
                HStack(spacing: 34 * u) {
                    PressButton(name: "没听懂", action: buddy.puzzled) { circle("questionmark", size: 84 * u, tint: Style.violet, fill: .white) }
                        .opacity(canAsk ? 1 : 0.35)
                        .allowsHitTesting(canAsk)
                    mic
                    // 和左边一样宽，大圆钮就在正中间
                    Color.clear.frame(width: 84 * u, height: 84 * u)
                }
                .padding(.bottom, Style.margin * u)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .transition(.pop)
                RoundButton(name: "回到世界", symbol: "chevron.backward", tint: Style.violet, action: buddy.leave)
                    .edgeMargin()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            }
        }
        .animation(Ease.pop, value: buddy.stage)
    }

    private var canAsk: Bool { buddy.stage == .ready || buddy.stage == .speaking }

    private var symbol: String {
        switch buddy.stage {
        case .ready where buddy.isOpen: return "ear.fill"
        case .none, .ready: return "mic.fill"
        case .hearing: return "ear.fill"
        case .thinking: return "ellipsis"
        case .speaking: return "speaker.wave.2.fill"
        case .asleep: return "moon.zzz.fill"
        }
    }

    private var tint: Color {
        switch buddy.stage {
        case .hearing: return Color.hex("#34c759")
        case .ready where buddy.isOpen: return Color.hex("#34c759")
        case .asleep: return Color.hex("#7d86c9")
        default: return Color.hex("#ff6f91")
        }
    }

    private var mic: some View {
        let size = max(132 * u, 110), isHearing = buddy.stage == .hearing
        return circle(symbol, size: size, tint: .white, fill: tint)
            .background { if buddy.isOpen { Breath(tint: tint) } }
            .background { Circle().fill(tint.opacity(isHearing ? 0.5 : 0.3)).scaleEffect(1.08 + CGFloat(buddy.loudness) * 0.6).animation(Ease.quick, value: buddy.loudness) }
            .scaleEffect(isHearing ? 1.1 : 1)
            .contentShape(Circle())
            // 用 GestureState：手势被系统打断（例如来电话）时也会自己回到「没按」
            .gesture(DragGesture(minimumDistance: 0).updating($isDown) { _, state, _ in state = true })
            .onChange(of: isDown) { _, down in if down { buddy.press() } else { buddy.release() } }
            .accessibilityLabel(buddy.isOpen ? "轮到你说了" : "按住说话")
            .accessibilityAddTraits(.isButton)
    }

    private func circle(_ symbol: String, size: CGFloat, tint: Color, fill: Color) -> some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(tint)
            .contentTransition(.symbolEffect(.replace))
            .frame(width: size, height: size)
            .background(Circle().fill(fill))
            .overlay(Circle().stroke(Color.white, lineWidth: 5 * u))
            .shadow(color: .black.opacity(0.18), radius: 12 * u, y: 5 * u)
    }
}

/// 轮到她说时，圆钮外面一圈一呼一吸。
private struct Breath: View {
    let tint: Color
    @State private var isBig = false

    var body: some View {
        Circle().fill(tint.opacity(0.35)).scaleEffect(isBig ? 1.32 : 1.05)
            .onAppear {
                guard !UIAccessibility.isReduceMotionEnabled else {
                    isBig = true
                    return
                }
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { isBig = true }
            }
    }
}

/// 家长中心里的开关、配对和记录。
struct BuddySettings: View {
    @ObservedObject var buddy: Buddy
    @ObservedObject var store: BuddyStore
    @State private var address = ""
    @State private var code = ""
    @State private var status = ""
    @State private var isBusy = false

    private static let kinds = ["urgent": "可能有危险", "hurt": "可能受了伤，或者有人欺负她", "stranger": "提到陌生人", "alone": "说自己一个人"]

    var body: some View {
        Section {
            Toggle("和小伙伴聊天（要联网）", isOn: Binding(get: { buddy.isOn }, set: { buddy.setOn($0) }))
                .sheet(isPresented: $buddy.isAsking) {
                    if let notice = BuddyNotice.bundled {
                        BuddyNoticePage(notice: notice, agree: buddy.agree) { buddy.isAsking = false }
                            .interactiveDismissDisabled()
                    }
                }
                // 开关早就开着、装了带配对码的新包，或者上次没连上网：打开这一页就再试
                .onAppear {
                    Task { await buddy.join() }
                    if buddy.isOn { Task { await BuddyDictation.prepare() } }
                }
            if let deaf = buddy.deaf { Text(deaf).font(.footnote).foregroundStyle(.orange) }
            if let trouble = buddy.trouble, trouble != buddy.deaf { Text(trouble).font(.footnote).foregroundStyle(.orange) }
            if buddy.isOn, let rest = buddy.rest, buddy.isResting { Label(rest.explained, systemImage: "moon.zzz.fill").font(.footnote).foregroundStyle(.secondary) }
            if buddy.isOn, !buddy.hasAgreed {
                Button("请先看说明并同意") { buddy.isAsking = true }
            } else if buddy.isOn {
                if buddy.isJoining {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在连接…").foregroundStyle(.secondary)
                    }
                } else if buddy.isPaired {
                    if buddy.hasJoined { Label("连上了", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
                    Toggle("它说完自动听她说", isOn: $buddy.isAuto)
                    Picker("小伙伴的声音", selection: $buddy.style) {
                        Text("原来的").tag("now")
                        Text("活泼一点").tag("warm")
                        Text("很有激情").tag("lively")
                        Text("很有激情，美国口音").tag("cindy")
                    }
                    Button("试一下连不连得上") { run { status = await buddy.check() } }.disabled(isBusy)
                    if !status.isEmpty { Text(status).font(.footnote).foregroundStyle(.secondary) }
                    Button("取消配对", role: .destructive) {
                        buddy.unpair()
                        status = ""
                    }
                } else {
                    if buddy.canJoin() { Button("再连一次") { run { await buddy.join() } }.disabled(isBusy) }
                    if BuddyLink.builtIn == nil {
                        TextField("中转地址", text: $address).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                    TextField("8 位配对码", text: $code).keyboardType(.asciiCapable).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .onChange(of: code) { _, new in
                            let clean = BuddyLink.tidy(code: new)
                            if clean != new { code = clean }
                        }
                    Button("配对") {
                        run {
                            // 没配上时留着，看着改一两个字就行
                            if await buddy.pair(address: place, code: code) { code = "" }
                        }
                    }
                    .disabled(isBusy || place.isEmpty || code.isEmpty)
                }
                NavigationLink("试一试离线听写") { BuddyEarTest(buddy: buddy) }
                if let lately = buddy.lately { Text("上一次听到：" + lately).font(.footnote).foregroundStyle(.secondary) }
            }
            if let notice = BuddyNotice.bundled { NavigationLink("孩子的话会发到哪里") { BuddyNoticePage(notice: notice).navigationTitle("说明") } }
            ForEach(Array(store.record.cares.enumerated().reversed()), id: \.offset) { _, care in
                LabeledContent {
                    Text(LanguageBook.date(of: care.day), format: .dateTime.month().day())
                } label: {
                    Text("请留意：" + (Self.kinds[care.kind] ?? "说到了要紧的事")).foregroundStyle(.orange)
                }
            }
            if !store.record.cares.isEmpty { Button("提醒都看过了") { store.change { $0.cares = [] } } }
            NavigationLink("她练过的英语（今天说了 \(BuddyLearned.read(store.record.learned, today: BuddyWire.day(Date())).map(\.today).reduce(0, +)) 次）") { BuddyLearnedList(store: store) }
            NavigationLink("小伙伴记得她的事（\(store.record.notes.count)）") { BuddyNotes(store: store) }
            NavigationLink("最近聊的话（\(store.record.rounds.count)）") { BuddyRounds(store: store) }
        } header: {
            Text("和小伙伴聊天")
        } footer: {
            Text("默认关着。打开以后，点任何一个涂好的、会动的角色，它就会先开口，带她玩小游戏、练英语。它说完，圆钮变绿，就轮到她说；停下来一会儿，它就回答。圆钮随时也可以按住说，松手就算说完。周围太吵时，这次聊天会自己改成只用按住说。麦克风只在聊天时、轮到她说的时候开着。换一个角色，它也记得刚才聊过什么。云、房子这些不会聊。\n聊天时请大人在旁边。孩子说的话会变成文字发出去，发到哪里、存多久，看上面的「孩子的话会发到哪里」。\n聊过的话、小笔记和练习记录只存在这台设备 里。话和笔记可以在上面删掉，练习记录在清空作品和记录时一起清。连不上、今天聊够了，它会睡着，涂色和别的玩法照常。")
        }
    }

    private var place: String { BuddyLink.builtIn?.address.absoluteString ?? address }

    private func run(_ body: @escaping () async -> Void) {
        isBusy = true
        Task {
            await body()
            isBusy = false
        }
    }
}

/// 给家长看的说明。第一次打开时要点同意；平时在家长中心里也能再看。
private struct BuddyNoticePage: View {
    let notice: BuddyNotice
    var agree: (() -> Void)?
    var decline: (() -> Void)?

    var body: some View {
        List {
            if agree != nil { Text(notice.title).font(.title2.bold()).listRowSeparator(.hidden) }
            ForEach(notice.parts, id: \.title) { part in
                Label {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(part.title).font(.headline)
                        Text(part.text).foregroundStyle(.secondary)
                    }
                } icon: { Image(systemName: part.symbol) }
            }
            // 放在最后面，要看到底才点得到
            if let agree {
                Button(notice.agree, action: agree).font(.headline).frame(maxWidth: .infinity)
                Button(notice.decline) { decline?() }.frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.borderless)
    }
}

private struct BuddyNotes: View {
    @ObservedObject var store: BuddyStore

    var body: some View {
        List {
            if store.record.notes.isEmpty { Text("还没有").foregroundStyle(.secondary) }
            ForEach(store.record.notes, id: \.self) { Text($0) }
                .onDelete { at in store.change { $0.notes.remove(atOffsets: at) } }
            if !store.record.notes.isEmpty { Button("全部清空", role: .destructive) { store.change { $0.notes = [] } } }
        }
        .navigationTitle("小伙伴记得她的事")
        .toolbar { EditButton() }
    }
}

private struct BuddyRounds: View {
    @ObservedObject var store: BuddyStore

    var body: some View {
        List {
            if store.record.rounds.isEmpty { Text("还没有").foregroundStyle(.secondary) }
            ForEach(Array(store.record.rounds.enumerated().reversed()), id: \.offset) { _, round in
                VStack(alignment: .leading, spacing: 4) {
                    if !round.she.isEmpty { Text("她：" + round.she) }
                    Text((round.who ?? "兔子") + "：" + round.rabbit.map(\.text).joined(separator: " ")).foregroundStyle(.secondary)
                }
            }
            if !store.record.rounds.isEmpty { Button("全部清空", role: .destructive) { store.change { $0.rounds = [] } } }
        }
        .navigationTitle("最近聊的话")
    }
}

/// 家长先试离线听写准不准：不联网，不花钱，也不记下来。
private struct BuddyEarTest: View {
    let buddy: Buddy
    @State private var ears = BuddyEars()
    @State private var loudness: Float = 0
    @State private var isOpen = false
    @State private var isBusy = false
    @State private var lines: [String] = []

    var body: some View {
        List {
            Section {
                Button(isOpen ? "说完了" : isBusy ? "正在听写……" : "开始说") { toggle() }.disabled(isBusy)
                if isOpen { ProgressView(value: Double(loudness)) { Text("听到的声音，说话时应该会动").font(.footnote).foregroundStyle(.secondary) } }
                ForEach(lines, id: \.self) { Text($0) }
            } footer: {
                Text("全程不联网，可以先打开飞行模式再试。让孩子各说几句：只说中文、只说英语、中英文混着说。「用的是」那一行就是小伙伴会收到的话。")
            }
        }
        .navigationTitle("试一试离线听写")
        .onDisappear { ears.stop() }
    }

    private func toggle() {
        if isOpen {
            isOpen = false
            isBusy = true
            Task {
                do {
                    let text = try await ears.finish()
                    buddy.heard(text)
                    let isQuiet = (ears.last?.peak ?? 0) < BuddyEars.quiet
                    lines = ["用的是：" + (!text.isEmpty ? text : isQuiet ? "（没录到声音，看看麦克风有没有挡住）" : "（录到了声音，没听出字）")]
                } catch { lines = [(error as? HearingFault)?.advice ?? "离线听写没能工作。"] }
                if let last = ears.last {
                    lines += ["按中文听：\(last.zh.heard.text)（把握 \(Int(last.zh.heard.sure * 100))%，\(last.zh.brief)）",
                              "按英语听：\(last.en.heard.text)（把握 \(Int(last.en.heard.sure * 100))%，\(last.en.brief)）", String(format: "松手后用了 %.1f 秒", last.seconds)]
                }
                isBusy = false
            }
        } else {
            do {
                loudness = 0
                try ears.start(words: [], isWaiting: false) { loud, _ in loudness = BuddyEars.swell(loud) }
                isOpen = true
                lines = []
            } catch { lines = ["没能打开：这台设备 现在不能离线听写，或者麦克风被占用。"] }
        }
    }
}
