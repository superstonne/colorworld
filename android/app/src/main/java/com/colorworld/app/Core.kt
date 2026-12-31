package com.colorworld.app

import android.content.res.AssetManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** 三边共用的规则，Swift 写的（shared/core），编成 libcolorworld.so。只在主线程上用。 */
object Core {
    init { System.loadLibrary("colorworld") }

    private external fun start(content: ByteArray, book: ByteArray)
    private external fun worlds(): ByteArray
    private external fun world(world: ByteArray): ByteArray
    private external fun name(world: ByteArray, id: ByteArray, color: ByteArray, waking: Boolean, again: Boolean): ByteArray
    private external fun color(hex: ByteArray, again: Boolean): ByteArray
    private external fun opened(world: ByteArray, id: ByteArray)
    private external fun colors(): ByteArray
    private external fun lifeOpen(world: ByteArray, seen: ByteArray): ByteArray
    private external fun lifeClose()
    private external fun lifeStep(dt: Float, out: FloatArray): Int
    private external fun lifePoke(id: ByteArray, waking: Boolean)
    private external fun lifeSize(width: Float, height: Float)
    private external fun unlocked(): ByteArray
    private external fun playServe(color: ByteArray)
    /** 把剪影（200×150 格）鼓成立体的，见 Bridge.swift；在后台线上叫也可以。 */
    external fun puff(mask: FloatArray, size: Float, skip: Float, thin: Float): FloatArray?
    private external fun playNext(): ByteArray?
    private external fun playTap(id: ByteArray): Boolean
    private external fun playActs(id: ByteArray): Boolean
    private external fun playTell(what: Int)
    private external fun setHours(hour: Double, isDay: Boolean, bed: Double, preview: Int)
    private external fun moonAt(world: ByteArray): ByteArray?
    private external fun playFeed(food: ByteArray, who: ByteArray)
    private external fun giftTap(slot: Int): Boolean
    private external fun giftMade(slot: Int)
    private external fun giftPainted(id: ByteArray)
    private external fun farmChoose(word: ByteArray)
    private external fun farmPainted(id: ByteArray, color: ByteArray)
    private external fun farmDemo(wrong: Boolean): Int
    private external fun wearEnter(have: ByteArray)
    private external fun wearEdit(garment: ByteArray)
    private external fun wearPainted(garment: ByteArray, print: ByteArray, color: ByteArray, isNew: Boolean): Boolean
    private external fun wearTap(garment: ByteArray, print: ByteArray): Boolean
    private external fun wearChoose(print: ByteArray)
    private external fun talkChoose(word: ByteArray)
    private external fun talkHear(lines: ByteArray, loud: Float, seconds: Double)
    private external fun talkTry(what: ByteArray)
    private external fun playCall(x: Float, y: Float): Boolean
    private external fun report(awake: Int): ByteArray
    private external fun works(world: ByteArray): ByteArray
    private external fun choose(chinese: ByteArray, silent: Boolean)
    /** 家长中心：解锁所有世界；清空学习记录和进度（留第一个世界）。 */
    external fun unlockAll()
    external fun forget()
    private external fun playPaint(id: ByteArray, color: ByteArray, used: ByteArray)
    private external fun isleOpen(painted: ByteArray, taught: Int): ByteArray
    private external fun isleClose()
    private external fun isleWelcome(key: ByteArray, box: FloatArray): Boolean
    private external fun stage(out: FloatArray): Int
    private external fun stageShape(id: Int): ByteArray
    private external fun setPainted(all: ByteArray)
    private external fun setTall(key: ByteArray, share: Float)
    private external fun gameTouch(x: Float, y: Float, id: ByteArray): Boolean
    private external fun gamePick(id: ByteArray)
    private external fun gameDrop(piece: Int, x: Double, y: Double): Boolean
    private external fun gameDemo(what: ByteArray, wrong: Boolean): Boolean
    private external fun buddyNews(): ByteArray
    private external fun buddyPage(): ByteArray
    private external fun buddyTell(what: ByteArray, body: ByteArray)
    private external fun chatStart(world: ByteArray, element: ByteArray)
    private external fun chatPainted(region: Int, color: ByteArray)
    private external fun chatNext(isDrawing: Boolean, isTalking: Boolean, fills: ByteArray): ByteArray
    private external fun fieldAdd(id: ByteArray, corners: FloatArray)
    private external fun fieldMake(grounds: ByteArray)
    private external fun fieldUse()
    private external fun fieldWhat(): ByteArray
    private external fun draw(what: Int, id: ByteArray): ByteArray
    private external fun setInk(id: ByteArray, ink: FloatArray, colors: FloatArray)
    private external fun setDots(key: ByteArray, dots: IntArray)
    private external fun isleSize(width: Float, height: Float)
    private external fun isleStep(dt: Float, out: FloatArray): Int
    private external fun isleNext(): ByteArray?
    private external fun isleShape(id: Int): FloatArray?
    private external fun isleTouch(kind: Int, finger: Int, x: Float, y: Float, time: Double)
    private external fun isleCarry(kind: ByteArray, x: Float, y: Float, what: Int)
    private external fun isleTell(what: Int, text: ByteArray)
    private external fun isleIcon(kind: ByteArray, dots: ByteArray): ByteArray?
    private external fun lifeTouch(kind: Int, finger: Int, x: Float, y: Float, time: Double): Int

    /** 最先叫：内容文件夹，和学习记录存在哪。 */
    fun begin(content: File, book: File) = start(content.path.toByteArray(), book.path.toByteArray())

    fun open(world: String) = WorldLook(JSONObject(String(world(world.toByteArray()))))

    /** 能去的世界，按等级排。 */
    val all: List<Planet> by lazy {
        JSONArray(String(worlds())).items { Planet(it.getString("id"), it.getInt("level"), it.getString("name"), it.getString("en")) }
    }

    /** 已经打开的世界。 */
    fun open(): Set<String> = JSONArray(String(unlocked())).let { a -> List(a.length(), a::getString).toSet() }

    class Planet(val id: String, val level: Int, val name: String, val en: String)

    /** 点到或刚涂好（waking）时念什么。 */
    fun name(world: String, id: String, color: String? = null, waking: Boolean = false, again: Boolean = false) =
        said(name(world.toByteArray(), id.toByteArray(), color.orEmpty().toByteArray(), waking, again))

    fun nameColor(hex: String, again: Boolean) = said(color(hex.toByteArray(), again))

    fun paints(world: String, id: String) = opened(world.toByteArray(), id.toByteArray())

    private fun said(text: ByteArray): Said? = String(text).takeIf { it != "null" }?.let(::JSONObject)?.run {
        Said(optString("en").ifEmpty { null }, optString("zh").ifEmpty { null }, optBoolean("isLater"))
    }

    /** 先说英文，中文跟在后面；isLater 是等几秒、她没有别的动作再说。 */
    class Said(val en: String?, val zh: String?, val isLater: Boolean = false)

    /** 各个世界里她涂好的："世界/元素" 和用得最多的颜色。放电影要用。 */
    fun painted(all: Map<String, String>) = setPainted(JSONObject(all).toString().toByteArray())
    /** 和小动物聊天（Port/Chatting.swift）：现在什么样、要这边做什么；这边做完了、她按了；家长中心那一栏。 */
    fun friendNews() = JSONObject(String(buddyNews()))
    fun friendTell(what: String, body: JSONObject) = buddyTell(what.toByteArray(), body.toString().toByteArray())
    fun friendPage() = String(buddyPage())
    /** 涂色时陪聊：打开了哪张画；id 空着就是不陪了。 */
    fun chat(world: String, id: String) = chatStart(world.toByteArray(), id.toByteArray())
    /** 她涂完一下。region 是 null：擦了、撤销了；color 空着：魔法笔。 */
    fun chatted(region: Int?, color: String) = chatPainted(region ?: -1, color.toByteArray())
    fun chatLine(isDrawing: Boolean, isTalking: Boolean, fills: Map<String, String>): Said? = said(chatNext(isDrawing, isTalking, JSONObject(fills).toString().toByteArray()))
    /** 镜头要躲开哪几样布景，其中哪几样是地面。在主线程上问。 */
    fun obstacles(): Pair<List<String>, List<String>>? = String(fieldWhat()).takeIf { it != "null" }?.let { org.json.JSONArray(it) }?.let { it.getJSONArray(0).texts() to it.getJSONArray(1).texts() }
    /** 算出镜头能去的地方，一秒左右，在后台叫；算完回主线程叫 avoid。shapes：每样的三角形，九个数一个。 */
    fun measure(shapes: Map<String, FloatArray>, grounds: List<String>) {
        for ((id, corners) in shapes) fieldAdd(id.toByteArray(), corners)
        fieldMake(grounds.joinToString(",").toByteArray())
    }
    fun avoid() = fieldUse()

    /** 随便画的一张（编号 id）的墨迹，见 Ink。 */
    fun ink(id: String, ink: Ink) = setInk(id.toByteArray(), ink.ink, ink.colors)
    /** 涂好的一样东西（"art:世界/元素"）每一块是些什么颜色，见 Ink.dots。 */
    fun dots(key: String, dots: IntArray) = setDots(key.toByteArray(), dots)
    /** 一张画（"art:世界/元素"）竖着占最长一边的几成。 */
    fun tall(key: String, share: Float) = setTall(key.toByteArray(), share)

    /** 一个世界里有哪些东西，只要名字。 */
    fun things(world: String) = open(world).things.map { it.id }

    /** 家长定的：什么时候说中文，朗读关没关。 */
    fun choose(chinese: String, isSilent: Boolean) = choose(chinese.toByteArray(), isSilent)

    /** 家长中心要的数，见 Port/Parent.swift。awake 是涂好了几样。 */
    fun numbers(awake: Int) = Report(JSONObject(String(report(awake))))

    /** 「我的创作」里一个世界多出来的那些画：许愿画的、换颜色前的旧样子、每天的惊喜，新的在前。 */
    fun works(world: String): List<GalleryView.Work> = String(works(world.toByteArray())).takeIf { it != "null" }?.let(::JSONArray)?.items {
        GalleryView.Work(world, it.getString("kind"), it.getString("id"), it.getString("name"), it.optString("word").ifEmpty { null }, it.optString("form").ifEmpty { null }, it.optString("who").ifEmpty { null })
    }.orEmpty()

    class Report(json: JSONObject) {
        class Part(val title: String, val rows: List<Pair<String, String>>, val note: String?)
        class Item(val en: String, val zh: String, val right: String, val detail: String?)
        class Group(val title: String, val items: List<Item>)
        class Page(val title: String, val value: String, val note: String, val groups: List<Group>)

        val parts = json.getJSONArray("parts").items { part ->
            Part(part.getString("title"), part.getJSONArray("rows").items { it.getString("title") to it.getString("value") }, part.optString("note").ifEmpty { null })
        }
        /** 「开口说英语」那一段的数。 */
        val talk = json.getJSONArray("talk").items { it.getString("title") to it.getString("value") }
        val pages = json.getJSONArray("pages").items { page ->
            Page(page.getString("title"), page.getString("value"), page.getString("note"), page.getJSONArray("groups").items { group ->
                Group(group.getString("title"), group.getJSONArray("items").items { Item(it.getString("en"), it.getString("zh"), it.getString("right"), it.optString("detail").ifEmpty { null }) })
            })
        }
    }

    /** 天色：现在几点（0 到 24）、是不是一直白天、几点开始困（0 不睡）、preview 0 现在 1 先看傍晚 2 先看晚上。 */
    fun hours(hour: Double, isDay: Boolean, bed: Double, preview: Int) = setHours(hour, isDay, bed, preview)
    /** 没有月亮的世界，夜里在哪亮一轮。 */
    fun moon(world: String): FloatArray? = moonAt(world.toByteArray())?.let { JSONArray(String(it)).floats() }

    /** 画板上的几盒颜色：名字和 #rrggbb。 */
    val boxes: List<Box> by lazy {
        JSONArray(String(colors())).items { box ->
            Box(box.getString("name"), box.getJSONArray("colors").items { it.getString("name") to it.getString("hex") })
        }
    }

    /** 我的小岛，规则在 Swift 的 Port/Isle.swift：手指、按钮交进去，画什么、说什么一件件拿出来。painted 是她涂好的 "世界/元素" 和用得最多的颜色。 */
    class Isle(painted: Map<String, String>, taught: Int) {
        class Paper(val kind: String, val parts: List<String>)
        class Guest(val world: String, val id: String, val isAwake: Boolean)
        /** id 是 "世界/元素"。 */
        class Thing(val id: String, val zh: String, val size: Float)

        private val json = JSONObject(String(isleOpen(JSONObject(painted).toString().toByteArray(), taught)))
        /** 画纸上当花纹用的那块正方形：左、上、边长（1600×1200 里的）。 */
        val square = json.getJSONArray("square").floats()
        val papers = json.getJSONArray("sheets").items { Paper(it.getString("kind"), it.getJSONArray("parts").texts()) } +
            Paper("ground", json.getJSONObject("ground").getJSONArray("parts").texts())
        val groundColor: String = json.getJSONObject("ground").getString("color")
        val groundLine: String = json.getJSONObject("ground").getString("line")
        val guests = json.getJSONArray("guests").items { Guest(it.getString("world"), it.getString("id"), it.getBoolean("isAwake")) }
        val things = json.getJSONArray("things").items { Thing(it.getString("id"), it.getString("zh"), it.getDouble("size").toFloat()) }
        /** 上次画到一半的那张：哪一种、编号。 */
        val halfway = json.optJSONObject("halfway")?.let { it.getString("kind") to it.getString("id") }

        val numbers = FloatArray(COUNT)
        fun step(dt: Float) = isleStep(dt, numbers) > 0
        fun next(): JSONObject? = isleNext()?.let { JSONObject(String(it)) }
        fun shape(id: Int) = isleShape(id)
        fun size(width: Float, height: Float) = isleSize(width, height)
        fun welcome(guest: Guest, box: FloatArray) = isleWelcome("${guest.world}/${guest.id}".toByteArray(), box)
        fun touch(kind: Life.Touch, finger: Int, x: Float, y: Float, seconds: Double) = isleTouch(kind.ordinal, finger, x, y, seconds)
        /** 从托盘拖：what 0 跟着手指，1 松手放好，2 不要了。 */
        fun carry(kind: String, x: Float, y: Float, what: Int) = isleCarry(kind.toByteArray(), x, y, what)
        fun tell(what: Tell, text: String = "") = isleTell(what.ordinal, text.toByteArray())
        fun close() = isleClose()

        /** 次序和 Swift 的 cw_isle_tell 一样。 */
        enum class Tell { FREE, BUSY, HAMMER, PEEK, WIDE, AROUND, UNDO, PAINT, PAINT_GROUND, TURN, BRUSH, SMASH, WISH, CHOOSE, SKIN, THING, DREW, PAINTED, BLANK, LET_GO, TRY_WISH }

        companion object {
            /** 前六个是镜头；RING、WISH、HAND 各三个（在屏幕上哪里、有没有）；CAST 起是几只小动物，MOVES 起是几件挪了地方。见 Isle.step。 */
            const val RING = 6
            const val WISH = 9
            const val HAND = 12
            const val CAST = 15
            const val MOVES = 49
            const val COUNT = 50 + 256 * 9
            const val GRAIN = 256
            const val ICON = 192
            /** 托盘里的小图，在后台做。 */
            fun icon(kind: String, dots: ByteArray) = isleIcon(kind.toByteArray(), dots)
        }
    }

    /**
     * 世界里会动的一切：小动物过日子、树摇云飘、镜头。规则在 Swift 的 Life.swift，这边只照着数摆。
     * bodies、rests 是装好模型后量出来的。一次只有一个，新的开了旧的就没了。
     */
    class Life(world: String, bodies: Map<String, FloatArray>, rests: Map<String, FloatArray>, boxes: Map<String, FloatArray>, awake: Set<String>, isGentle: Boolean) {
        val names: List<String>
        private val numbers: FloatArray

        init {
            fun json(all: Map<String, FloatArray>) = JSONObject(all.mapValues { (_, v) -> JSONArray(v.map(Float::toDouble)) })
            val seen = JSONObject().put("bodies", json(bodies)).put("rests", json(rests)).put("boxes", json(boxes)).put("awake", JSONArray(awake.toList())).put("isGentle", isGentle)
            val back = JSONArray(String(lifeOpen(world.toByteArray(), seen.toString().toByteArray())))
            names = List(back.length(), back::getString)
            numbers = FloatArray(CAMERA + names.size * WIDTH + BITS + HOUR + GIFT + FARM + DOOR + WISH)
        }

        /** 前 CAMERA 个是镜头站在哪、看着哪；后面每样东西 WIDTH 个：位置、旋转、大小、动作第几秒、上一段第几秒、换到新的几成。
         *  再后面 BITS 个是小故事的水花爱心，每个六个（哪一种、位置、多大、多实）。
         *  再 HOUR 个是夜里几成、晚霞几成。
         *  再 GIFT 个是每天的惊喜：GIFTS 件，每件八个（位置、朝哪边、多大、跳多高、歪多少、压扁多少），最后四个是门口那圈光（位置、多亮）。
         *  再 FARM 个是菜地里的，每件九个。
         *  最后 DOOR 个是门：多大、打开几成、几颗星星，每颗五个（位置、多大、0 没亮 1 亮了 2 正飞着）。 */
        fun step(dt: Float): FloatArray? = numbers.takeIf { lifeStep(dt, it) == it.size }
        fun tapped(id: String) = lifePoke(id.toByteArray(), false)
        fun awaken(id: String) = lifePoke(id.toByteArray(), true)
        /** 画面多大、手指在哪，都用 dp。 */
        fun size(width: Float, height: Float) = lifeSize(width, height)
        fun touch(kind: Touch, finger: Int, x: Float, y: Float, seconds: Double) = lifeTouch(kind.ordinal, finger, x, y, seconds)
        fun close() = lifeClose()

        // 小玩法，规则在 Swift 的 Port/Games.swift
        private var props = FloatArray(STAGE * 80)
        /** 台上的东西，每件 STAGE 个数：第几件、哪个形状、颜色 3、多实、不管光、4×4 矩阵。在 step 后面叫。 */
        fun stage(body: (FloatArray, Int) -> Unit) {
            var n = stage(props)
            if (n < 0) { props = FloatArray(-n * 2); n = stage(props) }
            body(props, n / STAGE)
        }
        fun shape(id: Int) = String(stageShape(id)).takeIf { it != "null" }?.let(::JSONObject)
        /** 点在画面上哪里（dp），底下是哪样东西；是台上的就返回 true。 */
        fun touches(x: Float, y: Float, id: String?) = gameTouch(x, y, id.orEmpty().toByteArray())
        fun picks(card: String) = gamePick(card.toByteArray())
        /** 一块拼图放在板子的哪里（边长算 1），放对了返回 true。 */
        fun drops(piece: Int, x: Double, y: Double) = gameDrop(piece, x, y)
        /** 拿一张白纸随便画，还回它的编号；现在不能画是 null。 */
        fun draft() = drawn(0, "")?.firstOrNull()
        /** 画好了，墨迹已经给过。 */
        fun drew(id: String) { drawn(1, id) }
        /** 停在这个世界里的几样；墨迹都给了以后叫 inked。 */
        fun parked() = drawn(2, "").orEmpty()
        fun inked() { drawn(3, "") }
        private fun drawn(what: Int, id: String) = String(draw(what, id.toByteArray())).takeIf { it != "null" }?.let { org.json.JSONArray(it).texts() }
        /** 自动试玩：开始玩 what，空着就替她做一步；还玩着返回 true。 */
        fun game(what: String, wrong: Boolean = false) = gameDemo(what.toByteArray(), wrong)

        /** 下面那一排。每样的意思见 Port/Games.swift 的 Tray。 */
        class Tray(json: JSONObject) {
            class Card(json: JSONObject) {
                val id: String = json.getString("id")
                val picture = json.optString("picture").ifEmpty { null }
                val symbol = json.optString("symbol").ifEmpty { null }
                val color = json.optString("color").ifEmpty { null }
                val isOn = json.getBoolean("isOn")
                val isHinted = json.getBoolean("isHinted")
            }
            val kind: String = json.getString("kind")
            val cards = json.getJSONArray("cards").items(::Card)
            val isHearing = json.getBoolean("isHearing")
            val picture = json.optString("picture").ifEmpty { null }
            val starts = spots(json, "starts")
            val homes = spots(json, "homes")
            /** 镜子里：第几次动、哪几处在动、数过的在哪（x、y、多大一圈，纸是 800 × 600）。 */
            val turn = json.optInt("turn")
            val wiggles = spots(json, "wiggles")
            val stars = spots(json, "stars")
            private fun spots(json: JSONObject, key: String) = json.optJSONArray(key)?.let { a -> List(a.length()) { a.getJSONArray(it).floats() } }.orEmpty()
        }

        // 小任务，规则在 Swift 的 Play.swift
        /** 下一件要给她看、给她听的，没有就是 null。 */
        fun next(): Show? = playNext()?.let { Show(JSONObject(String(it))) }
        /** 许愿的画好了，color 是用得最多的颜色。 */
        fun serve(color: String?) = playServe(color.orEmpty().toByteArray())
        /** 正问着的时候，点到的算回答，返回 true。 */
        fun answers(id: String) = playTap(id.toByteArray())
        /** 点到涂好的小动物，轮到它做个动作了就返回 true。 */
        fun acts(id: String) = playActs(id.toByteArray())
        /** 喂食：把 food 拖到 who 身上；who 空着是在盘子里点了它。 */
        fun feed(food: String, who: String = "") = playFeed(food.toByteArray(), who.toByteArray())
        /** 点了空地（dp）：有小动物过去了就返回 true。 */
        fun call(x: Float, y: Float) = playCall(x, y)
        /** 点到了惊喜里第 slot 格的那件，办了就返回 true；模型做好了；画好也存好了，打开它。 */
        fun taps(slot: Int) = giftTap(slot)
        fun made(slot: Int) = giftMade(slot)
        fun opens(gift: String) = giftPainted(gift.toByteArray())
        /** 种菜：种子盘子里点了 word；画好也存好了；自动试玩问该点第几格（没有是 -1）。 */
        fun sow(word: String) = farmChoose(word.toByteArray())
        fun plants(crop: String, color: String?) = farmPainted(crop.toByteArray(), color.orEmpty().toByteArray())
        fun wants(wrong: Boolean) = farmDemo(wrong)
        fun tell(what: Tell) = playTell(what.ordinal)
        /** 开口说、教小熊：点了哪样；麦克风听到的几种写法、多大声、多长；自动试玩马上演 what。 */
        /** 穿衣服：有哪些模型；正在改一件；画好了一件、点了挂着的一件，返回 true 就把画存成 print 这一版；衣柜里挑了一版，空的是脱下来。 */
        fun dress(have: List<String>) = wearEnter(have.joinToString(",").toByteArray())
        fun edits(garment: String) = wearEdit(garment.toByteArray())
        fun sews(garment: String, print: String, color: String?, isNew: Boolean) = wearPainted(garment.toByteArray(), print.toByteArray(), color.orEmpty().toByteArray(), isNew)
        fun opensRack(garment: String, print: String) = wearTap(garment.toByteArray(), print.toByteArray())
        fun puts(print: String) = wearChoose(print.toByteArray())
        fun choose(word: String) = talkChoose(word.toByteArray())
        fun hear(lines: List<String>, loud: Float, seconds: Double) = talkHear(lines.joinToString("\n").toByteArray(), loud, seconds)
        fun tryTalk(what: String) = talkTry(what.toByteArray())
        /** 她涂的颜色：main 是用得最多的，还没活过来就是 null。 */
        fun paint(id: String, main: String?, used: Set<String>) = playPaint(id.toByteArray(), main.orEmpty().toByteArray(), used.joinToString(",").toByteArray())

        enum class Tell { FREE, BUSY, AGAIN, TRY, TRY_ACT, DOOR, NO_DOOR, ACCEPT, KEEP, DROP, TRY_WISH, TRY_FEED, HOLD, STORIES, NO_STORIES, TRY_STORY, GIFTS, NO_GIFTS, TRY_GIFT, CLOSE_CARD,
            TALK, TEACH, SKIP, TALK_AGAIN, LEAVE, SPEAKING, SILENT, MIC, NO_MIC, NO_TALK, NO_WISH }

        /** 一个愿：kind 是 food、color、surprise；color 是想要的颜色。惊喜和回忆里另有用法，见 Port/Gifts.swift 的 ticket。 */
        class Ticket(val id: String, val kind: String, val word: String?, val color: String?)

        /** 开口说、教小熊现在台上的样子，每样的意思见 Port/Talking.swift 的 Scene。 */
        class Scene(json: JSONObject) {
            class Option(val word: String, val hex: String?, val picture: String?)
            private fun JSONObject.text(key: String) = optString(key).ifEmpty { null }
            val kind: String = json.getString("kind")
            val who: String = json.getString("who")
            val phase: String = json.getString("phase")
            val isHeard = json.getBoolean("isHeard")
            val isOpen = json.getBoolean("isOpen")
            val isListening = json.getBoolean("isListening")
            val options = json.getJSONArray("options").let { a -> List(a.length()) { i -> a.getJSONObject(i).let { Option(it.getString("word"), it.text("hex"), it.text("picture")) } } }
            val got = json.text("got")
            val isEaten = json.getBoolean("isEaten")
            val mood: String = json.getString("mood")
            val wrong = json.text("wrong")
            val scarf = json.text("scarf")
            val hint = json.text("hint")
            val learned = json.getJSONArray("learned").let { a -> List(a.length(), a::getString) }
        }

        class Show(json: JSONObject) {
            val scene = json.optJSONObject("scene")?.let(::Scene)
            /** 气泡里放哪张画；下面那一排。 */
            val picture = json.optString("picture").ifEmpty { null }
            val tray = json.optJSONObject("tray")?.let(::Tray)
            val kind: String = json.getString("kind")
            val en: String? = json.optString("en").ifEmpty { null }
            val zh: String? = json.optString("zh").ifEmpty { null }
            val symbols = json.getJSONArray("symbols").let { a -> List(a.length(), a::getString) }
            val ids = json.getJSONArray("ids").let { a -> List(a.length(), a::getString) }
            val isAsk = json.getBoolean("isAsk")
            val ticket = json.optJSONObject("ticket")?.let { Ticket(it.getString("id"), it.getString("kind"), it.optString("word").ifEmpty { null }, it.optString("color").ifEmpty { null }) }
        }

        enum class Touch { DOWN, MOVE, UP, CANCEL, HOLD, DROP }
        companion object { const val CAMERA = 6; const val STAGE = 23; const val WIDTH = 11
            const val BITS = 222
            const val HOUR = 2
            const val GIFTS = 20
            const val GIFT = GIFTS * 8 + 4
            /** 菜地里最多几件，每件比惊喜多一个数：脚下有没有影子。格子接在惊喜的后面数。 */
            const val CROPS = 36
            const val FARM = CROPS * 9
            const val DOOR = 103
            /** 乌云的位置、大小，吃的位置、大小，朝哪边。 */
            const val WISH = 13
            const val DOOR_ID = "door:guardian"; const val TAP = 1; const val LONG = 2 }
    }

    class Box(val name: String, val colors: List<Pair<String, String>>)
}

class WorldLook(json: JSONObject) {
    val name: String = json.getString("name")
    val en: String = json.getString("en")
    val target = json.getJSONArray("target").floats()
    val distance = json.getDouble("distance").toFloat()
    val pitch = json.getDouble("pitch").toFloat()
    val yaw = json.getDouble("yaw").toFloat()
    /** 守护者的门在哪，没有就是 null。 */
    val door = json.optJSONArray("door")?.floats()
    /** 镂空的栏杆是哪样，没有就是 null。 */
    val rail: String? = json.optString("rail").ifEmpty { null }
    /** 翻好的菜地，[左, 后, 右, 前]，里面不长草；没有就是 null。 */
    val plot = json.optJSONArray("plot")?.floats()
    val things = json.getJSONArray("things").items(::Thing)

    class Thing(json: JSONObject) {
        val id: String = json.getString("id")
        /** 英文名，「我的创作」里写在画下面。 */
        val label: String = json.optString("label")
        val isActor = json.getBoolean("isActor")
        /** 主角：没涂过的点一下就进画板；别的先冒小画笔。 */
        val isHero = json.getBoolean("isHero")
        val isBackdrop = json.getBoolean("isBackdrop")
        val isSky = json.getBoolean("isSky")
        /** 游在水里：身边有一圈圈水波。 */
        val swims = json.optBoolean("swims")
        /** 地面：点了是叫小动物过来。 */
        val isGround = json.optBoolean("isGround")
        /** 晾着、挂着的衣服：画好了小动物会穿上。 */
        val isWorn = json.optBoolean("isWorn")
        val sheet: String = json.getString("sheet")
        /** 没涂色时留着模型自带的样子（天空）。 */
        val keepsLook = json.getBoolean("keepsLook")
        /** 布景在 scene.glb 里叫什么。 */
        val entity: String? = json.optString("entity").ifEmpty { null }
        val scale = json.optDouble("scale", 1.0).toFloat()
    }
}

fun <T> JSONArray.items(body: (JSONObject) -> T): List<T> = List(length()) { body(getJSONObject(it)) }
fun JSONArray.texts(): List<String> = List(length(), ::getString)
private fun JSONArray.floats() = FloatArray(length()) { getDouble(it).toFloat() }

/** Swift 只会读文件夹，打开时把 APK 里的说明抄出来；涂色纸和声音不抄，Kotlin 直接从 APK 读。 */
fun unpack(assets: AssetManager, to: File) {
    fun copy(path: String) {
        val file = File(to, path)
        file.parentFile?.mkdirs()
        assets.open("content/$path").use { from -> file.outputStream().use { from.copyTo(it) } }
    }
    assets.list("content").orEmpty().filter { it.endsWith(".json") }.forEach(::copy)
    assets.list("content/worlds").orEmpty().forEach { world ->
        copy("worlds/$world/world.json")
        if ("stories.json" in assets.list("content/worlds/$world").orEmpty()) copy("worlds/$world/stories.json")
    }
}
