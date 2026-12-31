package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Typeface
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.animation.OvershootInterpolator
import android.widget.ScrollView
import kotlin.math.max
import kotlin.math.min

/**
 * 我的创作：她涂过、活过来的东西，按世界分组。点一件世界上的，去它那里看它；点一件许愿画的、惊喜，念它的名字。
 * 画很多，露出来的才去做图，翻远了就放掉。
 */
@SuppressLint("ViewConstructor")
class GalleryView(context: Context, private val shelves: List<Shelf>, private val edge: Int, private val onClose: () -> Unit, private val picture: (Work, (Bitmap) -> Unit) -> Unit, private val onPick: (Work) -> Unit) : ViewGroup(context) {
    /** kind 是 art（世界上的一样东西）、food、surprise、keepsake 或者 gift；后面几样见 Port/Parent.swift 的 Work。 */
    class Work(val world: String, val kind: String, val id: String, val name: String, val word: String? = null, val form: String? = null, val who: String? = null)
    class Shelf(val title: String, val works: List<Work>)

    private val isPhone = resources.configuration.smallestScreenWidthDp < 600
    private val columns = if (isPhone) 4 else 6
    private var u = 1f
    private val sky = context.assets.open("content/ui/universe-bg.jpg").use { BitmapFactory.decodeStream(it, null, BitmapFactory.Options().apply { inSampleSize = 4 })!! }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
    private val bold = Typeface.create("sans-serif-black", Typeface.NORMAL)
    private val medium = Typeface.create("sans-serif-medium", Typeface.BOLD)
    private val back = Key.round(context, "关上我的创作", R.drawable.ic_back, Color.parseColor("#7b5cf0")).act(onClose)
    private val shelf = Shelves()
    private val scroll = object : ScrollView(context) {
        override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) { super.onScrollChanged(l, t, oldl, oldt); shelf.look(t, height) }
        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) { super.onLayout(changed, l, t, r, b); shelf.look(scrollY, height) }
    }.apply { isVerticalScrollBarEnabled = false; overScrollMode = View.OVER_SCROLL_NEVER; clipToPadding = false; addView(shelf) }

    init {
        setWillNotDraw(false)
        isClickable = true
        addView(scroll)
        addView(back)
    }

    override fun onMeasure(w: Int, h: Int) = setMeasuredDimension(MeasureSpec.getSize(w), MeasureSpec.getSize(h))

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        u = min(width / 1194f, height / 834f) * if (isPhone) 1.35f else 1f
        val top = 92 * u
        back.put(edge + 34 * u, 48 * u, 68 * u, 68 * u)
        Key.place(scroll, width / 2f, (top + height) / 2, width.toFloat(), height - top)
        if (changed) {
            Log.i(WorldView.TAG, "按钮 关上我的创作 ${(edge + 34 * u).toInt()} ${(48 * u).toInt()} 1 1")
            Log.i(WorldView.TAG, "我的创作 ${shelves.sumOf { it.works.size }}")
        }
    }

    override fun onDraw(g: Canvas) {
        val k = max(width / sky.width.toFloat(), height / sky.height.toFloat())
        g.drawBitmap(sky, null, RectF(width / 2f - sky.width * k / 2, height / 2f - sky.height * k / 2, width / 2f + sky.width * k / 2, height / 2f + sky.height * k / 2), paint)
        // 上面的名牌
        paint.typeface = bold
        paint.textAlign = Paint.Align.LEFT
        paint.textSize = 26 * u
        val wide = paint.measureText(TITLE) + 40 * u
        paint.color = Color.argb(240, 255, 255, 255)
        g.drawRoundRect(RectF(width / 2f - wide / 2 - 28 * u, 18 * u, width / 2f + wide / 2 + 28 * u, 78 * u), 30 * u, 30 * u, paint)
        paint.color = INK
        g.drawText(TITLE, width / 2f - wide / 2 + 40 * u, 57 * u, paint)
        g.save()
        g.translate(width / 2f - wide / 2 + 14 * u, 48 * u)
        Key.icon(context, g, R.drawable.ic_star, 30 * u, Color.parseColor("#ffc83d"))
        g.restore()
        if (shelves.isNotEmpty()) return
        // 还没有：画笔，然后活过来
        paint.color = Color.argb(240, 255, 255, 255)
        g.drawRoundRect(RectF(width / 2f - 150 * u, height / 2f - 50 * u, width / 2f + 150 * u, height / 2f + 50 * u), 50 * u, 50 * u, paint)
        listOf(R.drawable.ic_pen to INK, R.drawable.ic_right to Color.LTGRAY, R.drawable.ic_magic to Color.parseColor("#ffc83d")).forEachIndexed { i, (icon, color) ->
            g.save()
            g.translate(width / 2f + (i - 1) * 84 * u, height / 2f)
            Key.icon(context, g, icon, 52 * u, color)
            g.restore()
        }
    }

    /** 一格格的画，和每个世界的名字。自己量自己摆：u 是外面定的。 */
    @SuppressLint("ViewConstructor")
    private inner class Shelves : ViewGroup(context) {
        private val cards = shelves.map { one -> one.works.map { Card(it).also(::addView) } }
        private val titles = mutableListOf<Pair<String, Float>>()

        init { setWillNotDraw(false) }

        /** 从上往下排一遍，返回多高。 */
        private fun arrange(wide: Int, put: (Card, Float, Float) -> Unit): Float {
            titles.clear()
            var y = 0f
            val left = (wide - columns * WIDE * u - (columns - 1) * GAP * u) / 2
            shelves.forEachIndexed { s, one ->
                titles += one.title to y + 28 * u
                y += 44 * u
                cards[s].forEachIndexed { i, card -> put(card, left + (i % columns) * (WIDE + GAP) * u, y + (i / columns) * (HIGH + GAP) * u) }
                y += (one.works.size + columns - 1) / columns * (HIGH + GAP) * u + 8 * u
            }
            return y + 20 * u
        }

        override fun onMeasure(w: Int, h: Int) {
            val wide = MeasureSpec.getSize(w)
            setMeasuredDimension(wide, arrange(wide) { _, _, _ -> }.toInt())
        }

        override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
            arrange(width) { card, x, y -> card.put(x + WIDE * u / 2, y + HIGH * u / 2) }
        }

        override fun onDraw(g: Canvas) {
            paint.typeface = medium
            paint.textAlign = Paint.Align.LEFT
            paint.textSize = 22 * u
            paint.color = Color.WHITE
            paint.setShadowLayer(3 * u, 0f, u, Color.argb(77, 0, 0, 0))
            val left = (width - columns * WIDE * u - (columns - 1) * GAP * u) / 2
            for ((title, y) in titles) g.drawText(title, left, y, paint)
            paint.clearShadowLayer()
        }

        /** 露出来的（上下多半屏）去做图，远了的放掉。 */
        fun look(top: Int, high: Int) {
            if (high <= 0) return
            for (list in cards) for ((i, card) in list.withIndex()) card.show(card.bottom > top - high / 2 && card.top < top + high * 3 / 2, card.bottom > top && card.top < top + high, i % columns)
        }
    }

    @SuppressLint("ViewConstructor")
    private inner class Card(val work: Work) : View(context) {
        private var image: Bitmap? = null
        private var isWanted = false
        private var isOut = false

        init {
            contentDescription = work.name
            alpha = 0f
            setOnClickListener { onPick(work) }
        }

        fun put(x: Float, y: Float) = Key.place(this, x, y, WIDE * u, HIGH * u)

        fun show(isNear: Boolean, isSeen: Boolean, order: Int) {
            if (isNear != isWanted) {
                isWanted = isNear
                image = null
                if (isNear) post { if (isWanted && image == null) picture(work) { if (isWanted) { image = it; invalidate(); Log.i(WorldView.TAG, "挂上 ${work.kind} ${work.id}") } } }
            }
            if (!isSeen || isOut) return
            // 一张接一张冒出来
            isOut = true
            scaleX = 0.6f
            scaleY = 0.6f
            animate().alpha(1f).scaleX(1f).scaleY(1f).setStartDelay(order * 45L).setDuration(320).setInterpolator(OvershootInterpolator(1.6f)).start()
            val at = scroll.left to scroll.top // 整页正从小变大，量屏幕上的位置会偏
            Log.i(WorldView.TAG, "按钮 作品:${work.kind}:${work.id} ${(left + right) / 2 + at.first} ${(top + bottom) / 2 - scroll.scrollY + at.second} $width $height")
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> animate().scaleX(0.94f).scaleY(0.94f).setStartDelay(0).setDuration(90).start()
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> animate().scaleX(1f).scaleY(1f).setStartDelay(0).setDuration(200).start()
            }
            return super.onTouchEvent(e)
        }

        override fun onDraw(g: Canvas) {
            val s = width / WIDE
            paint.color = Color.argb(225, 255, 255, 255)
            g.drawRoundRect(0f, 0f, width.toFloat(), height.toFloat(), 24 * s, 24 * s, paint)
            val box = RectF(10 * s, 10 * s, width - 10 * s, 121 * s)
            paint.color = Color.WHITE
            g.drawRoundRect(box, 16 * s, 16 * s, paint)
            image?.let {
                g.save()
                g.clipPath(Path().apply { addRoundRect(box, 16 * s, 16 * s, Path.Direction.CW) })
                val k = min(box.width() / it.width, box.height() / it.height)
                g.drawBitmap(it, null, RectF(box.centerX() - it.width * k / 2, box.centerY() - it.height * k / 2, box.centerX() + it.width * k / 2, box.centerY() + it.height * k / 2), paint)
                g.restore()
            }
            if (work.kind == "art") {
                paint.typeface = medium
                paint.textAlign = Paint.Align.CENTER
                paint.textSize = 16 * s
                paint.color = INK
                val long = paint.measureText(work.name)
                if (long > width - 16 * s) paint.textSize *= (width - 16 * s) / long
                g.drawText(work.name, width / 2f, 142 * s, paint)
                return
            }
            g.save()
            g.translate(width / 2f, 136 * s)
            Key.icon(context, g, when (work.kind) { "food" -> R.drawable.ic_heart; "surprise" -> R.drawable.ic_gift; "keepsake" -> R.drawable.ic_undo; "crop" -> R.drawable.ic_leaf; "drawn" -> R.drawable.ic_doodle; else -> R.drawable.ic_star }, 20 * s, Color.parseColor("#ff6fae"))
            g.restore()
        }
    }

    private companion object {
        const val TITLE = "My Creations"
        const val WIDE = 168f
        const val HIGH = 152f
        const val GAP = 16f
        val INK = Color.parseColor("#2b2350")
    }
}
