package com.colorworld.app

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.io.File
import kotlin.math.max
import kotlin.math.min

/** 三层：宇宙选一座岛，世界里点东西，画板上涂。点世界里的一样东西打开它的涂色纸，画好了回到世界活过来。 */
class MainActivity : Activity() {
    private lateinit var frame: FrameLayout
    private lateinit var store: ArtStore
    private lateinit var sound: Sound
    private val main = Handler(Looper.getMainLooper())
    private val undoFolder by lazy { File(filesDir, "undo") }
    private val memory by lazy { getSharedPreferences("progress", MODE_PRIVATE) }

    private val settings by lazy { Settings(getSharedPreferences("settings", MODE_PRIVATE)) }

    /** 装包时放进来的：中转地址，给哪一家做的包还有那一家的配对码。 */
    private val gift by lazy { runCatching { org.json.JSONObject(assets.open("content/relay.json").use { it.reader().readText() }) }.getOrNull() }

    private var universe: UniverseView? = null
    /** 宇宙右上角的小锁，家长长按两秒进家长中心。世界里的那把在 Place 里。 */
    private var lock: LockKey? = null
    private var parent: ParentView? = null
    private var resting: RestView? = null

    private class Place(val id: String, val look: WorldLook) {
        lateinit var view: WorldView
        lateinit var home: Key
        lateinit var bubble: BubbleView
        lateinit var hints: HintView
        lateinit var stars: StarsView
        lateinit var lock: LockKey
        lateinit var book: Key
        /** 喂食的盘子。 */
        var tray: TrayView? = null
        /** 许愿的泡泡，和正在许的愿。 */
        var wish: WishView? = null
        /** 小动物想起来的那张画、打开的信。 */
        var thought: ThoughtView? = null
        var card: CardView? = null
        /** 每件惊喜在第几格。 */
        val gifts = mutableMapOf<String, Int>()
        /** 她给吃的用的颜色，咬的时候溅出来。 */
        var crumbs = emptyList<Int>()
        /** 每样涂了哪些颜色，出题时问「蓝色的鸟」用。 */
        val used = mutableMapOf<String, Set<String>>()
        /** 世界上面盖着的几样，走的时候一起拿掉。 */
        /** 开口说、教小熊；平时右下角的两个按钮；玩的时候左上角的返回。 */
        var talk: TalkView? = null
        /** 正和小动物聊天。 */
        var chat: ChatView? = null
        var offers = emptyList<Key>()
        var leave: Key? = null
        /** 开着的衣柜。 */
        var rack: RackView? = null
        /** 种什么的那一排。 */
        var seeds: View? = null
        /** 小玩法下面的那一排。 */
        var shelf: GameTray? = null
        /** 右下角的白纸：想画什么就画什么。 */
        var blank: Key? = null
        /** 正照着镜子的那张纸，点到哪一块问它。 */
        var glass: Sheet? = null
        /** 这个世界里有没有镜子。 */
        var hasMirror = false
        val extras get() = listOfNotNull(blank, shelf, seeds, hints, home, stars, lock, book, bubble, wish, tray, thought, card, talk, chat, leave, rack) + offers
        /** 画好过的。 */
        val awake = mutableSetOf<String>()
        /** 每样用得最多的颜色，点到时念。 */
        val colors = mutableMapOf<String, String?>()
        var isReady = false
    }
    private var place: Place? = null

    /** 正在画的。world、id 是存在哪；许愿画吃的没有 thing，存在 _wishes 里。 */
    private class Board(val world: String, val id: String, val thing: WorldLook.Thing?, val ticket: Core.Life.Ticket?, val engine: PaintEngine, val view: BoardView, var isAwake: Boolean)
    private var board: Board? = null
    /** 正在打开画板，再点别的不算。 */
    private var isOpening = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // 电脑上看用：指定过画得多细就记住，从桌面点开也一样
        intent.getStringExtra("lush")?.let { memory.edit().putString("lush", it).apply() }
        Lush.tested = memory.getString("lush", null).orEmpty()
        Pulse.isOn = intent.getBooleanExtra("pulse", false)
        Pulse.slow = intent.getIntExtra("slow", 0)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 30) { // 刘海那边也画满
            window.setDecorFitsSystemWindows(false)
            window.attributes = window.attributes.apply { layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS }
        }
        volumeControlStream = android.media.AudioManager.STREAM_MUSIC
        val folder = File(filesDir, "content")
        unpack(assets, folder)
        Core.begin(folder, File(filesDir, "language.json"))
        org.json.JSONObject(assets.open("tall.json").use { it.reader().readText() }).run { keys().forEach { Core.tall("art:$it", getDouble(it).toFloat()) } } // 她的画站起来有多高
        store = ArtStore(File(filesDir, "worlds"))
        sound = Sound(this)
        chat = Chat(this, sound, ::askMic)
        chat.check()
        // 专门给哪一家做的包：那家家长已经跟发包的人说好了，包里带着配对码和 isAgreed，第一次打开就把聊天开好，只剩系统问麦克风。
        // 通用的包没有这两项，聊天照旧默认关着，要家长自己看说明、打开
        if (gift?.optBoolean("isAgreed") == true && !memory.getBoolean("chatGiven", false)) {
            memory.edit().putBoolean("chatGiven", true).apply()
            chat.tell("agree")
        }
        // 试真的聊天：--ez speak true 用 files/hear 里的录音代替麦克风，一次一段。只有调试版认
        if (isDebug && intent.getBooleanExtra("speak", false)) java.io.File(getExternalFilesDir(null), "hear").listFiles().orEmpty().sorted().forEach { one ->
            val raw = java.nio.ByteBuffer.wrap(one.readBytes(), 44, (one.length() - 44).toInt()).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
            chat.ear.stand += ShortArray(raw.remaining()).also { raw.get(it) }
        }
        // 试听写：把录好的几段（16 kHz 单声道 wav）推到 files/hear 里，挨个认出来写进日志。只有调试版认
        if (isDebug && intent.getBooleanExtra("hear", false)) java.io.File(getExternalFilesDir(null), "hear").listFiles().orEmpty().sorted().let { all ->
            fun next(i: Int) {
                val one = all.getOrNull(i) ?: return Unit.also { Log.i(WorldView.TAG, "试听写完了，内存 ${android.os.Debug.getPss() / 1024} MB") }
                val raw = java.nio.ByteBuffer.wrap(one.readBytes(), 44, (one.length() - 44).toInt()).order(java.nio.ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                chat.ear.read(FloatArray(raw.remaining()) { raw.get(it) / 32768f }) { zh, en, code ->
                    Log.i(WorldView.TAG, "试听写 ${one.name} 中「${zh?.text}」英「${en?.text}」$code")
                    next(i + 1)
                }
            }
            next(0)
        }
        main.post(chatLook)
        settings.preview = intent.getIntExtra("preview", 0) // 测试用：--ei preview 1 傍晚，2 晚上
        obey()
        undoFolder.deleteRecursively() // 上次运行留下的撤销记录没用了
        frame = FrameLayout(this)
        setContentView(frame)
        // 测试用：adb shell am start … --es world forest 直接进一个世界，--ez painted true 全涂上颜色
        val wanted = Core.all.firstOrNull { it.id == intent.getStringExtra("world") }
        if (intent.getStringExtra("world") == "mine") openIsland() else if (wanted != null) enter(wanted) else showUniverse()
    }

    // MARK: 宇宙

    private fun showUniverse(fresh: String? = null) {
        val opened = Core.open()
        val current = memory.getString("world", null)?.takeIf { it in opened } ?: Core.all.first().id
        val view = UniverseView(this, current, opened, fresh, onLocked = { sound.tone(300.0, 0.12, 0.1f) }, onFresh = {
            fanfare()
            sound.say(Core.Said("A new world! ${it.en}!", "新的世界，${it.name}！"))
            Log.i(WorldView.TAG, "新世界 ${it.id}")
        }, onMine = { clearUniverse(); main.postDelayed(::openIsland, 400) }) { world ->
            sound.tone(660.0, 0.14, 0.1f, 990.0)
            sound.say(Core.Said(world.en + "!", world.name))
            clearUniverse()
            main.postDelayed({ enter(world) }, 400) // 先让她看到岛动起来，再去忙着装
        }
        universe = view
        frame.addView(view)
        lock?.let(frame::removeView)
        lock = lockKey().also { frame.addView(it, lockPlace()) }
        book?.let(frame::removeView)
        growth?.let(frame::removeView)
        growth = null
        if (resources.configuration.smallestScreenWidthDp < 600) book = bookKey().also { frame.addView(it, bookPlace()) }
        else { // 平板地方大：上面正中间是「我的宇宙 | 我的创作」，右下角是「我的成长」，和 iPad 一样
            book = Key(this, "我的创作", ::tabs).act(::openGallery).apply { post { IntArray(2).also(::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 我的创作 ${it[0] + width * 3 / 4} ${it[1] + height / 2} 1 1") } } }
            frame.addView(book, FrameLayout.LayoutParams(dp(352), dp(56), Gravity.CENTER_HORIZONTAL or Gravity.TOP).apply { topMargin = dp(16) })
            growth = LockKey(this, "我的成长，家长长按两秒", ::openParent, "My Growth").also {
                frame.addView(it, FrameLayout.LayoutParams(dp(180), dp(60), Gravity.END or Gravity.BOTTOM).apply { setMargins(0, 0, dp(20), dp(18)) })
            }
        }
        listenBack()
    }

    /** 要去一座岛了：宇宙上面的按钮先收走。 */
    private fun clearUniverse() {
        listOfNotNull(lock, book, growth).forEach(frame::removeView)
        lock = null
        book = null
        growth = null
    }

    private var growth: LockKey? = null
    /** 「我的宇宙 | 我的创作」：现在就在宇宙里，点整条都是去创作。 */
    private fun tabs(key: Key, g: android.graphics.Canvas, s: Float) {
        val w = key.width.toFloat()
        val brush = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { typeface = android.graphics.Typeface.create("sans-serif-medium", android.graphics.Typeface.BOLD); textAlign = android.graphics.Paint.Align.CENTER }
        fun bar(left: Float, right: Float, high: Float, color: Int) { brush.color = color; g.drawRoundRect(left, -high / 2, right, high / 2, high / 2, high / 2, brush) }
        bar(-w / 2, w / 2, s, Color.argb(130, 60, 45, 130))
        bar(-w / 2 + s * 0.1f, -s * 0.05f, s * 0.8f, VIOLET)
        brush.color = Color.WHITE
        brush.textSize = s * 0.3f
        for ((k, one) in listOf(R.drawable.ic_home to "My Universe", R.drawable.ic_star to "My Creations").withIndex()) {
            val mid = w / 4 * (if (k == 0) -1 else 1)
            g.drawText(one.second, mid + s * 0.2f, s * 0.1f, brush)
            g.save()
            g.translate(mid - brush.measureText(one.second) / 2 - s * 0.08f, 0f)
            Key.icon(this, g, one.first, s * 0.36f, Color.parseColor("#ffc83d"))
            g.restore()
        }
    }

    // MARK: 世界

    private fun enter(world: Core.Planet) {
        val now = Place(world.id, Core.open(world.id))
        place = now
        memory.edit().putString("world", world.id).apply()
        val ease = ease(now)
        Lush.isPoor = ease.level >= Ease.POOR
        now.view = WorldView(this, now.id, now.look, ::tapped, { ready(now) }, ease, intent.getBooleanExtra("vulkan", false))
        now.view.isTold = intent.getBooleanExtra("tell", false)
        frame.addView(now.view, 0)
        now.home = Key.round(this, "回到宇宙", R.drawable.ic_home, VIOLET).act { leaveWorld() }
        now.home.visibility = View.INVISIBLE
        now.view.onDoor = { knock(now) }
        now.view.onGift = { slot ->
            val isOurs = place === now && now.isReady && board == null && !isOpening && now.view.play?.taps(slot) == true
            if (isOurs) { hidePen(); sound.tone(880.0, 0.1, 0.1f); Log.i(WorldView.TAG, "点到惊喜 $slot") }
            isOurs
        }
        now.view.onGame = { x, y, id ->
            val isOurs = place === now && now.isReady && board == null && !isOpening && now.view.play?.touches(x, y, id) == true
            if (isOurs) { hidePen(); Log.i(WorldView.TAG, "点到台上的 ${id ?: "-"}") }
            isOurs
        }
        now.view.onToy = { key, size, done -> store.line.execute { mold(key, size)?.let { (bytes, page) -> main.post { done(bytes, page) } } ?: Log.e(WorldView.TAG, "做不出 $key") } }
        now.hints = HintView(this, now.view)
        frame.addView(now.hints, 1)
        frame.addView(now.home, 2, FrameLayout.LayoutParams(dp(68), dp(68)).apply { setMargins(max(dp(16), hole() + dp(8)), dp(14), 0, 0) })
        now.stars = StarsView(this).apply { visibility = View.INVISIBLE }
        frame.addView(now.stars, 3, FrameLayout.LayoutParams(dp(132), dp(52), Gravity.END or Gravity.TOP).apply { setMargins(0, dp(20), max(dp(16), hole() + dp(8)) + dp(128), 0) })
        now.lock = lockKey().apply { visibility = View.INVISIBLE }
        frame.addView(now.lock, 4, lockPlace())
        now.book = bookKey().apply { visibility = View.INVISIBLE }
        frame.addView(now.book, 5, bookPlace())
        now.bubble = BubbleView(this) { now.view.play?.tell(Core.Life.Tell.AGAIN) }
        frame.addView(now.bubble, 6, FrameLayout.LayoutParams(dp(400), dp(96), Gravity.START or Gravity.BOTTOM).apply { setMargins(max(dp(16), hole() + dp(8)), 0, 0, dp(14)) })
        now.view.onShow = { show(it, now) }
        dress(now, isDemo = intent.getBooleanExtra("painted", false))
        now.view.resume()
        listenBack()
    }

    /** 这台设备上次省到哪一档，接着用。--ei ease 2 从那一档开始，不记。 */
    private fun ease(now: Place): Ease {
        val today = System.currentTimeMillis() / 86_400_000
        val asked = intent.getIntExtra("ease", -1)
        val level = if (asked >= 0) asked else Ease.start(memory.getInt("ease", 0), memory.getLong("easeDay", today), today)
        return Ease(level) { new ->
            if (asked < 0) memory.edit().putInt("ease", new).putLong("easeDay", today).apply()
            now.view.relax()
        }
    }

    /** 都装好了：把宇宙那一页拿走。 */
    private fun ready(now: Place) {
        if (place !== now) return
        now.isReady = true
        now.home.visibility = View.VISIBLE
        count(now)
        now.stars.visibility = View.VISIBLE
        now.lock.visibility = View.VISIBLE
        now.book.visibility = View.VISIBLE
        for (one in now.look.things) tellPaint(now, one.id)
        watch.run()
        mouth.run()
        tellPainted(now)
        bringDrawings(now)
        play(now)
        tellMic()
        now.view.play?.dress(assets.list("models/${now.id}/wear").orEmpty().flatMap { who -> assets.list("models/${now.id}/wear/$who").orEmpty().map { "$who/" + it.removeSuffix(".glb") } })
        // 自动试玩、截图时不来邀请，也没有按钮；--ez offers true 才有；--es talk jump（call、choose、guess、teach）马上演
        if ((intent.getBooleanExtra("painted", false) || now.view.isTold) && !intent.getBooleanExtra("offers", false)) now.view.play?.tell(Core.Life.Tell.NO_TALK)
        intent.getStringExtra("talk")?.let { what ->
            main.postDelayed(object : Runnable {
                override fun run() {
                    if (place !== now || now.talk != null) return
                    now.view.play?.tryTalk(what)
                    main.postDelayed(this, 1500)
                }
            }, 4000)
        }
        // 测试用：全涂好的那种，门先不冒出来；--ez door true 才要
        if (intent.getBooleanExtra("painted", false) && !intent.getBooleanExtra("door", false)) now.view.play?.tell(Core.Life.Tell.NO_DOOR)
        tellStories(now)
        arrive()
        // 自动试玩、截图时惊喜不来；--ez gift true 才来，马上来一个
        val wantsGift = intent.getBooleanExtra("gift", false)
        if (!wantsGift && (intent.getBooleanExtra("painted", false) || now.view.isTold)) now.view.play?.tell(Core.Life.Tell.NO_GIFTS)
        if (wantsGift) main.postDelayed({ if (place === now) now.view.play?.tell(Core.Life.Tell.TRY_GIFT) }, intent.getIntExtra("giftAfter", 4) * 1000L)
        // --ez story true 小故事一个接一个，每个演一遍
        if (intent.getBooleanExtra("story", false)) main.postDelayed(object : Runnable {
            override fun run() {
                if (place !== now) return
                now.view.play?.tell(Core.Life.Tell.TRY_STORY)
                main.postDelayed(this, 1000)
            }
        }, 3000)
        // 测试用：--ez ask true 马上出一题
        if (intent.getBooleanExtra("ask", false)) main.postDelayed({ if (place === now) now.view.play?.tell(Core.Life.Tell.TRY) }, 4000)
        // --ez wish true 马上许一个愿
        if (intent.getBooleanExtra("wish", false)) now.view.play?.tell(Core.Life.Tell.TRY_WISH)
        else if (intent.getBooleanExtra("painted", false)) now.view.play?.tell(Core.Life.Tell.NO_WISH) // 试玩别的时不来打断
        // --ez feed true 马上喂一次，请不来就过两秒再请
        if (intent.getBooleanExtra("feed", false)) main.postDelayed(object : Runnable {
            override fun run() {
                if (place !== now || now.tray != null) return
                now.view.play?.tell(Core.Life.Tell.TRY_FEED)
                main.postDelayed(this, 2000)
            }
        }, 4000)
        // --ez rest true 马上该休息了
        // 自动试玩聊天：不联网、不开麦克风，对着演好的几句走一遍。只有调试版认
        if (isDebug && intent.getBooleanExtra("chat", false)) main.postDelayed({ if (place === now) chat.tell("pretend") }, 4000)
        if (intent.getBooleanExtra("rest", false)) main.postDelayed({ if (place === now && resting == null) rest() }, 4000)
        // --ez act true 出一道看动作的：请不来就过两秒再请
        if (intent.getBooleanExtra("act", false)) main.postDelayed(object : Runnable {
            override fun run() {
                if (place !== now || now.bubble.visibility == View.VISIBLE) return
                now.view.play?.tell(Core.Life.Tell.TRY_ACT)
                main.postDelayed(this, 2000)
            }
        }, 4000)
        now.home.layoutParams = (now.home.layoutParams as FrameLayout.LayoutParams).apply { leftMargin = max(dp(16), hole() + dp(8)) } // 刚打开时还不知道刘海多宽
        now.home.post { IntArray(2).also(now.home::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 回到宇宙 ${it[0] + now.home.width / 2} ${it[1] + now.home.height / 2} 1 1") } }
        sound.startMusic(now.id + "-music")
        val page = universe ?: return
        universe = null
        page.animate().alpha(0f).setDuration(450).withEndAction { frame.removeView(page) }.start()
    }

    /** 放电影要用别的世界里她涂好的，先告诉 Swift。 */
    private fun tellPainted(now: Place) {
        val isDemo = intent.getBooleanExtra("painted", false)
        store.line.execute {
            val all = painted(isDemo)
            main.post { if (place === now) Core.painted(all) }
        }
    }

    /** 她在各个世界涂好的："世界/元素" 和用得最多的颜色。 */
    private fun painted(isDemo: Boolean) = Core.all.flatMap { world ->
        Core.things(world.id).mapNotNull { id -> (if (isDemo) DEMO[id.hashCode().mod(DEMO.size)] else store.color(world.id, id))?.let { "${world.id}/$id" to it } }
    }.toMap()

    /** 自动试玩：--es game feast 马上开始玩这一样，再一步步替她做；做到第三步故意错一次。 */
    private fun play(now: Place) {
        val what = intent.getStringExtra("game") ?: return
        var step = 0
        var isOn = false
        main.postDelayed(object : Runnable {
            override fun run() {
                val life = now.view.play
                if (place !== now || life == null) return
                val was = isOn
                if (what == "draw" && !isOn) demoDoodle(now)
                isOn = life.game(if (isOn || what == "draw") "" else what, wrong = step == 3)
                if (isOn && intent.getBooleanExtra("hands", false)) return // --ez hands true：只开个头，后面用手指玩
                if (isOn != was) Log.i(WorldView.TAG, if (isOn) "开始玩 $what" else "玩完了 $what")
                if (was && !isOn) return
                if (isOn) step++
                main.postDelayed(this, if (isOn) 3500 else 1500)
            }
        }, 5000)
    }

    /** 替她在白纸上画一辆歪歪的车。 */
    private fun demoDoodle(now: Place) {
        val id = now.view.play?.draft() ?: return
        val brush = Bitmap.createBitmap(Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH, Bitmap.Config.ARGB_8888)
        val pen = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { style = android.graphics.Paint.Style.STROKE; strokeWidth = 34f; strokeCap = android.graphics.Paint.Cap.ROUND; strokeJoin = android.graphics.Paint.Join.ROUND }
        android.graphics.Canvas(brush).run {
            pen.color = Color.parseColor("#ff3b30")
            drawPath(android.graphics.Path().apply { moveTo(420f, 760f); lineTo(430f, 600f); lineTo(640f, 570f); lineTo(740f, 420f); lineTo(1010f, 430f); lineTo(1080f, 590f); lineTo(1220f, 640f); lineTo(1210f, 770f); close() }, pen)
            pen.color = Color.parseColor("#0a84ff")
            drawCircle(600f, 790f, 80f, pen)
            drawCircle(1030f, 800f, 84f, pen)
            pen.color = Color.parseColor("#34c759")
            drawLine(560f, 670f, 900f, 660f, pen)
        }
        store.save("$DRAWN_SHELF/${now.id}", id, Art(isAwake = true), brush)
        Ink.read(brush)?.let { hand(now, id, it) }
        now.view.play?.drew(id)
    }

    private fun leaveWorld(fresh: String? = null) {
        val now = place ?: return
        if (!now.isReady || board != null || isOpening) return
        if (fresh == null) sound.hush()
        sound.tone(660.0, 0.14, 0.1f, 440.0)
        hidePen()
        place = null
        showUniverse(fresh)
        now.extras.forEach(frame::removeView)
        now.view.pause()
        // 宇宙盖上来以后再拆，不闪一下
        universe?.post { frame.removeView(now.view); now.view.close() }
    }

    private fun sheet(world: String, one: WorldLook.Thing) = Sheet(assets, "content/worlds/$world/${one.sheet}", if (Lush.isFurry(this, world, one.id)) "content/worlds/$world/fur/${one.id}.png" else null)

    /** 每样东西贴上她上次画的；没画过的是白纸，天空没画过就留着原来的样子。 */
    private fun dress(now: Place, isDemo: Boolean) {
        store.line.execute { now.hasMirror = org.json.JSONObject(assets.open("content/worlds/${now.id}/world.json").use { it.reader().readText() }).has("mirror") }
        for (one in now.look.things) store.line.execute {
            if (place !== now) return@execute // 已经走了，不用再忙
            val saved = if (isDemo) null else store.read(now.id, one.id)
            val fills = if (isDemo && !one.keepsLook) demo(sheet(now.id, one), one.id) else saved?.first?.fills.orEmpty()
            val isAwake = isDemo || saved?.first?.isAwake == true
            val paper = sheet(now.id, one)
            val page = if (one.keepsLook && fills.isEmpty() && saved?.second == null) null else paper.page(fills, saved?.second)
            if (isAwake && page != null) dots(now, one, page, paper)
            main.post {
                if (isAwake) now.awake += one.id
                now.colors[one.id] = if (isDemo) fills.values.firstOrNull() else saved?.first?.mainColor
                now.used[one.id] = if (isDemo) fills.values.toSet() else saved?.first?.used.orEmpty()
                page?.let { now.view.show(one.id, it, isAwake) }
            }
        }
        store.line.execute { main.post { now.view.dressed() } }
    }

    /** 有镜子的世界：她把小动物的耳朵、尾巴涂成了什么颜色，先量好。只在 store.line 上叫。 */
    private fun dots(now: Place, one: WorldLook.Thing, page: Bitmap, sheet: Sheet) {
        if (!now.hasMirror || !one.isActor) return
        val dots = Ink.dots(page, sheet)
        main.post { Core.dots("art:${now.id}/${one.id}", dots) }
    }

    private fun demo(sheet: Sheet, id: String) = sheet.inside.associate { it.toString() to DEMO[(id.hashCode() + it * 3).mod(DEMO.size)] }

    private var lastNamed = "" to 0L

    /** 念出名字，高兴一下。没涂过的主角直接进画板；别的先冒小画笔，免得想转镜头时误开。 */
    private fun tapped(one: WorldLook.Thing, x: Float, y: Float, isLong: Boolean) {
        val now = place ?: return
        if (!now.isReady || board != null || isOpening) return
        hidePen()
        if (now.view.play?.answers(one.id) == true) { // 正问着：这一下算回答，不进画板
            sound.tone(880.0, 0.1, 0.1f)
            return
        }
        if (one.isGround && !isLong) {
            // 点了空地：最近的小动物走过来。涂好的地面就只做这一样，想换颜色长按
            val dp = resources.displayMetrics.density
            if (now.view.play?.call(x / dp, y / dp) == true) {
                now.hints.ring(x, y)
                sound.tone(660.0, 0.1, 0.1f)
                Log.i(WorldView.TAG, "叫过来")
                if (one.id in now.awake) return
            }
        }
        now.view.play?.tell(Core.Life.Tell.BUSY) // 她正忙着：小任务别这时候插进来，把小画笔收走
        if (isLong) return open(now, one)
        val time = SystemClock.uptimeMillis()
        val again = lastNamed.first == one.id && time - lastNamed.second < 8000
        lastNamed = one.id to time
        // 家长打开了聊天：点涂好的小动物就开始聊，不念名字
        val acts = now.view.play?.acts(one.id) == true
        if (acts && showChat(now)) return
        sound.say(Core.name(now.id, one.id, now.colors[one.id].takeIf { one.id in now.awake }, again = again))
        sound.tone(880.0, 0.1, 0.1f)
        if (!acts) now.view.cheer(one.id)
        if (one.isWorn && one.id in now.awake) openRack(now, one)
        if (one.isHero && one.id !in now.awake) open(now, one) else showPen(now, one, x, y)
    }

    // MARK: 守护者的门

    private fun fanfare() = listOf(523.0, 659.0, 784.0, 1047.0).forEachIndexed { i, f -> main.postDelayed({ sound.tone(f, 0.22, 0.18f) }, i * 120L) }

    /** 点了门。 */
    private fun knock(now: Place) {
        if (place !== now || !now.isReady || board != null || isOpening) return
        hidePen()
        sound.tone(660.0, 0.14, 0.1f, 990.0)
        now.view.play?.tell(Core.Life.Tell.DOOR)
        now.hints.invalidate()
    }

    /** 光铺满画面，散开以后是宇宙。 */
    private fun pass(now: Place, fresh: String?) {
        val light = View(this).apply { setBackgroundColor(Color.parseColor("#fffbe8")); alpha = 0f; isClickable = true }
        frame.addView(light)
        sound.play("spread", 0.6f)
        light.animate().alpha(1f).setDuration(600).withEndAction {
            if (place === now) leaveWorld(fresh)
            light.bringToFront()
            light.animate().alpha(0f).setStartDelay(150).setDuration(900).withEndAction { frame.removeView(light) }.start()
        }.start()
    }

    // MARK: 小任务

    /** 她在忙的时候不出题。 */
    private val watch = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            val now = place ?: return
            tellHour()
            now.view.play?.tell(if (board != null || isOpening || pen != null || sound.isTalking) Core.Life.Tell.BUSY else Core.Life.Tell.FREE)
            main.postDelayed(this, 500)
        }
    }

    private fun tellPaint(now: Place, id: String) { now.view.play?.paint(id, now.colors[id].takeIf { id in now.awake }, now.used[id].orEmpty()) }

    private fun count(now: Place) = now.stars.show(now.look.things.filter { it.isHero }.map { it.id }, now.look.things.map { it.id }, now.awake)

    private fun show(one: Core.Life.Show, now: Place) {
        when (one.kind) {
            "say" -> {
                sound.say(Core.Said(one.en, one.zh))
                now.bubble.show(one.symbols)
                one.ids.firstOrNull()?.let { picture(it, now) }
                one.ticket?.word?.let { word -> now.bubble.put(drawing(word)) } // 菜的线稿
                one.picture?.let { key -> small(key, now) { now.bubble.put(it) } }
                if (one.isAsk) Log.i(WorldView.TAG, "出题 ${one.en}")
            }
            "add" -> { sound.add(one.en, one.zh); one.picture?.let { key -> small(key, now) { now.bubble.put(it) } } }
            "started" -> hidePen()
            "blank" -> blank(one.ids.isNotEmpty(), now)
            "tone" -> sound.tone(one.ids[0].toDouble(), one.ids[1].toDouble(), one.ids[2].toFloat(), one.ids.getOrNull(3)?.toDouble())
            "shelf" -> shelf(one.tray, now)
            "slowly" -> one.en?.let(sound::saySlowly)
            "chinese" -> one.zh?.let(sound::addChinese)
            "picture" -> one.ids.firstOrNull()?.let { picture(it, now) }
            "glow" -> now.hints.glows = one.ids
            "finger" -> one.ids.firstOrNull()?.let { now.hints.finger = it; Log.i(WorldView.TAG, "小手 $it") }
            "right" -> {
                sound.tone(784.0, 0.16, 0.14f)
                main.postDelayed({ sound.tone(1175.0, 0.28, 0.14f) }, 130)
                now.hints.finger = null
                clearTray(now)
                Log.i(WorldView.TAG, "答对了")
            }
            "wish" -> one.ticket?.let { wish(one.ids.first(), it, now) }
            "unwish" -> { now.wish?.let(frame::removeView); now.wish = null }
            "paint" -> one.ticket?.let { ticket ->
                served = one.ids.first()
                hidePen()
                sound.hush()
                now.bubble.hide()
                val thing = now.look.things.firstOrNull { it.id == served }
                if (ticket.kind in GIFTS) paintGift(now, ticket) else if (ticket.kind == "crop") paintCrop(now, ticket) else if (ticket.kind != "color") paintWish(now, ticket) else if (thing != null) open(now, thing, ticket)
            }
            "story" -> Log.i(WorldView.TAG, if (one.ids.isEmpty()) "小故事散场" else "小故事 ${one.ids.first()}")
            "speak" -> sound.say(Core.Said(one.en, one.zh))
            "toy" -> one.ticket?.let { if (it.kind == "crop" || it.kind == "prop") setCrop(now, one.ids[0].toInt(), one.ids[1].toFloat(), it, one.symbols) else setGift(now, one.ids[0].toInt(), one.ids[1].toFloat(), it) }
            "untoy" -> now.view.clear(one.ids.first().toInt())
            "chime" -> when (one.ids.first()) {
                "arrive" -> sound.tone(784.0, 0.4, 0.14f, 1046.0)
                "crack" -> sound.tone(420.0, 0.12, 0.12f)
                "grow" -> sound.tone(660.0, 0.3, 0.12f)
                "letter" -> sound.tone(660.0, 0.3, 0.12f, 990.0)
                "fanfare" -> fanfare()
                "wear" -> sound.play("awaken", 0.5f)
                "note" -> sound.tone(523 * Math.pow(2.0, listOf(0, 2, 4, 7, 9)[one.ids[1].toInt().coerceIn(0, 4)] / 12.0), 0.3, 0.16f) // 一个比一个高
            }
            "till" -> now.view.till(FloatArray(one.ids.size) { one.ids[it].toFloat() })
            "seeds" -> seeds(one.ids, now)
            "sparkle" -> now.hints.burst(now.crumbs, one.ids.first())
            "think" -> one.ticket?.let { think(now, one.ids.first(), it) }
            "unthink" -> { now.thought?.let(frame::removeView); now.thought = null }
            "card" -> one.ticket?.let { letter(now, one.ids.first(), it) }
            "uncard" -> now.card?.let { card -> now.card = null; card.animate().alpha(0f).setDuration(200).withEndAction { frame.removeView(card) }.start() }
            "load" -> tailor(now, one.ids[0], one.ids[1])
            "wear" -> {
                val who = one.ids.first()
                now.view.wear(who, one.ids.drop(1), one.symbols.sumOf { 1 shl SLOTS.indexOf(it) })
                one.ids.drop(1).filter { !now.view.hasSuit(who, it) }.forEach { tailor(now, who, it) }
            }
            "rack" -> rack(one.ids, now)
            "talk" -> talk(one.scene, now)
            "offer" -> offer(one.ids, now)
            "listen" -> { ears.start(one.ids); Log.i(WorldView.TAG, "开麦克风") }
            "unlisten" -> { ears.stop(); now.talk?.loud = 0f }
            "hush" -> sound.hush()
            "greet" -> one.ids.firstOrNull()?.let { sound.play(it, 0.22f) }
            "call" -> one.ids.firstOrNull()?.let { sound.play(it, 0.6f) }
            "tray" -> serveTray(one, now)
            "pick", "light" -> one.ids.firstOrNull()?.let { now.tray?.light(it); sound.tone(880.0, 0.1, 0.1f) }
            "chew" -> { sound.tone(210.0, 0.07, 0.22f, 120.0); Log.i(WorldView.TAG, "喂给 ${one.ids.first()}") }
            "bounce" -> { sound.tone(520.0, 0.12, 0.12f); now.hints.burst(now.crumbs) }
            "bite" -> { sound.tone(210.0, 0.07, 0.22f, 120.0); now.hints.burst(now.crumbs); Log.i(WorldView.TAG, "咬一口") }
            "door" -> { sound.play("awaken", 0.7f); fanfare() }
            "lit" -> sound.tone(1319.0, 0.2, 0.12f)
            "open" -> { fanfare(); now.hints.invalidate(); Log.i(WorldView.TAG, "门打开了") }
            "pass" -> pass(now, one.ids.firstOrNull().takeIf { "new" in one.symbols })
            "over" -> {
                now.bubble.hide()
                now.hints.finger = null
                now.hints.glows = emptyList()
                clearTray(now)
                Log.i(WorldView.TAG, "收起小任务")
            }
        }
    }

    /** 摆出盘子：吃的是她画过的那张，没画过就是线稿。摆着时右上角的先让开。 */
    private fun serveTray(one: Core.Life.Show, now: Place) = store.line.execute {
        val foods = one.ids.mapIndexed { i, food ->
            val saved = one.symbols.getOrNull(i)?.ifEmpty { null }?.let { store.read("_wishes/${now.id}", it) }
            val page = Sheet(FoodPaper.of(this, food)).page(saved?.first?.fills.orEmpty(), saved?.second)
            food to android.graphics.Bitmap.createScaledBitmap(page, 400, 400 * page.height / page.width, true)
        }
        main.post {
            if (place !== now) return@post
            now.tray?.let(frame::removeView)
            val life = now.view.play
            val tray = TrayView(this, foods, max(dp(16), hole() + dp(8)), { x, y -> now.view.actorNear(x, y, now.awake, dp(80).toFloat()) },
                { life?.tell(Core.Life.Tell.HOLD) }, { life?.feed(it) }, { food, who -> life?.feed(food, who) })
            now.tray = tray
            frame.addView(tray, frame.indexOfChild(now.bubble) + 1)
            now.stars.visibility = View.INVISIBLE
            now.lock.visibility = View.INVISIBLE
            now.book.visibility = View.INVISIBLE
        }
    }

    private fun clearTray(now: Place) {
        val tray = now.tray ?: return
        now.tray = null
        tray.leave { frame.removeView(tray) }
        now.stars.visibility = View.VISIBLE
        now.lock.visibility = View.VISIBLE
        now.book.visibility = View.VISIBLE
    }

    // MARK: 小玩法（规则在 Port/Games.swift）

    private fun shelf(tray: Core.Life.Tray?, now: Place) {
        val old = now.shelf
        if (tray != null && old?.change(tray) == true) return
        old?.leave { frame.removeView(old) }
        now.shelf = null
        for (one in listOf(now.stars, now.lock, now.book) + now.offers) one.visibility = if (tray == null) View.VISIBLE else View.INVISIBLE
        tray ?: return
        hidePen()
        val new = GameTray(this, tray, max(dp(16), hole() + dp(8)), { id -> sound.tone(880.0, 0.1, 0.1f); now.view.play?.picks(id) }, { k, x, y -> now.view.play?.drops(k, x, y) == true }, { x, y -> touchMirror(x, y, now) })
        now.shelf = new
        frame.addView(new, frame.indexOfChild(now.bubble))
        if (tray.kind == "mirror") reflect(tray.picture!!, now, new) else for (key in new.wanted) small(key, now) { new.put(key, it) }
    }

    /** 镜子里要整张清楚的，点到哪一块也要知道。 */
    private fun reflect(key: String, now: Place, view: GameTray) {
        now.glass = null
        store.line.execute {
            val page = paper(key, isWhole = true)?.first ?: return@execute
            val (world, id) = key.removePrefix("art:").split("/")
            val sheet = now.look.things.firstOrNull { it.id == id }?.let { sheet(world, it) } ?: return@execute
            sheet.region(0f, 0f) // 先读好，点的时候不等
            main.post { if (now.shelf === view) { now.glass = sheet; view.put(key, page) } }
        }
    }

    private fun touchMirror(x: Float, y: Float, now: Place) {
        val sheet = now.glass ?: return
        now.view.play?.drops(sheet.region(x, y) ?: -1, x.toDouble(), y.toDouble())
    }

    // MARK: 随便画了就能玩（规则在 ios 的 Draw/，画存在 _drawn 里）

    /** 右下角的白纸按钮：能画时在，玩着别的时收起来。 */
    private fun blank(isOn: Boolean, now: Place) {
        val key = now.blank ?: Key(this, "随便画") { g, s ->
            val card = android.graphics.RectF(-s * 0.46f, -s * 0.46f, s * 0.46f, s * 0.46f)
            val brush = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE; setShadowLayer(s * 0.08f, 0f, s * 0.03f, Color.argb(46, 0, 0, 0)) }
            g.drawRoundRect(card, s * 0.24f, s * 0.24f, brush)
            brush.clearShadowLayer()
            brush.style = android.graphics.Paint.Style.STROKE
            brush.strokeWidth = s * 0.05f
            brush.color = Color.parseColor("#ffb3d1")
            g.drawRoundRect(card, s * 0.24f, s * 0.24f, brush)
            Key.icon(this@MainActivity, g, R.drawable.ic_doodle, s * 0.56f, Color.parseColor("#ff6fae"))
        }.act { doodle(now) }.also {
            now.blank = it
            val edge = max(dp(16), hole() + dp(8))
            // 说话、教小熊那两个在最下面一排，它在上面
            frame.addView(it, frame.indexOfChild(now.bubble), FrameLayout.LayoutParams(dp(76), dp(76), Gravity.END or Gravity.BOTTOM).apply { setMargins(0, 0, edge, dp(14 + 84)) })
            it.post { IntArray(2).also(it::getLocationInWindow).let { p -> Log.i(WorldView.TAG, "按钮 随便画 ${p[0] + it.width / 2} ${p[1] + it.height / 2} 1 1") } }
        }
        key.visibility = if (isOn) View.VISIBLE else View.INVISIBLE
    }

    /** 拿一张白纸，上次没画完的接着画。 */
    private fun doodle(now: Place) {
        if (!now.isReady || board != null || isOpening) return
        hidePen()
        val id = now.view.play?.draft() ?: return
        now.view.play?.tell(Core.Life.Tell.BUSY)
        sound.tone(660.0, 0.14, 0.1f, 990.0)
        isOpening = true
        store.line.execute {
            val world = "$DRAWN_SHELF/${now.id}"
            val saved = store.read(world, id)
            val engine = PaintEngine(Sheet(FoodPaper.of(this, null)), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside
            engine.sheet.lines
            main.post { if (!isDestroyed) present(now, world, id, null, Core.Life.Ticket(id, "drawn", null, null), engine, false) }
        }
    }

    /** 画好了：变成立体的，出来让她选吃还是坐。 */
    private fun cutOut(now: Place, board: Board) {
        val engine = board.engine
        store.line.execute {
            val ink = engine.brushCopy()?.let(Ink::read)
            engine.close()
            main.post {
                if (isDestroyed || place !== now || ink == null) return@post
                hand(now, board.id, ink)
                now.view.play?.drew(board.id)
                Log.i(WorldView.TAG, "随便画好了")
            }
        }
    }

    private fun hand(now: Place, id: String, ink: Ink) {
        Core.ink(id, ink)
        now.view.paper("drawn:$id", ink.page)
    }

    /** 上次停在这儿的几样，进来以后摆回去。 */
    private fun bringDrawings(now: Place) {
        val all = now.view.play?.parked().orEmpty()
        store.line.execute {
            for (id in all) {
                val ink = store.read("$DRAWN_SHELF/${now.id}", id)?.second?.let(Ink::read) ?: continue
                main.post { if (place === now) hand(now, id, ink) }
            }
            main.post { if (place === now) now.view.play?.inked() }
        }
    }

    /** 一张画的小图，key 的写法见 Port/Stage.swift。 */
    private fun small(key: String, now: Place, done: (Bitmap) -> Unit) = store.line.execute {
        val page = paper(key, isWhole = true)?.first ?: return@execute
        val small = Bitmap.createScaledBitmap(page, 400, 400 * page.height / page.width, true)
        main.post { if (place === now) done(small) }
    }

    /** key 说的那张画，和它的剪影。isWhole：小图要整张的，不要长毛的那种只有鼻子嘴的。只在 store.line 上叫。 */
    private fun paper(key: String, isWhole: Boolean = false): Triple<Bitmap, () -> FloatArray, Float>? {
        val (kind, rest) = key.split(":", limit = 2)
        when (kind) {
            "art" -> {
                val (world, id) = rest.split("/")
                val isDemo = intent.getBooleanExtra("painted", false)
                if (isWhole && !isDemo) return portrait(world, id)?.let { Triple(it, { floatArrayOf() }, 0f) }
                val (page, sheet) = picture(world, id) ?: return null
                return Triple(page, { FoodPaper.mask(cut(page, sheet)) }, 2f)
            }
            "wish" -> {
                val (world, id, word) = rest.split("/")
                val food = FoodPaper.of(this, word)
                val saved = store.read("_wishes/$world", id)
                return Triple(Sheet(food).page(saved?.first?.fills.orEmpty(), saved?.second), { food.mask(null) }, food.skip)
            }
            else -> {
                val json = org.json.JSONObject(rest)
                val food = FoodPaper.of(json.getJSONArray("parts").texts())
                val fills = json.getJSONArray("colors").texts().withIndex().associate { "${it.index + 2}" to it.value }
                return Triple(Sheet(food).page(fills, null), { food.mask(null) }, food.skip)
            }
        }
    }

    /** 鼓成立体的，最长的一边 size 米。 */
    private fun mold(key: String, size: Float): Pair<ByteArray, Bitmap>? = paper(key)?.let { (page, mask, skip) -> Glb.puffed(mask(), size, skip, hasEdge = true)?.let { it to page } }

    // MARK: 穿衣服

    private fun closet(now: Place, garment: String, print: String) = "_wardrobe/${now.id}/$garment/$print"

    /** 她现在画成的样子；测试时全涂好的那种没存过，照着现涂。 */
    private fun pageOf(now: Place, one: WorldLook.Thing): Bitmap {
        val saved = store.read(now.id, one.id)
        val sheet = sheet(now.id, one)
        return sheet.page(saved?.first?.fills ?: if (intent.getBooleanExtra("painted", false)) demo(sheet, one.id) else emptyMap(), saved?.second)
    }

    /** 读好一件穿着的：模型和她画的那一版。key 是 "衣服:哪一版"。 */
    private fun tailor(now: Place, who: String, key: String) = store.line.execute {
        if (place !== now) return@execute
        val (garment, print) = key.split(":", limit = 2)
        val thing = now.look.things.firstOrNull { it.id == garment } ?: return@execute
        val bytes = try { assets.open("models/${now.id}/wear/$who/$garment.glb").use { it.readBytes() } } catch (_: java.io.IOException) { return@execute }
        val page = print.ifEmpty { null }?.let { store.picture(closet(now, garment, it)) } ?: pageOf(now, thing)
        // 身上的衣服比涂色纸小得多，不用原来那么大
        val small = if (page.width > 1024) Bitmap.createScaledBitmap(page, 1024, 1024 * page.height / page.width, true) else page
        main.post { if (place === now) now.view.tailor(who, key, bytes, small) }
    }

    /** 点了挂着的一件：衣柜打开。以前就涂好、衣柜里还没有的，现在收进去。 */
    private fun openRack(now: Place, one: WorldLook.Thing) {
        val print = java.util.UUID.randomUUID().toString()
        if (now.view.play?.opensRack(one.id, print) == true) store.line.execute { store.keep(closet(now, one.id, print), pageOf(now, one)) }
    }

    private fun rack(ids: List<String>, now: Place) {
        val old = now.rack
        if (ids.isEmpty()) {
            now.rack = null
            now.offers.forEach { it.visibility = View.VISIBLE }
            old?.animate()?.alpha(0f)?.setDuration(200)?.withEndAction { frame.removeView(old) }?.start()
            return
        }
        val garment = ids[0]
        val prints = ids.drop(2)
        if (old == null || old.garment != garment || old.prints != prints) {
            old?.let(frame::removeView)
            val edge = max(dp(16), hole() + dp(8))
            lateinit var new: RackView
            new = RackView(this, garment, prints, { print ->
                store.line.execute {
                    val page = store.picture(closet(now, garment, print)) ?: return@execute
                    val small = Bitmap.createScaledBitmap(page, 320, 320 * page.height / page.width, true)
                    main.post { new.put(print, small) }
                }
            }) { print ->
                sound.tone(if (print.isEmpty()) 660.0 else 880.0, 0.1, 0.1f)
                now.view.play?.puts(print)
            }
            now.rack = new
            now.offers.forEach { it.visibility = View.INVISIBLE }
            frame.addView(new, frame.indexOfChild(now.bubble), FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.END or Gravity.BOTTOM).apply { setMargins(0, 0, edge, dp(12)) })
            Log.i(WorldView.TAG, "衣柜 $garment ${prints.size} 版")
        }
        now.rack?.worn = ids[1]
    }

    // MARK: 和小动物聊天（规则在 Port/Chatting.swift，手脚在 Chat.kt）

    private lateinit var chat: Chat
    private val isDebug get() = applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0

    /** 聊着的时候看得勤一点。 */
    private val chatLook = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            val now = place
            val isOn = if (now != null) showChat(now) else chat.look().isActive
            main.postDelayed(this, if (isOn || parent != null) 40 else 200)
        }
    }

    /** 画上现在的样子；返回正聊着没有。 */
    private fun showChat(now: Place): Boolean {
        val look = chat.look()
        if (look.isActive == (now.chat == null)) {
            val rest = listOf(now.home, now.stars, now.lock, now.book) + now.offers + listOfNotNull(now.blank)
            if (look.isActive) {
                hidePen()
                sound.hush()
                now.chat = ChatView(this, ::tellChat).also { frame.addView(it, frame.indexOfChild(now.bubble)) }
                now.leave = Key.round(this, "回到世界", R.drawable.ic_back, VIOLET).act { tellChat("leave") }.also { frame.addView(it, frame.indexOfChild(now.bubble) + 1, FrameLayout.LayoutParams(now.home.layoutParams as FrameLayout.LayoutParams)) }
            } else {
                now.chat?.let(frame::removeView)
                now.chat = null
                now.leave?.let(frame::removeView)
                now.leave = null
            }
            for (one in rest) one.visibility = if (look.isActive) View.INVISIBLE else View.VISIBLE
            sound.isLow = look.isActive
            chat.attend(look.isActive)
            Log.i(WorldView.TAG, if (look.isActive) "开始聊天 ${look.who}" else "聊天收场")
        }
        now.chat?.let { view ->
            if (view.look?.stage != look.stage || view.look?.isOpen != look.isOpen) Log.i(WorldView.TAG, "聊天 ${look.stage}${if (look.isOpen) " 等她开口" else ""}")
            view.look = look
        }
        return look.isActive
    }

    private fun tellChat(what: String) {
        chat.tell(what)
        place?.let(::showChat)
    }

    // MARK: 开口说、教小熊

    private val ears by lazy {
        Listener(this) { lines, loud, seconds ->
            place?.let { now ->
                now.view.play?.hear(lines, loud, seconds)
                if (seconds > 0) now.talk?.loud = min(1f, loud * 10)
            }
        }
    }

    private fun tellMic() { place?.view?.play?.tell(if (settings.hasMic && Listener.isSupported(this) && Listener.isAllowed(this)) Core.Life.Tell.MIC else Core.Life.Tell.NO_MIC) }

    /** 正说着话没有，要告诉得勤一点：开口说、穿衣服时话一停就轮到下一句。 */
    private val mouth = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            val now = place ?: return
            now.view.play?.tell(if (sound.isTalking) Core.Life.Tell.SPEAKING else Core.Life.Tell.SILENT)
            main.postDelayed(this, 120)
        }
    }

    private fun talk(scene: Core.Life.Scene?, now: Place) {
        if (scene == null) {
            now.talk?.let(frame::removeView)
            now.talk = null
            now.leave?.let(frame::removeView)
            now.leave = null
            for (one in listOf(now.home, now.stars, now.lock, now.book)) one.visibility = View.VISIBLE
            Log.i(WorldView.TAG, "开口说收场")
            return
        }
        val view = now.talk ?: TalkView(this, now.view, max(dp(16), hole() + dp(8)), sound::isTalking, { now.view.play?.tell(Core.Life.Tell.SKIP) }, { word ->
            sound.tone(660.0, 0.14, 0.1f, 990.0)
            now.view.play?.choose(word)
        }).also { new ->
            now.talk = new
            hidePen()
            frame.addView(new, frame.indexOfChild(now.bubble))
            for (one in listOf(now.home, now.stars, now.lock, now.book)) one.visibility = View.INVISIBLE
            now.leave = Key.round(this, "不玩了", R.drawable.ic_back, VIOLET).act { now.view.play?.tell(Core.Life.Tell.LEAVE) }.also { frame.addView(it, frame.indexOfChild(now.bubble) + 1, FrameLayout.LayoutParams(now.home.layoutParams as FrameLayout.LayoutParams)) }
            Log.i(WorldView.TAG, "开口说 ${scene.kind} ${scene.who}")
            if (scene.kind != "teach") store.line.execute { for (one in scene.options) optionPicture(scene.kind, one, now, new) }
        }
        if (view.scene?.phase != scene.phase || view.scene?.isOpen != scene.isOpen || view.scene?.got != scene.got) Log.i(WorldView.TAG, "台上 ${scene.kind} ${scene.phase} ${if (scene.isOpen) "可以点" else "等着"} ${scene.got ?: "-"}")
        view.scene = scene
    }

    /** 二选一的吃的是她画过的那张，没画过就是线稿；包裹里是她涂的那样。 */
    private fun optionPicture(kind: String, one: Core.Life.Scene.Option, now: Place, view: TalkView) {
        val page = if (kind == "choose") {
            val saved = one.picture?.let { store.read("_wishes/${now.id}", it) }
            Sheet(FoodPaper.of(this, one.word)).page(saved?.first?.fills.orEmpty(), saved?.second)
        } else {
            val thing = now.look.things.firstOrNull { it.id == one.picture } ?: return
            val saved = store.read(now.id, thing.id)
            Sheet(assets, "content/worlds/${now.id}/${thing.sheet}", null).page(saved?.first?.fills.orEmpty(), saved?.second)
        }
        val small = android.graphics.Bitmap.createScaledBitmap(page, 480, 480 * page.height / page.width, true)
        main.post { view.pictures[one.word] = small }
    }

    /** 右下角的按钮：对小动物说话、教小熊。 */
    private fun offer(all: List<String>, now: Place) {
        now.offers.forEach(frame::removeView)
        val edge = max(dp(16), hole() + dp(8))
        now.offers = all.mapIndexed { i, one ->
            val isTalk = one == "talk"
            val key = Key.round(this, if (isTalk) "对小动物说话" else "教小熊", if (isTalk) R.drawable.ic_mouth else R.drawable.ic_palette, if (isTalk) Color.parseColor("#ff9f0a") else VIOLET).act {
                if (board != null || isOpening) return@act
                hidePen()
                sound.tone(660.0, 0.14, 0.1f, 990.0)
                now.view.play?.tell(if (isTalk) Core.Life.Tell.TALK else Core.Life.Tell.TEACH)
            }
            frame.addView(key, frame.indexOfChild(now.bubble), FrameLayout.LayoutParams(dp(76), dp(76), Gravity.END or Gravity.BOTTOM).apply { setMargins(0, 0, edge + i * dp(84), dp(14)) })
            key.post { IntArray(2).also(key::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 ${key.contentDescription} ${it[0] + key.width / 2} ${it[1] + key.height / 2} 1 1") } }
            key
        }
    }

    /** 离开世界的画面（家长中心、我的创作、休息、切出去）：不玩了，麦克风马上关。 */
    private fun stopTalk() {
        ears.stop()
        tellChat("cancel")
        place?.view?.play?.tell(Core.Life.Tell.LEAVE)
    }

    private var onMic: ((Boolean) -> Unit)? = null

    /** 家长打开了麦克风：没问过系统就先问。答完告诉设置那一行。 */
    private fun askMic(then: (Boolean) -> Unit) {
        if (Listener.isAllowed(this)) return then(true)
        onMic = then
        requestPermissions(arrayOf(android.Manifest.permission.RECORD_AUDIO), 1)
    }

    override fun onRequestPermissionsResult(code: Int, names: Array<out String>, answers: IntArray) {
        super.onRequestPermissionsResult(code, names, answers)
        onMic?.invoke(Listener.isAllowed(this))
        onMic = null
    }

    /** 气泡里的小图：她自己涂的那个；没涂过就用线稿。 */
    private fun picture(id: String, now: Place) {
        val thing = now.look.things.firstOrNull { it.id == id } ?: return
        store.line.execute {
            val saved = store.read(now.id, id)
            // 长毛的那种纸只描鼻子嘴，小图要看得出是谁，用原来的线稿
            val page = Sheet(assets, "content/worlds/${now.id}/${thing.sheet}", null).page(saved?.first?.fills.orEmpty(), saved?.second)
            val small = android.graphics.Bitmap.createScaledBitmap(page, 320, 320 * page.height / page.width, true)
            main.post { if (place === now) now.bubble.put(small) }
        }
    }

    private var pen: Key? = null
    private val penTimer = Runnable { hidePen() }

    private fun showPen(now: Place, one: WorldLook.Thing, x: Float, y: Float) {
        val side = dp(76)
        // 放在手指右上角，不挡住它；靠边时往里挪
        val left = (x + dp(18)).toInt().coerceIn(0, max(0, frame.width - side))
        val top = (y - dp(18) - side).toInt().coerceIn(0, max(0, frame.height - side))
        val key = Key.round(this, "涂它", R.drawable.ic_pen, VIOLET).act { hidePen(); open(now, one) }
        frame.addView(key, FrameLayout.LayoutParams(side, side).apply { setMargins(left, top, 0, 0) })
        key.alpha = 0f
        key.animate().alpha(1f).setDuration(160).start()
        pen = key
        // 自动试玩的机器慢，多留一会儿
        main.postDelayed(penTimer, (if (one.id in now.awake) 8000L else 4000L) * if (now.view.isTold) 8 else 1)
        Log.i(WorldView.TAG, "按钮 涂它 ${left + side / 2} ${top + side / 2} $side $side")
    }

    private fun hidePen() {
        main.removeCallbacks(penTimer)
        pen?.let(frame::removeView)
        pen = null
    }

    // MARK: 画板

    private fun open(now: Place, one: WorldLook.Thing, ticket: Core.Life.Ticket? = null) {
        if (board != null || isOpening) return
        if (ticket == null) now.view.play?.tell(Core.Life.Tell.DROP) // 去涂别的：愿望先放下
        isOpening = true
        Core.paints(now.id, one.id)
        store.line.execute {
            val saved = store.read(now.id, one.id)
            val engine = PaintEngine(sheet(now.id, one), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside // 在后台先算好，打开就能画
            engine.sheet.lines
            main.post { if (!isDestroyed) present(now, now.id, one.id, one, ticket, engine, saved?.first?.isAwake == true) }
        }
    }

    /** 小动物想吃的，或者一个惊喜：拿一张现画的画纸，上次没画完的接着画。 */
    private fun paintWish(now: Place, ticket: Core.Life.Ticket) {
        if (board != null || isOpening) return
        isOpening = true
        store.line.execute {
            val world = "_wishes/${now.id}"
            val saved = store.read(world, ticket.id)
            val paper = FoodPaper.of(this, ticket.word)
            val engine = PaintEngine(Sheet(paper), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside
            engine.sheet.lines
            main.post { if (!isDestroyed) present(now, world, ticket.id, null, ticket, engine, false) }
        }
    }

    // MARK: 每天的惊喜（规则在 Port/Gifts.swift）

    /** 这份惊喜现在的样子：没打开的是她画的那张纸，孵出来的小家伙穿着她画的蛋。只在 store.line 上叫。 */
    private fun giftPage(one: Core.Life.Ticket): android.graphics.Bitmap {
        val saved = store.read(GIFT_SHELF, one.id)
        val egg = Sheet(FoodPaper.gift(this, one.word!!)).page(saved?.first?.fills.orEmpty(), saved?.second, hasLines = one.color == null)
        return if (one.color == null) egg else FoodPaper.hatched(this, one.color, egg, saved?.first?.mainColor)
    }

    /** 在后台做好立体的，摆进第 slot 格。 */
    private fun setGift(now: Place, slot: Int, size: Float, one: Core.Life.Ticket) {
        now.gifts[one.id] = slot
        store.line.execute {
            val form = one.color ?: one.word!!
            val toy = Glb.toy(FoodPaper.gift(this, form), null, size) ?: return@execute
            val page = giftPage(one)
            main.post { if (place === now) now.view.put(slot, form, toy, page, size) }
        }
    }

    // MARK: 种菜（规则在 Port/Farm.swift）

    /** 一样菜的线稿，画过一次就留着。 */
    private fun drawing(word: String) = drawings.getOrPut(word) { android.graphics.Bitmap.createScaledBitmap(FoodPaper.of(this, word).lines, 400, 300, true) }
    private val drawings = mutableMapOf<String, android.graphics.Bitmap>()

    /** 小芽、篮子，和她种出来的：一次种的几个是同一张画，只做一次。只在 store.line 上用。 */
    private val crops = object : LinkedHashMap<String, Pair<ByteArray, android.graphics.Bitmap>>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Pair<ByteArray, android.graphics.Bitmap>>?) = size > 6
    }

    private fun setCrop(now: Place, slot: Int, size: Float, one: Core.Life.Ticket, parts: List<String>) = store.line.execute {
        if (place !== now) return@execute
        val made = crops.getOrPut(one.id) {
            val paper = if (one.kind == "prop") FoodPaper.of(parts) else FoodPaper.of(this, one.word)
            val saved = if (one.kind == "crop") store.read("$CROP_SHELF/${now.id}", one.id) else null
            val fills = one.color?.split(",")?.withIndex()?.associate { "${it.index + 2}" to it.value } ?: saved?.first?.fills.orEmpty()
            val page = Sheet(paper).page(fills, saved?.second)
            val toy = Glb.toy(paper, null, size) ?: return@execute
            toy to android.graphics.Bitmap.createScaledBitmap(page, page.width / 2, page.height / 2, true) // 小东西上的画不用整张那么大
        }
        main.post { if (place === now) now.view.put(slot, one.word!!, made.first, made.second, size, "${one.kind}:${one.id}") }
    }

    /** 种什么：下面一排线稿，点一样就去画它。 */
    private fun seeds(words: List<String>, now: Place) {
        now.seeds?.let { old -> old.animate().alpha(0f).setDuration(200).withEndAction { frame.removeView(old) }.start() }
        now.seeds = null
        if (words.isEmpty()) return
        val side = min(dp(if (resources.configuration.smallestScreenWidthDp < 600) 76 else 104), (frame.width - dp(40)) / words.size - dp(10))
        val row = android.widget.LinearLayout(this).apply {
            setPadding(dp(14), dp(8), dp(14), dp(8))
            background = android.graphics.drawable.GradientDrawable().apply { cornerRadius = dp(60).toFloat(); setColor(Color.argb(150, 255, 255, 255)) }
        }
        val clear = android.graphics.Paint(android.graphics.Paint.ANTI_ALIAS_FLAG or android.graphics.Paint.FILTER_BITMAP_FLAG)
        for (word in words) {
            val picture = drawing(word)
            val key = Key(this, word) { g, s ->
                clear.color = Color.WHITE
                g.drawCircle(0f, 0f, s / 2, clear)
                val w = s * 0.43f
                g.drawBitmap(picture, null, android.graphics.RectF(-w, -w * 0.75f, w, w * 0.75f), clear)
            }.act {
                if (board != null || isOpening) return@act
                sound.tone(660.0, 0.14, 0.1f, 990.0)
                now.view.play?.sow(word)
            }
            row.addView(key, android.widget.LinearLayout.LayoutParams(side, side).apply { setMargins(dp(4), 0, dp(4), 0) })
            key.postDelayed({ IntArray(2).also(key::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 种子:$word ${it[0] + key.width / 2} ${it[1] + key.height / 2} 1 1") } }, 400) // 等它滑到位
        }
        now.bubble.hide()
        now.seeds = row
        frame.addView(row, frame.indexOfChild(now.bubble) + 1, FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT, Gravity.CENTER_HORIZONTAL or Gravity.BOTTOM).apply { bottomMargin = dp(14) })
        row.alpha = 0f
        row.translationY = dp(40).toFloat()
        row.animate().alpha(1f).translationY(0f).setDuration(260).start()
        Log.i(WorldView.TAG, "种子盘子 ${words.size} 样")
    }

    private fun paintCrop(now: Place, one: Core.Life.Ticket) {
        if (board != null || isOpening) return
        isOpening = true
        store.line.execute {
            val world = "$CROP_SHELF/${now.id}"
            val saved = store.read(world, one.id)
            val engine = PaintEngine(Sheet(FoodPaper.of(this, one.word)), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside
            engine.sheet.lines
            main.post { if (!isDestroyed) present(now, world, one.id, null, one, engine, false) }
        }
    }

    /** 画好了，种下去。 */
    private fun plant(now: Place, board: Board) {
        val engine = board.engine
        store.line.execute {
            val color = engine.mainColor()
            val used = engine.art(true).used.map(Color::parseColor)
            store.note(board.world, board.id, color)
            engine.close()
            main.post {
                if (isDestroyed || place !== now) return@post
                now.crumbs = used
                now.view.play?.plants(board.id, color)
                Log.i(WorldView.TAG, "种下 ${board.ticket?.word}")
            }
        }
    }

    private fun paintGift(now: Place, one: Core.Life.Ticket) {
        if (board != null || isOpening) return
        isOpening = true
        store.line.execute {
            val saved = store.read(GIFT_SHELF, one.id)
            val engine = PaintEngine(Sheet(FoodPaper.gift(this, one.word!!)), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside
            engine.sheet.lines
            main.post { if (!isDestroyed) present(now, GIFT_SHELF, one.id, null, one, engine, false) }
        }
    }

    /** 从惊喜的画板回来：先换上她画的样子；画好了就打开它。 */
    private fun unwrap(now: Place, board: Board, isDone: Boolean) {
        val engine = board.engine
        store.line.execute {
            if (isDone) store.note(board.world, board.id, engine.mainColor())
            val page = engine.page()
            val used = engine.art(true).used.map(Color::parseColor)
            engine.close()
            main.post {
                val slot = now.gifts[board.id]
                if (isDestroyed || place !== now || slot == null) return@post
                now.crumbs = used
                now.view.repaint(slot, page) { if (isDone) { now.view.play?.opens(board.id); Log.i(WorldView.TAG, "打开惊喜 ${board.ticket?.kind}") } }
            }
        }
    }

    /** 她以前画的那一张：许愿画的（food、surprise）或者涂过的（paint）；one.color 是哪个世界。只在 store.line 上叫。 */
    private fun oldPicture(one: Core.Life.Ticket): android.graphics.Bitmap? {
        val world = one.color ?: return null
        if (one.kind == "paint") return portrait(world, one.id)
        val saved = store.read("_wishes/$world", one.id)
        return Sheet(FoodPaper.of(this, one.word)).page(saved?.first?.fills.orEmpty(), saved?.second)
    }

    /** 她涂的那样东西的整张纸，带着原来的线。只在 store.line 上叫。 */
    private fun portrait(world: String, id: String): android.graphics.Bitmap? {
        val thing = Core.open(world).things.firstOrNull { it.id == id } ?: return null
        val saved = store.read(world, id)
        return Sheet(assets, "content/worlds/$world/${thing.sheet}", null).page(saved?.first?.fills.orEmpty(), saved?.second)
    }

    private fun think(now: Place, who: String, one: Core.Life.Ticket) = store.line.execute {
        val image = oldPicture(one) ?: return@execute
        main.post {
            if (place !== now || board != null) return@post
            now.thought?.let(frame::removeView)
            val view = ThoughtView(this, now.view, image, who)
            now.thought = view
            frame.addView(view, frame.indexOfChild(now.hints) + 1)
            Log.i(WorldView.TAG, "想起来 $who ${one.kind}")
        }
    }

    private fun letter(now: Place, who: String, one: Core.Life.Ticket) = store.line.execute {
        val image = oldPicture(one) ?: return@execute
        val face = portrait(now.id, who)
        main.post {
            if (place !== now || board != null) return@post
            now.card?.let(frame::removeView)
            val view = CardView(this, image, face) { now.view.play?.tell(Core.Life.Tell.CLOSE_CARD) }
            now.card = view
            frame.addView(view)
            Log.i(WorldView.TAG, "打开信 $who ${one.kind}")
        }
    }

    /** 家长先看一遍：不等明天，马上来一个。要先进一个世界。 */
    private fun rehearseGift() {
        closeParent()
        place?.view?.play?.tell(Core.Life.Tell.TRY_GIFT)
    }

    /** 头上冒出泡泡，画着它想要的。 */
    private fun wish(who: String, ticket: Core.Life.Ticket, now: Place) = store.line.execute {
        val image = if (ticket.kind == "food") FoodPaper.of(this, ticket.word).lines.let { android.graphics.Bitmap.createScaledBitmap(it, 400, 300, true) } else null
        main.post {
            if (place !== now || board != null) return@post
            now.wish?.let(frame::removeView)
            val view = WishView(this, now.view, image, ticket.color?.let(Color::parseColor), who) { hidePen(); now.view.play?.tell(Core.Life.Tell.ACCEPT) }
            now.wish = view
            frame.addView(view, frame.indexOfChild(now.hints) + 1, FrameLayout.LayoutParams(dp(172), dp(136)))
            Log.i(WorldView.TAG, "许愿 $who ${ticket.kind} ${ticket.word.orEmpty()}")
        }
    }

    /** 画好了：鼓成立体的，交给乌云送去。 */
    private fun serve(now: Place, board: Board) {
        val engine = board.engine
        val who = served ?: return
        val size = (now.view.size(who) * 0.85f).coerceIn(0.4f, 0.7f)
        store.line.execute {
            val color = engine.mainColor()
            val used = engine.art(true).used.map(Color::parseColor)
            store.note(board.world, board.id, color)
            val toy = Glb.toy(FoodPaper.of(this, board.ticket?.word), engine.brushCopy(), size)
            val page = engine.page()
            engine.close()
            main.post {
                if (isDestroyed || place !== now) return@post
                now.crumbs = used
                if (toy == null) now.view.play?.tell(Core.Life.Tell.KEEP)
                else now.view.bring(toy, page) { now.view.play?.serve(color); Log.i(WorldView.TAG, "送吃的 ${board.ticket?.word.orEmpty()}") }
            }
        }
    }
    /** 正在替谁实现愿望。 */
    private var served: String? = null

    private fun present(now: Place, world: String, id: String, one: WorldLook.Thing?, ticket: Core.Life.Ticket?, engine: PaintEngine, isAwake: Boolean) {
        isOpening = false
        val view = BoardView(this, engine, sound, ::close)
        board = Board(world, id, one, ticket, engine, view, isAwake)
        engine.onEdit = {
            view.refresh()
            chatPainted(engine)
            if (one?.isWorn == true) now.view.play?.edits(one.id)
            main.removeCallbacks(save)
            main.postDelayed(save, 600)
        }
        frame.addView(view)
        view.alpha = 0f
        view.animate().alpha(1f).setDuration(220).withEndAction { if (board?.view === view) now.view.pause() }.start() // 盖住了就不用再画 3D
        listenBack()
        startChat(world, id.takeIf { one != null }.orEmpty(), engine)
        Log.i(WorldView.TAG, "打开画板 ${ticket?.word ?: ticket?.kind ?: id}")
    }

    // MARK: 涂色时陪聊（规则在 Port/PaintTalk.swift）

    /** 记到第几步了；撤销以后步数会变少。 */
    private var chatSteps = 0
    private val chatTick = object : Runnable {
        override fun run() {
            val engine = board?.engine ?: return
            if (settings.hasPaintTalk && settings.hasVoice && parent == null && resting == null) Core.chatLine(engine.isDrawing, sound.isTalking, engine.filled)?.let {
                Log.i(WorldView.TAG, "陪聊 ${it.en}")
                sound.say(it)
            }
            main.postDelayed(this, 300)
        }
    }

    private fun startChat(world: String, id: String, engine: PaintEngine?) {
        main.removeCallbacks(chatTick)
        Core.chat(world, if (settings.hasPaintTalk && settings.hasVoice) id else "")
        chatSteps = engine?.stepCount ?: return
        if (id.isNotEmpty()) main.postDelayed(chatTick, 300)
    }

    private fun chatPainted(engine: PaintEngine) {
        val isNew = engine.stepCount > chatSteps
        chatSteps = engine.stepCount
        val last = if (isNew) engine.lastPainted() else null
        Core.chatted(last?.first, last?.second.orEmpty())
    }

    private val save = Runnable { keep() }

    private fun keep() {
        val board = board ?: return
        main.removeCallbacks(save)
        store.save(board.world, board.id, board.engine.art(board.isAwake), board.engine.brushCopy())
    }

    /** 没点「画好了」就退出的，也把画贴上、存下，留着下次接着画。 */
    private fun close(isDone: Boolean) {
        val board = board ?: return
        isle?.let { board.view.finish(); return closeSkin(it, board, isDone) }
        val now = place ?: return
        board.view.finish()
        startChat("", "", null)
        val thing = board.thing
        val isNew = !board.isAwake
        if (isDone) {
            board.isAwake = true
            sound.play("awaken", 0.7f)
            if (thing != null) {
                now.awake += thing.id
                sound.play(thing.id, 0.5f) // 会叫的小动物叫一声
            }
        } else if (board.ticket != null) now.view.play?.tell(Core.Life.Tell.KEEP)
        keep()
        this.board = null
        listenBack()
        now.view.resume()
        board.view.animate().alpha(0f).setDuration(220).withEndAction { frame.removeView(board.view) }.start()
        val engine = board.engine
        if (thing == null) {
            if (board.ticket?.kind in GIFTS) unwrap(now, board, isDone) else if (isDone && board.ticket?.kind == "crop") plant(now, board) else if (isDone && board.ticket?.kind == "drawn") cutOut(now, board) else if (isDone) serve(now, board) else store.line.execute(engine::close)
            return
        }
        store.line.execute {
            val page = engine.page()
            val color = engine.mainColor()
            val used = engine.art(true).used
            store.note(now.id, thing.id, color)
            dots(now, thing, page, engine.sheet)
            engine.close()
            main.post {
                if (isDestroyed || place !== now) return@post
                now.colors[thing.id] = color
                now.used[thing.id] = used
                tellPaint(now, thing.id)
                count(now)
                now.view.show(thing.id, page, board.isAwake, soon = true, hops = isDone)
                // 念她涂的颜色："A pink rabbit!"
                if (isDone) main.postDelayed({ if (place === now && this.board == null) sound.say(Core.name(now.id, thing.id, color, waking = true)) }, 900)
                if (isDone && board.ticket != null) now.view.play?.serve(color) // 换好颜色了，它要道谢
                if (isDone && thing.isWorn) { // 画好一件衣服：收进衣柜，小动物来穿上
                    val print = java.util.UUID.randomUUID().toString()
                    if (now.view.play?.sews(thing.id, print, color, isNew) == true) store.line.execute { store.keep(closet(now, thing.id, print), page) }
                }
            }
        }
    }

    // MARK: 我的小岛（规则在 Port/Isle.swift）

    /** 打开着的小岛。known 是已经做好贴图的花纹。 */
    private class Isle(val core: Core.Isle) {
        lateinit var stage: IslandStage
        lateinit var view: IslandView
        val known = mutableSetOf<String>()
    }
    private var isle: Isle? = null

    private fun openIsland() {
        if (isle != null || place != null) return
        sound.tone(660.0, 0.14, 0.1f, 990.0)
        val isDemo = intent.getBooleanExtra("painted", false)
        store.line.execute {
            // 她在各个世界涂好的，和用得最多的颜色
            val painted = painted(isDemo)
            main.post { if (!isDestroyed && isle == null) enterIsland(Isle(Core.Isle(painted, memory.getInt("isleHint", 0)))) }
        }
    }

    private fun enterIsland(now: Isle) {
        isle = now
        now.view = IslandView(this, now.core, max(dp(16), hole() + dp(8)), ::leaveIsland)
        now.view.isTold = intent.getBooleanExtra("tell", false)
        now.stage = IslandStage(this, now.core, intent.getBooleanExtra("vulkan", false), { show(it, now) }, now.view::follow)
        frame.addView(now.stage, 0)
        frame.addView(now.view, 1)
        // 白的那几张、草地，再是带来的东西和小动物
        for (paper in now.core.papers) store.line.execute {
            val isGround = paper.kind == "ground"
            val page = Sheet(FoodPaper.of(paper.parts)).page(if (isGround) mapOf("2" to now.core.groundColor) else emptyMap(), null, ink = if (isGround) Color.parseColor(now.core.groundLine) else WARM)
            dressIsle(now, paper.kind, null, page)
        }
        now.core.halfway?.let { (kind, skin) -> store.line.execute {
            val saved = store.read(SKIN_SHELF, skin)
            val color = saved?.let { (art, brush) -> PaintEngine(skinSheet(now, kind), art, brush, undoFolder).let { engine -> engine.mainColor().also { engine.close() } } }
            main.post { if (isle === now) now.core.tell(if (saved == null) Core.Isle.Tell.BLANK else Core.Isle.Tell.PAINTED, color.orEmpty()) }
        } }
        for (one in now.core.guests) store.line.execute {
            val bytes = assets.open("models/${one.world}/${if (Lush.isFurry(this, one.world, one.id)) "fur/" else ""}${one.id}.glb").use { it.readBytes() }
            val page = picture(one.world, one.id)?.first ?: return@execute
            main.post { if (isle === now) now.stage.invite(one, bytes, page) }
        }
        for (one in now.core.things) store.line.execute { mold(now, one) }
        store.line.execute { main.post { if (isle === now) arriveIsland(now) } }
        now.stage.resume()
        listenBack()
    }

    /** 都装好了：把宇宙那一页拿走。 */
    private fun arriveIsland(now: Isle) {
        sound.startMusic("forest-music")
        Log.i(WorldView.TAG, "小岛开了，${now.core.guests.size} 只小动物，${now.core.things.size} 样带来的")
        // 自动试玩：--ez wish true 马上来要东西
        if (intent.getBooleanExtra("wish", false)) main.postDelayed(object : Runnable {
            override fun run() { if (isle === now) { now.core.tell(Core.Isle.Tell.TRY_WISH); main.postDelayed(this, 3000) } }
        }, 5000)
        val page = universe ?: return
        universe = null
        page.animate().alpha(0f).setDuration(450).withEndAction { frame.removeView(page) }.start()
    }

    private fun leaveIsland() {
        val now = isle ?: return
        if (board != null || isOpening) return
        sound.hush()
        sound.tone(660.0, 0.14, 0.1f, 440.0)
        isle = null
        now.stage.pause()
        now.core.close()
        showUniverse()
        frame.removeView(now.view)
        universe?.post { frame.removeView(now.stage); now.stage.close() }
    }

    /** 她涂的一样东西：整张纸，和它原来的画纸。只在 store.line 上叫。 */
    private fun picture(world: String, id: String): Pair<Bitmap, Sheet>? {
        val thing = Core.open(world).things.firstOrNull { it.id == id } ?: return null
        val sheet = sheet(world, thing)
        if (intent.getBooleanExtra("painted", false)) return sheet.page(demo(sheet, id), null) to sheet
        val saved = store.read(world, id)
        return sheet.page(saved?.first?.fills.orEmpty(), saved?.second) to sheet
    }

    /** 把一样东西从纸上剪下来，外面变成透明的。 */
    private fun cut(page: Bitmap, sheet: Sheet): Bitmap = page.copy(Bitmap.Config.ARGB_8888, true).also { cut ->
        android.graphics.Canvas(cut).drawBitmap(sheet.outside, null, android.graphics.Rect(0, 0, cut.width, cut.height),
            android.graphics.Paint(android.graphics.Paint.FILTER_BITMAP_FLAG).apply { xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.DST_OUT) })
    }

    /** 带来的一样：剪下来当小图，再鼓成立体的，实的和半透明的各一份。只在 store.line 上叫。 */
    private fun mold(now: Isle, one: Core.Isle.Thing) {
        if (isle !== now) return
        val (page, sheet) = picture(one.id.substringBefore('/'), one.id.substringAfter('/')) ?: return
        val cut = cut(page, sheet)
        val mask = FoodPaper.mask(cut)
        val solid = Glb.puffed(mask, one.size, 2f, hasEdge = false, thin = 3.2f) ?: return
        val clear = Glb.puffed(mask, one.size, 2f, hasEdge = false, isClear = true, thin = 3.2f) ?: return
        val small = trim(cut)
        main.post {
            if (isle !== now) return@post
            now.stage.mold(one.id, solid, clear, page)
            now.view.picture(one.id, small)
        }
    }

    /** 四周透明的边裁掉，缩成小图。 */
    private fun trim(cut: Bitmap): Bitmap {
        val pixels = IntArray(cut.width * cut.height).also { cut.getPixels(it, 0, cut.width, 0, 0, cut.width, cut.height) }
        var left = cut.width; var top = cut.height; var right = -1; var bottom = -1
        for (i in pixels.indices) if (Color.alpha(pixels[i]) > 20) {
            val x = i % cut.width; val y = i / cut.width
            left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
        }
        if (right < left) return cut
        val part = Bitmap.createBitmap(cut, left, top, right - left + 1, bottom - top + 1)
        val k = min(1f, 240f / max(part.width, part.height))
        return Bitmap.createScaledBitmap(part, max(1, (part.width * k).toInt()), max(1, (part.height * k).toInt()), true)
    }

    private fun skinSheet(now: Isle, kind: String) = Sheet(FoodPaper.of(now.core.papers.first { it.kind == kind }.parts))

    /** 一张花纹剪出正方形，贴到这种东西上，托盘里的小图也换上。skin 空着是白的那张。只在 store.line 上叫。 */
    private fun dressIsle(now: Isle, kind: String, skin: String?, page: Bitmap) {
        val k = page.width / Sheet.PIXELS_WIDE.toFloat()
        val (x, y, side) = now.core.square.map { (it * k).toInt() }
        val part = Bitmap.createScaledBitmap(Bitmap.createBitmap(page, x, y, side, side), 512, 512, true)
        val icon = if (kind == "ground") part else icon(kind, part) ?: part
        main.post {
            if (isle !== now) return@post
            now.stage.paint(if (kind == "ground" || skin == null) kind else "$kind:$skin", part)
            now.view.picture(if (kind == "ground") kind else skin ?: kind, icon)
        }
    }

    /** 托盘里的小图：真实的样子，包着这张花纹，和 iPad 同一套算法。 */
    private fun icon(kind: String, picture: Bitmap): Bitmap? {
        val grain = Core.Isle.GRAIN
        val dots = java.nio.ByteBuffer.allocate(grain * grain * 4).also { Bitmap.createScaledBitmap(picture, grain, grain, true).copyPixelsToBuffer(it) }
        val made = Core.Isle.icon(kind, dots.array()) ?: return null
        return Bitmap.createBitmap(Core.Isle.ICON, Core.Isle.ICON, Bitmap.Config.ARGB_8888).apply { copyPixelsFromBuffer(java.nio.ByteBuffer.wrap(made)) }
    }

    private fun show(one: org.json.JSONObject, now: Isle) {
        when (one.getString("kind")) {
            "say" -> {
                val en = one.optString("en").ifEmpty { null }
                sound.say(Core.Said(en, one.optString("zh").ifEmpty { null }))
                now.view.says(one.optString("picture").ifEmpty { null })
                Log.i(WorldView.TAG, "小岛说 $en")
            }
            "tone" -> sound.tone(one.getDouble("low"), one.getDouble("seconds"), one.getDouble("volume").toFloat(), if (one.has("high")) one.getDouble("high") else null)
            "play" -> { sound.play(one.getString("name"), one.getDouble("volume").toFloat()); Log.i(WorldView.TAG, "小岛声 ${one.getString("name")}") }
            "right" -> {
                sound.tone(784.0, 0.16, 0.14f)
                main.postDelayed({ sound.tone(1175.0, 0.28, 0.14f) }, 130)
                Log.i(WorldView.TAG, "小岛答对了")
            }
            "sparkle" -> now.view.sparkle()
            "taught" -> memory.edit().putInt("isleHint", one.getInt("count")).apply()
            "paint" -> paintSkin(now, one.getString("look"), one.getString("skin"))
            "state" -> {
                val state = one.getJSONObject("state")
                now.stage.detail = state.optInt("detail")
                val skins = state.getJSONObject("skins").let { all -> all.keys().asSequence().flatMap { kind -> all.getJSONArray(kind).texts().map { kind to it } }.toList() }
                for ((kind, skin) in skins + listOfNotNull(state.optString("ground").ifEmpty { null }?.let { "ground" to it })) {
                    if (!now.known.add(skin)) continue
                    store.line.execute {
                        val saved = store.read(SKIN_SHELF, skin) ?: return@execute
                        dressIsle(now, kind, skin, skinSheet(now, kind).page(saved.first.fills, saved.second, ink = WARM))
                    }
                }
                now.view.show(state)
            }
        }
    }

    /** 给积木、门、草地画花纹。 */
    private fun paintSkin(now: Isle, kind: String, skin: String) {
        if (board != null || isOpening) return
        isOpening = true
        now.core.tell(Core.Isle.Tell.BUSY)
        store.line.execute {
            val saved = store.read(SKIN_SHELF, skin)
            val engine = PaintEngine(skinSheet(now, kind), saved?.first, saved?.second, undoFolder)
            engine.sheet.outside
            engine.sheet.lines
            main.post {
                isOpening = false
                if (isDestroyed || isle !== now) return@post
                val view = BoardView(this, engine, sound, ::close)
                board = Board(SKIN_SHELF, skin, null, Core.Life.Ticket(skin, "skin", kind, null), engine, view, true)
                engine.onEdit = {
                    view.refresh()
                    now.core.tell(Core.Isle.Tell.DREW)
                    main.removeCallbacks(save)
                    main.postDelayed(save, 600)
                }
                frame.addView(view)
                view.alpha = 0f
                view.animate().alpha(1f).setDuration(220).withEndAction { if (board?.view === view) now.stage.pause() }.start()
                Log.i(WorldView.TAG, "打开画板 $kind")
            }
        }
    }

    /** 画板收起来了，画好了还是半路退出来都一样：画过的就留着、换上。 */
    private fun closeSkin(now: Isle, board: Board, isDone: Boolean) {
        val engine = board.engine
        val kind = board.ticket!!.word!!
        if (isDone) sound.play("awaken", 0.7f)
        if (engine.isBlank) main.removeCallbacks(save) else keep()
        this.board = null
        now.stage.resume()
        board.view.animate().alpha(0f).setDuration(220).withEndAction { frame.removeView(board.view) }.start()
        store.line.execute {
            val isBlank = engine.isBlank
            val color = engine.mainColor()
            if (!isBlank) {
                store.note(board.world, board.id, color)
                val art = engine.art(true)
                dressIsle(now, kind, board.id, engine.sheet.page(art.fills, engine.brushCopy(), ink = WARM))
            }
            engine.close()
            main.post {
                if (isDestroyed || isle !== now) return@post
                now.known += board.id
                now.core.tell(Core.Isle.Tell.FREE)
                now.core.tell(if (isBlank) Core.Isle.Tell.BLANK else Core.Isle.Tell.PAINTED, color.orEmpty())
            }
        }
    }

    // MARK: 家长中心、休息

    private fun lockKey() = LockKey(this, "家长中心，长按两秒", ::openParent).apply {
        post { IntArray(2).also(::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 家长 ${it[0] + width / 2} ${it[1] + height / 2} 1 1") } }
    }
    /** 「我的创作」：世界上、宇宙里都有，挨着家长的小锁。 */
    private fun bookKey() = Key.round(this, "我的创作", R.drawable.ic_book, VIOLET).act(::openGallery).apply {
        post { IntArray(2).also(::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 我的创作 ${it[0] + width / 2} ${it[1] + height / 2} 1 1") } }
    }
    private fun bookPlace() = FrameLayout.LayoutParams(dp(64), dp(64), Gravity.END or Gravity.TOP).apply { setMargins(0, dp(14), max(dp(16), hole() + dp(8)) + dp(60), 0) }
    private var book: Key? = null
    private var gallery: GalleryView? = null

    // MARK: 我的创作

    private fun openGallery() {
        if (gallery != null || parent != null || resting != null || board != null || isOpening || (place != null && place?.isReady != true)) return
        isOpening = true
        stopTalk()
        sound.hush()
        sound.tone(660.0, 0.14, 0.1f, 990.0)
        hidePen()
        store.line.execute {
            val shelves = Core.all.mapNotNull { planet ->
                val arts = Core.open(planet.id).things.filter { store.isAwake(planet.id, it.id) }.map { GalleryView.Work(planet.id, "art", it.id, it.label.replaceFirstChar(Char::uppercase)) }
                (arts + Core.works(planet.id)).takeIf { it.isNotEmpty() }?.let { GalleryView.Shelf("${planet.en} · ${planet.name}", it) }
            }
            main.post {
                isOpening = false
                if (isDestroyed || gallery != null || parent != null || resting != null) return@post
                still()
                val page = GalleryView(this, shelves, max(dp(16), hole() + dp(8)), ::closeGallery, ::draw, ::visit)
                gallery = page
                frame.addView(page)
                // 从按钮里长出来，关上时缩回去
                page.pivotX = frame.width - dp(100).toFloat()
                page.pivotY = dp(46).toFloat()
                page.alpha = 0f
                page.scaleX = 0.15f
                page.scaleY = 0.15f
                page.animate().alpha(1f).scaleX(1f).scaleY(1f).setDuration(400).start()
                listenBack()
            }
        }
    }

    private fun closeGallery() {
        val page = gallery ?: return
        gallery = null
        page.animate().alpha(0f).scaleX(0.15f).scaleY(0.15f).setDuration(350).withEndAction { frame.removeView(page) }.start()
        listenBack()
        live()
    }

    /** 做一张小图，好了交回去。 */
    private fun draw(work: GalleryView.Work, done: (android.graphics.Bitmap) -> Unit) = store.line.execute {
        if (gallery == null) return@execute
        val whole = when (work.kind) {
            "art" -> portrait(work.world, work.id)
            "gift" -> giftPage(Core.Life.Ticket(work.id, "gift", work.word, work.form))
            "drawn" -> Sheet(FoodPaper.of(this, null)).page(emptyMap(), store.read("$DRAWN_SHELF/${work.world}", work.id)?.second)
            "crop" -> store.read("$CROP_SHELF/${work.world}", work.id).let { saved -> Sheet(FoodPaper.of(this, work.word)).page(saved?.first?.fills.orEmpty(), saved?.second) }
            "keepsake" -> Core.open(work.world).things.firstOrNull { it.id == work.who }?.let { thing ->
                val saved = store.read("_wishes/${work.world}", work.id)
                Sheet(assets, "content/worlds/${work.world}/${thing.sheet}", null).page(saved?.first?.fills.orEmpty(), saved?.second)
            }
            else -> oldPicture(Core.Life.Ticket(work.id, work.kind, work.word, work.world))
        } ?: return@execute
        val wide = min(whole.width, dp(210))
        val small = android.graphics.Bitmap.createScaledBitmap(whole, wide, wide * whole.height / whole.width, true)
        main.post { if (!isDestroyed) done(small) }
    }

    /** 点一件作品：世界上的就去它那里，它开心地动一下；别的念名字。 */
    private fun visit(work: GalleryView.Work) {
        sound.tone(880.0, 0.1, 0.1f)
        if (work.kind == "drawn") return // 不猜她画的是什么
        if (work.kind != "art") return sound.say(Core.Said(work.name.replaceFirstChar(Char::uppercase) + "!", null))
        visiting = work
        closeGallery()
        if (place?.id == work.world) return arrive()
        val planet = Core.all.first { it.id == work.world }
        if (place != null) leaveWorld()
        // 宇宙先盖上来，从那里飞进那座岛
        main.postDelayed({ if (visiting === work) universe?.go(planet) }, 450)
    }
    private var visiting: GalleryView.Work? = null

    /** 到了：念它的名字，它开心地动一下。 */
    private fun arrive() {
        val now = place ?: return
        val work = visiting?.takeIf { it.world == now.id } ?: return
        visiting = null
        main.postDelayed({
            if (place !== now || board != null || isOpening) return@postDelayed
            now.view.play?.tell(Core.Life.Tell.BUSY)
            now.view.cheer(work.id)
            now.hints.burst(now.used[work.id].orEmpty().map(Color::parseColor), work.id)
            sound.say(Core.name(now.id, work.id, now.colors[work.id]))
            Log.i(WorldView.TAG, "去看 ${work.world} ${work.id}")
        }, 500)
    }

    private fun lockPlace() = FrameLayout.LayoutParams(dp(56), dp(56), Gravity.END or Gravity.TOP).apply { setMargins(0, dp(18), max(dp(16), hole() + dp(8)), 0) }

    /** 涂好的小动物自己演不演小故事。试玩时站好别走开，--ez stories true 才演。 */
    private fun tellStories(now: Place) {
        val isOn = settings.hasStories && (!intent.getBooleanExtra("painted", false) || intent.getBooleanExtra("stories", false))
        now.view.play?.tell(if (isOn) Core.Life.Tell.STORIES else Core.Life.Tell.NO_STORIES)
    }

    /** 现在几点。自动试玩一直是白天；--ef dayHour 20.5 当成那个钟点。 */
    private fun tellHour() {
        val fixed = intent.getFloatExtra("dayHour", -1f)
        val now = java.util.Calendar.getInstance()
        val hour = if (fixed >= 0) fixed.toDouble() else now[java.util.Calendar.HOUR_OF_DAY] + now[java.util.Calendar.MINUTE] / 60.0
        val isTest = fixed < 0 && (intent.getBooleanExtra("tell", false) || intent.getBooleanExtra("painted", false))
        Core.hours(hour, settings.isDay || isTest, settings.bed.toDouble(), settings.preview)
    }

    /** 家长定的几样用上。 */
    private fun obey() {
        sound.hasSound = settings.hasSound
        sound.hasVoice = settings.hasVoice
        Core.choose(settings.chinese, !settings.hasVoice)
        tellHour()
        place?.let(::tellStories)
        tellMic()
        played = 0
    }

    private fun openParent() {
        if (parent != null || resting != null || board != null || isOpening) return
        stopTalk()
        sound.hush()
        hidePen()
        still()
        store.line.execute {
            val awake = Core.all.sumOf { one -> Core.things(one.id).count { store.isAwake(one.id, it) } }
            main.post {
                if (isDestroyed || parent != null) return@post
                val page = ParentView(this, awake, settings, max(dp(16), hole() + dp(8)), ParentView.Events(::obey, Core::unlockAll, ::startOver, ::closeParent, if (place != null) ::rehearseGift else null, ::askMic, chat))
                parent = page
                frame.addView(page)
                if (isDebug && intent.getBooleanExtra("chatpage", false)) page.showChat()
                page.alpha = 0f
                page.animate().alpha(1f).setDuration(200).start()
                listenBack()
                Log.i(WorldView.TAG, "家长中心 $awake")
            }
        }
    }

    /** 3D 画面停下、接着动：世界和小岛，开着哪个是哪个。 */
    private fun still() { place?.view?.pause(); isle?.run { core.tell(Core.Isle.Tell.BUSY); stage.pause() } }
    private fun live() { place?.view?.resume(); isle?.run { core.tell(Core.Isle.Tell.FREE); stage.resume() } }

    private fun closeParent() {
        val page = parent ?: return
        parent = null
        page.animate().alpha(0f).setDuration(200).withEndAction { frame.removeView(page) }.start()
        listenBack()
        live()
        // 世界可能刚解锁：宇宙换一张新的
        universe?.let { old -> showUniverse(); page.bringToFront(); old.post { frame.removeView(old) } }
    }

    /** 清空：画、记录、进度都没了，从头打开。 */
    private fun startOver() {
        store.clear()
        store.flush()
        Core.forget()
        memory.edit().remove("world").apply()
        intent.removeExtra("world")
        recreate()
    }

    /** 在前台玩了几秒。 */
    private var played = 0
    private val clock = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            main.postDelayed(this, 1000)
            if (parent != null || resting != null || settings.rest == 0) return
            if (++played >= settings.rest * 60) rest()
        }
    }

    /** 天黑下来，让眼睛休息。题目、画到一半的都留着。 */
    private fun rest() {
        val night = RestView(this, ::wake)
        resting = night
        stopTalk()
        hidePen()
        board?.view?.finish()
        keep()
        sound.hush()
        sound.say(Core.Said(null, "让眼睛休息一下吧"))
        frame.addView(night)
        night.alpha = 0f
        night.animate().alpha(1f).setDuration(1500).withEndAction { still() }.start()
        Log.i(WorldView.TAG, "休息")
    }

    private fun wake() {
        val night = resting ?: return
        resting = null
        played = 0
        if (board == null) live()
        night.animate().alpha(0f).setDuration(1200).withEndAction { frame.removeView(night) }.start()
        place?.view?.play?.tell(Core.Life.Tell.AGAIN) // 没答完的题再念一遍
        Log.i(WorldView.TAG, "接着玩")
    }

    // MARK: 返回

    private val back: Any? = if (Build.VERSION.SDK_INT >= 33) OnBackInvokedCallback { goBack() } else null
    private var isListening = false

    private fun goBack(): Boolean {
        when {
            resting != null -> {}
            parent != null -> if (parent?.back() != true) closeParent()
            gallery != null -> closeGallery()
            board != null -> close(false)
            place?.chat != null -> tellChat("leave")
            place?.talk != null -> place?.view?.play?.tell(Core.Life.Tell.LEAVE)
            place != null -> leaveWorld()
            isle != null -> leaveIsland()
            else -> return false
        }
        return true
    }

    /** 画板退回世界，世界退回宇宙；在宇宙里就交给系统，退出 App。 */
    private fun listenBack() {
        if (Build.VERSION.SDK_INT < 33) return
        val wants = place != null || isle != null || parent != null || gallery != null
        if (wants == isListening) return
        isListening = wants
        if (wants) onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, back as OnBackInvokedCallback)
        else onBackInvokedDispatcher.unregisterOnBackInvokedCallback(back as OnBackInvokedCallback)
    }

    @Deprecated("安卓 12 和更早的返回键")
    @Suppress("DEPRECATION")
    override fun onBackPressed() { if (!goBack()) super.onBackPressed() }

    // MARK: 进出

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || Build.VERSION.SDK_INT < 30) return
        window.insetsController?.run {
            hide(WindowInsets.Type.systemBars())
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun onResume() {
        super.onResume()
        sound.resume()
        if (gift?.has("code") == true) chat.tell("join") // 上次没连上网的，再配一次；配好了、家长关掉了就什么都不做
        if (board == null && parent == null && resting == null) live()
        main.postDelayed(clock, 1000)
    }

    override fun onPause() {
        stopTalk()
        sound.rest()
        main.removeCallbacks(clock)
        still()
        board?.view?.finish()
        keep()
        store.flush() // 离开之前写完，后台被收走也不丢
        super.onPause()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        store.line.shutdown()
        chat.close()
        sound.close()
        place?.view?.close()
        isle?.run { core.close(); stage.close() }
        super.onDestroy()
    }

    private fun dp(n: Int) = (n * resources.displayMetrics.density).toInt()
    private fun hole() = frame.rootWindowInsets?.displayCutout?.let { max(it.safeInsetLeft, it.safeInsetRight) } ?: 0

    private companion object {
        /** 惊喜画在 worlds/_days/gifts/<编号> 里，和 iPad 一样。 */
        const val GIFT_SHELF = "_days/gifts"
        /** 种的菜画在 worlds/_garden/<世界>/<编号> 里，和 iPad 一样。 */
        const val CROP_SHELF = "_garden"
        const val DRAWN_SHELF = "_drawn"
        /** 小岛上的花纹画在 worlds/_island/skins/<编号> 里，和 iPad 一样。 */
        const val SKIN_SHELF = "_island/skins"
        /** 花纹的线是暖棕色的，和 iPad 的 Toy.warm 一样。 */
        val WARM = Color.rgb(92, 64, 59)
        /** 衣服穿在哪，次序同 Wear.Slot。 */
        val SLOTS = listOf("top", "bottom", "whole", "head", "socks", "shoes")
        val GIFTS = setOf("egg", "flower", "guest", "letter")
        val VIOLET = android.graphics.Color.parseColor("#7b5cf0")
        val DEMO = listOf("#ff3b30", "#ff9f0a", "#ffd60a", "#8fd14f", "#34c759", "#5ac8fa", "#0a84ff", "#a259e6", "#ff8fa3", "#a2845e")
    }
}
