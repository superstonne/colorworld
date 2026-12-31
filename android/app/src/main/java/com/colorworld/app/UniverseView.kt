package com.colorworld.app

import android.animation.ObjectAnimator
import android.animation.PropertyValuesHolder
import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.animation.AccelerateDecelerateInterpolator
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.min

/**
 * 我的宇宙：星空下一圈小岛，最近去过的在正中间最大。摆法、图片和 iPad 是同一份（universe.json）。
 * 没开的岛是灰的，挂一把小锁；fresh 是刚穿过门打开的那座，当着她的面开锁。
 */
@SuppressLint("ViewConstructor")
class UniverseView(context: Context, private val current: String, private val opened: Set<String>, private val fresh: String?, private val onLocked: () -> Unit, private val onFresh: (Core.Planet) -> Unit, private val onMine: () -> Unit, private val onPick: (Core.Planet) -> Unit) : ViewGroup(context) {
    private class Spot(val world: Core.Planet, val art: String, val x: Float, val y: Float)

    private val isPhone = resources.configuration.smallestScreenWidthDp < 600
    private var u = 1f
    private val sky = picture("universe-bg.jpg")
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val bold = Typeface.create("sans-serif-black", Typeface.NORMAL)
    private val medium = Typeface.create("sans-serif-medium", Typeface.BOLD)
    private val spots: List<Spot>
    private val islands: List<Key>
    private var isLeaving = false
    /** 我的小岛：一直开着，不用涂满哪个世界。 */
    private val mine: Key
    private val mineAt: Pair<Float, Float>
    /** 没开的岛：去掉颜色，暗一点。 */
    private val grey = ColorMatrixColorFilter(ColorMatrix().apply { setSaturation(0.15f); postConcat(ColorMatrix().apply { setScale(0.72f, 0.72f, 0.85f, 1f) }) })

    init {
        setWillNotDraw(false)
        isClickable = true
        clipChildren = false
        val whole = JSONObject(context.assets.open("content/universe.json").use { it.reader().readText() })
        val map = whole.getJSONArray("planets")
        val all = map.items { p ->
            Core.all.firstOrNull { it.level == p.getInt("level") }?.let { Spot(it, p.getString("art"), p.getJSONArray("at").getDouble(0).toFloat(), p.getJSONArray("at").getDouble(1).toFloat()) }
        }.filterNotNull()
        // 最近去过的换到正中间，原来正中间的换到它那里
        val middle = all.first()
        val now = all.firstOrNull { it.world.id == current } ?: middle
        spots = all.map { Spot(it.world, it.art, if (it === now) middle.x else if (it === middle) now.x else it.x, if (it === now) middle.y else if (it === middle) now.y else it.y) }
            .sortedBy { it.world.id == now.world.id } // 大的最后画，在上面
        islands = spots.map { spot ->
            val isBig = spot.world.id == now.world.id
            val image = picture(spot.art + if (isBig) "-big.png" else ".png")
            Key(context, spot.world.en) { g, _ -> island(g, width / 1.4f, image, spot.world, isBig) }.act { if (isOpen(spot.world)) leave(spot.world) else { shake(spot.world, 5); onLocked() } }.apply { reach = 1 / 1.4f }
        }
        islands.forEach(::addView)
        whole.getJSONObject("mine").let { one ->
            mineAt = one.getJSONArray("at").let { it.getDouble(0).toFloat() to it.getDouble(1).toFloat() }
            val image = picture(one.getString("art") + ".png")
            mine = Key(context, one.getString("name")) { g, _ -> own(g, width / 1.4f, image, one.getString("name")) }.act(::leaveMine).apply { reach = 1 / 1.4f }
        }
        addView(mine)
    }

    private var isWaiting = fresh != null
    private fun isOpen(world: Core.Planet) = world.id in opened && !(isWaiting && world.id == fresh)

    /** 晃几下。 */
    private fun shake(world: Core.Planet, times: Int) {
        val one = islands[spots.indexOfFirst { it.world.id == world.id }]
        ObjectAnimator.ofFloat(one, View.ROTATION, 0f, 7f, 0f, -7f, 0f).apply { duration = 180; repeatCount = times; start() }
    }

    /** 刚打开的那座：晃一晃，锁没了，颜色回来，弹一下。 */
    private fun unlock() {
        val i = spots.indexOfFirst { it.world.id == fresh }
        if (!isWaiting || i < 0) return
        postDelayed({ shake(spots[i].world, 4) }, 1300)
        postDelayed({
            if (!isAttachedToWindow || isLeaving) return@postDelayed
            isWaiting = false
            islands[i].invalidate()
            invalidate()
            islands[i].animate().scaleX(1.35f).scaleY(1.35f).setDuration(300).withEndAction { islands[i].animate().scaleX(1f).scaleY(1f).setDuration(500).start() }.start()
            onFresh(spots[i].world)
        }, 2200)
    }

    private fun picture(name: String): Bitmap = context.assets.open("content/ui/$name").use { BitmapFactory.decodeStream(it) }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), MeasureSpec.getSize(h))

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val whole = min(width / 1194f, height / 834f)
        u = whole * if (isPhone) 1.1f else 1f
        val hole = rootWindowInsets?.displayCutout?.let { max(it.safeInsetLeft, it.safeInsetRight) } ?: 0
        spots.forEachIndexed { i, spot ->
            val wide = (if (i == spots.lastIndex) 330 else 190) * u
            val edge = if (isPhone) hole + 16 * whole + wide / 2 else 0f
            val x = (width * spot.x).coerceIn(edge, width - edge)
            islands[i].put(x, height * spot.y, wide * 1.4f, wide * 1.4f)
            if (changed) Log.i(WorldView.TAG, "按钮 岛:${spot.world.id} ${x.toInt()} ${(height * spot.y).toInt()} ${wide.toInt()} ${wide.toInt()}")
        }
        val wide = 176 * u
        val edge = if (isPhone) hole + 16 * whole + wide / 2 else wide / 2
        val x = (width * mineAt.first).coerceIn(edge, width - edge)
        mine.put(x, height * mineAt.second, wide * 1.4f, wide * 1.4f)
        if (changed) Log.i(WorldView.TAG, "按钮 我的小岛 ${x.toInt()} ${(height * mineAt.second).toInt()} 1 1")
    }

    /** 去我的小岛：它留下变大，别的淡掉。 */
    private fun leaveMine() {
        if (isLeaving) return
        isLeaving = true
        for (one in islands) { (one.tag as? ObjectAnimator)?.cancel(); one.animate().alpha(0f).setDuration(350).start() }
        val big = height * 0.8f / mine.height
        mine.animate().setInterpolator(AccelerateDecelerateInterpolator()).scaleX(big).scaleY(big).x(width / 2f - mine.width / 2f).y(height / 2f - mine.height / 2f).setDuration(1100).start()
        invalidate()
        onMine()
    }

    private fun own(g: Canvas, wide: Float, image: Bitmap, name: String) {
        val high = wide * image.height / image.width
        g.drawBitmap(image, null, RectF(-wide / 2, -high / 2 - wide * 0.05f, wide / 2, high / 2 - wide * 0.05f), paint)
        if (isLeaving) return
        paint.typeface = medium
        paint.textAlign = Paint.Align.CENTER
        paint.textSize = 16 * u
        val half = paint.measureText(name) / 2 + 16 * u
        val plate = RectF(-half, wide * 0.3f, half, wide * 0.3f + 32 * u)
        paint.color = Color.parseColor("#e0793a")
        g.drawRoundRect(plate, 16 * u, 16 * u, paint)
        paint.color = Color.WHITE
        g.drawText(name, 0f, plate.centerY() + 5.5f * u, paint)
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        unlock()
        // 一座座轻轻地浮着，快慢不一样
        islands.forEachIndexed { i, one ->
            ObjectAnimator.ofPropertyValuesHolder(one, PropertyValuesHolder.ofFloat(View.TRANSLATION_Y, 0f, -10f * resources.displayMetrics.density)).apply {
                duration = 1100L + spots[i].world.level * 120
                repeatCount = ValueAnimator.INFINITE
                repeatMode = ValueAnimator.REVERSE
                interpolator = AccelerateDecelerateInterpolator()
                one.tag = this
                start()
            }
        }
    }

    override fun onDetachedFromWindow() {
        islands.forEach { (it.tag as? ObjectAnimator)?.cancel() }
        super.onDetachedFromWindow()
    }

    /** 从别的页要去这个世界，和点了那座岛一样。 */
    fun go(world: Core.Planet) = leave(world)

    /** 点中的岛留下、慢慢变大，别的淡掉；世界装好了由外面把这一页拿走。 */
    private fun leave(world: Core.Planet) {
        if (isLeaving) return
        isLeaving = true
        spots.forEachIndexed { i, spot ->
            val move = islands[i].animate().setInterpolator(AccelerateDecelerateInterpolator())
            if (spot.world.id == world.id) {
                val big = height * 0.8f / islands[i].height
                move.scaleX(big).scaleY(big).x(width / 2f - islands[i].width / 2f).setDuration(1400).start()
                (islands[i].tag as? ObjectAnimator)?.cancel()
                islands[i].animate().translationY(height * (0.5f - spot.y))
            } else move.alpha(0f).setDuration(350).start()
        }
        onPick(world)
    }

    // MARK: 画

    override fun onDraw(g: Canvas) {
        val k = max(width / sky.width.toFloat(), height / sky.height.toFloat())
        val w = sky.width * k / 2
        val h = sky.height * k / 2
        g.drawBitmap(sky, null, RectF(width / 2f - w, height / 2f - h, width / 2f + w, height / 2f + h), paint)
        if (isLeaving) return
        // 把小岛串起来的发光轨道
        val middle = spots.last()
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 5 * u
        paint.shader = LinearGradient(width * 0.17f, 0f, width * 0.77f, 0f, intArrayOf(Color.parseColor("#e6fff3b0"), Color.parseColor("#b3ffd6f5"), Color.parseColor("#e6fff3b0")), null, Shader.TileMode.CLAMP)
        val x = width * middle.x
        val y = height * (middle.y - 0.01f)
        g.drawOval(RectF(x - width * 0.3f, y - height * 0.32f, x + width * 0.3f, y + height * 0.32f), paint)
        paint.shader = null
        paint.style = Paint.Style.FILL
        logo(g)
        card(g)
    }

    private fun logo(g: Canvas) {
        val edge = max(24 * u, (rootWindowInsets?.displayCutout?.safeInsetLeft ?: 0) + 16 * u)
        g.save()
        g.translate(edge + 26 * u, 52 * u)
        Key.icon(context, g, R.drawable.ic_magic, 60 * u, Color.parseColor("#ffc83d"))
        g.restore()
        paint.typeface = bold
        paint.textSize = 42 * u
        paint.textAlign = Paint.Align.LEFT
        val at = edge + 64 * u
        val wide = paint.measureText("Color")
        paint.setShadowLayer(5 * u, 0f, 2 * u, Color.parseColor("#8c141a5c"))
        paint.shader = LinearGradient(at, 0f, at + wide, 0f, listOf("#ff8fa3", "#ffb347", "#ffe066", "#7be07b", "#6fd0ff").map(Color::parseColor).toIntArray(), null, Shader.TileMode.CLAMP)
        g.drawText("Color", at, 66 * u, paint)
        paint.shader = null
        paint.color = Color.WHITE
        g.drawText("World", at + wide, 66 * u, paint)
        paint.typeface = medium
        paint.textSize = 15 * u
        g.drawText("Create · Learn · Explore", at, 88 * u, paint)
        paint.clearShadowLayer()
    }

    /** 左下角：打开了几个世界。 */
    private fun card(g: Canvas) {
        val edge = max(24 * u, (rootWindowInsets?.displayCutout?.safeInsetLeft ?: 0) + 16 * u)
        val box = RectF(edge, height - 90 * u, edge + 206 * u, height - 20 * u)
        paint.color = Color.argb(190, 255, 255, 255)
        g.drawRoundRect(box, 26 * u, 26 * u, paint)
        g.save()
        g.translate(box.left + 38 * u, box.centerY())
        Key.icon(context, g, R.drawable.ic_star, 34 * u, Color.parseColor("#ffc83d"))
        g.restore()
        val count = spots.count { isOpen(it.world) }
        val left = box.left + 66 * u
        paint.typeface = bold
        paint.textSize = 24 * u
        paint.textAlign = Paint.Align.LEFT
        paint.color = Color.parseColor("#3b2f6b")
        g.drawText("$count / ${spots.size}", left, box.top + 33 * u, paint)
        val bar = RectF(left, box.top + 44 * u, left + 110 * u, box.top + 54 * u)
        paint.color = Color.argb(150, 255, 255, 255)
        g.drawRoundRect(bar, 5 * u, 5 * u, paint)
        paint.color = Color.parseColor("#ffb020")
        g.drawRoundRect(RectF(bar.left, bar.top, bar.left + bar.width() * count / spots.size, bar.bottom), 5 * u, 5 * u, paint)
    }

    private fun island(g: Canvas, wide: Float, image: Bitmap, world: Core.Planet, isBig: Boolean) {
        val open = isOpen(world)
        paint.shader = RadialGradient(0f, 0f, wide * 0.68f, intArrayOf(Color.parseColor("#e6fff3b0"), Color.parseColor("#60ffe08a"), Color.parseColor("#00ffe08a")), floatArrayOf(0.18f, 0.55f, 1f), Shader.TileMode.CLAMP)
        if (open) g.drawCircle(0f, -wide * 0.05f, wide * 0.68f, paint)
        paint.shader = null
        val high = wide * image.height / image.width
        if (!open) paint.colorFilter = grey
        g.drawBitmap(image, null, RectF(-wide / 2, -high / 2 - wide * 0.05f, wide / 2, high / 2 - wide * 0.05f), paint)
        paint.colorFilter = null
        if (isLeaving) return
        // 名字牌：英文名和第几级，最近去过的是金色
        paint.typeface = medium
        paint.textAlign = Paint.Align.CENTER
        val size = (if (isBig) 26 else 16) * u
        paint.textSize = size
        val half = paint.measureText(world.en) / 2 + (if (isBig) 30 else 16) * u
        // 没开的上面有一把锁，字往下让一点
        val room = if (open) 0f else 10 * u
        val top = wide * 0.29f + room
        val tall = size * 2.5f + room
        val plate = RectF(-half, top - room, half, top - room + tall)
        paint.color = if (isBig) Color.parseColor("#fff1c9") else Color.parseColor("#c75b4bb0")
        g.drawRoundRect(plate, tall / 2, tall / 2, paint)
        paint.style = Paint.Style.STROKE
        paint.strokeWidth = 1.5f * u
        paint.color = Color.argb(if (isBig) 230 else 115, 255, 255, 255)
        g.drawRoundRect(plate, tall / 2, tall / 2, paint)
        paint.style = Paint.Style.FILL
        paint.color = if (isBig) Color.parseColor("#5a3a12") else Color.WHITE
        g.drawText(world.en, 0f, top + size * 1.2f, paint)
        paint.textSize = size * 0.7f
        g.drawText("Lv.${world.level}", 0f, top + size * 2.05f, paint)
        if (open) return
        paint.color = Color.parseColor("#3b2f7a")
        g.drawCircle(0f, top - 15 * u, 17 * u, paint)
        g.save()
        g.translate(0f, top - 15 * u)
        Key.icon(context, g, R.drawable.ic_lock, 20 * u, Color.WHITE)
        g.restore()
    }
}
