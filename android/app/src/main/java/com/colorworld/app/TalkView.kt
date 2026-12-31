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
import android.view.MotionEvent
import android.view.View
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * 「开口说」和「教小熊」盖在世界上面的东西，照着 iPad 的 TalkViews.swift：小动物头上的泡泡、二选一的两样吃的、包裹、小熊和颜料。
 * 没有字、没有分数、没有红叉。规则在 Port/Talking.swift，这里只画 scene 说的样子；没点中东西的手指还给世界。
 */
@SuppressLint("ViewConstructor")
class TalkView(context: Context, private val world: WorldView, private val edge: Int, private val isTalking: () -> Boolean, private val onSkip: () -> Unit, private val onChoose: (String) -> Unit) : View(context) {
    /** 二选一、包裹里的图，做好了再放进来。 */
    val pictures = mutableMapOf<String, Bitmap>()
    /** 她说得多大声，0–1。 */
    var loud = 0f
    var scene: Core.Life.Scene? = null
        set(new) {
            if (new?.mood != field?.mood) moodAt = SystemClock.uptimeMillis()
            if (new?.isOpen == true && field?.isOpen != true) openAt = SystemClock.uptimeMillis()
            if (new?.got != null && field?.got == null) gotAt = SystemClock.uptimeMillis()
            if (new?.isEaten == true && field?.isEaten != true) eatenAt = SystemClock.uptimeMillis()
            field = new
            told = ""
            invalidate()
        }

    private val dp = resources.displayMetrics.density
    private val isPhone = resources.configuration.smallestScreenWidthDp < 600
    private val u get() = min(width / 1194f, height / 834f) * if (isPhone) 1.35f else 1f
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val began = SystemClock.uptimeMillis()
    private var moodAt = began
    private var openAt = 0L
    private var gotAt = 0L
    private var eatenAt = 0L
    /** 能点的：名字、中心、半径。 */
    private val spots = mutableListOf<Triple<String, FloatArray, () -> Unit>>()
    private var told = ""

    private fun since(at: Long) = (SystemClock.uptimeMillis() - at) / 1000f
    /** 弹出来：从 0 到 1，中间冲过一点。 */
    private fun pop(at: Long, seconds: Float = 0.35f): Float { val k = min(1f, since(at) / seconds) - 1; return 1 + 2.7f * k * k * k + 1.7f * k * k }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val hit = spots.firstOrNull { (_, at, _) -> hypot(e.x - at[0], e.y - at[1]) < at[2] }
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> return hit != null
            MotionEvent.ACTION_UP -> hit?.third?.invoke()
        }
        return true
    }

    override fun onDraw(g: Canvas) {
        postInvalidateOnAnimation()
        spots.clear()
        val now = scene ?: return
        when (now.kind) {
            "turn" -> ear(g, now)
            "teach" -> lesson(g, now)
            else -> chat(g, now)
        }
        // 自动试玩要知道点哪里；动物头上的泡泡会动，停稳了再说
        val names = spots.joinToString { it.first }
        if (names.isNotEmpty() && names != told && since(max(began, openAt)) > 0.6f) {
            told = names
            for ((name, at, _) in spots) Log.i(WorldView.TAG, "按钮 $name ${at[0].toInt()} ${at[1].toInt()} ${at[2].toInt()} ${at[2].toInt()}")
        }
    }

    private fun circle(g: Canvas, x: Float, y: Float, r: Float, color: Int, shadow: Boolean = false) {
        brush.style = Paint.Style.FILL
        brush.color = color
        if (shadow) brush.setShadowLayer(10 * u, 0f, 4 * u, Color.argb(46, 0, 0, 0))
        g.drawCircle(x, y, r, brush)
        brush.clearShadowLayer()
    }

    private fun icon(g: Canvas, id: Int, x: Float, y: Float, size: Float, color: Int) {
        g.save()
        g.translate(x, y)
        Key.icon(context, g, id, size, color)
        g.restore()
    }

    // MARK: 头上的泡泡

    /** 亮绿色耳朵就是在听，说得越大声圈越大；没开麦克风画一张嘴，轮到她说。点它也行，小动物照样做。 */
    private fun ear(g: Canvas, now: Core.Life.Scene) {
        val at = world.spot(now.who) ?: return
        val isListening = now.phase == "listening"
        val isGreen = isListening || now.phase == "answering" && now.isHeard
        if (now.phase == "coming" || now.phase == "answering" && !now.isHeard) return
        val size = max(118 * u, 84 * dp) * if (now.isHeard) 1.12f else 1f
        val x = at[0].coerceIn(size, max(size, width - size))
        val y = (at[1] - at[2] * 0.85f - size * 0.7f).coerceIn(size * 0.75f, max(size, height - size))
        val light = if (now.isHeard) PINK else GREEN
        val pulse = (sin(since(began) * 3.4f) + 1) / 2
        if (isListening) circle(g, x, y, size / 2 * (1.12f + pulse * 0.1f + loud * 0.7f), light and 0xffffff or 0x4d000000)
        circle(g, x, y, size / 2, Color.WHITE, shadow = true)
        circle(g, x, y, size / 2 - 5 * u, if (isGreen) light else Color.WHITE)
        val image = if (now.isHeard) R.drawable.ic_heart else if (isListening) R.drawable.ic_ear else if (now.phase == "waiting") R.drawable.ic_mouth else R.drawable.ic_speaker
        icon(g, image, x, y, size * 0.5f * if (now.phase == "waiting") 1 + pulse * 0.12f else 1f, if (isGreen) Color.WHITE else ORANGE)
        spots += Triple("它自己做", floatArrayOf(x, y, size / 2), onSkip)
    }

    // MARK: 二选一、猜包裹

    private fun chat(g: Canvas, now: Core.Life.Scene) {
        val isGuess = now.kind == "guess"
        val size = max(150 * u, 100 * dp)
        val gap = 26 * u
        val base = height - 40 * u
        var right = width - edge.toFloat()
        if (isGuess) {
            bear(g, now, right, height - 14 * u)
            right -= 230 * u + gap
        }
        for (one in now.options.reversed()) {
            val isGot = now.got == one.word
            val x = right - size / 2
            val y = base - size / 2
            val grown = (if (isGot) { if (now.isEaten) max(0f, 1.12f - since(eatenAt) * 3) else 1 + 0.12f * pop(gotAt) } else 1f) * pop(began)
            right -= size + gap
            if (grown <= 0.02f) continue
            g.save()
            g.translate(x, y)
            g.scale(grown, grown)
            val faded = if (now.got != null && !isGot) 0.35f else 1f
            val layer = if (faded < 1) g.saveLayerAlpha(-size, -size, size, size, (255 * faded).toInt()) else 0
            val box = RectF(-size / 2, -size / 2, size / 2, size / 2)
            brush.style = Paint.Style.FILL
            brush.color = Color.WHITE
            brush.setShadowLayer(10 * u, 0f, 4 * u, Color.argb(46, 0, 0, 0))
            g.drawRoundRect(box, size * 0.21f, size * 0.21f, brush)
            brush.clearShadowLayer()
            // 包裹：小熊问完才打开
            val picture = pictures[one.word]
            if (isGuess && !now.isOpen && now.got == null) icon(g, R.drawable.ic_box, 0f, 0f, size * 0.55f, Color.parseColor("#e0a45c"))
            else if (picture != null) {
                g.save()
                g.clipPath(Path().apply { addRoundRect(box, size * 0.21f, size * 0.21f, Path.Direction.CW) })
                val k = min(size * 0.96f / picture.width, size * 0.8f / picture.height)
                g.drawBitmap(picture, null, RectF(-picture.width * k / 2, -picture.height * k / 2, picture.width * k / 2, picture.height * k / 2), brush)
                g.restore()
            }
            if (isGot) {
                brush.style = Paint.Style.STROKE
                brush.strokeWidth = 6 * u
                brush.color = GOLD
                g.drawRoundRect(box, size * 0.21f, size * 0.21f, brush)
            }
            if (layer != 0) g.restoreToCount(layer)
            g.restore()
            if (now.got == null) spots += Triple("选:${one.word}", floatArrayOf(x, y, size / 2)) { onChoose(one.word) }
        }
        if (now.isListening) listening(g, right - 40 * u, base - 40 * u, 40 * u, now.isHeard)
    }

    /** 亮着就是在听。 */
    private fun listening(g: Canvas, x: Float, y: Float, r: Float, isHeard: Boolean) {
        val light = if (isHeard) PINK else GREEN
        circle(g, x, y, r * (1.12f + loud * 0.7f), light and 0xffffff or 0x4d000000)
        circle(g, x, y, r, light)
        icon(g, if (isHeard) R.drawable.ic_heart else R.drawable.ic_ear, x, y, r, Color.WHITE)
    }

    // MARK: 教小熊

    private fun lesson(g: Canvas, now: Core.Life.Scene) {
        val right = width - edge.toFloat()
        val dots = if (now.learned.isEmpty()) 0f else 36 * u
        val feet = height - 14 * u - dots
        bear(g, now, right, feet)
        val middle = right - 115 * u
        // 记住的颜色，一颗颗小圆点
        if (now.learned.isNotEmpty()) {
            val wide = now.learned.size * 23 * u + 20 * u
            brush.style = Paint.Style.FILL
            brush.color = Color.argb(210, 255, 255, 255)
            val y = height - 32 * u
            g.drawRoundRect(RectF(middle - wide / 2, y - 16 * u, middle + wide / 2, y + 16 * u), 16 * u, 16 * u, brush)
            now.learned.forEachIndexed { i, hex ->
                val x = middle + (i - (now.learned.size - 1) / 2f) * 23 * u
                circle(g, x, y, 11 * u, Color.WHITE)
                circle(g, x, y, 9 * u, Color.parseColor(hex))
            }
        }
        // 它心里想的颜色：先是认错的那个和问号，学会了换成对的和星星
        val top = feet - 253 * u - 38 * u
        brush.style = Paint.Style.FILL
        brush.color = Color.WHITE
        brush.setShadowLayer(8 * u, 0f, 3 * u, Color.argb(38, 0, 0, 0))
        val half = if (now.isListening) 82 * u else 64 * u
        g.drawRoundRect(RectF(middle - half, top - 35 * u, middle + half, top + 35 * u), 35 * u, 35 * u, brush)
        brush.clearShadowLayer()
        (now.scarf ?: now.wrong)?.let { drop(g, middle - half + 43 * u, top, 50 * u, it) }
        icon(g, if (now.got == null) R.drawable.ic_ask else R.drawable.ic_star, middle - half + 94 * u, top, 36 * u, if (now.got == null) VIOLET else GOLD)
        if (now.isListening) icon(g, R.drawable.ic_ear, middle - half + 134 * u, top, 30 * u, GREEN)
        if (!now.isOpen) return

        val size = max(120 * u, 88 * dp)
        var x = right - 230 * u - 26 * u - size / 2
        for (one in now.options.reversed()) {
            val y = height - 40 * u - size / 2
            val isHint = now.hint == one.word
            val r = size / 2 * pop(openAt) * if (isHint) 1.06f + 0.06f * sin(since(began) * 5.7f) else 1f
            brush.style = Paint.Style.FILL
            brush.color = Color.WHITE
            brush.setShadowLayer((if (isHint) 20 else 10) * u, 0f, if (isHint) 0f else 4 * u, if (isHint) Color.parseColor("#e6ffb020") else Color.argb(46, 0, 0, 0))
            g.drawCircle(x, y, r, brush)
            brush.clearShadowLayer()
            if (isHint) {
                brush.style = Paint.Style.STROKE
                brush.strokeWidth = 6 * u
                brush.color = GOLD
                g.drawCircle(x, y, r - 3 * u, brush)
            }
            drop(g, x, y, r * 1.26f, one.hex ?: "#ffffff")
            spots += Triple("颜料:${one.word}", floatArrayOf(x, y, size / 2)) { onChoose(one.word) }
            x -= size + 26 * u
        }
    }

    /** 一滴颜料；白色、黄色在白底上也看得清。 */
    private fun drop(g: Canvas, x: Float, y: Float, size: Float, hex: String) {
        icon(g, R.drawable.ic_drop, x, y + size * 0.015f, size * 1.08f, Color.argb(70, 0, 0, 0))
        icon(g, R.drawable.ic_drop, x, y, size, Color.parseColor(hex))
        g.save()
        g.translate(x - size * 0.16f, y + size * 0.16f)
        g.rotate(24f)
        brush.style = Paint.Style.FILL
        brush.color = Color.argb(140, 255, 255, 255)
        g.drawOval(RectF(-size * 0.055f, -size * 0.1f, size * 0.055f, size * 0.1f), brush)
        g.restore()
    }

    /** 小熊，右下角贴着 (right, bottom)。它说话时嘴一张一合。 */
    private fun bear(g: Canvas, now: Core.Life.Scene, right: Float, bottom: Float) {
        g.save()
        val k = 1.15f * u * pop(began)
        g.translate(right - 200 * k, bottom - 220 * k)
        g.scale(k, k)
        Bear.draw(g, now.mood, now.scarf ?: "#7b5cf0", since(began), since(moodAt), if (isTalking()) abs(sin(since(began) * 11f)) else 0f)
        g.restore()
    }

    private companion object {
        val PINK = Color.parseColor("#ff6fae")
        val GREEN = Color.parseColor("#34c759")
        val GOLD = Color.parseColor("#ffc83d")
        val ORANGE = Color.parseColor("#ff9f0a")
        val VIOLET = Color.parseColor("#7b5cf0")
    }
}

/** 来请教的小熊，用一块块椭圆拼的，和 iPad 的 Bear.swift 一样；画布 200×220，脚在画面下面。 */
object Bear {
    private const val FUR = "#c8935f"
    private const val DARK = "#b27d4b"
    private const val CREAM = "#f6dfbd"
    private const val INK = "#3a2a22"
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    private fun blob(g: Canvas, x: Float, y: Float, w: Float, h: Float, color: String) {
        paint.style = Paint.Style.FILL
        paint.color = Color.parseColor(color)
        val box = RectF(x - w / 2, y - h / 2, x + w / 2, y + h / 2)
        g.drawOval(box, paint)
        // 上面亮一点，下面暗一点
        paint.shader = android.graphics.LinearGradient(0f, box.top, 0f, box.bottom, intArrayOf(0x38ffffff, 0, 0x14000000), null, android.graphics.Shader.TileMode.CLAMP)
        g.drawOval(box, paint)
        paint.shader = null
    }

    /** mood：thinking、puzzled、happy、proud。time 一直走，glad 是换表情以后几秒，open 是嘴张多大。 */
    fun draw(g: Canvas, mood: String, scarf: String, time: Float, glad: Float, open: Float) {
        val isGlad = mood == "happy" || mood == "proud"
        g.save()
        if (isGlad) g.translate(0f, -abs(sin(glad * 5)) * 12)
        for (x in floatArrayOf(46f, 154f)) { blob(g, x, 46f, 54f, 54f, FUR); blob(g, x, 47f, 30f, 30f, "#f0b9a0") }
        blob(g, 100f, 200f, 128f, 112f, FUR)
        blob(g, 100f, 208f, 80f, 80f, CREAM)
        g.save()
        g.rotate(sin(time * 1.4f) * 3 + if (mood == "puzzled") 9 * min(1f, glad * 4) else 0f, 100f, 154f)
        blob(g, 100f, 94f, 156f, 132f, FUR)
        blob(g, 48f, 114f, 26f, 17f, "#f2a08c")
        blob(g, 152f, 114f, 26f, 17f, "#f2a08c")
        blob(g, 100f, 118f, 70f, 52f, CREAM)
        blob(g, 100f, 103f, 24f, 17f, INK)
        val up = if (mood == "thinking") -3f else 0f
        for (x in floatArrayOf(66f, 134f)) {
            if (isGlad) curve(g, x, 86f, 22f, 11f, -1f, 6f)
            else {
                val isBlinking = time % 3.4f < 0.13f
                paint.color = Color.parseColor(INK)
                val h = if (isBlinking) 1.5f else 10f
                g.drawOval(RectF(x - 8, 86 + up - h, x + 8, 86 + up + h), paint)
                paint.color = Color.WHITE
                if (!isBlinking) g.drawCircle(x + 3, 81 + up * 2, 3f, paint)
            }
        }
        if (open > 0.08f) {
            paint.color = Color.parseColor("#8c3b34")
            g.drawOval(RectF(90f, 124 - 7 * open, 110f, 128 + 7 * open), paint)
        } else curve(g, 100f, 124f, if (isGlad) 30f else 20f, 9f, if (mood == "puzzled") -0.6f else 1f, 4.5f)
        g.restore()
        blob(g, 100f, 160f, 104f, 26f, scarf)
        blob(g, 128f, 178f, 24f, 40f, scarf)
        // 想不通时一只手托着脸；高兴时两只手举起来
        blob(g, if (isGlad) 26f else 40f, if (isGlad) 128f else 190f, 42f, 38f, DARK)
        when {
            isGlad -> blob(g, 174f, 128f, 42f, 38f, DARK)
            mood == "puzzled" -> blob(g, 138f, 148f, 42f, 38f, DARK)
            else -> blob(g, 160f, 190f, 42f, 38f, DARK)
        }
        g.restore()
    }

    /** 一道弧线：rise 是正的往下弯（笑），负的往上弯。 */
    private fun curve(g: Canvas, x: Float, y: Float, w: Float, h: Float, rise: Float, thick: Float) {
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = thick
        paint.strokeCap = Paint.Cap.ROUND
        paint.color = Color.parseColor(INK)
        val end = y - rise * h / 2
        g.drawPath(Path().apply { moveTo(x - w / 2, end); quadTo(x, end + rise * h * 2, x + w / 2, end) }, paint)
        paint.style = Paint.Style.FILL
    }
}
