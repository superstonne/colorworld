package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.SystemClock
import android.util.Log
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.animation.OvershootInterpolator
import org.json.JSONObject
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * 我的小岛四边的按钮、下面的托盘、小动物头上的泡泡、一块东西上面浮着的按钮，摆法照着 iPad 和 iPhone 的 IslandView。
 * 该是什么样都看 Swift 给的 state，这里只画、只把点了什么说回去。没有字，名字只给读屏用。
 */
@SuppressLint("ViewConstructor")
class IslandView(context: Context, private val isle: Core.Isle, private val edge: Int, onBack: () -> Unit) : ViewGroup(context) {
    private val isPhone = resources.configuration.smallestScreenWidthDp < 600
    private val dp = resources.displayMetrics.density
    private var u = 1f
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private var state = JSONObject()
    /** 小图：种类的名字是白的那张，花纹的编号、带来的东西、ground。 */
    private val pictures = mutableMapOf<String, Bitmap>()

    private val back = Key.round(context, "我的宇宙", R.drawable.ic_back, VIOLET).act(onBack)
    private val host = BubbleView(context) {}.apply { isClickable = false }
    private val wide = Key(context, "看整座岛") { g, s -> disc(g, s, Color.WHITE); Key.icon(context, g, if (state.optBoolean("isWide")) R.drawable.ic_near else R.drawable.ic_far, s * 0.46f, INK) }.act { tell(Core.Isle.Tell.WIDE) }
    private val around = Key.round(context, "转到另一边看", R.drawable.ic_around, INK).act { tell(Core.Isle.Tell.AROUND) }
    private val peek = Key(context, "看看屋里") { g, s -> disc(g, s, Color.WHITE); Key.icon(context, g, if (state.optBoolean("isPeeking")) R.drawable.ic_eye_off else R.drawable.ic_eye, s * 0.46f, INK) }.act { tell(Core.Isle.Tell.PEEK) }
    private val undo = Key(context, "撤销") { g, s ->
        disc(g, s, Color.WHITE)
        Key.icon(context, g, R.drawable.ic_undo, s * 0.46f, if (state.optBoolean("canUndo")) INK else Color.argb(76, 28, 28, 30))
    }.act { if (state.optBoolean("canUndo")) tell(Core.Isle.Tell.UNDO) }
    private val hammer = Key(context, "拿走") { g, s ->
        disc(g, s, if (isBuilding) Color.WHITE else ORANGE, ORANGE)
        Key.icon(context, g, R.drawable.ic_hammer, s * 0.48f, if (isBuilding) ORANGE else Color.WHITE)
    }.act { tell(Core.Isle.Tell.HAMMER) }

    private val isBuilding get() = state.optBoolean("isBuilding", true)
    private val kind get() = state.optString("kind", "block")
    private fun held(kind: String) = state.optJSONObject("held")?.optString(kind)?.ifEmpty { null }

    /** 托盘：每种一格，带来的一格，草地一格。一直是这几个，不用的藏起来，拖着的时候才不会断。 */
    private val tiles = isle.papers.filter { it.kind != "ground" }.map { Carry(it.kind) } + listOfNotNull(Carry("thing").takeIf { isle.things.isNotEmpty() })
    private val ground = Key(context, "给草地画花纹") { g, s -> tile(g, s, pictures["ground"], isOn = false); badge(g, s) }.act { tell(Core.Isle.Tell.PAINT_GROUND) }
    private val tray = Glass()
    private val shelf = Glass()
    private val row = Row(context)
    private val slide = android.widget.HorizontalScrollView(context).apply { isHorizontalScrollBarEnabled = false; overScrollMode = OVER_SCROLL_NEVER; addView(row) }

    private val ring = listOf(
        ringKey("转个方向", R.drawable.ic_turn, Color.parseColor("#2fb5a0"), Core.Isle.Tell.TURN),
        ringKey("换颜色", R.drawable.ic_pen, Color.parseColor("#7a5cd6"), Core.Isle.Tell.BRUSH),
        ringKey("敲掉", R.drawable.ic_hammer, ORANGE, Core.Isle.Tell.SMASH),
    )
    private val wish = Key(context, "再听一遍") { g, s -> bubble(g, s) }.act { tell(Core.Isle.Tell.WISH) }
    private val glow = Over()

    init {
        clipChildren = false
        val all = listOf(tray, shelf, slide) + tiles + ground + listOf(back, host, wide, around, peek, undo, hammer) + ring + wish + glow
        all.forEach(::addView)
        (ring + wish + slide + shelf).forEach { it.visibility = GONE }
    }

    private fun tell(what: Core.Isle.Tell, text: String = "") = isle.tell(what, text)

    // MARK: 外面告诉的

    fun picture(name: String, image: Bitmap) {
        pictures[name] = image
        for (i in 0 until childCount) getChildAt(i).invalidate()
        for (i in 0 until row.childCount) row.getChildAt(i).invalidate()
    }

    /** 说话时左上角的小主人冒个泡泡，带着小图。 */
    fun says(picture: String?) {
        removeCallbacks(quiet)
        host.show(emptyList())
        picture?.let(pictures::get)?.let(host::put)
        postDelayed(quiet, 4000)
    }
    private val quiet = Runnable(host::hide)

    fun show(new: JSONObject) {
        val old = state
        state = new
        if (new.optJSONObject("ring") == null != (old.optJSONObject("ring") == null) && new.optJSONObject("ring") != null) ring.forEach(::pop)
        if (new.optJSONObject("ask") != null && old.optJSONObject("ask") == null) { pop(wish); Log.i(WorldView.TAG, "小岛要 ${new.getJSONObject("ask")}") }
        fill()
        requestLayout()
        for (i in 0 until childCount) getChildAt(i).invalidate()
    }

    private fun pop(one: View) {
        one.scaleX = 0.3f
        one.scaleY = 0.3f
        one.animate().scaleX(1f).scaleY(1f).setDuration(280).setInterpolator(OvershootInterpolator(2f)).start()
    }

    /** 每一帧：浮着的按钮、泡泡、小手跟着岛走。 */
    fun follow(all: FloatArray) {
        val w = width.toFloat()
        val h = height.toFloat()
        val circle = state.optJSONObject("ring")
        val shown = listOf(circle?.optBoolean("canTurn") == true, circle?.optBoolean("canPaint") == true, circle != null).map { it && all[Core.Isle.RING + 2] > 0 }
        val size = max(80 * u, 64 * dp)
        val gap = 10 * u
        val side = 24 * u + edge
        val half = (shown.count { it } * (size + gap) - gap) / 2
        var x = clamp(all[Core.Isle.RING] * dp, side + half, w - side - half) - half + size / 2
        val y = clamp(all[Core.Isle.RING + 1] * dp - size * 0.6f, size * 0.5f + side + 80 * u, h - 150 * u - size * 0.5f)
        ring.forEachIndexed { i, key ->
            key.visibility = if (shown[i]) VISIBLE else GONE
            if (!shown[i]) return@forEachIndexed
            key.x = x - key.width / 2f
            key.y = y - key.height / 2f
            x += size + gap
        }
        val big = max(116 * u, 96 * dp)
        val asks = state.optJSONObject("ask") != null && all[Core.Isle.WISH + 2] > 0
        wish.visibility = if (asks) VISIBLE else GONE
        if (asks) {
            val low = if (isPhone) big / 2 + 144 * u else big * 2
            wish.x = clamp(all[Core.Isle.WISH] * dp, big, w - side - max(84 * u, 68 * dp) * 1.2f - big / 2) - wish.width / 2f
            wish.y = clamp(all[Core.Isle.WISH + 1] * dp - big * 0.6f, big + 80 * u, h - low) - wish.height / 2f
        }
        glow.at(if (all[Core.Isle.HAND + 2] > 0) all[Core.Isle.HAND] * dp to all[Core.Isle.HAND + 1] * dp else null)
    }
    private fun clamp(v: Float, low: Float, high: Float) = min(max(v, low), max(low, high))

    /** 盖好房子：岛上撒一把彩纸。 */
    fun sparkle() = glow.sparkle()

    // MARK: 摆

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), MeasureSpec.getSize(h))

    private val tileSize get() = if (isPhone) 84 * u else max(96 * u, 72 * dp)

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = width.toFloat()
        val h = height.toFloat()
        u = if (isPhone) min(w / 930, h / 500) else min(w / 1194, h / 834)
        val margin = 24 * u
        val left = margin + max(0f, edge - margin)
        val top = max(56 * u, 48 * dp) // 画的比这小一点，四周都点得到
        Key.place(back, left + top / 2, margin + top / 2, top * 1.15f, top * 1.15f)
        Key.place(host, left + top + 14 * u + 200 * u, margin + 42 * u, 400 * u, 84 * u)
        listOf(peek, around, wide).forEachIndexed { i, one -> Key.place(one, w - left - top / 2 - i * (top + 12 * u), margin + top / 2, top * 1.15f, top * 1.15f) }
        val tool = max(84 * u, 68 * dp)
        Key.place(hammer, w - left - tool / 2, h - margin - tool / 2, tool * 1.14f, tool * 1.14f)
        Key.place(undo, w - left - tool / 2, h - margin - tool * 1.5f - 14 * u, tool * 1.14f, tool * 1.14f)

        // 托盘：拿着锤子时只剩正在用的一格，点它就回来搭
        val size = tileSize
        val gap = (if (isPhone) 7 else 10) * u
        val pad = (if (isPhone) 12 else 16) * u
        val shown = tiles.filter { isBuilding || it.kind == kind } + listOfNotNull(ground.takeIf { isBuilding })
        for (one in tiles + ground) one.visibility = if (one in shown) VISIBLE else GONE
        val long = shown.size * (size + gap) - gap + pad * 2
        val high = size + 20 * u
        val from = if (isPhone) left else (w - long) / 2
        val middle = h - margin - high / 2
        Key.place(tray, from + long / 2, middle, long, high)
        shown.forEachIndexed { i, one -> Key.place(one, from + pad + size / 2 + i * (size + gap), middle, size * 1.16f, size * 1.16f) }

        // 上面那一排：花纹，或者带来的东西
        val isPicking = state.optBoolean("isPicking") && isBuilding && row.childCount > 0
        slide.visibility = if (isPicking) VISIBLE else GONE
        shelf.visibility = slide.visibility
        if (isPicking) {
            val small = if (kind == "thing") max(62 * u, 54 * dp) else max(76 * u, 62 * dp)
            row.size = small
            row.gap = 8 * u
            val whole = row.childCount * (small + 8 * u) - 8 * u + 24 * u
            val room = min(whole, if (isPhone) 760 * u else w - left * 2)
            val tall = small + 16 * u
            val mid = if (isPhone) left + room / 2 else w / 2
            Key.place(shelf, mid, middle - high / 2 - 10 * u - tall / 2, room, tall)
            Key.place(slide, mid, middle - high / 2 - 10 * u - tall / 2, room - 24 * u, tall)
        }
        for (one in ring) Key.place(one, one.width / 2f, one.height / 2f, max(80 * u, 64 * dp) * 1.12f, max(80 * u, 64 * dp) * 1.12f)
        val big = max(116 * u, 96 * dp)
        Key.place(wish, big * 0.65f, big * 0.65f, big * 1.3f, big * 1.3f)
        Key.place(glow, w / 2, h / 2, w, h)
        report()
    }

    /** 自动试玩用：每个按钮在哪。 */
    var isTold = false
    private var told = ""
    private fun report() {
        if (!isTold) return
        val now = (0 until childCount).map(::getChildAt).filter { it.visibility == VISIBLE && it is Key || it is Carry && it.visibility == VISIBLE }
            .joinToString("\n") { "按钮 岛:${(it as? Carry)?.kind ?: it.contentDescription} ${(it.left + it.right) / 2} ${(it.top + it.bottom) / 2} 1 1" }
        if (now == told) return
        told = now
        now.lines().forEach { Log.i(WorldView.TAG, it) }
        if (slide.visibility == VISIBLE) for (i in 0 until row.childCount) Log.i(WorldView.TAG, "按钮 岛选:$i ${(slide.left + (i + 0.5f) * (row.size + row.gap)).toInt()} ${(slide.top + slide.bottom) / 2} 1 1")
    }

    private var filled = ""
    /** 上面那一排有什么：白的、她画过的，最后一个是画一张新的；或者带来的十几样。 */
    private fun fill() {
        val skins = state.optJSONObject("skins")?.optJSONArray(kind)?.texts().orEmpty()
        val isRoomy = state.optJSONArray("roomy")?.texts().orEmpty().contains(kind)
        val key = if (kind == "thing") "thing" else "$kind $skins $isRoomy"
        if (key == filled) { for (i in 0 until row.childCount) row.getChildAt(i).invalidate(); return }
        filled = key
        row.removeAllViews()
        if (kind == "thing") {
            for (one in isle.things) row.addView(Key(context, one.zh) { g, s -> tile(g, s, pictures[one.id], state.optString("thing") == one.id) }.act { tell(Core.Isle.Tell.THING, one.id) })
            return
        }
        val now = kind
        row.addView(Key(context, "白的") { g, s -> tile(g, s, pictures[now], held(now) == null) }.act { tell(Core.Isle.Tell.SKIN) })
        for (skin in skins) row.addView(Key(context, "她画的") { g, s -> tile(g, s, pictures[skin], held(now) == skin) }.act { tell(Core.Isle.Tell.SKIN, skin) })
        if (isRoomy) row.addView(Key(context, "画一张新的") { g, s -> tile(g, s, null, false); Key.icon(context, g, R.drawable.ic_pen, s * 0.36f, VIOLET) }.act { tell(Core.Isle.Tell.PAINT) })
    }

    private class Row(context: Context) : ViewGroup(context) {
        var size = 0f
        var gap = 0f
        override fun onMeasure(w: Int, h: Int) = setMeasuredDimension((childCount * (size + gap) - gap).toInt().coerceAtLeast(0), MeasureSpec.getSize(h).takeIf { it > 0 } ?: (size * 1.2f).toInt())
        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            for (i in 0 until childCount) Key.place(getChildAt(i), size / 2 + i * (size + gap), height / 2f, size * 1.16f, size * 1.16f)
        }
        init { clipChildren = false }
    }

    // MARK: 画

    private fun disc(g: Canvas, s: Float, fill: Int, line: Int? = null) {
        brush.color = fill
        brush.setShadowLayer(s * 0.07f, 0f, s * 0.03f, Color.argb(46, 0, 0, 0))
        g.drawCircle(0f, 0f, s * 0.44f, brush)
        brush.clearShadowLayer()
        line ?: return
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = 4 * u
        brush.color = line
        g.drawCircle(0f, 0f, s * 0.44f - 2 * u, brush)
        brush.style = Paint.Style.FILL
    }

    /** 一格：白底圆角，中间是小图；选中的有金边。画的比能点的小一圈。 */
    private fun tile(g: Canvas, s: Float, picture: Bitmap?, isOn: Boolean) {
        val half = s / 1.16f / 2
        val box = RectF(-half, -half, half, half)
        brush.color = Color.WHITE
        g.drawRoundRect(box, half * 0.48f, half * 0.48f, brush)
        picture?.let {
            val k = half * 0.86f / max(it.width, it.height)
            g.drawBitmap(it, null, RectF(-it.width * k, -it.height * k, it.width * k, it.height * k), brush)
        }
        if (!isOn) return
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = 5 * u
        brush.color = GOLD
        g.drawRoundRect(box, half * 0.48f, half * 0.48f, brush)
        brush.style = Paint.Style.FILL
    }

    /** 角上的小画笔：这一格里还能画花纹。 */
    private fun badge(g: Canvas, s: Float) {
        val half = s / 1.16f / 2
        val r = half * 0.36f
        g.save()
        g.translate(half - r * 0.75f, half - r * 0.75f)
        brush.color = Color.WHITE
        g.drawCircle(0f, 0f, r + 2.5f * u, brush)
        brush.color = VIOLET
        g.drawCircle(0f, 0f, r, brush)
        Key.icon(context, g, R.drawable.ic_pen, r * 1.15f, Color.WHITE)
        g.restore()
    }

    /** 小动物头上的泡泡：想要的小图，要什么颜色带一滴颜料，要几个排几个点。 */
    private fun bubble(g: Canvas, s: Float) {
        val ask = state.optJSONObject("ask") ?: return
        val side = s / 1.3f
        val half = side / 2
        val box = RectF(-half, -half, half, half)
        brush.color = Color.WHITE
        brush.setShadowLayer(12 * u, 0f, 5 * u, Color.argb(46, 0, 0, 0))
        g.drawRoundRect(box, side * 0.3f, side * 0.3f, brush)
        brush.clearShadowLayer()
        val count = ask.getInt("count")
        val room = side * (if (count > 1) 0.26f else 0.34f)
        pictures[ask.getString("picture")]?.let {
            val k = room / max(it.width, it.height)
            val up = if (count > 1) side * 0.07f else 0f
            g.drawBitmap(it, null, RectF(-it.width * k, -it.height * k - up, it.width * k, it.height * k - up), brush)
        }
        if (count > 1) for (k in 0 until count) {
            brush.color = if (k < ask.getInt("done")) DOT else Color.parseColor("#e6dfd2")
            g.drawCircle((k - (count - 1) / 2f) * side * 0.16f, side * 0.29f, side * 0.055f, brush)
        }
        fun line(r: Float?, wide: Float) {
            brush.style = Paint.Style.STROKE
            brush.strokeWidth = wide
            brush.color = DOT
            if (r == null) g.drawRoundRect(box, side * 0.3f, side * 0.3f, brush) else g.drawCircle(side * 0.42f, side * 0.42f, r, brush)
            brush.style = Paint.Style.FILL
        }
        line(null, 5 * u)
        val hex = ask.optString("hex").ifEmpty { return }
        brush.color = Color.WHITE
        g.drawCircle(side * 0.42f, side * 0.42f, side * 0.2f, brush)
        line(side * 0.2f, 3 * u)
        g.save()
        g.translate(side * 0.42f, side * 0.42f)
        Key.icon(context, g, R.drawable.ic_drop, side * 0.27f, Color.parseColor(hex))
        g.restore()
    }

    private fun ringKey(name: String, icon: Int, color: Int, what: Core.Isle.Tell) = Key(context, name) { g, s ->
        val r = s / 1.12f / 2
        brush.color = Color.WHITE
        brush.setShadowLayer(8 * u, 0f, 3 * u, Color.argb(56, 0, 0, 0))
        g.drawCircle(0f, 0f, r, brush)
        brush.clearShadowLayer()
        brush.color = color
        g.drawCircle(0f, 0f, r - 5 * u, brush)
        Key.icon(context, g, icon, r * 0.96f, Color.WHITE)
    }.act { tell(what) }

    /** 半透明的底，两头是圆的。 */
    private inner class Glass : View(context) {
        override fun onDraw(g: Canvas) {
            brush.color = Color.argb(150, 255, 255, 255)
            g.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), height / 2f, height / 2f, brush)
        }
        /** 托盘的底也挡住后面的岛，点偏了不会放下一块。 */
        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent) = true
    }

    /** 托盘里能拖出来的一格：按下就选中，拖出去就跟着手指到岛上，松手放好。 */
    private inner class Carry(val kind: String) : View(context) {
        private var x0 = 0f
        private var y0 = 0f
        private var isCarrying = false

        init {
            contentDescription = kind
            setOnClickListener { tell(Core.Isle.Tell.CHOOSE, kind) }        // 读屏的人双击走这里
        }

        override fun onDraw(g: Canvas) {
            g.translate(width / 2f, height / 2f)
            val isOn = isBuilding && this@IslandView.kind == kind
            val s = min(width, height).toFloat()
            val picture = if (kind == "thing") pictures[state.optString("thing").ifEmpty { isle.things.first().id }] else held(kind)?.let(pictures::get) ?: pictures[kind]
            tile(g, s, picture, isOn)
            if (isOn && kind != "thing") badge(g, s)
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent): Boolean {
            // 在整个岛的画面里算，不管这一格在哪
            val x = left + e.x
            val y = top + e.y
            fun carry(what: Int) = isle.carry(kind, x / dp, y / dp, what)
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    x0 = x; y0 = y
                    isCarrying = false
                    parent.requestDisallowInterceptTouchEvent(true)
                    performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY)
                    tell(Core.Isle.Tell.CHOOSE, kind)
                    animate().scaleX(0.9f).scaleY(0.9f).setDuration(90).start()
                }
                // 手指会抖：挪出一截才算拖
                MotionEvent.ACTION_MOVE -> if (isCarrying || hypot(x - x0, y - y0) > 24 * dp) { isCarrying = true; carry(0) }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    if (isCarrying) carry(if (e.actionMasked == MotionEvent.ACTION_UP) 1 else 2)
                    isCarrying = false
                    animate().scaleX(1f).scaleY(1f).setDuration(260).setInterpolator(OvershootInterpolator(3f)).start()
                }
            }
            return true
        }
    }

    /** 盖在最上面、点不到的一层：示范的小手，和撒下来的彩纸。 */
    private inner class Over : View(context) {
        private var hand: Pair<Float, Float>? = null
        private var began = 0L
        private val leaf = Path()

        fun at(new: Pair<Float, Float>?) { if (new != hand) { hand = new; invalidate() } }
        fun sparkle() { began = SystemClock.uptimeMillis(); invalidate() }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent) = false

        override fun onDraw(g: Canvas) {
            val t = (SystemClock.uptimeMillis() - began) / 1600f
            if (began > 0 && t < 1) {
                for (k in 0 until 48) {
                    val a = k * 2.39996f
                    val far = height * (0.18f + (k % 7) * 0.05f) * (1 - (1 - t) * (1 - t))
                    val r = (7 + k % 4 * 2) * u
                    brush.color = COLORS[k % COLORS.size]
                    brush.alpha = (255 * min(1f, (1 - t) * 2.5f)).toInt()
                    g.save()
                    g.translate(width / 2f + cos(a) * far * 1.5f, height * 0.45f + sin(a) * far + t * t * height * 0.3f)
                    g.rotate(k * 40f + t * 300)
                    leaf.rewind()
                    leaf.addRoundRect(-r, -r * 0.6f, r, r * 0.6f, r * 0.3f, r * 0.3f, Path.Direction.CW)
                    g.drawPath(leaf, brush)
                    g.restore()
                }
                brush.alpha = 255
                invalidate()
            }
            val (x, y) = hand ?: return
            val size = max(84 * u, 64 * dp)
            g.save()
            g.translate(x + size * 0.02f + 2 * u, y + size * 0.25f + 3 * u)
            Key.icon(context, g, R.drawable.ic_finger, size, Color.argb(90, 0, 0, 0))
            g.translate(-2 * u, -3 * u)
            Key.icon(context, g, R.drawable.ic_finger, size, Color.WHITE)
            g.restore()
        }
    }

    private companion object {
        val INK = Color.parseColor("#1c1c1e")
        val VIOLET = Color.parseColor("#7b5cf0")
        val ORANGE = Color.parseColor("#ff8a1f")
        val GOLD = Color.parseColor("#ff9f0a")
        val DOT = Color.parseColor("#ffc04d")
        val COLORS = listOf("#ff5a5f", "#ffb400", "#34c759", "#3aa7ff", "#af52de", "#ff7ab8").map(Color::parseColor)
    }
}
