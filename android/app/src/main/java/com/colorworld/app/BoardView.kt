package com.colorworld.app

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.animation.OvershootInterpolator
import kotlin.math.max
import kotlin.math.min

/**
 * 涂色画板，摆法照着 iPad 和 iPhone 的 BoardView：平板上面回去、撤销、画好了，右边颜色，下面工具；
 * 手机屏幕矮，纸占满高度，工具都收到左边。上面没有字，名字只给读屏用。
 */
@SuppressLint("ViewConstructor")
class BoardView(context: Context, private val engine: PaintEngine, private val onClose: (isDone: Boolean) -> Unit) : ViewGroup(context) {
    private val isPhone = resources.configuration.smallestScreenWidthDp < 600
    private var u = 1f
    private var box = 0
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG)
    private val cards = mutableListOf<Pair<RectF, Float>>()
    private lateinit var paper: PaperView

    private val back = key("回到世界") { g, s -> disc(g, s); icon(g, R.drawable.ic_back, s * 0.5f, VIOLET) }.act { onClose(false) }
    private val undo = key("撤销") { g, s -> disc(g, s); icon(g, R.drawable.ic_undo, s * 0.5f, VIOLET) }.act { engine.undo() }
    private val done = Done()
    private val tools = Tool.entries.map { t ->
        key(t.title) { g, s ->
            val on = engine.tool == t
            chip(g, on)
            if (on) { g.translate(0f, -4 * u); g.scale(1.14f, 1.14f) }
            icon(g, ICONS.getValue(t), s * 0.5f, tone(t))
        }.act { choose(t) }
    }
    private val sizes = listOf(Triple("细", 12f, 10f), Triple("中", 26f, 19f), Triple("粗", 46f, 30f)).map { (name, size, dot) ->
        key(name) { g, _ ->
            chip(g, engine.size == size)
            brush.color = INK
            brush.alpha = if (engine.tool == Tool.fill) 90 else 255 // 填色桶和粗细没关系，淡一点
            g.drawCircle(0f, 0f, dot * u / 2 * if (engine.size == size) 1.15f else 1f, brush)
            brush.alpha = 255
        }.act { engine.size = size; refresh() }
    }
    private val swatches = Core.boxes[0].colors.indices.map { i ->
        key("颜色") { g, _ ->
            val color = Core.boxes[box].colors[i].second
            if (color == engine.color) {
                brush.color = VIOLET
                g.drawCircle(0f, 0f, 38 * u, brush)
                brush.color = Color.WHITE
                g.drawCircle(0f, 0f, 34 * u, brush)
            }
            brush.color = Color.parseColor(color)
            g.drawCircle(0f, 0f, 30 * u, brush)
            brush.style = Paint.Style.STROKE
            brush.strokeWidth = 1f
            brush.color = Color.argb(31, 0, 0, 0)
            g.drawCircle(0f, 0f, 30 * u, brush)
            brush.style = Paint.Style.FILL
        }.act { pick(Core.boxes[box].colors[i].second) }
    }
    /** 用盒子里的四种颜色当图标，不识字也知道换的是什么。 */
    private val boxes = Core.boxes.mapIndexed { i, one ->
        key(one.name + "的颜色") { g, _ ->
            val side = RectF(-24 * u, -24 * u, 24 * u, 24 * u)
            if (box == i) {
                brush.color = CHOSEN
                g.drawRoundRect(side, 16 * u, 16 * u, brush)
                brush.style = Paint.Style.STROKE
                brush.strokeWidth = 2.5f * u
                brush.color = VIOLET
                g.drawRoundRect(side, 16 * u, 16 * u, brush)
                brush.style = Paint.Style.FILL
            }
            for (k in 0 until 4) {
                brush.color = Color.parseColor(one.colors[k * 2].second)
                g.drawCircle((if (k % 2 == 0) -8 else 8) * u, (if (k < 2) -8 else 8) * u, 7 * u, brush)
            }
        }.act { box = i; refresh() }
    }
    private val magics = MagicKind.entries.map { kind ->
        key(kind.title) { g, _ ->
            chip(g, engine.magic == kind)
            g.drawBitmap(sample(kind), null, RectF(-30 * u, -30 * u, 30 * u, 30 * u), smooth)
        }.act { engine.magic = kind; showsMagic = false; refresh() }
    }
    private val tray = object : View(context) {
        override fun onDraw(g: Canvas) = card(g, RectF(20 * u, 20 * u, width - 20 * u, height - 20 * u), 38 * u)
    }
    private var showsMagic = false
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)

    init {
        setWillNotDraw(false)
        setBackgroundColor(BACKDROP)
        isClickable = true // 点在空处不要漏到后面的世界
    }

    // MARK: 摆放

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), MeasureSpec.getSize(h))

    override fun onSizeChanged(w: Int, h: Int, oldW: Int, oldH: Int) {
        u = if (isPhone) h / 680f else min(w / 1194f, h / 834f)
        removeAllViews()
        paper = PaperView(context, engine, 28 * u)
        // 魔法笔的小窗要盖在纸上面，最后加
        for (one in listOf(paper, back, undo, done) + tools + sizes + swatches + boxes + tray + magics) addView(one)
        refresh()
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        if (!::paper.isInitialized) return
        cards.clear()
        if (isPhone) phone(width.toFloat(), height.toFloat()) else tablet(width.toFloat(), height.toFloat())
        if (changed) for (i in 0 until childCount) getChildAt(i).let { Log.i(WorldView.TAG, "画板 ${it.contentDescription} ${(it.left + it.right) / 2} ${(it.top + it.bottom) / 2} ${it.width} ${it.height}") }
    }

    private fun phone(w: Float, h: Float) {
        val hole = rootWindowInsets?.displayCutout?.let { max(it.safeInsetLeft, it.safeInsetRight) } ?: 0
        val edge = max(24 * u, hole + 8 * resources.displayMetrics.density)
        val top = (h - 554 * u) / 2
        put(back, edge + 50 * u, top + 40 * u, 80 * u, 80 * u)
        put(undo, edge + 146 * u, top + 40 * u, 80 * u, 80 * u)
        val shelf = RectF(edge, top + 94 * u, edge + 196 * u, top + 452 * u)
        cards += shelf to 38 * u
        tools.forEachIndexed { i, one -> put(one, edge + (54 + i % 2 * 88) * u, shelf.top + (50 + i / 2 * 86) * u, 80 * u, 84 * u) }
        sizes.forEachIndexed { i, one -> put(one, edge + (38 + i * 60) * u, shelf.top + 308 * u, 58 * u, 84 * u) }
        put(done, edge + 98 * u, top + 510 * u, 88 * u, 88 * u)
        palette(w - edge - 184 * u, (h - PALETTE * u) / 2)
        val wide = min(w - 2 * edge - 404 * u, (h - 28 * u) * 4 / 3)
        place((w + 12 * u) / 2, h / 2, wide)
        magic(edge + 204 * u + 301 * u, shelf.top + 220 * u)
    }

    private fun tablet(w: Float, h: Float) {
        put(back, 54 * u, 58 * u, 68 * u, 68 * u)
        put(done, w - 68 * u, 58 * u, 96 * u, 96 * u)
        put(undo, w - 164 * u, 58 * u, 68 * u, 68 * u)
        val wide = min(w - 244 * u, (h - 256 * u) * 4 / 3)
        val high = wide * 3 / 4
        val mid = (w - 204 * u) / 2
        val top = 114 * u + max(0f, h - 256 * u - high) / 2
        place(mid, top + high / 2, wide)
        palette(w - 204 * u, top)
        val row = top + high + 70 * u
        cards += RectF(mid - 324 * u, row - 50 * u, mid + 324 * u, row + 50 * u) to 38 * u
        tools.forEachIndexed { i, one -> put(one, mid + (-268 + i * 82) * u, row, 80 * u, 84 * u) }
        sizes.forEachIndexed { i, one -> put(one, mid + (166 + i * 60) * u, row, 58 * u, 84 * u) }
        magic(mid, row - 100 * u)
    }

    private fun place(x: Float, y: Float, wide: Float) {
        cards += RectF(x - wide / 2, y - wide * 3 / 8, x + wide / 2, y + wide * 3 / 8) to 28 * u
        put(paper, x, y, wide, wide * 3 / 4)
    }

    private fun palette(x: Float, y: Float) {
        cards += RectF(x, y, x + 184 * u, y + PALETTE * u) to 38 * u
        swatches.forEachIndexed { i, one -> put(one, x + (51 + i % 2 * 82) * u, y + (51 + i / 2 * 82) * u, 82 * u, 82 * u) }
        boxes.forEachIndexed { i, one -> put(one, x + (38 + i * 54) * u, y + 613 * u, 54 * u, 58 * u) }
    }

    private fun magic(x: Float, y: Float) {
        put(tray, x, y, 642 * u, 124 * u)
        magics.forEachIndexed { i, one -> put(one, x + (i * 74 - 259) * u, y, 68 * u, 68 * u) }
    }

    private fun put(view: View, x: Float, y: Float, w: Float, h: Float) {
        view.measure(MeasureSpec.makeMeasureSpec(w.toInt(), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h.toInt(), MeasureSpec.EXACTLY))
        view.layout((x - w / 2).toInt(), (y - h / 2).toInt(), (x - w / 2).toInt() + w.toInt(), (y - h / 2).toInt() + h.toInt())
    }

    // MARK: 选

    private fun choose(t: Tool) {
        showsMagic = t == Tool.magic && !(engine.tool == Tool.magic && showsMagic)
        engine.tool = t
        refresh()
    }

    private fun pick(hex: String) {
        engine.color = hex
        if (engine.tool == Tool.eraser) engine.tool = Tool.fill
        samples.clear()
        refresh()
    }

    /** 选了什么、画没画过，按钮跟着变。画板外面每次改动后也叫一次。 */
    fun refresh() {
        for (one in magics + tray) one.visibility = if (showsMagic) VISIBLE else GONE
        undo.alpha = if (engine.isBlank) 0.4f else 1f
        done.isReady = !engine.isBlank
        swatches.forEachIndexed { i, one ->
            one.contentDescription = Core.boxes[box].colors[i].first
            one.isSelected = Core.boxes[box].colors[i].second == engine.color
        }
        Tool.entries.forEachIndexed { i, t -> tools[i].isSelected = t == engine.tool }
        for (i in 0 until childCount) if (getChildAt(i) !== paper) getChildAt(i).invalidate()
    }

    fun finish() = paper.finish()

    // MARK: 画按钮

    override fun onDraw(g: Canvas) = cards.forEach { (area, corner) -> card(g, area, corner) }

    private fun card(g: Canvas, area: RectF, corner: Float) {
        brush.color = Color.WHITE
        brush.setShadowLayer(14 * u, 0f, 5 * u, Color.argb(24, 0, 0, 0))
        g.drawRoundRect(area, corner, corner, brush)
        brush.clearShadowLayer()
    }

    private fun disc(g: Canvas, s: Float) {
        brush.color = Color.WHITE
        g.drawCircle(0f, 0f, s / 2, brush)
    }

    private fun View.chip(g: Canvas, on: Boolean) {
        if (!on) return
        brush.color = CHOSEN
        g.drawRoundRect(-width / 2f, -height / 2f, width / 2f, height / 2f, 30 * u, 30 * u, brush)
    }

    private fun icon(g: Canvas, id: Int, size: Float, color: Int) {
        val half = (size / 2).toInt()
        context.getDrawable(id)?.mutate()?.run { setTint(color); setBounds(-half, -half, half, half); draw(g) }
    }

    /** 画笔类工具用当前颜色，橡皮是粉色，魔法星星是金色。 */
    private fun tone(t: Tool) = when {
        t == Tool.eraser -> Color.parseColor("#ff8fb1")
        t == Tool.magic -> Color.parseColor("#ffc83d")
        engine.color == "#ffffff" -> VIOLET
        else -> Color.parseColor(engine.color)
    }

    /** 魔法笔按钮上的样子：在一小张白纸上真的画一笔。 */
    private val samples = mutableMapOf<MagicKind, Bitmap>()

    private fun sample(kind: MagicKind) = samples.getOrPut(kind) {
        val side = max(1, (60 * u).toInt())
        Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888).also {
            val g = Canvas(it)
            g.scale(side / 100f, side / 100f)
            // 白色画在白纸上看不见，图标里换成浅灰
            MagicPen(kind, if (engine.color == "#ffffff") "#c7c7cc" else engine.color, 22f, 5u).run {
                segment(g, 18f, 64f, 36f, 78f, 50f, 50f, 1f)
                segment(g, 50f, 50f, 64f, 22f, 84f, 38f, 1f)
                finish(g)
            }
        }
    }

    private fun key(name: String, draw: View.(Canvas, Float) -> Unit) = Key(context, name, draw)
    private fun Key.act(body: () -> Unit) = apply { setOnClickListener { body() } }

    /** 一个按钮。按下去缩一点，抬起来弹回。画的时候原点在正中间。 */
    class Key(context: Context, name: String, private val draw: View.(Canvas, Float) -> Unit) : View(context) {
        init { contentDescription = name }

        override fun onDraw(g: Canvas) {
            g.translate(width / 2f, height / 2f)
            draw(g, min(width, height).toFloat())
        }

        override fun setPressed(pressed: Boolean) {
            if (pressed != isPressed) animate().scaleX(if (pressed) 0.88f else 1f).scaleY(if (pressed) 0.88f else 1f)
                .setDuration(if (pressed) 90 else 260).setInterpolator(if (pressed) null else OvershootInterpolator(3f)).start()
            super.setPressed(pressed)
        }
    }

    /** 画好了：绿色的大圆、白色的勾。还没涂时淡淡的点不动；涂上第一笔就弹起来，然后轻轻一鼓一鼓地叫她。 */
    private inner class Done : View(context) {
        private val pulse = ValueAnimator.ofFloat(1f, 1.07f).apply {
            duration = 750
            repeatCount = ValueAnimator.INFINITE
            repeatMode = ValueAnimator.REVERSE
            addUpdateListener { scaleX = it.animatedValue as Float; scaleY = scaleX }
        }
        var isReady = false
            set(now) {
                field = now
                alpha = if (now) 1f else 0.45f
                if (now && !pulse.isStarted && isAttachedToWindow) pulse.start()
                if (!now) { pulse.cancel(); scaleX = 0.86f; scaleY = 0.86f }
            }

        init {
            contentDescription = "画好了"
            setOnClickListener { if (isReady) onClose(true) }
        }

        override fun onAttachedToWindow() { super.onAttachedToWindow(); isReady = isReady }
        override fun onDetachedFromWindow() { pulse.cancel(); super.onDetachedFromWindow() }

        override fun onDraw(g: Canvas) {
            val s = min(width, height).toFloat()
            g.translate(width / 2f, height / 2f)
            brush.shader = if (isReady) LinearGradient(0f, -s / 2, 0f, s / 2, Color.parseColor("#5ee07a"), Color.parseColor("#1fae4b"), Shader.TileMode.CLAMP) else null
            brush.color = if (isReady) Color.BLACK else Color.parseColor("#8fa996")
            g.drawCircle(0f, 0f, s * 0.48f, brush)
            brush.shader = null
            brush.style = Paint.Style.STROKE
            brush.strokeWidth = s * 0.05f
            brush.color = Color.WHITE
            g.drawCircle(0f, 0f, s * 0.47f, brush)
            brush.style = Paint.Style.FILL
            icon(g, R.drawable.ic_check, s * 0.58f, Color.WHITE)
        }
    }

    private companion object {
        /** 颜色卡有多高：七排颜色、一排盒子、上下各 10。 */
        const val PALETTE = 652
        val BACKDROP = Color.parseColor("#eef0f6")
        val CHOSEN = Color.parseColor("#e9e4ff")
        val VIOLET = Color.parseColor("#7b5cf0")
        val INK = Color.parseColor("#1c1c1e")
        val ICONS = mapOf(Tool.fill to R.drawable.ic_fill, Tool.pen to R.drawable.ic_pen, Tool.crayon to R.drawable.ic_crayon,
            Tool.magic to R.drawable.ic_magic, Tool.eraser to R.drawable.ic_eraser)
    }
}
