package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.animation.LinearInterpolator
import android.animation.ValueAnimator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.random.Random

/** 家长定的几样，默认和 iPad 一样。改了马上记住。 */
class Settings(private val memory: SharedPreferences) {
    var hasSound by Flag("sound")
    var hasVoice by Flag("voice")
    /** 涂好的小动物自己演小故事。 */
    var hasStories by Flag("stories")
    var hasPaintTalk by Flag("paintTalk")
    /** 让孩子对小动物说英语，用麦克风。默认不开。 */
    var hasMic: Boolean
        get() = memory.getBoolean("mic", false)
        set(new) = memory.edit().putBoolean("mic", new).apply()
    /** off、needed、always：什么时候说中文。 */
    var chinese: String
        get() = memory.getString("chinese", "needed")!!
        set(new) = memory.edit().putString("chinese", new).apply()
    /** 一直是白天，不跟着真实时间。 */
    var isDay: Boolean
        get() = memory.getBoolean("isDay", false)
        set(new) = memory.edit().putBoolean("isDay", new).apply()
    /** 几点以后小动物开始困，0 是不睡。 */
    var bed: Float
        get() = memory.getFloat("bed", 20f)
        set(new) = memory.edit().putFloat("bed", new).apply()
    /** 先看看：0 现在，1 傍晚，2 晚上。不存，关掉就回到现在。 */
    var preview = 0
    /** 玩几分钟提醒休息，0 是不提醒。 */
    var rest: Int
        get() = memory.getInt("rest", 0)
        set(new) = memory.edit().putInt("rest", new).apply()

    private inner class Flag(val key: String) {
        operator fun getValue(me: Any, at: kotlin.reflect.KProperty<*>) = memory.getBoolean(key, true)
        operator fun setValue(me: Any, at: kotlin.reflect.KProperty<*>, new: Boolean) = memory.edit().putBoolean(key, new).apply()
    }
}

/** 要长按两秒的小锁：手指按着，外圈走满一圈才算。孩子点一下没反应。 */
@SuppressLint("ViewConstructor")
/** 要按住两秒的按钮。有 label 的是一条长的，写着字，按着时从左往右填满。 */
class LockKey(context: Context, name: String, private val onHeld: () -> Unit, private val label: String? = null) : View(context) {
    private val white = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(225, 255, 255, 255) }
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; color = Color.parseColor("#7b5cf0") }
    private var share = 0f
    private var clock: ValueAnimator? = null

    init { contentDescription = name }

    private val letters = Paint(Paint.ANTI_ALIAS_FLAG).apply { typeface = Typeface.create("sans-serif-medium", Typeface.BOLD); color = Color.parseColor("#3b2f6b") }

    private fun pill(g: Canvas, label: String) {
        val h = height.toFloat()
        g.drawRoundRect(RectF(0f, 0f, width.toFloat(), h), h / 2, h / 2, white)
        if (share > 0) {
            g.save()
            g.clipRect(0f, 0f, width * share, h)
            letters.alpha = 60
            g.drawRoundRect(RectF(0f, 0f, width.toFloat(), h), h / 2, h / 2, letters)
            letters.alpha = 255
            g.restore()
        }
        letters.textSize = h * 0.34f
        g.drawText(label, h * 0.9f, h * 0.62f, letters)
        g.translate(h * 0.58f, h / 2)
        Key.icon(context, g, R.drawable.ic_leaf, h * 0.4f, Color.parseColor("#34c759"))
    }

    override fun onDraw(g: Canvas) {
        if (label != null) return pill(g, label)
        val s = min(width, height).toFloat()
        g.translate(width / 2f, height / 2f)
        g.drawCircle(0f, 0f, s * 0.4f, white)
        Key.icon(context, g, R.drawable.ic_lock, s * 0.4f, Color.parseColor("#5b5470"))
        ring.strokeWidth = s * 0.08f
        if (share > 0) g.drawArc(RectF(-s * 0.45f, -s * 0.45f, s * 0.45f, s * 0.45f), -90f, 360 * share, false, ring)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> clock = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = 2000
                interpolator = LinearInterpolator()
                addUpdateListener {
                    share = it.animatedValue as Float
                    invalidate()
                    if (share >= 1f) { stop(); onHeld() }
                }
                start()
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> stop()
        }
        return true
    }

    private fun stop() {
        clock?.cancel()
        clock = null
        share = 0f
        invalidate()
    }

    override fun onDetachedFromWindow() { stop(); super.onDetachedFromWindow() }
}

/**
 * 家长中心：成长、每个词的情况、设置。照着 iPad 的 ParentView，数字由共用的规则从真实记录里算（Port/Parent.swift）。
 * 只有这里有字。更里面的一页（每个词的情况、确认清空）盖在上面，返回就回到这一页。
 */
@SuppressLint("ViewConstructor")
class ParentView(context: Context, private val awake: Int, private val settings: Settings, edge: Int, private val on: Events) : FrameLayout(context) {
    /** changed：设置改了，马上用上。gift：马上来一个惊喜，没进世界时没有。 */
    class Events(val changed: () -> Unit, val unlock: () -> Unit, val reset: () -> Unit, val done: () -> Unit, val gift: (() -> Unit)? = null, val mic: ((Boolean) -> Unit) -> Unit = {}, val chat: Chat? = null)

    private val dp = resources.displayMetrics.density
    private var report = Core.numbers(awake)
    private val pages = ArrayDeque<View>()
    private val paper = GradientDrawable().apply { setColor(Color.parseColor("#f2f1f7")); cornerRadius = 22 * dp }
    private val room = FrameLayout(context).apply { background = paper; clipToOutline = true }

    init {
        setBackgroundColor(Color.argb(140, 20, 16, 40))
        isClickable = true // 点旁边不会点到世界里
        val wide = min(resources.displayMetrics.widthPixels - 2 * edge, d(720))
        addView(room, LayoutParams(wide, LayoutParams.MATCH_PARENT, Gravity.CENTER_HORIZONTAL).apply { setMargins(0, d(14), 0, d(14)) })
        push(home())
    }

    /** 返回：里面的一页退回来；已经在第一页了就是 false。 */
    fun back(): Boolean {
        if (pages.size < 2) return false
        room.removeView(pages.removeLast())
        pages.last().visibility = VISIBLE
        return true
    }

    private fun push(page: View) {
        pages.lastOrNull()?.visibility = GONE
        pages.addLast(page)
        room.addView(page)
    }

    // MARK: 第一页

    private fun home() = page("家长中心", "完成", on.done) {
        for (part in report.parts) card(part.title, part.note) { part.rows.forEach { row(it.first, it.second) } }
        card("学得怎么样", "「独立理解」是没有提示、第一下就点对，而且不是第一次听到的那天。最近 7 天的，点开能看到是哪天。") {
            for (one in report.pages) row(one.title, (one.value + "  ›").trim()) { push(list(one)) }
        }
        card("设置", null) {
            toggle("音效和音乐", settings.hasSound) { settings.hasSound = it; on.changed() }
            toggle("朗读", settings.hasVoice) { settings.hasVoice = it; on.changed() }
            toggle("涂色时陪她说英语", settings.hasPaintTalk) { settings.hasPaintTalk = it; on.changed() }
            toggle("动物小故事", settings.hasStories) { settings.hasStories = it; on.changed() }
            choice("中文帮助", listOf("off" to "不说中文", "needed" to "需要时说", "always" to "每次都说"), settings.chinese) { settings.chinese = it; on.changed() }
            choice("休息提醒", listOf(0 to "关", 10 to "10 分钟", 20 to "20 分钟", 30 to "30 分钟"), settings.rest) { settings.rest = it; on.changed() }
        }
        card("开口说英语", "不打开也能玩：主播先说一遍，留几秒给孩子说，点一下小动物也会照做；这时不听，也不算说过。\n打开后，亮起绿色耳朵时才会听，听完就关。声音只在这台设备上识别，不上传，不保存录音，只记下听清的是哪个词、哪天说的。\n系统对幼儿的发音常常听不准，所以这里不打分：听到孩子出声就算开口，听不清、不想说，小动物也会照做。\n「教小熊」不用麦克风也能玩。") {
            if (Listener.isSupported(context)) toggle("让孩子对小动物说英语（用麦克风）", settings.hasMic && Listener.isAllowed(context)) { isOn ->
                if (!isOn) { settings.hasMic = false; on.changed() }
                else on.mic { isAllowed ->
                    settings.hasMic = isAllowed
                    on.changed()
                    if (!isAllowed) replace() // 系统没让用：开关回到关
                }
            } else row("麦克风", "这台设备不能在本机识别英语，所以不听")
            for ((title, value) in report.talk) row(title, value)
        }
        on.chat?.let { chat ->
            card("和小伙伴聊天", "默认关着。打开以后，点任何一个涂好的、会动的角色，它就先开口，带她玩小游戏、练英语。要联网。") {
                row("和小伙伴聊天", (if (org.json.JSONObject(Core.friendPage()).getBoolean("isOn")) "开着" else "关着") + "  ›") { push(ChatPage(chat).view) }
            }
        }
        card("晚上", "到了困的时间，孩子再玩几分钟，小动物就一只只打哈欠睡着，画笔照样能用。「先看看」要先进一个世界，看完记得选回「现在」，关掉 App 也会自己恢复。") {
            choice("白天黑夜", listOf(false to "跟着真实时间", true to "一直是白天"), settings.isDay) { settings.isDay = it; on.changed() }
            choice("小动物几点困", listOf(0f to "不睡", 19.5f to "19:30", 20f to "20:00", 20.5f to "20:30", 21f to "21:00"), settings.bed) { settings.bed = it; on.changed() }
            choice("先看看", listOf(0 to "现在", 1 to "傍晚", 2 to "晚上"), settings.preview) { settings.preview = it; on.changed(); if (it != 0) on.done() }
        }
        card("每天的惊喜", "每天最多一个：门口来一颗蛋、一朵小花、一位客人或者一封信。几天没来也不攒着，不提这件事。" + if (on.gift == null) "想先看一遍，要先进一个世界。" else "") {
            on.gift?.let { gift -> row("现在就来一个小惊喜", "›") { gift() } }
        }
        card("世界和重置", "作品和学习记录只存在这台设备里，不上传。") {
            row("解锁所有世界", "") { on.unlock(); replace() }
            row("清空全部作品和学习记录", "", RED) { push(confirm()) }
        }
    }

    // MARK: 和小伙伴聊天

    fun showChat() { on.chat?.let { push(ChatPage(it).view) } }

    /** 开关、配对和记录，照着 iPad 的 BuddySettings。说明、记录在更里面一页。 */
    private inner class ChatPage(private val chat: Chat) {
        val view = FrameLayout(context)
        private var shown = ""
        private var address = ""
        private var code = ""
        private val look = object : Runnable {
            override fun run() {
                refresh()
                view.postDelayed(this, 400)
            }
        }

        init {
            view.addOnAttachStateChangeListener(object : OnAttachStateChangeListener {
                override fun onViewAttachedToWindow(v: View) { look.run() }
                override fun onViewDetachedFromWindow(v: View) { view.removeCallbacks(look) }
            })
            refresh()
            // 刚换了新包：打开这一页就再看看
            chat.check()
            chat.tell("join")
            refresh(true)
        }

        private fun tell(what: String, vararg all: Pair<String, Any?>) {
            chat.tell(what, *all)
            refresh(true)
        }

        private fun tidy(one: Any?): String = when (one) {
            is org.json.JSONObject -> one.keys().asSequence().sorted().joinToString(",", "{", "}") { org.json.JSONObject.quote(it) + ":" + tidy(one.get(it)) }
            is org.json.JSONArray -> (0 until one.length()).joinToString(",", "[", "]") { tidy(one.get(it)) }
            is String -> org.json.JSONObject.quote(one)
            else -> one.toString()
        }

        private fun refresh(always: Boolean = false) {
            // 规则那边每次给的先后不一定一样，排好了再比，不然输着配对码也会被重画掉
            val now = tidy(org.json.JSONObject(Core.friendPage()))
            if (now == shown && !always) return
            val was = shown.takeIf { it.isNotEmpty() }?.let { org.json.JSONObject(it) }
            shown = now
            val at = scroll(view)?.scrollY ?: 0
            val json = org.json.JSONObject(now)
            view.removeAllViews()
            view.addView(draw(json))
            scroll(view)?.let { it.post { it.scrollTo(0, at) } }
            if (json.getBoolean("isAsking") && was?.optBoolean("isAsking") != true) push(notice(true))
        }

        private fun scroll(view: View): ScrollView? = view as? ScrollView ?: (view as? android.view.ViewGroup)?.let { all -> (0 until all.childCount).firstNotNullOfOrNull { scroll(all.getChildAt(it)) } }
        private fun org.json.JSONObject.text(key: String) = if (isNull(key)) null else optString(key).ifEmpty { null }
        private fun org.json.JSONObject.rows(key: String) = getJSONArray(key).items { it.getString("title") to it.getString("value") }

        private fun draw(json: org.json.JSONObject) = page("和小伙伴聊天", "返回", { back() }) {
            val isOn = json.getBoolean("isOn")
            card(null, "它说完，圆钮变绿，就轮到她说；停下来一会儿，它就回答。圆钮随时也可以按住说，松手就算说完。麦克风只在聊天时、轮到她说的时候开着。\n聊天时请大人在旁边。孩子说的话会变成文字发出去，录音和画不会。发到哪里、存多久，看上面的「孩子的话会发到哪里」。\n聊过的话、小笔记和练习记录只存在这台设备里。") {
                toggle("和小伙伴聊天（要联网）", isOn) { tell("on", "isOn" to it) }
                json.text("deaf")?.let { row(it, "", ORANGE) }
                json.text("trouble")?.let { row(it, "", ORANGE) }
                if (chat.ear.missing.isNotEmpty()) row("这台设备不能聊天", "", detail = "把话变成字要在这台设备里做，它的内存太小了（要 3 GB 以上）。我们不会改用联网识别；别的玩法都一样。")
                if (isOn) json.text("rest")?.let { row(it, "") }
                if (isOn && !json.getBoolean("hasAgreed")) row("请先看说明并同意", "›") { push(notice(true)) }
                else if (isOn) pairing(json)
                json.text("lately")?.let { row("上一次听到", it) }
                row("孩子的话会发到哪里", "›") { push(notice(false)) }
            }
            card("记录", null) {
                for ((title, day) in json.rows("cares")) row(title, day, ORANGE)
                if (json.getJSONArray("cares").length() > 0) row("提醒都看过了", "") { tell("seen") }
                row("她练过的英语（今天说了 ${json.getInt("today")} 次）", "›") { push(table("她练过的英语", json.rows("learned"))) }
                val notes = json.getJSONArray("notes")
                row("小伙伴记得她的事（${notes.length()}）", "›") { push(notes()) }
                row("最近聊的话（${json.getJSONArray("rounds").length()}）", "›") { push(rounds()) }
            }
        }

        private fun LinearLayout.pairing(json: org.json.JSONObject) {
            if (json.getBoolean("isJoining")) return row("正在连接…", "")
            if (json.getBoolean("isPaired")) {
                if (json.getBoolean("hasJoined")) row("连上了", "✓")
                toggle("它说完自动听她说", json.getBoolean("isAuto")) { tell("auto", "isOn" to it) }
                choice("小伙伴的声音", listOf("now" to "原来的", "warm" to "活泼", "lively" to "激情", "cindy" to "美国口音"), json.getString("style")) { tell("style", "text" to it) }
                row("试一下连不连得上", json.getString("status")) { tell("check") }
                return row("取消配对", "", RED) { tell("unpair") }
            }
            if (json.getBoolean("canJoin")) row("再连一次", "") { tell("join") }
            if (json.getBoolean("needsAddress")) field("中转地址", address, false) { address = it }
            field("8 位配对码", code, true) { code = it }
            row("配对", "") { tell("pair", "text" to code, *(if (json.getBoolean("needsAddress")) arrayOf<Pair<String, Any?>>("address" to address) else emptyArray())) }
        }

        private fun LinearLayout.field(hint: String, now: String, isCode: Boolean, changed: (String) -> Unit) = line(android.widget.EditText(context).apply {
            setText(now)
            this.hint = hint
            textSize = 16f
            setTextColor(INK)
            setHintTextColor(GREY)
            background = null
            isSingleLine = true
            imeOptions = android.view.inputmethod.EditorInfo.IME_ACTION_DONE or android.view.inputmethod.EditorInfo.IME_FLAG_NO_EXTRACT_UI
            // 配对码不让输入法记住、联想
            inputType = android.text.InputType.TYPE_CLASS_TEXT or android.text.InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or (if (isCode) android.text.InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS or android.text.InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD else android.text.InputType.TYPE_TEXT_VARIATION_URI)
            minHeight = d(48)
            setPadding(d(16), 0, d(16), 0)
            addTextChangedListener(object : android.text.TextWatcher {
                override fun beforeTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun onTextChanged(s: CharSequence?, a: Int, b: Int, c: Int) {}
                override fun afterTextChanged(s: android.text.Editable) = changed(s.toString())
            })
        })

        /** 说明。asks：第一次打开时要点同意，放在最后面，要看到底才点得到。 */
        private fun notice(asks: Boolean): View {
            val all = org.json.JSONObject(context.assets.open("content/chat-notice.json").use { it.reader().readText() })
            return page(all.getString("title"), "返回", { if (asks) chat.tell("decline"); back() }) {
                for ((title, text) in all.getJSONArray("parts").items { it.getString("title") to it.getString("text") }) card(null, null) { row(title, "", detail = text) }
                card(null, null) { row("把话变成字的程序", "", detail = "在这台设备里用 sherpa-onnx（k2-fsa，Apache-2.0）和 SenseVoiceSmall 模型（FunAudioLLM，阿里巴巴，FunASR 模型开源协议 1.1）。") }
                if (asks) card(null, null) {
                    row(all.getString("agree"), "", BLUE) { back(); tell("agree") }
                    row(all.getString("decline"), "") { back(); tell("decline") }
                }
            }
        }

        private fun table(title: String, all: List<Pair<String, String>>) = page(title, "返回", { back() }) {
            card(null, null) { if (all.isEmpty()) row("还没有", "") else for ((name, value) in all) row(name, value) }
        }

        private fun notes(): View = page("小伙伴记得她的事", "返回", { back() }) {
            val all = org.json.JSONObject(Core.friendPage()).getJSONArray("notes")
            card(null, "点一条就删掉它。") {
                if (all.length() == 0) row("还没有", "")
                for (i in 0 until all.length()) row(all.getString(i), "删掉", INK) { tell("drop-note", "index" to i); back(); push(notes()) }
                if (all.length() > 0) row("全部清空", "", RED) { tell("clear-notes"); back() }
            }
        }

        private fun rounds(): View = page("最近聊的话", "返回", { back() }) {
            val all = org.json.JSONObject(Core.friendPage()).getJSONArray("rounds").items { Triple(it.getString("she"), it.getString("who"), it.getString("said")) }
            card(null, null) {
                if (all.isEmpty()) row("还没有", "")
                for ((she, who, said) in all) row(if (she.isEmpty()) "$who：$said" else "她：$she", "", detail = if (she.isEmpty()) null else "$who：$said")
                if (all.isNotEmpty()) row("全部清空", "", RED) { tell("clear-rounds"); back() }
            }
        }
    }

    /** 数变了，第一页重画。 */
    private fun replace() {
        report = Core.numbers(awake)
        room.removeAllViews()
        pages.clear()
        push(home())
    }

    private fun confirm() = page("清空全部作品和学习记录", "返回", { back() }) {
        card("清空后，孩子画的所有东西和英语记录都会消失，不能恢复。", null) {
            row("不清空", "") { back() }
            row("清空", "", RED) { on.reset() }
        }
    }

    private fun list(one: Core.Report.Page) = page(one.title, "返回", { back() }) {
        if (one.groups.isEmpty()) card(null, one.note) { row("这周还没有", "") }
        one.groups.forEachIndexed { i, group ->
            card(group.title.ifEmpty { null }, one.note.takeIf { i == one.groups.lastIndex }) {
                for (item in group.items) row(item.en + "  " + item.zh, item.right, detail = item.detail)
            }
        }
    }

    // MARK: 一页怎么排

    private fun d(n: Int) = (n * dp).toInt()

    private fun page(title: String, button: String, act: () -> Unit, body: LinearLayout.() -> Unit): View {
        val whole = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL }
        val bar = FrameLayout(context).apply { setBackgroundColor(Color.WHITE) }
        bar.addView(words(title, 18f, INK, true).apply { gravity = Gravity.CENTER }, LayoutParams(LayoutParams.MATCH_PARENT, d(54)))
        bar.addView(words(button, 17f, BLUE, true).apply {
            gravity = Gravity.CENTER
            setPadding(d(20), 0, d(20), 0)
            setOnClickListener { act() }
        }, LayoutParams(LayoutParams.WRAP_CONTENT, d(54), if (button == "返回") Gravity.START else Gravity.END))
        whole.addView(bar)
        val list = LinearLayout(context).apply { orientation = LinearLayout.VERTICAL; setPadding(d(18), d(6), d(18), d(28)); body() }
        whole.addView(ScrollView(context).apply { addView(list) }, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f))
        return whole
    }

    private fun LinearLayout.card(title: String?, note: String?, body: LinearLayout.() -> Unit) {
        title?.let { addView(words(it, 14f, GREY).apply { setPadding(d(14), d(18), d(14), d(6)) }) }
        addView(LinearLayout(context).apply {
            orientation = LinearLayout.VERTICAL
            background = GradientDrawable().apply { setColor(Color.WHITE); cornerRadius = 14 * dp }
            clipToOutline = true
            body()
        }, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT).apply { if (title == null) topMargin = d(14) })
        note?.let { addView(words(it, 13f, GREY).apply { setPadding(d(14), d(6), d(14), 0) }) }
    }

    private fun LinearLayout.line(view: View) {
        if (childCount > 0) addView(View(context).apply { setBackgroundColor(Color.parseColor("#e6e4ee")) }, LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, max(1, d(1) / 2)).apply { leftMargin = d(16) })
        addView(view)
    }

    private fun LinearLayout.row(title: String, value: String, tint: Int = INK, detail: String? = null, act: (() -> Unit)? = null) = line(LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        minimumHeight = d(48)
        gravity = Gravity.CENTER_VERTICAL
        setPadding(d(16), d(8), d(16), d(8))
        addView(LinearLayout(context).apply {
            addView(words(title, 16f, if (act != null && tint == INK) BLUE else tint), LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
            addView(words(value, 16f, GREY).apply { gravity = Gravity.END })
        })
        detail?.let { addView(words(it, 13f, GREY)) }
        act?.let { body -> setOnClickListener { body() } }
    })

    private fun LinearLayout.toggle(title: String, isOn: Boolean, act: (Boolean) -> Unit) = line(Switch(context).apply {
        text = title
        textSize = 16f
        setTextColor(INK)
        isChecked = isOn
        minHeight = d(48)
        setPadding(d(16), 0, d(16), 0)
        setOnCheckedChangeListener { _, now -> act(now) }
    })

    private fun <T> LinearLayout.choice(title: String, all: List<Pair<T, String>>, now: T, act: (T) -> Unit) = line(LinearLayout(context).apply {
        gravity = Gravity.CENTER_VERTICAL
        minimumHeight = d(54)
        setPadding(d(16), d(6), d(10), d(6))
        addView(words(title, 16f, INK), LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f))
        val tabs = all.map { (_, name) -> words(name, 14f, INK).apply { gravity = Gravity.CENTER; setPadding(d(12), d(9), d(12), d(9)) } }
        fun mark(at: Int) = tabs.forEachIndexed { i, tab ->
            tab.setTextColor(if (i == at) Color.WHITE else INK)
            tab.background = GradientDrawable().apply { setColor(if (i == at) VIOLET else Color.parseColor("#eeecf5")); cornerRadius = 10 * dp }
            tab.isSelected = i == at
        }
        tabs.forEachIndexed { i, tab ->
            tab.setOnClickListener { mark(i); act(all[i].first) }
            addView(tab, LinearLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { leftMargin = d(6) })
        }
        mark(all.indexOfFirst { it.first == now })
    })

    private fun words(text: String, size: Float, color: Int, isBold: Boolean = false) = TextView(context).apply {
        this.text = text
        textSize = size
        setTextColor(color)
        if (isBold) typeface = Typeface.DEFAULT_BOLD
    }

    private companion object {
        val INK = Color.parseColor("#2b2540")
        val GREY = Color.parseColor("#6f6a80")
        val BLUE = Color.parseColor("#5b3fd6")
        val VIOLET = Color.parseColor("#7b5cf0")
        val ORANGE = Color.parseColor("#b45309")
        val RED = Color.parseColor("#c62828")
    }
}

/** 休息时间到了：天慢慢黑下来，一个月亮；家长长按小锁两秒才能接着玩。没有字。 */
@SuppressLint("ViewConstructor")
class RestView(context: Context, onHeld: () -> Unit) : FrameLayout(context) {
    private val dp = resources.displayMetrics.density
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG)
    private val stars = Random(7).let { r -> List(70) { floatArrayOf(r.nextFloat(), r.nextFloat(), 0.8f + r.nextFloat() * 1.6f, r.nextFloat() * 6) } }
    private val lock = LockKey(context, "家长长按两秒，接着玩", onHeld)

    init {
        setWillNotDraw(false)
        isClickable = true
        addView(lock, LayoutParams((84 * dp).toInt(), (84 * dp).toInt(), Gravity.CENTER_HORIZONTAL or Gravity.BOTTOM).apply { bottomMargin = (40 * dp).toInt() })
        lock.post { IntArray(2).also(lock::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 接着玩 ${it[0] + lock.width / 2} ${it[1] + lock.height / 2} 1 1") } }
    }

    override fun onDraw(g: Canvas) {
        val time = android.os.SystemClock.uptimeMillis() / 1000f
        brush.shader = RadialGradient(width / 2f, height * 0.4f, max(width, height) * 0.7f, Color.parseColor("#2b2a63"), Color.parseColor("#0d0f2c"), Shader.TileMode.CLAMP)
        g.drawPaint(brush)
        brush.shader = null
        for ((x, y, r, at) in stars) {
            brush.color = Color.argb((130 + 90 * sin(time * 0.9f + at)).toInt(), 255, 255, 255)
            g.drawCircle(x * width, y * height, r * dp, brush)
        }
        g.save()
        g.translate(width / 2f, height * 0.38f)
        Key.icon(context, g, R.drawable.ic_moon, 120 * dp * (1 + 0.05f * sin(time * 2.6f)), Color.parseColor("#ffd45e"))
        g.restore()
        postInvalidateDelayed(50)
    }
}
