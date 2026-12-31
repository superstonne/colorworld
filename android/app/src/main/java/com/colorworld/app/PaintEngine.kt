package com.colorworld.app

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.ByteBuffer
import java.util.concurrent.Callable
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.zip.Deflater
import java.util.zip.Inflater
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** 名字和 iPad 存的一样。 */
enum class Tool(val title: String) { fill("填色"), pen("画笔"), crayon("蜡笔"), magic("魔法笔"), eraser("橡皮") }

/** 一样东西正在画的样子：填色、笔迹、撤销。规则照着 iPad 的 PaperEngine.swift。坐标都是纸面的 800×600。 */
class PaintEngine(val sheet: Sheet, saved: Art?, savedBrush: Bitmap?, private val undoFolder: File) {
    var tool = if (sheet.isPlain) Tool.pen else Tool.fill
    var color = "#ff3b30"
    var size = 26f
    var magic = MagicKind.rainbow

    private val fills = saved?.fills.orEmpty().toMutableMap()
    private var painted = saved?.painted.orEmpty()
    private val log = saved?.log.orEmpty().toMutableList()
    var hasBrush = savedBrush != null
        private set
    val isDrawing get() = stroke != null
    /** 每一块整块填的颜色。 */
    val filled: Map<String, String> get() = fills
    val stepCount get() = log.size
    /** 刚涂的那一下在哪一块、什么颜色（魔法笔是空的）；擦的、涂白的、涂在外面的是 null。 */
    fun lastPainted(): Pair<Int, String>? {
        val last = log.lastOrNull() ?: return null
        val isMagic = last.getString("tool") == Tool.magic.name
        if (last.getString("tool") == Tool.eraser.name || (last.getString("color") == WHITE && !isMagic)) return null
        val path = last.getJSONArray("path")
        val region = sheet.region(path.getInt(0) / 4f, path.getInt(1) / 4f) ?: return null
        return region to if (isMagic) "" else last.getString("color")
    }
    val isBlank get() = fills.isEmpty() && !hasBrush

    /** 笔迹层，和它上一步结束时的样子。撤销从后面这张里取。 */
    val brush: Bitmap = Bitmap.createBitmap(Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH, Bitmap.Config.ARGB_8888)
    private val settled: Bitmap = Bitmap.createBitmap(Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH, Bitmap.Config.ARGB_8888)
    private val ink = Canvas(brush).apply { savedBrush?.let { drawBitmap(it, null, ALL_PIXELS, null) } }
    private val back = Canvas(settled).apply { drawBitmap(brush, 0f, 0f, REPLACE) }

    /** 填色变了；带坐标时从那个点晕开。 */
    var onFill: (Float?, Float?) -> Unit = { _, _ -> }
    var onBrush: () -> Unit = {}
    /** 完成了一步，该存了。 */
    var onEdit: () -> Unit = {}

    fun fillImage() = sheet.fills(fills)
    fun page() = sheet.page(fills, if (hasBrush) brush else null)
    fun art(isAwake: Boolean) = Art(fills.toMap(), painted, log.toList(), isAwake)
    /** 用得最多的颜色：填色块的面积加上笔迹，涂好时念 "A pink rabbit!"。 */
    fun mainColor(): String? {
        val much = mutableMapOf<String, Int>()
        val areas = sheet.areas()
        for ((key, hex) in fills) much.merge(hex, areas[key.toInt()], Int::plus)
        if (hasBrush) {
            val palette = Core.boxes.flatMap { box -> box.colors.map { it.second to Color.parseColor(it.second) } }
            val row = IntArray(Sheet.PIXELS_WIDE)
            for (y in 0 until Sheet.PIXELS_HIGH step 4) {
                settled.getPixels(row, 0, Sheet.PIXELS_WIDE, 0, y, Sheet.PIXELS_WIDE, 1)
                for (x in row.indices step 4) {
                    val p = row[x]
                    if (Color.alpha(p) <= 200) continue
                    // 找最接近的画笔颜色
                    val near = palette.minBy { (_, c) ->
                        val r = Color.red(p) - Color.red(c)
                        val g = Color.green(p) - Color.green(c)
                        val b = Color.blue(p) - Color.blue(c)
                        r * r + g * g + b * b
                    }
                    much.merge(near.first, 16, Int::plus)
                }
            }
        }
        return much.maxByOrNull { it.value }?.key
    }

    fun brushCopy(): Bitmap? = if (hasBrush) settled.copy(Bitmap.Config.ARGB_8888, false) else null

    // MARK: 填色

    /** 返回是否真的改变了颜色。点在外面什么也不做。 */
    fun fill(x: Float, y: Float): Boolean {
        val key = (sheet.region(x, y) ?: return false).toString()
        if ((fills[key] ?: WHITE) == color) return false
        steps += Step(painted, fill = key to fills[key])
        log += step(Tool.fill, 26f, null, null, pack(x, y, 1f))
        painted = painted + key
        if (color == WHITE) fills -= key else fills[key] = color
        if (color == WHITE && !hasBrush) painted = painted - key
        onFill(x, y)
        onEdit()
        return true
    }

    // MARK: 画线

    private class Stroke(val key: String?, val outside: Bitmap, x: Float, y: Float, val seed: UInt, val pen: MagicPen?) {
        val touched = RectF(x, y, x, y)
        var lastX = x
        var lastY = y
        var midX = x
        var midY = y
        var distance = 0f
        /** 蜡笔离下一把颗粒还有多远。 */
        var nextDab = 0f
        val path = mutableListOf<Int>()
    }

    private var stroke: Stroke? = null

    fun begin(x: Float, y: Float, width: Float = 1f) {
        if (stroke != null || tool == Tool.fill) return
        val hit = sheet.region(x, y)
        // 不出线：留在下笔的那一块里；从外面下笔就只限在轮廓以内
        val outside = if (tool != Tool.eraser && hit != null) sheet.around(setOf(hit)) else sheet.outside
        val seed = Random.nextInt().toUInt()
        val s = Stroke(hit?.toString(), outside, x, y, seed, if (tool == Tool.magic) MagicPen(magic, color, size, seed) else null)
        stroke = s
        s.path += pack(x, y, width)
        segment(s, x, y, x, y, x + 0.01f, y, width)
        onBrush()
    }

    /** width 是手写笔压感带来的粗细倍数，手指固定为 1。 */
    fun move(x: Float, y: Float, width: Float = 1f) {
        val s = stroke ?: return
        val d = hypot(x - s.lastX, y - s.lastY)
        if (d <= 0) return
        val midX = (x + s.lastX) / 2
        val midY = (y + s.lastY) / 2
        segment(s, s.midX, s.midY, s.lastX, s.lastY, midX, midY, width)
        s.distance += d
        s.touched.union(x, y)
        s.lastX = x
        s.lastY = y
        s.midX = midX
        s.midY = midY
        s.path += pack(x, y, width)
    }

    /** 一批 move 之后调用一次，刷新画面。 */
    fun flush() = onBrush()

    fun end() {
        val s = stroke ?: return
        segment(s, s.midX, s.midY, s.midX, s.midY, s.lastX, s.lastY, 1f)
        s.pen?.let { pen -> stamp(s, RectF(s.touched)) { pen.finish(it) } }
        stroke = null
        val area = pixels(s.touched)
        val made = Step(painted, patch = Patch(area), hadBrush = hasBrush)
        if (tool != Tool.eraser && s.key != null) painted = painted + s.key
        // 橡皮轻点一下：清掉这一块的填色，撤销时一步恢复
        if (tool == Tool.eraser && s.distance < 8) {
            val key = sheet.region(s.lastX, s.lastY)?.toString()
            if (key != null && key in fills) {
                made.fill = key to fills[key]
                fills -= key
                painted = painted - key
                onFill(null, null)
            }
        }
        steps += made
        log += step(tool, size, magic.takeIf { tool == Tool.magic }, s.seed.takeIf { tool == Tool.magic }, s.path)
        if (tool != Tool.eraser) hasBrush = true
        back.drawBitmap(brush, area, area, REPLACE)
        onBrush()
        onEdit()
    }

    /** 放弃正在画的一笔，例如手掌先碰到屏幕、手写笔随后落下。 */
    fun cancel() {
        val s = stroke ?: return
        stroke = null
        val area = pixels(s.touched)
        ink.drawBitmap(settled, area, area, REPLACE)
        onBrush()
    }

    // MARK: 笔触

    private val line = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeCap = Paint.Cap.ROUND; strokeJoin = Paint.Join.ROUND }
    private val grain = Paint()

    private fun segment(s: Stroke, fromX: Float, fromY: Float, viaX: Float, viaY: Float, toX: Float, toY: Float, width: Float) {
        val area = RectF(min(fromX, min(viaX, toX)), min(fromY, min(viaY, toY)), max(fromX, max(viaX, toX)), max(fromY, max(viaY, toY)))
        stamp(s, area) { g ->
            when (tool) {
                Tool.crayon -> crayon(s, g, fromX, fromY, toX, toY, size * width)
                Tool.magic -> s.pen?.segment(g, fromX, fromY, viaX, viaY, toX, toY, width)
                else -> {
                    line.color = if (tool == Tool.eraser) Color.BLACK else Color.parseColor(color)
                    line.strokeWidth = if (tool == Tool.eraser) size * 1.5f else size * width
                    g.drawPath(Path().apply { moveTo(fromX, fromY); quadTo(viaX, viaY, toX, toY) }, line)
                }
            }
        }
    }

    /** 先画在一小层上，挖掉线外面的，再盖到笔迹层；橡皮是反过来挖掉。 */
    private fun stamp(s: Stroke, area: RectF, draw: (Canvas) -> Unit) {
        area.inset(-reach, -reach)
        ink.save()
        ink.scale(Sheet.SCALE.toFloat(), Sheet.SCALE.toFloat())
        ink.clipRect(area)
        ink.saveLayer(area, if (tool == Tool.eraser) DIG else null)
        draw(ink)
        ink.drawBitmap(s.outside, null, ALL, DIG)
        ink.restore()
        ink.restore()
    }

    /** 蜡笔：沿路径每隔一小段撒一把半透明的小颗粒。隔多远记在这一笔上，画得慢、触点密也不会糊成实心。 */
    private fun crayon(s: Stroke, g: Canvas, fromX: Float, fromY: Float, toX: Float, toY: Float, width: Float) {
        val length = hypot(toX - fromX, toY - fromY)
        val base = Color.parseColor(color) and 0xffffff
        while (s.nextDab <= length) {
            val t = if (length > 0) s.nextDab / length else 0f
            repeat((width * 0.9f).toInt()) {
                val angle = Random.nextFloat() * 6.2831855f
                val r = sqrt(Random.nextFloat()) * width / 2
                val x = fromX + (toX - fromX) * t + cos(angle) * r
                val y = fromY + (toY - fromY) * t + sin(angle) * r
                grain.color = base or ((255 * (0.35f + Random.nextFloat() * 0.45f)).toInt() shl 24)
                g.drawRect(x, y, x + 2.4f, y + 2.4f, grain)
            }
            s.nextDab += max(width / 5, 1f)
        }
        s.nextDab -= length
    }

    /** 一个点上最粗的笔触能碰到多远，宁大勿小。 */
    private val reach get() = size * 1.5f + 24

    private fun pixels(touched: RectF): Rect {
        val r = Rect(((touched.left - reach) * Sheet.SCALE).toInt() - 1, ((touched.top - reach) * Sheet.SCALE).toInt() - 1,
            ((touched.right + reach) * Sheet.SCALE).toInt() + 1, ((touched.bottom + reach) * Sheet.SCALE).toInt() + 1)
        // 整笔都在纸外面时留一个点，后面不用处处判断
        if (!r.intersect(ALL_PIXELS)) r.set(0, 0, 1, 1)
        return r
    }

    // MARK: 撤销，不限步数

    private class Step(val painted: Set<String>, var fill: Pair<String, String?>? = null, val patch: Patch? = null, val hadBrush: Boolean = false)

    private val steps = mutableListOf<Step>()
    private val filer = Executors.newSingleThreadExecutor()

    /** 笔迹层上一小块原来的像素，压缩后写进文件，画得再久也不占内存。写不进去就留在内存里。 */
    private inner class Patch(private val area: Rect) {
        private val file = File(undoFolder, "${System.nanoTime()}")
        private val kept: Future<ByteArray?>

        init {
            val piece = Bitmap.createBitmap(settled, area.left, area.top, area.width(), area.height())
            kept = filer.submit(Callable {
                val raw = ByteArray(piece.byteCount)
                piece.copyPixelsToBuffer(ByteBuffer.wrap(raw))
                val packed = pack(raw)
                runCatching { undoFolder.mkdirs(); file.writeBytes(packed) }.fold({ null }, { packed })
            })
        }

        fun restore() {
            val packed = kept.get() ?: runCatching { file.readBytes() }.getOrNull() ?: return
            val piece = Bitmap.createBitmap(area.width(), area.height(), Bitmap.Config.ARGB_8888)
            val raw = ByteArray(piece.byteCount)
            Inflater().run { setInput(packed); inflate(raw); end() }
            piece.copyPixelsFromBuffer(ByteBuffer.wrap(raw))
            for (g in listOf(ink, back)) g.drawBitmap(piece, area.left.toFloat(), area.top.toFloat(), REPLACE)
            file.delete()
        }

        private fun pack(raw: ByteArray): ByteArray {
            val deflater = Deflater(Deflater.BEST_SPEED).apply { setInput(raw); finish() }
            val out = java.io.ByteArrayOutputStream()
            val part = ByteArray(65536)
            while (!deflater.finished()) out.write(part, 0, deflater.deflate(part))
            deflater.end()
            return out.toByteArray()
        }
    }

    fun undo(): Boolean {
        if (stroke != null) return false
        val step = steps.removeLastOrNull() ?: return false
        log.removeLastOrNull()
        painted = step.painted
        step.patch?.let {
            it.restore()
            hasBrush = step.hadBrush
            onBrush()
        }
        step.fill?.let { (key, old) ->
            if (old == null) fills -= key else fills[key] = old
            onFill(null, null)
        }
        onEdit()
        return true
    }

    fun close() { filer.shutdown() }

    // MARK: 每一步都记下，格式和 iPad 的 DrawStep 一样

    private fun pack(x: Float, y: Float, width: Float) = listOf(x * 4, y * 4, width * 100).map { it.coerceIn(-10_000f, 10_000f).roundToInt() }

    private fun step(tool: Tool, size: Float, magic: MagicKind?, seed: UInt?, path: List<Int>) = JSONObject()
        .put("tool", tool.name).put("color", color).put("size", size.toDouble()).put("stay", true)
        .putOpt("magic", magic?.name).putOpt("seed", seed?.toLong()).put("path", JSONArray(path))

    private companion object {
        const val WHITE = "#ffffff"
        val ALL = RectF(0f, 0f, Sheet.WIDTH.toFloat(), Sheet.HEIGHT.toFloat())
        val ALL_PIXELS = Rect(0, 0, Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH)
        val REPLACE = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC) }
        val DIG = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_OUT) }
    }
}
