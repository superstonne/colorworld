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
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.min

/** 一面大镜子：里面是她画的那张，点哪里哪里动。点镜子外面就不照了。没有字。样子和 iPad 的 MirrorView 一样。 */
@SuppressLint("ViewConstructor")
class MirrorView(context: Context, private var tray: Core.Life.Tray, private val onTouch: (Float, Float) -> Unit, private val onLeave: () -> Unit) : View(context) {
    var picture: Bitmap? = null
        set(new) { field = new; invalidate() }
    private val dp = resources.displayMetrics.density * if (resources.configuration.smallestScreenWidthDp < 600) 0.6f else 1f
    private var began = 0L
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val paper = RectF()

    init { contentDescription = "镜子" }

    fun change(new: Core.Life.Tray) {
        if (new.turn != tray.turn) began = SystemClock.uptimeMillis()
        tray = new
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldW: Int, oldH: Int) {
        val high = min(h * 0.72f, w * 0.5f)
        val wide = high * Sheet.WIDTH / Sheet.HEIGHT
        paper.set(w / 2f - wide / 2, h * 0.47f - high / 2, w / 2f + wide / 2, h * 0.47f + high / 2)
        Log.i(WorldView.TAG, "按钮 镜子 ${paper.centerX().toInt()} ${paper.centerY().toInt()} ${paper.width().toInt()} ${paper.height().toInt()}")
    }

    override fun onDraw(g: Canvas) {
        g.drawColor(Color.argb(72, 0, 0, 0))
        val r = paper.height() * 0.3f
        val glass = RectF(paper).apply { inset(-30 * dp, -22 * dp) }
        brush.color = Color.WHITE
        brush.setShadowLayer(24 * dp, 0f, 10 * dp, Color.argb(64, 0, 0, 0))
        g.drawRoundRect(glass, r, r, brush)
        brush.clearShadowLayer()
        val page = picture ?: return
        g.save()
        g.clipPath(Path().apply { addRoundRect(glass, r, r, Path.Direction.CW) })
        g.drawBitmap(page, null, paper, brush)
        val k = paper.width() / Sheet.WIDTH
        val t = (SystemClock.uptimeMillis() - began) / 1000f
        if (t < 1.4f) {
            // 那一处放大弹一下，再回到原样
            val big = 1 + 0.35f * exp(-4.4f * t) * cos(11.8f * t)
            for ((x, y, reach) in tray.wiggles) {
                val cx = paper.left + x * k
                val cy = paper.top + y * k
                g.save()
                g.scale(big, big, cx, cy)
                g.clipPath(Path().apply { addCircle(cx, cy, reach * 1.1f * k, Path.Direction.CW) })
                g.drawBitmap(page, null, paper, brush)
                g.restore()
            }
            postInvalidateOnAnimation()
        }
        g.restore()
        g.save()
        val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 18 * dp; color = Color.parseColor("#ffc83d") }
        g.drawRoundRect(RectF(glass).apply { inset(9 * dp, 9 * dp) }, r - 9 * dp, r - 9 * dp, rim)
        g.restore()
        for ((x, y, reach) in tray.stars) {
            g.save()
            g.translate(paper.left + x * k, paper.top + (y - reach) * k)
            Key.icon(context, g, R.drawable.ic_star, 46 * dp, Color.WHITE)
            Key.icon(context, g, R.drawable.ic_star, 36 * dp, Color.parseColor("#ffc83d"))
            g.restore()
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (e.actionMasked != MotionEvent.ACTION_DOWN) return true
        val k = Sheet.WIDTH / paper.width()
        when {
            paper.contains(e.x, e.y) -> onTouch((e.x - paper.left) * k, (e.y - paper.top) * k)
            !RectF(paper).apply { inset(-30 * dp, -22 * dp) }.contains(e.x, e.y) -> onLeave()
        }
        return true
    }
}
