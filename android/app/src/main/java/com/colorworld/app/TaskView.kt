package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.view.animation.OvershootInterpolator
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** 左下角：引导的小姑娘和她的气泡。气泡里只有图标和小图，没有字；点一下再听一遍。 */
@SuppressLint("ViewConstructor")
class BubbleView(context: Context, onAgain: () -> Unit) : View(context) {
    private val face = context.assets.open("content/ui/guide.png").use(BitmapFactory::decodeStream)
    private var icons = emptyList<Pair<Int, Int>>()
    private var picture: Bitmap? = null
    private val white = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }
    private val skin = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    init {
        contentDescription = "再听一遍"
        visibility = GONE
        setOnClickListener { onAgain() }
    }

    /** symbols 是 iPad 那边图标的名字。 */
    fun show(symbols: List<String>) {
        icons = listOf(R.drawable.ic_speaker to ORANGE) + symbols.mapNotNull { SYMBOLS[it] }
        picture = null
        val isNew = visibility != VISIBLE
        visibility = VISIBLE
        invalidate()
        if (!isNew) return
        pivotX = 0f
        pivotY = height.toFloat()
        scaleX = 0.6f; scaleY = 0.6f; alpha = 0f
        animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(320).setInterpolator(OvershootInterpolator(1.6f)).withEndAction(null).start()
        post { IntArray(2).also(::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 再听一遍 ${it[0] + width / 2} ${it[1] + height / 2} $width $height") } }
    }

    fun put(image: Bitmap) { picture = image; invalidate() }

    fun hide() {
        if (visibility != VISIBLE) return
        animate().alpha(0f).setDuration(200).withEndAction { visibility = GONE }.start()
    }

    override fun onDraw(g: Canvas) {
        val s = height.toFloat()
        // 气泡：图标一排，有小图就再宽一点
        val h = s * 0.62f
        val step = s * 0.4f
        val image = picture
        val wide = s * 0.28f + icons.size * step + if (image != null) h * 1.2f else 0f
        val box = RectF(s * 1.12f, s * 0.12f, s * 1.12f + wide, s * 0.12f + h)
        white.setShadowLayer(s * 0.05f, 0f, s * 0.02f, Color.argb(45, 0, 0, 0))
        val tail = Path().apply { moveTo(box.left - s * 0.12f, s * 0.66f); lineTo(box.left + s * 0.02f, s * 0.42f); lineTo(box.left + s * 0.2f, s * 0.66f); close() }
        g.drawPath(tail, white)
        g.drawRoundRect(box, h * 0.36f, h * 0.36f, white)
        white.clearShadowLayer()
        icons.forEachIndexed { i, (id, color) ->
            g.save()
            g.translate(box.left + s * 0.14f + step * (i + 0.5f), box.centerY())
            Key.icon(context, g, id, s * 0.32f, color)
            g.restore()
        }
        image?.let {
            val room = RectF(box.right - h * 1.24f, box.top + h * 0.08f, box.right - h * 0.12f, box.bottom - h * 0.08f)
            val k = min(room.width() / it.width, room.height() / it.height)
            val w = it.width * k / 2
            val t = it.height * k / 2
            g.drawBitmap(it, null, RectF(room.centerX() - w, room.centerY() - t, room.centerX() + w, room.centerY() + t), skin)
        }
        g.drawCircle(s / 2, s / 2, s * 0.49f, white)
        skin.shader = BitmapShader(face, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
            val k = s * 0.92f / min(face.width, face.height)
            setLocalMatrix(Matrix().apply { setScale(k, k); postTranslate(s / 2 - face.width * k / 2, s / 2 - face.height * k / 2) })
        }
        g.drawCircle(s / 2, s / 2, s * 0.45f, skin)
        skin.shader = null
    }

    private companion object {
        val ORANGE = Color.parseColor("#ff9f0a")
        val VIOLET = Color.parseColor("#7b5cf0")
        val SYMBOLS = mapOf(
            "magnifyingglass" to (R.drawable.ic_find to VIOLET), "questionmark" to (R.drawable.ic_ask to VIOLET),
            "pawprint.fill" to (R.drawable.ic_paw to ORANGE), "arrow.right" to (R.drawable.ic_right to VIOLET),
            "door.left.hand.open" to (R.drawable.ic_door to VIOLET), "hand.tap.fill" to (R.drawable.ic_finger to ORANGE),
            "fork.knife" to (R.drawable.ic_fork to ORANGE),
            "heart.fill" to (R.drawable.ic_heart to Color.parseColor("#ff6fae")), "gift.fill" to (R.drawable.ic_gift to Color.parseColor("#ff6fae")),
            "paintbrush.pointed.fill" to (R.drawable.ic_pen to VIOLET),
            "moon.fill" to (R.drawable.ic_moon to Color.parseColor("#7a6cf0")), "moon.stars.fill" to (R.drawable.ic_moon to Color.parseColor("#7a6cf0")),
            "star.fill" to (R.drawable.ic_star to Color.parseColor("#ffc83d")), "sparkles" to (R.drawable.ic_magic to Color.parseColor("#ffc83d")),
            "mouth.fill" to (R.drawable.ic_mouth to ORANGE), "ear.fill" to (R.drawable.ic_ear to Color.parseColor("#34c759")),
            "shippingbox.fill" to (R.drawable.ic_box to Color.parseColor("#e0a45c")), "paintpalette.fill" to (R.drawable.ic_palette to VIOLET),
            "leaf.fill" to (R.drawable.ic_leaf to Color.parseColor("#34c759")), "hand.wave.fill" to (R.drawable.ic_palm to ORANGE),
            "balloon.fill" to (R.drawable.ic_balloon to Color.parseColor("#ff6fae")), "drop.fill" to (R.drawable.ic_drop to Color.parseColor("#0a84ff")),
            "flag.fill" to (R.drawable.ic_flag to ORANGE), "hand.point.up.left.fill" to (R.drawable.ic_finger to ORANGE),
            "music.note" to (R.drawable.ic_note to Color.parseColor("#0a84ff")), "rainbow" to (R.drawable.ic_rainbow to Color.parseColor("#ff6fae")),
        )
    }
}

/** 许愿的小动物头上的泡泡：画着它想要的东西，点它就去画。没有字。 */
@SuppressLint("ViewConstructor")
class WishView(context: Context, private val world: WorldView, private val picture: Bitmap?, private val color: Int?, private val who: String, onTap: () -> Unit) : View(context) {
    private val began = SystemClock.uptimeMillis()
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private var isTold = false

    init {
        contentDescription = "去画"
        pivotY = 0f
        alpha = 0f
        setOnClickListener { onTap() }
    }

    override fun onDraw(g: Canvas) {
        postInvalidateOnAnimation()
        val area = parent as? View ?: return
        val at = world.spot(who) ?: return
        val dp = resources.displayMetrics.density
        val time = (SystemClock.uptimeMillis() - began) / 1000f
        // 在头顶上，出了画面就停在边上；从它头顶上冒出来
        x = (at[0] - width / 2f).coerceIn(16 * dp, max(16 * dp, area.width - width - 16 * dp))
        y = (at[1] - at[2] * 0.8f - height - 10 * dp).coerceIn(16 * dp, max(16 * dp, area.height - height - 16 * dp)) + sin(time * 2.4f) * 4 * dp
        val k = min(1f, time / 0.4f) - 1
        val grown = 1 + 2.7f * k * k * k + 1.7f * k * k
        pivotX = width / 2f
        pivotY = height.toFloat()
        scaleX = max(0.2f, grown); scaleY = scaleX
        alpha = 1f
        if (!isTold && time > 0.6f) { isTold = true; Log.i(WorldView.TAG, "按钮 去画 ${(x + width / 2).toInt()} ${(y + height / 2).toInt()} $width $height") }

        val w = width * 0.88f
        val h = height * 0.86f
        val edge = 4 * dp
        val box = RectF(edge, edge, w, h)
        brush.style = Paint.Style.FILL
        brush.color = Color.WHITE
        brush.setShadowLayer(6 * dp, 0f, 2 * dp, Color.argb(46, 0, 0, 0))
        g.drawRoundRect(box, h * 0.32f, h * 0.32f, brush)
        brush.clearShadowLayer()
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = 4 * dp
        brush.color = Color.parseColor("#ffc04d")
        g.drawRoundRect(box, h * 0.32f, h * 0.32f, brush)
        brush.style = Paint.Style.FILL
        val image = picture
        if (image != null) {
            val s = min(box.width() * 0.8f / image.width, box.height() * 0.84f / image.height)
            g.drawBitmap(image, null, RectF(box.centerX() - image.width * s / 2, box.centerY() - image.height * s / 2, box.centerX() + image.width * s / 2, box.centerY() + image.height * s / 2), brush)
        } else icon(g, if (color != null) R.drawable.ic_fill else R.drawable.ic_gift, box.centerX(), box.centerY(), h * 0.62f, color ?: Color.parseColor("#ff6fae"))
        // 右下角一支画笔：点了是去画
        brush.color = Color.parseColor("#7b5cf0")
        g.drawCircle(w - h * 0.08f, h - h * 0.06f, h * 0.19f, brush)
        icon(g, R.drawable.ic_pen, w - h * 0.08f, h - h * 0.06f, h * 0.22f, Color.WHITE)
    }

    private fun icon(g: Canvas, id: Int, x: Float, y: Float, size: Float, color: Int) {
        g.save()
        g.translate(x, y)
        Key.icon(context, g, id, size, color)
        g.restore()
    }
}

/** 盖在世界上的提示：该找的那个发光、小手指着它。它会走，所以每帧问一次在哪。不挡手指。 */
@SuppressLint("ViewConstructor")
class HintView(context: Context, private val world: WorldView) : View(context) {
    private val where = world::spot
    var glows = emptyList<String>()
        set(new) { field = new; began = SystemClock.uptimeMillis(); invalidate() }
    var finger: String? = null
        set(new) { field = new; invalidate() }
    private var began = 0L
    private val light = Paint(Paint.ANTI_ALIAS_FLAG)

    override fun onDraw(g: Canvas) {
        stories(g)
        val time = (SystemClock.uptimeMillis() - began) / 1000f
        if (time < GLOW) for (id in glows) where(id)?.let { (x, y, r) ->
            val big = r * (1.5f + sin(time * 5) * 0.15f)
            val fade = min(1f, (GLOW - time) / 0.4f)
            light.shader = RadialGradient(x, y, big, intArrayOf(0x00ffe27a, Color.argb((190 * fade).toInt(), 255, 214, 80), 0x00ffe27a), floatArrayOf(0.35f, 0.72f, 1f), Shader.TileMode.CLAMP)
            g.drawCircle(x, y, big, light)
        }
        finger?.let(where)?.let { (x, y, r) ->
            if (finger!!.startsWith("gift:")) { // 门口的惊喜外面亮一圈
                line.strokeWidth = 5 * resources.displayMetrics.density
                line.color = Color.parseColor("#ffe27a")
                line.alpha = (255 * (0.7f + 0.3f * sin(SystemClock.uptimeMillis() / 333f))).toInt()
                g.drawCircle(x, y, max(r, 34 * resources.displayMetrics.density) * 1.2f, line)
                line.color = Color.WHITE
            }
            val size = 64 * resources.displayMetrics.density
            val dip = (1 + sin(SystemClock.uptimeMillis() / 160f)) * size * 0.1f
            g.save()
            // 指尖在图标的 (11.5, 6)/24
            g.translate(x + size * 0.02f, y + size * 0.27f + dip)
            Key.icon(context, g, R.drawable.ic_finger, size * 1.12f, Color.WHITE)
            Key.icon(context, g, R.drawable.ic_finger, size, SKIN)
            g.restore()
        }
        val isBusy = gate(g)
        val isBursting = crumbs(g)
        val isRinging = rings(g)
        if (isBusy || isBursting || isRinging || finger != null || time < GLOW && glows.isNotEmpty()) postInvalidateOnAnimation()
    }

    /** 点了空地：那里漾开一圈，小动物朝这儿来。 */
    fun ring(x: Float, y: Float) { ring = Triple(x, y, SystemClock.uptimeMillis()); invalidate() }
    private var ring: Triple<Float, Float, Long>? = null
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; color = Color.WHITE }

    private fun rings(g: Canvas): Boolean {
        val (x, y, from) = ring ?: return false
        val dp = resources.displayMetrics.density
        val t = (SystemClock.uptimeMillis() - from) / 700f
        if (t >= 1) { ring = null; return false }
        val r = (10 + 40 * (1 - (1 - t) * (1 - t))) * dp
        line.strokeWidth = 5 * dp * (1 - t * 0.6f)
        line.alpha = (230 * (1 - t)).toInt()
        g.drawOval(x - r, y - r * 0.6f, x + r, y + r * 0.6f, line)
        return true
    }

    init { world.onBits = { invalidate(); wasBusy = true } }
    private var wasBusy = false
    private val dot = Paint(Paint.ANTI_ALIAS_FLAG)
    private val heart = Path().apply {
        for (k in 0..28) {
            val a = k / 28f * 6.2832f
            val x = sin(a).let { it * it * it }
            val y = -(13 * kotlin.math.cos(a) - 5 * kotlin.math.cos(2 * a) - 2 * kotlin.math.cos(3 * a) - kotlin.math.cos(4 * a)) / 16
            if (k == 0) moveTo(x, y) else lineTo(x, y)
        }
        close()
    }

    /** 小故事里的水花、水圈、睡觉的泡泡、问好的爱心。 */
    private fun stories(g: Canvas) {
        if (!wasBusy) return
        wasBusy = false
        world.storyBits { kind, x, y, r, solid ->
            when (kind) {
                1 -> { dot.color = Color.parseColor("#cbecff"); g.drawCircle(x, y, r, dot) }
                2 -> {
                    dot.color = Color.argb(150, 214, 240, 255)
                    g.drawCircle(x, y, r, dot)
                    dot.color = Color.argb(230, 255, 255, 255)
                    g.drawCircle(x - r * 0.32f, y - r * 0.36f, r * 0.24f, dot)
                }
                3 -> {
                    line.strokeWidth = r * 0.14f
                    line.alpha = (255 * solid).toInt()
                    g.drawOval(x - r * 0.93f, y - r * 0.93f * world.lean, x + r * 0.93f, y + r * 0.93f * world.lean, line)
                }
                4 -> {
                    g.save()
                    g.translate(x, y)
                    g.scale(r, r)
                    dot.color = Color.parseColor("#ff8fb4")
                    g.drawPath(heart, dot)
                    g.restore()
                }
            }
        }
    }

    /** 吃的落地、咬一口时溅起来的小点，用她画的颜色。 */
    fun burst(colors: List<Int>, id: String? = null) {
        val at = (if (id == null) world.toySpot() else world.spot(id)) ?: return
        pops += Pop(at, colors.ifEmpty { listOf(Color.parseColor("#ffd34d")) }, SystemClock.uptimeMillis())
        invalidate()
    }
    private class Pop(val at: FloatArray, val colors: List<Int>, val began: Long)
    private val pops = mutableListOf<Pop>()

    private fun crumbs(g: Canvas): Boolean {
        val now = SystemClock.uptimeMillis()
        pops.removeAll { now - it.began > 600 }
        light.shader = null
        for (pop in pops) {
            val t = (now - pop.began) / 600f
            for (k in 0 until 12) {
                val a = k * 0.5236f + pop.began % 7
                val far = pop.at[2] * (0.6f + (k % 3) * 0.35f) * (1 - (1 - t) * (1 - t)) * 1.6f
                light.color = pop.colors[k % pop.colors.size]
                light.alpha = (255 * (1 - t)).toInt()
                g.drawCircle(pop.at[0] + kotlin.math.cos(a) * far, pop.at[1] + sin(a) * far * 0.8f + t * t * pop.at[2], pop.at[2] * 0.16f * (1 - t * 0.5f), light)
            }
        }
        light.color = Color.BLACK
        return pops.isNotEmpty()
    }

    /** 门框上的星星、飞过去的星星；门打开时从门里涌出来的光。还有东西要画就返回 true。 */
    private fun gate(g: Canvas): Boolean {
        val open = world.doorOpen
        if (open > 0) where(Core.Life.DOOR_ID)?.let { (x, y, r) ->
            val big = r * 2.4f * open
            light.shader = RadialGradient(x, y, big, intArrayOf(Color.argb(235, 255, 251, 232), Color.argb(150, 255, 240, 180), 0x00fff0b4), floatArrayOf(0.12f, 0.4f, 1f), Shader.TileMode.CLAMP)
            g.drawCircle(x, y, big, light)
            // 十二道光芒慢慢转，一长一短
            g.save()
            g.rotate(SystemClock.uptimeMillis() / 50f % 360, x, y)
            light.shader = RadialGradient(x, y, big * 1.2f, Color.argb(150, 255, 248, 214), 0x00fff8d6, Shader.TileMode.CLAMP)
            for (k in 0 until 12) {
                val long = big * if (k % 2 == 0) 1.2f else 0.9f
                g.drawPath(Path().apply { moveTo(x, y); lineTo(x - long * 0.1f, y - long); lineTo(x + long * 0.1f, y - long); close() }, light)
                g.rotate(30f, x, y)
            }
            g.restore()
        }
        var count = 0
        world.doorStars { x, y, r, kind ->
            count++
            g.save()
            g.translate(x, y)
            Key.icon(context, g, R.drawable.ic_star, r * 2.9f, Color.parseColor(if (kind == 0) "#8a7f9c" else "#d98a00"))
            Key.icon(context, g, R.drawable.ic_star, r * 2.3f, Color.parseColor(if (kind == 0) "#fffaf0" else "#ffc93c"))
            g.restore()
        }
        return open > 0 || count > 0
    }

    private companion object { const val GLOW = 2.6f; val SKIN = Color.parseColor("#ffb27a") }
}

/** 右上角：活过来了几个。主角没涂完时只数主角，涂完了再数全部。 */
@SuppressLint("ViewConstructor")
class StarsView(context: Context) : View(context) {
    private var done = -1
    private var total = 0
    private val back = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.argb(225, 255, 255, 255) }
    private val ink = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#2f2a45"); typeface = android.graphics.Typeface.DEFAULT_BOLD }

    fun show(heroes: List<String>, all: List<String>, awake: Set<String>) {
        val who = if (heroes.any { it !in awake }) heroes else all
        val now = who.count(awake::contains)
        if (done >= 0 && now > done) animate().scaleX(1.25f).scaleY(1.25f).setDuration(160).withEndAction { animate().scaleX(1f).scaleY(1f).setDuration(260).start() }.start()
        done = now
        total = who.size
        contentDescription = "活过来了 $done 个，一共 $total 个"
        invalidate()
    }

    override fun onDraw(g: Canvas) {
        val h = height.toFloat()
        g.drawRoundRect(RectF(0f, 0f, width.toFloat(), h), h / 2, h / 2, back)
        g.save()
        g.translate(h * 0.6f, h / 2)
        Key.icon(context, g, R.drawable.ic_star, h * 0.62f, Color.parseColor("#ffc83d"))
        g.restore()
        ink.textSize = h * 0.42f
        g.drawText("$done/$total", h * 1.05f, h / 2 - (ink.ascent() + ink.descent()) / 2, ink)
    }
}

/** 小动物想起来的：头上冒出一个泡泡，里面是她真的画过的那张。没有字，跟着它走。 */
@SuppressLint("ViewConstructor")
class ThoughtView(context: Context, private val world: WorldView, private val picture: Bitmap, private val who: String) : View(context) {
    private val began = SystemClock.uptimeMillis()
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val pink = Color.parseColor("#ffb3c7")

    override fun onDraw(g: Canvas) {
        postInvalidateOnAnimation()
        val at = world.spot(who) ?: return
        val dp = resources.displayMetrics.density
        val time = (SystemClock.uptimeMillis() - began) / 1000f
        val w = max(190 * dp, height * 0.3f)
        val h = w * 0.78f
        val x = (at[0] + w * 0.28f).coerceIn(w / 2 + 16 * dp, max(w / 2 + 16 * dp, width - w / 2 - 16 * dp))
        val y = (at[1] - at[2] * 0.8f - h / 2 - 30 * dp).coerceIn(h / 2 + 16 * dp, max(h, height - h)) + sin(time * 2) * 4 * dp
        val k = min(1f, time / 0.4f) - 1
        val grown = max(0.2f, 1 + 2.7f * k * k * k + 1.7f * k * k)
        g.save()
        g.scale(grown, grown, x - w * 0.3f, y + h * 0.68f)
        // 从头上冒上去的两个小圆
        dot(g, x - w * 0.24f, y + h * 0.55f, 13 * dp, 3 * dp)
        dot(g, x - w * 0.3f, y + h * 0.68f, 7.5f * dp, 3 * dp)
        val box = RectF(x - w / 2, y - h / 2, x + w / 2, y + h / 2)
        brush.style = Paint.Style.FILL
        brush.color = Color.WHITE
        brush.setShadowLayer(10 * dp, 0f, 4 * dp, Color.argb(38, 0, 0, 0))
        g.drawOval(box, brush)
        brush.clearShadowLayer()
        g.save()
        g.clipPath(Path().apply { addOval(box, Path.Direction.CW) })
        fit(g, picture, x, y, w * 0.74f, h * 0.76f, brush)
        g.restore()
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = 5 * dp
        brush.color = pink
        g.drawOval(box, brush)
        g.restore()
    }

    private fun dot(g: Canvas, x: Float, y: Float, r: Float, edge: Float) {
        brush.style = Paint.Style.FILL
        brush.color = Color.WHITE
        g.drawCircle(x, y, r, brush)
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = edge
        brush.color = pink
        g.drawCircle(x, y, r, brush)
    }
}

/** 打开的信：里面是她以前的画，左下角是写信的小动物。没有字，点哪里都收起来。 */
@SuppressLint("ViewConstructor")
class CardView(context: Context, private val picture: Bitmap, private val face: Bitmap?, onTap: () -> Unit) : View(context) {
    private val began = SystemClock.uptimeMillis()
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

    init {
        contentDescription = "信里是你以前的画，点一下收起来"
        setOnClickListener { onTap() }
    }

    override fun onDraw(g: Canvas) {
        postInvalidateOnAnimation()
        val time = (SystemClock.uptimeMillis() - began) / 1000f
        val h = min(height * 0.62f, width * 0.45f)
        val w = h * 1.3f
        val u = h / 400
        val k = 1 - min(1f, time / 0.45f)
        g.drawColor(Color.argb((72 * (1 - k)).toInt(), 0, 0, 0))
        g.save()
        g.translate(width / 2f, height / 2f + height * 0.7f * k * k * k)
        g.rotate(-2f)
        val box = RectF(-w / 2, -h / 2, w / 2, h / 2)
        brush.color = Color.parseColor("#fffaf0")
        brush.setShadowLayer(24 * u, 0f, 10 * u, Color.argb(64, 0, 0, 0))
        g.drawRoundRect(box, 30 * u, 30 * u, brush)
        brush.clearShadowLayer()
        fit(g, picture, 0f, 0f, w - 52 * u, h - 52 * u, brush)
        brush.style = Paint.Style.STROKE
        brush.strokeWidth = 6 * u
        brush.color = Color.parseColor("#ffb3c7")
        g.drawRoundRect(box, 30 * u, 30 * u, brush)
        brush.style = Paint.Style.FILL
        g.save()
        g.translate(w / 2 - 8 * u, -h / 2 + 8 * u)
        Key.icon(context, g, R.drawable.ic_heart, 54 * u * (1 + 0.12f * sin(time * 7)), Color.parseColor("#ff6fae"))
        g.restore()
        face?.let {
            val x = -w / 2 + 20 * u
            val y = h / 2 - 26 * u
            brush.color = Color.WHITE
            brush.setShadowLayer(8 * u, 0f, 3 * u, Color.argb(51, 0, 0, 0))
            g.drawCircle(x, y, 63 * u, brush)
            brush.clearShadowLayer()
            g.save()
            g.clipPath(Path().apply { addCircle(x, y, 58 * u, Path.Direction.CW) })
            fit(g, it, x, y, 160 * u, 120 * u, brush)
            g.restore()
        }
        g.restore()
    }
}

/** 整张画放进 wide×high 里，正中间在 (x, y)。 */
private fun fit(g: Canvas, one: Bitmap, x: Float, y: Float, wide: Float, high: Float, brush: Paint) {
    val s = min(wide / one.width, high / one.height)
    g.drawBitmap(one, null, RectF(x - one.width * s / 2, y - one.height * s / 2, x + one.width * s / 2, y + one.height * s / 2), brush)
}
