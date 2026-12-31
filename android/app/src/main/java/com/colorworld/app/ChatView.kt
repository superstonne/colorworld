package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.os.SystemClock
import android.util.Log
import android.view.MotionEvent
import android.view.View
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * 聊天时盖在世界上面的东西，照着 iPad 的 BuddyViews.swift：大圆钮（轮到她说时变绿、一呼一吸，跟着声音变大；也可以按住说）、「没听懂」。没有字。
 * 没点中按钮的手指还给世界。
 */
@SuppressLint("ViewConstructor")
class ChatView(context: Context, private val tell: (String) -> Unit) : View(context) {
    var look: Chat.Look? = null
        set(new) {
            if (new?.stage != field?.stage || new?.isOpen != field?.isOpen) invalidate()
            field = new
        }
    private val dp = resources.displayMetrics.density
    private val u get() = min(width / 1194f, height / 834f)
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG)
    private var loud = 0f
    private var isDown = false
    private var isTold = false

    private val big get() = max(132 * u, 104 * dp)
    private val small get() = max(84 * u, 64 * dp)
    private val middle get() = height - max(24 * u, 12 * dp) - big / 2
    private val asks get() = width / 2f - big / 2 - max(34 * u, 24 * dp) - small / 2
    private val canAsk get() = look?.stage == "ready" || look?.stage == "speaking"

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (hypot(e.x - width / 2f, e.y - middle) < big * 0.56f) { isDown = true; tell("press"); return true }
                if (canAsk && hypot(e.x - asks, e.y - middle) < small * 0.6f) { performClick(); tell("puzzled"); return true }
                return false
            }
            // 手势被系统打断也算松手
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> if (isDown) { isDown = false; tell("release") }
        }
        return true
    }

    override fun onDraw(g: Canvas) {
        postInvalidateOnAnimation()
        val now = look ?: return
        val isHearing = now.stage == "hearing"
        val isTurn = isHearing || now.stage == "ready" && now.isOpen
        val tint = if (isTurn) GREEN else if (now.stage == "asleep") NIGHT else PINK
        loud += (now.loudness - loud) * 0.35f
        val x = width / 2f
        val y = middle
        val r = big / 2 * if (isHearing) 1.1f else 1f
        if (now.isOpen) circle(g, x, y, r * (1.18f + 0.14f * sin(SystemClock.uptimeMillis() / 255f)), tint, 90)
        circle(g, x, y, r * (1.08f + loud * 0.6f), tint, if (isHearing) 128 else 77)
        disc(g, x, y, r, tint)
        when (now.stage) {
            "thinking" -> for (i in -1..1) circle(g, x + i * r * 0.36f, y - r * 0.1f * max(0f, sin(SystemClock.uptimeMillis() / 160f - i)), r * 0.12f, Color.WHITE, 255)
            else -> icon(g, when (now.stage) { "hearing" -> R.drawable.ic_ear; "speaking" -> R.drawable.ic_speaker; "asleep" -> R.drawable.ic_moon; else -> if (now.isOpen) R.drawable.ic_ear else R.drawable.ic_mic }, x, y, r * 1.0f, Color.WHITE)
        }
        val layer = if (canAsk) null else g.saveLayerAlpha(asks - small, y - small, asks + small, y + small, 90)
        disc(g, asks, y, small / 2, Color.WHITE)
        icon(g, R.drawable.ic_ask, asks, y, small * 0.6f, VIOLET)
        layer?.let(g::restoreToCount)
        if (!isTold) {
            isTold = true
            Log.i(WorldView.TAG, "按钮 按住说话 ${x.toInt()} ${y.toInt()} 1 1")
            Log.i(WorldView.TAG, "按钮 没听懂 ${asks.toInt()} ${y.toInt()} 1 1")
        }
    }

    private fun disc(g: Canvas, x: Float, y: Float, r: Float, color: Int) {
        brush.setShadowLayer(10 * u, 0f, 4 * u, Color.argb(46, 0, 0, 0))
        circle(g, x, y, r, Color.WHITE, 255)
        brush.clearShadowLayer()
        circle(g, x, y, r - max(3 * u, 2 * dp), color, 255)
    }

    private fun circle(g: Canvas, x: Float, y: Float, r: Float, color: Int, alpha: Int) {
        brush.color = color
        brush.alpha = alpha
        g.drawCircle(x, y, r, brush)
    }

    private fun icon(g: Canvas, id: Int, x: Float, y: Float, size: Float, color: Int) {
        g.save()
        g.translate(x, y)
        Key.icon(context, g, id, size, color)
        g.restore()
    }

    private companion object {
        val GREEN = Color.parseColor("#34c759")
        val PINK = Color.parseColor("#ff6f91")
        val NIGHT = Color.parseColor("#7d86c9")
        val VIOLET = Color.parseColor("#7b5cf0")
    }
}
