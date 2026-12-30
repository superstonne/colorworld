package com.colorworld.app

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.sin

/** 魔法笔的几种样子。名字和 iPad 存的一样。 */
enum class MagicKind(val title: String) {
    rainbow("彩虹笔"), glitter("闪光笔"), heart("爱心笔"), flower("小花笔"), star("星星笔"), bead("珠子笔"), bubble("泡泡笔"), paw("脚印笔")
}

/** 一笔魔法笔：先画底线，再沿着路隔一段盖一个花纹。照着 iPad 的 MagicPen.swift，同一个 seed 花纹一样。 */
class MagicPen(private val kind: MagicKind, private val color: String, private val size: Float, private var seed: UInt) {
    private class Stamp(val x: Float, val y: Float, val angle: Float, val distance: Float, val index: Int)

    private val r = size * 0.5f + 6
    private val spacing = when (kind) {
        MagicKind.rainbow -> Float.POSITIVE_INFINITY
        MagicKind.glitter -> size * 0.03f + 0.8f
        MagicKind.heart, MagicKind.star -> r * 1.95f
        MagicKind.flower -> r * 1.25f
        MagicKind.bead -> r * 1.22f
        MagicKind.bubble -> r * 1.1f
        MagicKind.paw -> r * 1.5f
    }
    /** 花纹晚一点盖，免得被后面的底线压住。 */
    private val lag = when (kind) {
        MagicKind.glitter -> size * 0.62f
        MagicKind.flower -> r * 1.3f
        MagicKind.bead -> r * 0.9f
        else -> 0f
    }
    private val hue = (seed % 360u).toFloat()
    private var distance = 0f
    private var nextAt = 0f
    private var count = 0
    private val pending = ArrayDeque<Stamp>()
    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
    private val solid = Paint(Paint.ANTI_ALIAS_FLAG)

    fun segment(g: Canvas, fromX: Float, fromY: Float, midX: Float, midY: Float, toX: Float, toY: Float, width: Float) {
        fun under(wide: Float, tone: Int) {
            line.strokeWidth = wide
            line.color = tone
            g.drawPath(Path().apply { moveTo(fromX, fromY); quadTo(midX, midY, toX, toY) }, line)
        }
        when (kind) {
            MagicKind.rainbow -> under(size * width, Color.HSVToColor(floatArrayOf((hue + distance * 0.9f) % 360, 0.84f, 0.965f)))
            MagicKind.glitter -> under(size * width, tint(color, 0f))
            MagicKind.flower -> under(max(3f, r * 0.2f), tint(GREEN, 0f))
            MagicKind.bead -> under(max(2f, r * 0.12f), tint("#b9b9c2", 0f))
            else -> Unit
        }
        val steps = max(1, ceil(hypot(toX - fromX, toY - fromY)).toInt())
        var ax = fromX
        var ay = fromY
        for (i in 1..steps) {
            val t = i.toFloat() / steps
            val q = 1 - t
            val bx = q * q * fromX + 2 * q * t * midX + t * t * toX
            val by = q * q * fromY + 2 * q * t * midY + t * t * toY
            val d = hypot(bx - ax, by - ay)
            // 刚落笔还不知道往哪走，先朝上
            val angle = if (distance + d > 0.5f && d > 0.001f) atan2(by - ay, bx - ax) else -PI.toFloat() / 2
            while (nextAt <= distance + d) {
                val k = if (d > 0) (nextAt - distance) / d else 0f
                pending += Stamp(ax + (bx - ax) * k, ay + (by - ay) * k, angle, nextAt, count++)
                nextAt += spacing
            }
            distance += d
            ax = bx
            ay = by
        }
        flush(g, distance - lag)
    }

    /** 抬笔时把还没盖的都盖上。 */
    fun finish(g: Canvas) = flush(g, Float.POSITIVE_INFINITY)

    private fun flush(g: Canvas, until: Float) {
        if (kind == MagicKind.rainbow) return pending.clear()
        while (pending.isNotEmpty() && pending.first().distance <= until) {
            val stamp = pending.removeFirst()
            g.save()
            g.translate(stamp.x, stamp.y)
            draw(g, stamp)
            g.restore()
        }
    }

    private fun draw(g: Canvas, stamp: Stamp) {
        val isEven = stamp.index % 2 == 0
        when (kind) {
            MagicKind.rainbow -> Unit
            MagicKind.glitter -> glitter(g, stamp)
            MagicKind.heart -> {
                turn(g, if (isEven) -0.18f else 0.2f)
                heart(g, if (isEven) r else r * 0.7f, tint(color, if (isEven) 0f else 0.45f))
            }
            MagicKind.star -> {
                turn(g, random(-0.45f, 0.45f))
                star(g, if (isEven) r * 1.08f else r * 0.7f, tint(color, if (isEven) 0f else 0.45f))
            }
            MagicKind.flower -> if (isEven) {
                turn(g, random(0f, 6f))
                val k = r * 0.98f
                val petal = tint(color, if (stamp.index % 4 == 0) 0f else 0.4f)
                for (i in 0 until 5) {
                    val a = i * PI.toFloat() * 0.4f
                    dot(g, cos(a) * k * 0.55f, sin(a) * k * 0.55f, k * 0.43f, petal)
                }
                dot(g, 0f, 0f, k * 0.33f, tint(if (color == "#ffd60a") "#ff9f0a" else "#ffd60a", 0f))
            } else {
                turn(g, stamp.angle + if (stamp.index % 4 == 1) 0.9f else -0.9f)
                dot(g, r * 0.42f, 0f, r * 0.44f, tint(GREEN, 0f), r * 0.2f)
            }
            MagicKind.bead -> {
                val k = r * 0.6f
                val which = stamp.index % 3
                dot(g, 0f, 0f, k, listOf(tint(color, -0.18f), tint(color, 0.25f), tint("#e6d3b8", -0.18f))[which])
                dot(g, -k * 0.05f, -k * 0.07f, k * 0.88f, listOf(tint(color, 0f), tint(color, 0.5f), tint("#fff6ea", 0f))[which])
                dot(g, -k * 0.32f, -k * 0.36f, k * 0.24f, tint(WHITE, 0f, 0.9f), k * 0.17f, -0.7f)
            }
            MagicKind.bubble -> {
                val k = r * random(0.28f, 0.78f)
                val x = random(-0.75f, 0.75f) * r
                val y = random(-0.75f, 0.75f) * r
                dot(g, x, y, k, tint(color, 0.7f, 0.6f))
                line.color = tint(color, 0.1f)
                line.strokeWidth = max(1.4f, k * 0.12f)
                g.drawCircle(x, y, k * 0.94f, line)
                dot(g, x - k * 0.36f, y - k * 0.38f, k * 0.2f, tint(WHITE, 0f), k * 0.14f, -0.7f)
            }
            MagicKind.paw -> {
                turn(g, stamp.angle + PI.toFloat() / 2)
                val k = r * 0.62f
                val fill = tint(color, 0f)
                g.translate((if (isEven) -0.5f else 0.5f) * r, 0f) // 左一脚，右一脚
                dot(g, 0f, k * 0.32f, k * 0.56f, fill, k * 0.46f)
                for ((x, y, q) in TOES) dot(g, x * k, y * k, q * k, fill, q * k * 1.25f)
            }
        }
    }

    /** 亮粉：很多小点，隔一会儿一颗四角的闪光。 */
    private fun glitter(g: Canvas, stamp: Stamp) {
        turn(g, stamp.angle)
        val isBig = stamp.index % (if (size < 20) 13 else 10) == 4
        val across = random(-1f, 1f) * if (isBig) 0.62f else 0.46f
        val along = random(-0.2f, 0.2f) * size
        if (isBig) {
            val k = size * random(0.13f, 0.26f) + 1.5f
            val y = across * size
            solid.color = if (abs(across) > 0.42f) tint(color, 0.25f) else tint(WHITE, 0f) // 伸到线外面的用彩色，白纸上才看得见
            g.drawPath(Path().apply {
                moveTo(along, y - k)
                quadTo(along, y, along + k, y)
                quadTo(along, y, along, y + k)
                quadTo(along, y, along - k, y)
                quadTo(along, y, along, y - k)
            }, solid)
            return
        }
        val tone = random(0f, 1f)
        val fill = when {
            tone < 0.45f -> tint(WHITE, 0f, 0.95f)
            tone < 0.75f -> tint(color, 0.6f)
            tone < 0.9f -> tint(color, -0.22f)
            else -> tint("#ffe37a", 0f)
        }
        dot(g, along, across * size, size * random(0.018f, 0.046f) + 0.5f, fill)
    }

    private fun heart(g: Canvas, k: Float, fill: Int) {
        solid.color = fill
        g.drawPath(Path().apply {
            moveTo(0f, k * 0.85f)
            cubicTo(-k * 1.35f, -k * 0.1f, -k * 0.75f, -k * 1.05f, 0f, -k * 0.38f)
            cubicTo(k * 0.75f, -k * 1.05f, k * 1.35f, -k * 0.1f, 0f, k * 0.85f)
        }, solid)
    }

    private fun star(g: Canvas, k: Float, fill: Int) {
        val path = Path()
        for (i in 0 until 10) {
            val a = -PI.toFloat() / 2 + i * PI.toFloat() / 5
            val q = (if (i % 2 == 0) 0.86f else 0.46f) * k
            if (i == 0) path.moveTo(cos(a) * q, sin(a) * q) else path.lineTo(cos(a) * q, sin(a) * q)
        }
        path.close()
        solid.color = fill
        line.color = fill
        line.strokeWidth = k * 0.24f
        g.drawPath(path, solid)
        g.drawPath(path, line)
    }

    private fun dot(g: Canvas, x: Float, y: Float, rx: Float, fill: Int, ry: Float = rx, turn: Float = 0f) {
        solid.color = fill
        g.save()
        g.translate(x, y)
        if (turn != 0f) turn(g, turn)
        g.drawOval(RectF(-rx, -ry, rx, ry), solid)
        g.restore()
    }

    private fun turn(g: Canvas, angle: Float) = g.rotate(Math.toDegrees(angle.toDouble()).toFloat())

    private fun random(low: Float, high: Float): Float {
        seed = seed * 1_664_525u + 1_013_904_223u
        return low + (high - low) * (seed.toDouble() / 4_294_967_296.0).toFloat()
    }

    /** amount 大于 0 往白里调，小于 0 往黑里调。 */
    private fun tint(hex: String, amount: Float, alpha: Float = 1f): Int {
        val base = Color.parseColor(hex)
        val target = if (amount > 0) 255 else 0
        fun part(old: Int) = (old + (target - old) * abs(amount)).toInt()
        return Color.argb((alpha * 255).toInt(), part(Color.red(base)), part(Color.green(base)), part(Color.blue(base)))
    }

    private companion object {
        const val GREEN = "#34c759"
        const val WHITE = "#ffffff"
        val TOES = listOf(Triple(-0.68f, -0.2f, 0.2f), Triple(-0.27f, -0.62f, 0.23f), Triple(0.27f, -0.62f, 0.23f), Triple(0.68f, -0.2f, 0.2f))
    }
}
