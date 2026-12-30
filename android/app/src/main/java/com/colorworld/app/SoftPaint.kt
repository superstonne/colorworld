package com.colorworld.app

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min

/**
 * 天空包着整个世界，笔迹原样贴上去会放得很大、乱成一团。这里把她的画化成柔和的色带：每一笔都在原来的位置留下颜色，只是没有硬边。
 * 算法和数字都照着 iPad 的 SoftPaint.swift，为什么这样算见那边。一格四个数：红绿蓝和盖住几成。
 */
object SoftPaint {
    private const val W = 80
    private const val H = 60
    private const val N = W * H
    private const val GAIN = 30f
    private const val HUES = 12
    private const val REVIVE_INKS = 1.7f
    private const val REVIVE_SKY = 1.2f

    /** 一层颜色：每种颜色一张，最浓时盖住几成底色，和提亮多少。 */
    class Layer(val inks: List<FloatArray>, val strength: Float, val lift: Float)

    /** 整张天空：base 是没涂时的样子，inside 是纸上哪些地方是天空。 */
    fun page(base: Bitmap, inside: Bitmap, fills: Bitmap?, brush: Bitmap?): Bitmap {
        val layers = listOfNotNull(fills?.let { Layer(inks(it), 1f, 0.08f) }, brush?.let { Layer(inks(it), 0.85f, 0.3f) })
        return image(blend(cells(base), cells(inside), layers))
    }

    private fun blend(base: FloatArray, inside: FloatArray, layers: List<Layer>): FloatArray {
        if (layers.all { it.inks.isEmpty() }) return base
        val pale = FloatArray(N) { min(base[it * 4], min(base[it * 4 + 1], base[it * 4 + 2])) }
        val low = pale.min()
        val span = max(pale.max() - low, 0.001f)
        val room = blur(FloatArray(N * 4) { inside[it / 4 * 4 + 3] })
        val out = base.copyOf()
        val color = FloatArray(3)
        for (layer in layers) {
            val soft = layer.inks.map(::blur)
            for (i in 0 until N) {
                var r = 0f; var g = 0f; var b = 0f
                var weight = 0f; var vivid = 0f; var cover = 0f
                for (ink in soft) {
                    val a = ink[i * 4 + 3]
                    if (a <= 0.00001f) continue
                    for (k in 0..2) color[k] = ink[i * 4 + k] / a
                    val c = min(a / max(room[i * 4], 0.001f), 1f)
                    // 先看得见再比多少，小小一笔旁边有大片颜色时也不会没了
                    val seen = 1 - exp(-GAIN * c)
                    val share = seen * seen
                    r += color[0] * share; g += color[1] * share; b += color[2] * share
                    weight += share
                    vivid += chroma(color, 0) * share
                    cover += c
                }
                if (weight <= 0.000001f) continue
                color[0] = r / weight; color[1] = g / weight; color[2] = b / weight
                clean(color, 0, vivid / weight, REVIVE_INKS)
                val light = layer.lift + 0.45f * (pale[i] - low) / span
                for (k in 0..2) color[k] += (1 - color[k]) * light
                val amount = layer.strength * (1 - exp(-GAIN * min(cover, 1f)))
                val want = chroma(out, i * 4) * (1 - amount) + chroma(color, 0) * amount
                for (k in 0..2) out[i * 4 + k] += (color[k] - out[i * 4 + k]) * amount
                clean(out, i * 4, want, REVIVE_SKY)
            }
        }
        // 两种颜色交界的地方再抹匀一点。只抹她加上去的，天空原来的渐变不动
        val sum = smooth(FloatArray(N * 4) { out[it] - base[it] }, 2, 1, 2)
        val share = smooth(FloatArray(N * 4) { 1f }, 2, 1, 2)
        return FloatArray(N * 4) { base[it] + sum[it] / share[it] }
    }

    private fun chroma(c: FloatArray, at: Int) = max(c[at], max(c[at + 1], c[at + 2])) - min(c[at], min(c[at + 1], c[at + 2]))

    /** 混完应该有 vivid 这么鲜艳：不够就补，最多 most 倍；还差的变白。 */
    private fun clean(c: FloatArray, at: Int, vivid: Float, most: Float) {
        val have = chroma(c, at)
        if (vivid <= have) return
        val times = min(vivid / max(have, 0.0001f), most)
        val middle = (max(c[at], max(c[at + 1], c[at + 2])) + min(c[at], min(c[at + 1], c[at + 2]))) / 2
        val white = min(max(vivid - have * times, 0f) * 0.5f, 1f)
        for (k in at..at + 2) {
            val back = middle + (c[k] - middle) * times
            c[k] = back + (1 - back) * white
        }
    }

    private fun blur(cells: FloatArray) = smooth(cells, 6, 3, 3)

    private fun smooth(cells: FloatArray, x: Int, y: Int, times: Int): FloatArray {
        var now = cells
        repeat(times) {
            now = average(now, W, 1, H, W, x)
            now = average(now, H, W, W, 1, y)
        }
        return now
    }

    /** 每格换成前后 reach 格的平均，边外算 0。 */
    private fun average(cells: FloatArray, count: Int, step: Int, lines: Int, lineStep: Int, reach: Int): FloatArray {
        val out = FloatArray(cells.size)
        val share = 1f / (reach * 2 + 1)
        for (line in 0 until lines) for (k in 0..3) {
            val start = line * lineStep * 4 + k
            var sum = 0f
            for (j in 0 until min(reach, count)) sum += cells[start + j * step * 4]
            for (i in 0 until count) {
                if (i + reach < count) sum += cells[start + (i + reach) * step * 4]
                if (i - reach - 1 >= 0) sum -= cells[start + (i - reach - 1) * step * 4]
                out[start + i * step * 4] = sum * share
            }
        }
        return out
    }

    private fun cells(image: Bitmap) = FloatArray(N * 4).also { out ->
        scan(image) { cell, r, g, b, a -> out[cell] += r; out[cell + 1] += g; out[cell + 2] += b; out[cell + 3] += a }
    }

    /** 同样缩小，但是每种颜色分开放。 */
    private fun inks(image: Bitmap): List<FloatArray> {
        val out = arrayOfNulls<FloatArray>(HUES + 1)
        scan(image) { cell, r, g, b, a ->
            if (a <= 0) return@scan
            val one = hue(r / a, g / a, b / a).let { kind -> out[kind] ?: FloatArray(N * 4).also { out[kind] = it } }
            one[cell] += r; one[cell + 1] += g; one[cell + 2] += b; one[cell + 3] += a
        }
        return out.filterNotNull()
    }

    /** 这个颜色算哪一种；最后一种是黑白灰。 */
    private fun hue(r: Float, g: Float, b: Float): Int {
        val top = max(r, max(g, b))
        val much = top - min(r, min(g, b))
        if (much < 0.12f) return HUES
        var h = when (top) { r -> (g - b) / much; g -> (b - r) / much + 2; else -> (r - g) / much + 4 }
        if (h < 0) h += 6
        return (h / 6 * HUES + 0.5f).toInt() % HUES
    }

    /** 缩小着读一遍图片，颜色都乘过透明度。 */
    private inline fun scan(image: Bitmap, body: (Int, Float, Float, Float, Float) -> Unit) {
        // 一半一半地缩，细线不会漏掉
        var small = image
        while (small.width / 2 >= W * 4) small = Bitmap.createScaledBitmap(small, small.width / 2, small.height / 2, true)
        if (small.width != W * 4 || small.height != H * 4) small = Bitmap.createScaledBitmap(small, W * 4, H * 4, true)
        val pixels = IntArray(W * 4 * H * 4)
        small.getPixels(pixels, 0, W * 4, 0, 0, W * 4, H * 4)
        for (y in 0 until H * 4) for (x in 0 until W * 4) {
            val p = pixels[y * W * 4 + x]
            val a = Color.alpha(p) / 255f / 16
            body((y / 4 * W + x / 4) * 4, Color.red(p) / 255f * a, Color.green(p) / 255f * a, Color.blue(p) / 255f * a, a)
        }
    }

    private fun image(cells: FloatArray): Bitmap {
        fun part(v: Float) = (v.coerceIn(0f, 1f) * 255 + 0.5f).toInt()
        val pixels = IntArray(N) { Color.rgb(part(cells[it * 4]), part(cells[it * 4 + 1]), part(cells[it * 4 + 2])) }
        val small = Bitmap.createBitmap(pixels, W, H, Bitmap.Config.ARGB_8888)
        val page = Bitmap.createBitmap(Sheet.WIDTH, Sheet.HEIGHT, Bitmap.Config.ARGB_8888)
        Canvas(page).drawBitmap(small, null, Rect(0, 0, Sheet.WIDTH, Sheet.HEIGHT), Paint(Paint.FILTER_BITMAP_FLAG))
        return page
    }
}
