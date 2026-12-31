package com.colorworld.app

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.view.MotionEvent
import android.view.View
import android.view.ViewOutlineProvider
import android.view.animation.DecelerateInterpolator
import kotlin.math.min

/** 涂色纸：填色、笔迹、线稿三层叠在一起，并接收手指和手写笔。 */
@SuppressLint("ViewConstructor")
class PaperView(context: Context, private val engine: PaintEngine, private val corner: Float, private val onFill: () -> Unit) : View(context) {
    private var fill = engine.fillImage()
    /** 正从手指处晕开的新颜色。 */
    private var spread: Bitmap? = null
    private var spreadX = 0f
    private var spreadY = 0f
    private var spreadRadius = 0f
    private var animator: ValueAnimator? = null

    private val all = RectF(0f, 0f, Sheet.WIDTH.toFloat(), Sheet.HEIGHT.toFloat())
    private val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
    private val round = Path()
    /** 点到了的小圈、橡皮的圈，只给看，不进作品。 */
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 2.5f }
    private var ringX = 0f
    private var ringY = 0f
    private var ringRadius = 0f

    init {
        contentDescription = "画纸"
        clipToOutline = true
        outlineProvider = object : ViewOutlineProvider() {
            override fun getOutline(view: View, outline: Outline) = outline.setRoundRect(0, 0, view.width, view.height, corner)
        }
        engine.onFill = ::showFill
        engine.onBrush = { invalidate() }
    }

    override fun onDraw(g: Canvas) {
        g.drawColor(Color.WHITE)
        g.scale(width / all.width(), height / all.height())
        g.drawBitmap(fill, null, all, smooth)
        spread?.let {
            g.save()
            round.rewind()
            round.addCircle(spreadX, spreadY, spreadRadius, Path.Direction.CW)
            g.clipPath(round)
            g.drawBitmap(it, null, all, smooth)
            g.restore()
        }
        g.drawBitmap(engine.brush, null, all, smooth)
        g.drawBitmap(engine.sheet.lines, null, all, smooth)
        if (ringRadius > 0) g.drawCircle(ringX, ringY, ringRadius, ring)
    }

    /** 新颜色从手指处晕开。上一次还没晕完就先落定。 */
    private fun showFill(x: Float?, y: Float?) {
        settle()
        val image = engine.fillImage()
        if (x == null || y == null) {
            fill = image
            return invalidate()
        }
        spread = image
        spreadX = x
        spreadY = y
        animate(1f, all.width() * 1.3f, 450, { spreadRadius = it }, ::settle)
    }

    private fun settle() {
        animator?.cancel()
        animator = null
        ringRadius = 0f
        spread?.let { fill = it }
        spread = null
        invalidate()
    }

    private fun animate(from: Float, to: Float, time: Long, step: (Float) -> Unit, done: () -> Unit) {
        var isStopped = false
        animator = ValueAnimator.ofFloat(from, to).apply {
            duration = time
            interpolator = DecelerateInterpolator()
            addUpdateListener { step(it.animatedValue as Float); this@PaperView.invalidate() }
            addListener(object : android.animation.AnimatorListenerAdapter() {
                override fun onAnimationCancel(animation: android.animation.Animator) { isStopped = true }
                override fun onAnimationEnd(animation: android.animation.Animator) { if (!isStopped) done() }
            })
            start()
        }
    }

    /** 点在外面、或者本来就是这个颜色：也让她看到点到了。 */
    private fun tapped(x: Float, y: Float) {
        settle()
        ringX = x
        ringY = y
        ring.color = Color.argb(120, 123, 92, 240)
        animate(4f, 26f, 260, { ringRadius = it }) { ringRadius = 0f; invalidate() }
    }

    // MARK: 触摸

    private var finger = MotionEvent.INVALID_POINTER_ID
    private var isPen = false

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> down(e, e.actionIndex)
            MotionEvent.ACTION_MOVE -> move(e)
            MotionEvent.ACTION_UP -> { move(e); up() } // 机器卡的时候，走到哪只有抬手这一下说得出来
            MotionEvent.ACTION_CANCEL -> up()
            MotionEvent.ACTION_POINTER_UP -> if (e.getPointerId(e.actionIndex) == finger) up()
        }
        return true
    }

    private fun down(e: MotionEvent, i: Int) {
        val comesPen = e.getToolType(i) == MotionEvent.TOOL_TYPE_STYLUS
        if (finger != MotionEvent.INVALID_POINTER_ID) {
            // 手掌先碰到、手写笔后落下：丢掉手掌那一笔
            if (!comesPen || isPen) return
            engine.cancel()
            finger = MotionEvent.INVALID_POINTER_ID
        }
        val x = e.getX(i) / width * all.width()
        val y = e.getY(i) / height * all.height()
        if (engine.tool == Tool.fill) {
            if (engine.fill(x, y)) onFill() else tapped(x, y)
            return
        }
        settle()
        finger = e.getPointerId(i)
        isPen = comesPen
        requestUnbufferedDispatch(e) // 画线不等下一帧，跟手
        if (engine.tool == Tool.eraser) {
            ring.color = Color.argb(150, 28, 28, 30)
            ringX = x
            ringY = y
            ringRadius = engine.size * 0.75f
        }
        engine.begin(x, y, press(e.getPressure(i)))
    }

    private fun move(e: MotionEvent) {
        val i = e.findPointerIndex(finger)
        if (i < 0) return
        val wide = all.width() / width
        val high = all.height() / height
        for (h in 0 until e.historySize) engine.move(e.getHistoricalX(i, h) * wide, e.getHistoricalY(i, h) * high, press(e.getHistoricalPressure(i, h)))
        engine.move(e.getX(i) * wide, e.getY(i) * high, press(e.getPressure(i)))
        ringX = e.getX(i) * wide
        ringY = e.getY(i) * high
        engine.flush()
    }

    private fun press(p: Float) = if (isPen) 0.5f + min(1f, p * 2) else 1f

    private fun up() {
        if (finger == MotionEvent.INVALID_POINTER_ID) return
        finger = MotionEvent.INVALID_POINTER_ID
        ringRadius = 0f
        engine.end()
    }

    /** 关画板时手指还没抬：这一笔也算数。 */
    fun finish() = up()
}
