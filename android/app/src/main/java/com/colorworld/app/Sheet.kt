package com.colorworld.app

import android.content.res.AssetManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffColorFilter
import android.graphics.Rect
import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.zip.Inflater

/** 一张涂色纸：线稿，加上每个点属于哪一块。和 iPad 用同一份文件。纸面坐标是 800×600，位图是它的两倍。 */
class Sheet(private val source: Source) {
    /** body：长毛的身上只印鼻子和嘴，这是那张线稿在哪。画板上的涂色纸不变。 */
    constructor(assets: AssetManager, folder: String, body: String? = null) : this(Printed(assets, folder, body))

    /** 透明底的线。 */
    val lines: Bitmap get() = source.lines
    /** 每个像素属于哪一块，从 1 开始。 */
    private val labels: ShortArray by lazy(source::labels)
    /** 哪些块是这样东西的，其余是纸的空白。 */
    val inside: Set<Int> get() = source.inside
    /** 一张白纸，只能画，没有格子可以填。 */
    val isPlain get() = inside == setOf(1)
    /** 整样东西的外面，笔迹永远不会画到那里。 */
    val outside: Bitmap by lazy { around(inside) }

    /** 点到哪一块；点在外面是 null。 */
    fun region(x: Float, y: Float): Int? {
        val px = (x * SCALE).toInt()
        val py = (y * SCALE).toInt()
        if (x < 0 || y < 0 || px >= PIXELS_WIDE || py >= PIXELS_HIGH) return null
        return (labels[py * PIXELS_WIDE + px].toInt() and 0xffff).takeIf { it in inside }
    }

    /** 这些块以外的地方，裁笔迹时挖掉。安卓画这种图时空的地方等于没画，所以要存外面，不能存里面。 */
    fun around(regions: Set<Int>): Bitmap {
        val lets = BooleanArray(65536)
        regions.forEach { lets[it] = true }
        val mask = Bitmap.createBitmap(PIXELS_WIDE, PIXELS_HIGH, Bitmap.Config.ALPHA_8)
        val row = mask.rowBytes
        val bytes = ByteArray(row * PIXELS_HIGH)
        for (y in 0 until PIXELS_HIGH) for (x in 0 until PIXELS_WIDE) {
            if (!lets[labels[y * PIXELS_WIDE + x].toInt() and 0xffff]) bytes[y * row + x] = -1
        }
        mask.copyPixelsFromBuffer(ByteBuffer.wrap(bytes))
        return mask
    }

    /** 填好的颜色，没填的地方是 blank。step 是 2 时只要一半大。 */
    fun fills(colors: Map<String, String>, blank: Int = Color.WHITE, step: Int = 1): Bitmap {
        val table = IntArray(65536) { blank }
        for ((region, hex) in colors) region.toIntOrNull()?.takeIf { it in inside }?.let { table[it] = Color.parseColor(hex) }
        val w = PIXELS_WIDE / step
        val h = PIXELS_HIGH / step
        val pixels = IntArray(w * h)
        for (y in 0 until h) for (x in 0 until w) pixels[y * w + x] = table[labels[y * step * PIXELS_WIDE + x * step].toInt() and 0xffff]
        return Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).apply { setPixels(pixels, 0, w, 0, 0, w, h) }
    }

    /** 没涂时的样子，只有天空有：她的画化成柔和的颜色染在上面。 */
    private val base: Bitmap? get() = source.base

    /** 每一块有多大，算她用得最多的颜色时用。 */
    fun areas() = IntArray(65536).also { all -> labels.forEach { all[it.toInt() and 0xffff]++ } }

    /** 贴到模型上的整张画：底色、笔迹、线。一半大，几十样东西一起放进显存也放得下。 */
    fun page(fills: Map<String, String>, brush: Bitmap?, hasLines: Boolean = true, ink: Int? = null): Bitmap {
        base?.let { base ->
            val all = fills(inside.associate { it.toString() to "#ffffff" }, Color.TRANSPARENT, step = 2)
            return SoftPaint.page(base, all, if (fills.isEmpty()) null else fills(fills, Color.TRANSPARENT, step = 2), brush)
        }
        val isBlank = fills.isEmpty() && brush == null
        val ground = if (isBlank) BLANK else Color.WHITE
        val page = if (fills.isEmpty()) Bitmap.createBitmap(WIDTH, HEIGHT, Bitmap.Config.ARGB_8888).apply { eraseColor(ground) } else fills(fills, step = 2)
        val all = Rect(0, 0, WIDTH, HEIGHT)
        val smooth = Paint(Paint.FILTER_BITMAP_FLAG)
        Canvas(page).run {
            brush?.let { drawBitmap(it, null, all, smooth) }
            ink?.let { smooth.colorFilter = PorterDuffColorFilter(it, PorterDuff.Mode.SRC_IN) } // 线换一种颜色
            if (hasLines) drawBitmap(source.body ?: lines, null, all, smooth)
        }
        return page
    }

    /** 画纸从哪来：内容包里印好的，或者现画的（吃的，见 Toy.kt）。 */
    interface Source {
        val lines: Bitmap
        val inside: Set<Int>
        val base: Bitmap?
        val body: Bitmap? get() = null
        fun labels(): ShortArray
    }

    private class Printed(private val assets: AssetManager, private val folder: String, private val furry: String?) : Source {
        override val body: Bitmap? by lazy { furry?.let { one -> assets.open(one).use { BitmapFactory.decodeStream(it) } } }
        override val lines: Bitmap by lazy { assets.open("$folder/lines.png").use { BitmapFactory.decodeStream(it) } }
        override val inside: Set<Int> by lazy {
            val list = JSONObject(assets.open("$folder/sheet.json").use { it.reader().readText() }).getJSONArray("inside")
            (0 until list.length()).mapTo(mutableSetOf()) { list.getInt(it) }
        }
        override val base: Bitmap? by lazy {
            try { assets.open("$folder/base.png").use { BitmapFactory.decodeStream(it) } } catch (_: java.io.IOException) { null }
        }

        /** labels.bin：1600×1200 个两字节的编号，苹果的 zlib 压的（没有头）。 */
        override fun labels(): ShortArray {
            val raw = ByteArray(PIXELS_WIDE * PIXELS_HIGH * 2)
            val inflater = Inflater(true)
            inflater.setInput(assets.open("$folder/labels.bin").use { it.readBytes() })
            var done = 0
            while (done < raw.size) {
                val n = inflater.inflate(raw, done, raw.size - done)
                if (n == 0) break
                done += n
            }
            inflater.end()
            return ShortArray(PIXELS_WIDE * PIXELS_HIGH) { ((raw[it * 2].toInt() and 255) or (raw[it * 2 + 1].toInt() shl 8)).toShort() }
        }
    }

    companion object {
        const val WIDTH = 800
        const val HEIGHT = 600
        const val SCALE = 2
        const val PIXELS_WIDE = WIDTH * SCALE
        const val PIXELS_HIGH = HEIGHT * SCALE
        private val BLANK = Color.rgb(252, 250, 244)
    }
}
