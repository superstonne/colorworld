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
import android.view.View
import android.view.animation.OvershootInterpolator
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import kotlin.math.min

/** 衣柜：右下角一排是她画过的每一版，点一版就换上；最左边的衣架是脱下来。没有字。照着 iPad 的 WardrobeTray.swift。 */
@SuppressLint("ViewConstructor")
class RackView(context: Context, val garment: String, val prints: List<String>, picture: (String) -> Unit, private val onPick: (String) -> Unit) : LinearLayout(context) {
    private val dp = resources.displayMetrics.density
    private val side = ((if (resources.configuration.smallestScreenWidthDp < 600) 84 else 104) * dp).toInt()
    private val tiles = prints.map(::Tile)
    private val hanger = Key.round(context, "脱下来", R.drawable.ic_hanger, Color.parseColor("#7b5cf0")).act { onPick("") }

    /** 身上穿着的那一版。 */
    var worn = ""
        set(new) {
            field = new
            hanger.visibility = if (new.isEmpty()) View.GONE else View.VISIBLE
            tiles.forEach(View::invalidate)
            post(::tell)
        }

    init {
        gravity = Gravity.CENTER_VERTICAL
        background = GradientDrawable().apply { setColor(Color.argb(150, 255, 255, 255)); cornerRadius = side.toFloat() }
        val pad = (8 * dp).toInt()
        setPadding(pad * 2, pad, pad * 2, pad)
        addView(hanger, LayoutParams(side, side))
        val row = LinearLayout(context)
        tiles.forEach { row.addView(it, LayoutParams(side, side).apply { leftMargin = pad }) }
        // 一次最多看见四版，再多就左右滑
        addView(HorizontalScrollView(context).apply { isHorizontalScrollBarEnabled = false; addView(row) }, LayoutParams((side + pad) * min(prints.size, 4), side))
        prints.forEach(picture)
        scaleX = 0.7f; scaleY = 0.7f; alpha = 0f
        animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(300).setInterpolator(OvershootInterpolator(1.4f)).start()
    }

    fun put(print: String, image: Bitmap) = tiles.filter { it.print == print }.forEach { it.picture = image; it.invalidate() }

    private fun tell() {
        for ((name, view) in listOf("脱下来" to hanger) + tiles.mapIndexed { i, tile -> "版:$i" to tile }) {
            if (view.visibility == View.VISIBLE) IntArray(2).also(view::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 $name ${it[0] + view.width / 2} ${it[1] + view.height / 2} 1 1") }
        }
    }

    private inner class Tile(val print: String) : View(context) {
        var picture: Bitmap? = null
        private val brush = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)

        init { contentDescription = "换上这一版"; setOnClickListener { onPick(print) } }

        override fun onDraw(g: Canvas) {
            val r = width / 2f
            brush.style = Paint.Style.FILL
            brush.color = Color.WHITE
            g.drawCircle(r, r, r, brush)
            picture?.let {
                g.save()
                g.clipPath(Path().apply { addCircle(r, r, r, Path.Direction.CW) })
                val k = min(r * 1.72f / it.width, r * 1.72f / it.height)
                g.drawBitmap(it, null, RectF(r - it.width * k / 2, r - it.height * k / 2, r + it.width * k / 2, r + it.height * k / 2), brush)
                g.restore()
            }
            brush.style = Paint.Style.STROKE
            brush.strokeWidth = 5 * dp
            brush.color = if (print == worn) Color.parseColor("#ffc83d") else Color.WHITE
            g.drawCircle(r, r, r - 2.5f * dp, brush)
        }
    }
}
