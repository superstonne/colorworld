package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Shader
import android.util.Log
import android.view.MotionEvent
import android.view.View
import android.view.animation.OvershootInterpolator
import android.widget.FrameLayout
import kotlin.math.hypot
import kotlin.math.min

/**
 * 喂食的盘子：右边一列吃的，是她自己画过的那张，没画过就是线稿。拖到小动物身上就喂给它；不会拖的，点一样吃的，再点小动物。
 * 没有对错的样子。照着 iPad 的 FeedTray.swift。target 问手指下面是谁，没有就回盘子里。
 */
@SuppressLint("ViewConstructor")
class TrayView(context: Context, foods: List<Pair<String, Bitmap>>, edge: Int, private val target: (Float, Float) -> String?, private val onHold: () -> Unit, private val onPick: (String) -> Unit, private val onDrop: (String, String) -> Unit) : FrameLayout(context) {
    private val dp = resources.displayMetrics.density
    private val side = (if (resources.configuration.smallestScreenWidthDp < 600) 96 else 124) * dp
    private val plates = foods.map { (food, picture) -> Plate(food, picture) }

    init {
        clipChildren = false
        plates.forEachIndexed { i, one ->
            // 发光画在盘子外面一圈，所以比盘子大一点
            val whole = (side * 1.3f).toInt()
            addView(one, LayoutParams(whole, whole, android.view.Gravity.END or android.view.Gravity.CENTER_VERTICAL).apply { rightMargin = (edge - side * 0.15f).toInt() })
            one.home = (i - (plates.size - 1) / 2f) * (side + 14 * dp)
            one.translationY = one.home
            one.scaleX = 0f; one.scaleY = 0f
            one.animate().scaleX(1f).scaleY(1f).setStartDelay(i * 90L).setDuration(320).setInterpolator(OvershootInterpolator(1.8f)).start()
        }
        post { for (one in plates) IntArray(2).also(::getLocationInWindow).let { Log.i(WorldView.TAG, "按钮 吃的:${one.food} ${(one.x + one.width / 2 + it[0]).toInt()} ${(one.y + one.height / 2 + it[1]).toInt()} ${side.toInt()} ${side.toInt()}") } }
    }

    /** 拿在手里的，或者提示该给的：金边，大一点。 */
    fun light(food: String) = plates.forEach { it.isLit = it.food == food }

    fun leave(then: () -> Unit) = animate().alpha(0f).setDuration(220).withEndAction(then).start()

    private inner class Plate(val food: String, picture: Bitmap) : View(context) {
        var home = 0f
        var isLit = false
            set(new) { field = new; rest(); invalidate() }
        private var downX = 0f
        private var downY = 0f
        private var isEaten = false
        private val white = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = picture.getPixel(2, 2) } // 和画纸一个颜色，看不出方边
        private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = 5 * dp }
        private val skin = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(picture, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP).apply {
                val k = side * 0.84f / picture.width
                setLocalMatrix(Matrix().apply { setTranslate(-picture.width / 2f, -picture.height / 2f); postScale(k, k) })
            }
        }
        private val high = side * 0.84f * picture.height / picture.width

        init { contentDescription = food }

        private fun rest() { if (!isEaten) animate().translationX(0f).translationY(home).scaleX(if (isLit) 1.08f else 1f).scaleY(if (isLit) 1.08f else 1f).setStartDelay(0).setDuration(260).setInterpolator(OvershootInterpolator(1.2f)).start() }

        override fun onDraw(g: Canvas) {
            g.translate(width / 2f, height / 2f)
            val r = side / 2
            white.setShadowLayer(if (isLit) 18 * dp else 7 * dp, 0f, 2 * dp, if (isLit) Color.parseColor("#e6ffb020") else Color.argb(60, 0, 0, 0))
            g.drawCircle(0f, 0f, r - 3 * dp, white)
            white.clearShadowLayer()
            g.save()
            val w = side * 0.42f
            g.clipRect(-w, -high / 2, w, high / 2)
            g.drawCircle(0f, 0f, r - 5 * dp, skin)
            g.restore()
            ring.color = if (isLit) Color.parseColor("#ffc83d") else Color.WHITE
            g.drawCircle(0f, 0f, r - 3 * dp, ring)
        }

        @SuppressLint("ClickableViewAccessibility")
        override fun onTouchEvent(e: MotionEvent): Boolean {
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    if (isEaten || hypot(e.x - width / 2f, e.y - height / 2f) > min(width, height) / 2f) return false
                    downX = e.rawX; downY = e.rawY
                    bringToFront()
                    animate().cancel()
                    scaleX = 1.15f; scaleY = 1.15f
                    onHold()
                }
                MotionEvent.ACTION_MOVE -> {
                    translationX = e.rawX - downX
                    translationY = home + e.rawY - downY
                    onHold()
                }
                MotionEvent.ACTION_CANCEL -> rest()
                MotionEvent.ACTION_UP -> {
                    val gone = hypot(e.rawX - downX, e.rawY - downY)
                    if (gone <= 24 * dp) { // 几乎没动就是点了一下
                        rest()
                        performClick()
                        onPick(food)
                        return true
                    }
                    // 盘子在最右边，没拖出这一列就是放回来了，不喂给后面的小动物
                    val who = if (downX - e.rawX > side * 0.7f) target(x + width / 2f, y + height / 2f) else null
                    if (who == null) { rest(); return true }
                    isEaten = true
                    animate().scaleX(0.05f).scaleY(0.05f).alpha(0f).setStartDelay(0).setDuration(250).setInterpolator(null).start()
                    // 还没答对时，盘子里再长出一样新的
                    postDelayed({ isEaten = false; translationX = 0f; translationY = home; alpha = 1f; rest() }, 1100)
                    onDrop(food, who)
                }
            }
            return true
        }

        override fun performClick(): Boolean { super.performClick(); return true }
    }
}
