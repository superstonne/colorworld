package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.MotionEvent
import android.view.View
import android.view.animation.OvershootInterpolator
import kotlin.math.hypot
import kotlin.math.min

/** 一个按钮。按下去缩一点，抬起来弹回。画的时候原点在正中间，给的数是短边多长。名字只给读屏用。 */
@SuppressLint("ViewConstructor")
class Key(context: Context, name: String, private val draw: Key.(Canvas, Float) -> Unit) : View(context) {
    init { contentDescription = name }

    fun act(body: () -> Unit) = apply { setOnClickListener { body() } }

    /** 图画得比能点的大（小岛外面的光）时，只有正中间这么大的圆算点到，外面留给挨着的那个。1 是一直到边。 */
    var reach = 0f

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (reach > 0 && e.actionMasked == MotionEvent.ACTION_DOWN && hypot(e.x - width / 2f, e.y - height / 2f) > min(width, height) / 2f * reach) return false
        return super.onTouchEvent(e)
    }

    override fun onDraw(g: Canvas) {
        g.translate(width / 2f, height / 2f)
        draw(g, min(width, height).toFloat())
    }

    override fun setPressed(pressed: Boolean) {
        if (pressed != isPressed) animate().scaleX(if (pressed) 0.88f else 1f).scaleY(if (pressed) 0.88f else 1f)
            .setDuration(if (pressed) 90 else 260).setInterpolator(if (pressed) null else OvershootInterpolator(3f)).start()
        super.setPressed(pressed)
    }

    /** 大小和中心都写死，不管父亲怎么量。 */
    fun put(x: Float, y: Float, w: Float, h: Float) = place(this, x, y, w, h)

    companion object {
        private val white = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.WHITE }

        /** 白色圆底，中间一个图标。 */
        fun round(context: Context, name: String, icon: Int, tint: Int) = Key(context, name) { g, s ->
            white.setShadowLayer(s * 0.08f, 0f, s * 0.03f, Color.argb(50, 0, 0, 0))
            g.drawCircle(0f, 0f, s * 0.44f, white)
            white.clearShadowLayer()
            icon(context, g, icon, s * 0.46f, tint)
        }

        fun icon(context: Context, g: Canvas, id: Int, size: Float, color: Int) {
            val half = (size / 2).toInt()
            context.getDrawable(id)?.mutate()?.run { setTint(color); setBounds(-half, -half, half, half); draw(g) }
        }

        fun place(view: View, x: Float, y: Float, w: Float, h: Float) {
            view.measure(MeasureSpec.makeMeasureSpec(w.toInt(), MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h.toInt(), MeasureSpec.EXACTLY))
            view.layout((x - w / 2).toInt(), (y - h / 2).toInt(), (x - w / 2).toInt() + w.toInt(), (y - h / 2).toInt() + h.toInt())
        }
    }
}
