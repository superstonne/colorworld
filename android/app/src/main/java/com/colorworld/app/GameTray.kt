package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.drawable.GradientDrawable
import android.util.Log
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * 小玩法下面的那一排：水果、表情、气球、本领、电影的角色、点头摇头，还有拼图。没有字。
 * 摆什么、哪个亮着都由 Swift 那边说（Port/Games.swift 的 Tray），这边画出来，点了告诉它。样子和 iPad 的那几个 Tray 一样。
 */
@SuppressLint("ViewConstructor")
class GameTray(context: Context, first: Core.Life.Tray, edge: Int, private val onPick: (String) -> Unit, private val onDrop: (Int, Double, Double) -> Boolean, private val onMirror: (Float, Float) -> Unit) : FrameLayout(context) {
    private val dp = resources.displayMetrics.density
    private val isSmall = resources.configuration.smallestScreenWidthDp < 600
    var tray = first
        private set
    /** 每张小图，后台画好了交进来。 */
    private val pictures = mutableMapOf<String, Bitmap>()
    private val keys = mutableMapOf<String, Key>()
    private var ear: Key? = null
    private var board: PuzzleView? = null
    private var mirror: MirrorView? = null
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val pen = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND }

    init {
        clipChildren = false
        clipToPadding = false
        if (first.kind == "mirror") {
            mirror = MirrorView(context, first, onMirror) { onPick("close") }.also { addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)) }
            alpha = 0f
            animate().alpha(1f).setDuration(260).start()
        } else if (first.kind == "jigsaw") {
            board = PuzzleView(context, first, onDrop).also { addView(it, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT)) }
        } else {
            val (small, big, gap) = when (first.kind) {
                "faces", "gifts" -> Triple(84, 116, 20)
                "balloons" -> Triple(76, 104, 18)
                "skills" -> Triple(80, 108, 18)
                "movie" -> Triple(80, 112, 14)
                "yesno", "draw" -> Triple(88, 124, 40)
                else -> Triple(88, 124, 20)
            }
            val room = resources.displayMetrics.widthPixels - 2 * edge - 48 * dp
            val step = min((if (isSmall) small + gap * 0.6f else (big + gap).toFloat()) * dp, room / first.cards.size)
            val side = (step * if (isSmall) small / (small + gap * 0.6f) else big / (big + gap).toFloat()).toInt()
            val row = LinearLayout(context).apply {
                clipChildren = false
                clipToPadding = false
                gravity = Gravity.CENTER
                val pad = (12 * dp).toInt()
                setPadding(pad, pad * 2 / 3, pad, pad * 2 / 3)
                background = GradientDrawable().apply { cornerRadius = 100 * dp; setColor(Color.argb(150, 255, 255, 255)) }
            }
            first.cards.forEachIndexed { i, card ->
                val key = Key(context, card.id) { g, s -> face(g, s, card.id) }.act { onPick(card.id) }
                keys[card.id] = key
                row.addView(key, LinearLayout.LayoutParams(side, side).apply { val m = ((step - side) / 2).toInt(); setMargins(m, 0, m, 0) })
                if (first.kind == "yesno" && i == 0) ear = Key.round(context, "听着", R.drawable.ic_mic, GREEN).also {
                    it.visibility = if (first.isHearing) VISIBLE else GONE
                    row.addView(it, LinearLayout.LayoutParams(side * 2 / 3, side * 2 / 3))
                }
            }
            // 说话的头像在左下角；一排太长、会盖住它，就往右靠
            val wide = step * first.cards.size + 24 * dp
            val isLong = (resources.displayMetrics.widthPixels - wide) / 2 < edge + 210 * dp
            addView(row, LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM or if (isLong) Gravity.END else Gravity.CENTER_HORIZONTAL).apply { setMargins(edge, 0, edge, (14 * dp).toInt()) })
            row.translationY = 60 * dp
            row.alpha = 0f
            row.animate().translationY(0f).alpha(1f).setDuration(300).setInterpolator(OvershootInterpolator(1.4f)).start()
            for ((id, key) in keys) key.postDelayed({ IntArray(2).also(key::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 牌:$id ${it[0] + key.width / 2} ${it[1] + key.height / 2} 1 1") } }, 450)
        }
        Log.i(WorldView.TAG, "小玩法摆出 ${first.kind} ${first.cards.joinToString(" ") { it.id }}")
        change(first)
    }

    /** 还是这一排，只是亮着的变了。换了一排就返回 false，要重新摆。 */
    fun change(new: Core.Life.Tray): Boolean {
        if (new.kind != tray.kind || new.cards.map { it.id } != tray.cards.map { it.id } || new.picture != tray.picture) return false
        tray = new
        board?.change(new)
        mirror?.change(new)
        ear?.visibility = if (new.isHearing) VISIBLE else GONE
        for (card in new.cards) keys[card.id]?.run {
            val big = if (card.isHinted) 1.16f else 1f
            animate().scaleX(big).scaleY(big).translationY(if (card.isOn && new.kind == "movie") -14 * dp else 0f).setDuration(240).setInterpolator(OvershootInterpolator(2f)).start()
            invalidate()
        }
        new.cards.filter { it.isHinted }.forEach { Log.i(WorldView.TAG, "跳一下 ${it.id}") }
        return true
    }

    /** 要哪几张画。 */
    val wanted get() = (tray.cards.mapNotNull { it.picture } + listOfNotNull(tray.picture)).distinct()

    fun put(key: String, picture: Bitmap) {
        pictures[key] = picture
        if (key == tray.picture) { board?.picture = picture; mirror?.picture = picture }
        keys.values.forEach(View::invalidate)
    }

    fun leave(then: () -> Unit) = animate().alpha(0f).setDuration(200).withEndAction(then).start()

    private fun face(g: Canvas, s: Float, id: String) {
        val card = tray.cards.firstOrNull { it.id == id } ?: return
        val r = s / 2
        brush.color = Color.WHITE
        brush.setShadowLayer(s * 0.05f, 0f, s * 0.02f, Color.argb(45, 0, 0, 0))
        g.drawCircle(0f, 0f, r * 0.94f, brush)
        brush.clearShadowLayer()
        val picture = card.picture?.let { pictures[it] }
        when {
            tray.kind == "faces" -> feel(g, s * 0.78f, id)
            card.color != null -> balloon(g, s, Color.parseColor(card.color))
            card.symbol != null -> Key.icon(context, g, ICONS[card.symbol] ?: R.drawable.ic_star, s * 0.5f, when (card.symbol) { "music.note" -> BLUE; "hand.thumbsup.fill" -> GREEN; else -> ORANGE })
            picture != null -> {
                val w = s * 0.4f
                val h = w * picture.height / picture.width
                val room = Path().apply { addCircle(0f, 0f, r * 0.9f, Path.Direction.CW) }
                g.save()
                g.clipPath(room)
                g.drawBitmap(picture, null, RectF(-w, -h, w, h), brush)
                g.restore()
            }
        }
        if (card.isOn && tray.kind != "jigsaw") {
            pen.color = GOLD
            pen.strokeWidth = s * 0.055f
            g.drawCircle(0f, 0f, r * 0.94f, pen)
        }
    }

    private fun balloon(g: Canvas, s: Float, color: Int) {
        brush.color = color
        g.drawOval(-s * 0.21f, -s * 0.33f, s * 0.21f, s * 0.15f, brush)
        g.drawPath(Path().apply { moveTo(0f, s * 0.12f); lineTo(-s * 0.05f, s * 0.21f); lineTo(s * 0.05f, s * 0.21f); close() }, brush)
        brush.color = Color.argb(120, 255, 255, 255)
        g.drawOval(-s * 0.13f, -s * 0.27f, -s * 0.04f, -s * 0.12f, brush)
        // 白气球在白底上也要看得见
        pen.color = Color.argb(60, 0, 0, 0)
        pen.strokeWidth = s * 0.014f
        g.drawOval(-s * 0.21f, -s * 0.33f, s * 0.21f, s * 0.15f, pen)
        g.drawPath(Path().apply { moveTo(0f, s * 0.21f); cubicTo(s * 0.05f, s * 0.27f, -s * 0.05f, s * 0.31f, 0f, s * 0.37f) }, pen)
    }

    /** 三张脸：开心、难过、还行。 */
    private fun feel(g: Canvas, s: Float, id: String) {
        val r = s / 2
        brush.color = if (id == "sad") Color.parseColor("#a9d3f5") else Color.parseColor("#ffd84d")
        g.drawCircle(0f, 0f, r, brush)
        brush.color = INK
        for (side in listOf(-1, 1)) g.drawOval(side * s * 0.17f - s * 0.05f, -s * 0.16f, side * s * 0.17f + s * 0.05f, -s * 0.01f, brush)
        pen.color = INK
        pen.strokeWidth = s * 0.045f
        when (id) {
            "happy" -> {
                brush.color = Color.parseColor("#d9483b")
                g.drawArc(-s * 0.21f, -s * 0.09f, s * 0.21f, s * 0.31f, 0f, 180f, true, brush)
            }
            "sad" -> {
                g.drawArc(-s * 0.15f, s * 0.14f, s * 0.15f, s * 0.4f, 205f, 130f, false, pen)
                brush.color = Color.parseColor("#0a84ff")
                g.drawPath(Path().apply { moveTo(s * 0.25f, s * 0.02f); quadTo(s * 0.34f, s * 0.16f, s * 0.25f, s * 0.2f); quadTo(s * 0.16f, s * 0.16f, s * 0.25f, s * 0.02f); close() }, brush)
            }
            else -> g.drawArc(-s * 0.16f, s * 0.02f, s * 0.16f, s * 0.2f, 25f, 130f, false, pen)
        }
    }

    private companion object {
        val ORANGE = Color.parseColor("#ff9f0a")
        val BLUE = Color.parseColor("#0a84ff")
        val GREEN = Color.parseColor("#34c759")
        val GOLD = Color.parseColor("#ffc83d")
        val INK = Color.parseColor("#3a2a1a")
        val ICONS = mapOf(
            "music.note" to R.drawable.ic_note, "hand.thumbsup.fill" to R.drawable.ic_thumb, "hand.raised.fill" to R.drawable.ic_palm,
            "figure.pool.swim" to R.drawable.ic_swim, "bird.fill" to R.drawable.ic_bird, "figure.run" to R.drawable.ic_run, "figure.walk" to R.drawable.ic_walk, "hare.fill" to R.drawable.ic_hare,
            "fork.knife" to R.drawable.ic_fork, "car.fill" to R.drawable.ic_car,
        )
    }
}

/** 拼图：中间一块板子，四块散在两边，拖到自己那格就吸进去。 */
@SuppressLint("ViewConstructor")
class PuzzleView(context: Context, private var tray: Core.Life.Tray, private val onDrop: (Int, Double, Double) -> Boolean) : View(context) {
    var picture: Bitmap? = null
        set(new) { field = new; invalidate() }
    private val dp = resources.displayMetrics.density
    private val spots = tray.starts.map(FloatArray::copyOf).toMutableList()
    private var held = -1
    private var gapX = 0f
    private var gapY = 0f
    private var isTold = false
    private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val side get() = min(min(max(width * 0.34f, 260 * dp), 400 * dp), height * 0.74f)
    private val left get() = (width - side) / 2
    private val top get() = (height - side) / 2
    private fun isPlaced(k: Int) = tray.cards[k].isOn

    fun change(new: Core.Life.Tray) { tray = new; invalidate() }

    override fun onDraw(g: Canvas) {
        val s = side
        if (!isTold && width > 0) {
            isTold = true
            for (k in spots.indices) Log.i(WorldView.TAG, "按钮 拼图:$k ${(left + spots[k][0] * s).toInt()} ${(top + spots[k][1] * s).toInt()} ${(left + tray.homes[k][0] * s).toInt()} ${(top + tray.homes[k][1] * s).toInt()}")
        }
        val all = RectF(left, top, left + s, top + s)
        brush.alpha = 255
        brush.color = Color.WHITE
        brush.setShadowLayer(16 * dp, 0f, 4 * dp, Color.argb(70, 0, 0, 0))
        g.drawRoundRect(all, s * 0.05f, s * 0.05f, brush)
        brush.clearShadowLayer()
        picture?.let { brush.alpha = 41; draw(g, it, all) }
        brush.alpha = 255
        for (k in spots.indices.sortedBy { (if (isPlaced(it)) 0 else 1) + if (it == held) 2 else 0 }) {
            val home = tray.homes[k]
            val at = if (isPlaced(k)) home else spots[k]
            val big = if (k == held) 1.06f else if (tray.cards[k].isHinted) 1.12f else 1f
            g.save()
            g.translate(left + at[0] * s, top + at[1] * s)
            g.scale(big, big)
            val q = s / 4
            val tile = RectF(-q, -q, q, q)
            brush.color = Color.WHITE
            if (!isPlaced(k)) brush.setShadowLayer(10 * dp, 0f, 3 * dp, Color.argb(80, 0, 0, 0))
            g.drawRoundRect(tile, s * 0.03f, s * 0.03f, brush)
            brush.clearShadowLayer()
            g.clipPath(Path().apply { addRoundRect(tile, s * 0.03f, s * 0.03f, Path.Direction.CW) })
            picture?.let { draw(g, it, RectF(-home[0] * s, -home[1] * s, (1 - home[0]) * s, (1 - home[1]) * s)) }
            g.restore()
        }
        if (tray.cards.any { it.isHinted }) postInvalidateOnAnimation()
    }

    /** 整张画放进一个正方形里，四边留一点白。 */
    private fun draw(g: Canvas, image: Bitmap, room: RectF) {
        val w = room.width() * 0.46f
        val h = w * image.height / image.width
        g.drawBitmap(image, null, RectF(room.centerX() - w, room.centerY() - h, room.centerX() + w, room.centerY() + h), brush)
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val s = side
        val x = (e.x - left) / s
        val y = (e.y - top) / s
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                held = spots.indices.filter { !isPlaced(it) }.minByOrNull { hypot(spots[it][0] - x, spots[it][1] - y) }?.takeIf { hypot(spots[it][0] - x, spots[it][1] - y) < 0.36f } ?: -1
                if (held < 0) return true // 板子外面点了什么也不做，别点到后面的世界
                gapX = spots[held][0] - x
                gapY = spots[held][1] - y
            }
            MotionEvent.ACTION_MOVE -> if (held >= 0) { spots[held][0] = x + gapX; spots[held][1] = y + gapY }
            MotionEvent.ACTION_UP -> if (held >= 0) {
                val k = held
                held = -1
                if (!onDrop(k, spots[k][0].toDouble(), spots[k][1].toDouble())) back(k)
                performClick()
            }
            MotionEvent.ACTION_CANCEL -> { if (held >= 0) back(held); held = -1 }
        }
        invalidate()
        return true
    }

    /** 没放对：滑回原来的地方。 */
    private fun back(k: Int) {
        val from = spots[k].copyOf()
        android.animation.ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 260
            addUpdateListener { t -> if (k != held) { for (a in 0..1) spots[k][a] = from[a] + (tray.starts[k][a] - from[a]) * (t.animatedValue as Float); invalidate() } }
        }.start()
    }

    override fun performClick(): Boolean = super.performClick()
}
