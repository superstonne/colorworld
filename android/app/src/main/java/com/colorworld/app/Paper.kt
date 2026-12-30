package com.colorworld.app

import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Rect
import java.util.zip.Inflater

/** 一张涂色纸：线稿，加上每个点属于哪一块。和 iPad 用同一份文件，缩成一半大。 */
class Paper(private val assets: AssetManager, private val folder: String) {
    fun draw(isPainted: Boolean, seed: Int): Bitmap {
        val page = Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888)
        page.eraseColor(BLANK)
        if (isPainted) page.setPixels(fill(seed), 0, WIDTH, 0, 0, WIDTH, HEIGHT)
        val lines = assets.open("$folder/lines.png").use { BitmapFactory.decodeStream(it) }
        Canvas(page).drawBitmap(lines, null, Rect(0, 0, WIDTH, HEIGHT), Paint(Paint.FILTER_BITMAP_FLAG))
        lines.recycle()
        return page
    }

    /** labels.bin：1600×1200 个两字节的编号，苹果的 zlib 压的（没有头）。 */
    private fun fill(seed: Int): IntArray {
        val raw = ByteArray(WIDTH * HEIGHT * 8)
        val inflater = Inflater(true)
        inflater.setInput(assets.open("$folder/labels.bin").use { it.readBytes() })
        var done = 0
        while (done < raw.size) {
            val n = inflater.inflate(raw, done, raw.size - done)
            if (n == 0) break
            done += n
        }
        inflater.end()
        return IntArray(WIDTH * HEIGHT) {
            val at = ((it / WIDTH) * 2 * WIDTH * 2 + it % WIDTH * 2) * 2
            val region = (raw[at].toInt() and 255) or ((raw[at + 1].toInt() and 255) shl 8)
            if (region == 0) BLANK else COLORS[(seed + region * 3).mod(COLORS.size)]
        }
    }

    companion object {
        const val WIDTH = 800
        const val HEIGHT = 600
        val BLANK = Color.rgb(252, 250, 244)
        private val COLORS = listOf("#ff3b30", "#ff9f0a", "#ffd60a", "#8fd14f", "#40d0c2", "#0a84ff", "#a259e6", "#ff6fae").map(Color::parseColor)
    }
}
