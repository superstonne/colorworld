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
            "star.fill" to (R.drawable.ic_star to Color.parseColor("#ffc83d")),
        )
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
        val time = (SystemClock.uptimeMillis() - began) / 1000f
        if (time < GLOW) for (id in glows) where(id)?.let { (x, y, r) ->
            val big = r * (1.5f + sin(time * 5) * 0.15f)
            val fade = min(1f, (GLOW - time) / 0.4f)
            light.shader = RadialGradient(x, y, big, intArrayOf(0x00ffe27a, Color.argb((190 * fade).toInt(), 255, 214, 80), 0x00ffe27a), floatArrayOf(0.35f, 0.72f, 1f), Shader.TileMode.CLAMP)
            g.drawCircle(x, y, big, light)
        }
        finger?.let(where)?.let { (x, y) ->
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
        if (isBusy || finger != null || time < GLOW && glows.isNotEmpty()) postInvalidateOnAnimation()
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
