package com.colorworld.app

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import kotlin.math.max

/**
 * 从她随便画的一张纸上读出画了什么，和 iPad 的 DrawnInk 一样：画得小的先放大到差不多占满，四周留给白边。
 * ink：200×150 格，每格有多不透明；page：白底上她的画，和格子对得上；colors：用得最多的几种颜色。
 */
class Ink private constructor(val ink: FloatArray, val page: Bitmap, val colors: FloatArray) {
    companion object {
        private const val W = FoodPaper.COLUMNS
        private const val H = FoodPaper.ROWS
        private const val FILL = 0.66f

        /** 什么都没画是 null。在后台叫。 */
        fun read(brush: Bitmap): Ink? {
            val small = pixels(brush, RectF(0f, 0f, brush.width.toFloat(), brush.height.toFloat()))
            var x0 = W; var x1 = -1; var y0 = H; var y1 = -1
            for (i in small.indices) if (Color.alpha(small[i]) > 5) {
                x0 = minOf(x0, i % W); x1 = maxOf(x1, i % W); y0 = minOf(y0, i / W); y1 = maxOf(y1, i / W)
            }
            if (x1 < 0) return null
            val across = x1 - x0 + 1f
            val down = y1 - y0 + 1f
            val wide = max(max(across / FILL, down / FILL * W / H), 4f)
            val tall = wide * H / W
            val k = brush.width / W.toFloat()
            val left = (x0 + across / 2 - wide / 2) * k
            val top = (y0 + down / 2 - tall / 2) * k
            val part = RectF(left, top, left + wide * k, top + tall * k)
            val grid = pixels(brush, part)
            val page = Bitmap.createBitmap(1024, 768, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
            draw(brush, part, page)
            return Ink(FloatArray(W * H) { Color.alpha(grid[it]) / 255f }, page, inks(grid))
        }

        /** 纸上的 part 那一块画满 to。part 可以比纸大。 */
        private fun draw(from: Bitmap, part: RectF, to: Bitmap) = Canvas(to).run {
            scale(to.width / part.width(), to.height / part.height())
            translate(-part.left, -part.top)
            drawBitmap(from, 0f, 0f, Paint(Paint.FILTER_BITMAP_FLAG))
        }

        /** 一次缩太多会丢掉细线：先画大四倍，再一半一半地缩。 */
        private fun pixels(from: Bitmap, part: RectF): IntArray {
            var now = Bitmap.createBitmap(W * 4, H * 4, Bitmap.Config.ARGB_8888)
            draw(from, part, now)
            repeat(2) { now = Bitmap.createScaledBitmap(now, now.width / 2, now.height / 2, true) }
            return IntArray(W * H).also { now.getPixels(it, 0, W, 0, 0, W, H) }
        }

        private fun inks(grid: IntArray): FloatArray =
            grid.filter { Color.alpha(it) > 200 }.groupingBy { (Color.red(it) shr 5) * 64 + (Color.green(it) shr 5) * 8 + (Color.blue(it) shr 5) }.eachCount()
                .entries.sortedByDescending { it.value }.take(3).flatMap { (key, _) -> listOf(key / 64 / 7f, key / 8 % 8 / 7f, key % 8 / 7f) }.toFloatArray()

        /** 一张涂好的纸上每一块是些什么颜色：每四个数一个点，哪一块、红、绿、蓝。照镜子说颜色用。 */
        fun dots(page: Bitmap, sheet: Sheet): IntArray {
            val small = Bitmap.createScaledBitmap(page, W, H, true)
            val pixels = IntArray(W * H).also { small.getPixels(it, 0, W, 0, 0, W, H) }
            val out = ArrayList<Int>()
            for (i in pixels.indices) {
                val region = sheet.region((i % W + 0.5f) * Sheet.WIDTH / W, (i / W + 0.5f) * Sheet.HEIGHT / H) ?: continue
                out += region; out += Color.red(pixels[i]); out += Color.green(pixels[i]); out += Color.blue(pixels[i])
            }
            return out.toIntArray()
        }
    }
}
