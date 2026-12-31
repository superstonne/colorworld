package com.colorworld.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

/** 小动物想吃的东西的画纸，形状在 wishes.json 里，和 iPad 是同一份。parts 空着就是一张白纸，画什么都行。 */
class FoodPaper(private val parts: List<Path>) : Sheet.Source {
    /** 后面的一块先把底下的线擦掉，再描自己的边。 */
    override val lines: Bitmap by lazy {
        Bitmap.createBitmap(Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH, Bitmap.Config.ARGB_8888).also {
            val g = Canvas(it)
            for (part in parts) { g.drawPath(part, DIG); g.drawPath(part, PEN) }
        }
    }
    override val inside: Set<Int> = if (parts.isEmpty()) setOf(1) else (2..parts.size + 1).toSet()
    override val base: Bitmap? = null

    /** 外面是 1，形状从 2 起，后面的盖住前面的。 */
    override fun labels(): ShortArray {
        val map = Bitmap.createBitmap(Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH, Bitmap.Config.ARGB_8888)
        map.eraseColor(Color.rgb(0, 0, 1))
        val g = Canvas(map)
        parts.forEachIndexed { i, part -> g.drawPath(part, Paint().apply { color = Color.rgb(0, 0, i + 2) }) }
        val pixels = IntArray(Sheet.PIXELS_WIDE * Sheet.PIXELS_HIGH)
        map.getPixels(pixels, 0, Sheet.PIXELS_WIDE, 0, 0, Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH)
        return ShortArray(pixels.size) { (pixels[it] and 255).toShort() }
    }

    /** 这样东西的剪影，连外圈的线一起，缩到 200×150 格。白纸上是她的笔画。 */
    fun mask(brush: Bitmap?): FloatArray {
        val small = Bitmap.createBitmap(COLUMNS, ROWS, Bitmap.Config.ARGB_8888)
        val g = Canvas(small)
        if (parts.isNotEmpty()) {
            g.scale(COLUMNS / Sheet.PIXELS_WIDE.toFloat(), ROWS / Sheet.PIXELS_HIGH.toFloat())
            for (part in parts) { g.drawPath(part, FILL); g.drawPath(part, PEN) }
        } else if (brush != null) {
            // 一次缩太多会丢掉细线，一半一半地缩；再往四周加粗一点，细线也鼓得起来
            var now = brush
            repeat(3) { now = Bitmap.createScaledBitmap(now!!, now!!.width / 2, now!!.height / 2, true) }
            for ((x, y) in listOf(0f to 0f, 0.4f to 0f, -0.4f to 0f, 0f to 0.4f, 0f to -0.4f)) g.drawBitmap(now!!, x, y, Paint(Paint.FILTER_BITMAP_FLAG))
        }
        val mask = solid(small)
        return if (parts.isEmpty()) filled(mask) else mask
    }

    /** 侧面取色时跳过边上几格：印好的外圈线，加一点余量。 */
    val skip get() = if (parts.isEmpty()) 0.6f else LINE / (Sheet.PIXELS_WIDE / COLUMNS) + 0.7f

    companion object {
        const val COLUMNS = 200
        const val ROWS = 150
        private const val LINE = 11f
        private val PEN = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE; strokeWidth = LINE; strokeJoin = Paint.Join.ROUND; color = Color.parseColor("#2a2333") }
        private val FILL = Paint(Paint.ANTI_ALIAS_FLAG)
        private val DIG = Paint(Paint.ANTI_ALIAS_FLAG).apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) }

        /** 一张 200×150 的图，每格有多实。 */
        private fun solid(small: Bitmap): FloatArray {
            val pixels = IntArray(COLUMNS * ROWS)
            small.getPixels(pixels, 0, COLUMNS, 0, 0, COLUMNS, ROWS)
            return FloatArray(pixels.size) { Color.alpha(pixels[it]) / 255f }
        }
        /** 剪下来的一张画（外面是透明的）的剪影。 */
        fun mask(cut: Bitmap) = solid(Bitmap.createScaledBitmap(cut, COLUMNS, ROWS, true))

        /** 笔画围起来的空白也算在里面。 */
        private fun filled(mask: FloatArray): FloatArray {
            val out = BooleanArray(mask.size)
            val todo = ArrayDeque<Int>()
            fun visit(x: Int, y: Int) {
                if (x < 0 || y < 0 || x >= COLUMNS || y >= ROWS) return
                val i = y * COLUMNS + x
                if (out[i] || mask[i] >= 0.5f) return
                out[i] = true
                todo += i
            }
            for (x in 0 until COLUMNS) { visit(x, 0); visit(x, ROWS - 1) }
            for (y in 0 until ROWS) { visit(0, y); visit(COLUMNS - 1, y) }
            while (todo.isNotEmpty()) {
                val i = todo.removeLast()
                val x = i % COLUMNS
                val y = i / COLUMNS
                visit(x - 1, y); visit(x + 1, y); visit(x, y - 1); visit(x, y + 1)
            }
            return FloatArray(mask.size) { if (out[it]) mask[it] else 1f }
        }

        /** 一样吃的的画纸；word 空着就是白纸。 */
        fun of(context: Context, word: String?): FoodPaper {
            if (word == null) return FoodPaper(emptyList())
            val foods = JSONObject(context.assets.open("content/wishes.json").use { it.reader().readText() }).getJSONArray("foods")
            val one = (0 until foods.length()).map(foods::getJSONObject).first { it.getString("word") == word }
            return FoodPaper(one.getJSONArray("parts").let { p -> List(p.length()) { path(p.getString(it)) } })
        }

        /** 内容包里写好线稿的小东西：小芽、篮子。 */
        fun of(parts: List<String>) = FoodPaper(parts.map(::path))

        /** 每天的惊喜的画纸；id 是 daily.json 里的一张线稿。 */
        fun gift(context: Context, id: String) = FoodPaper(gift(shape(context, id)))
        private fun gift(one: JSONObject) = one.getJSONArray("parts").let { p -> List(p.length()) { path(p.getString(it)) } }

        private fun shape(context: Context, id: String): JSONObject {
            val all = JSONObject(context.assets.open("content/daily.json").use { it.reader().readText() })
            val lists = listOf("hatchlings", "flowers", "friends").flatMap { name -> all.getJSONArray(name).let { a -> (0 until a.length()).map(a::getJSONObject) } }
            return (lists + all.getJSONObject("egg") + all.getJSONObject("letter")).first { it.getString("id") == id }
        }

        /**
         * 蛋里出来的小家伙：身子就是那颗蛋，egg 上她画的每一笔都在它身上；耳朵和脚用她用得最多的颜色 main。
         * 只有眼睛、嘴是固定的颜色。egg 是她画的那张纸，不带线。
         */
        fun hatched(context: Context, id: String, egg: Bitmap, main: String?): Bitmap {
            val one = shape(context, id)
            val parts = gift(one)
            val own = one.optJSONObject("own")
            val body = one.getInt("body")
            val page = Bitmap.createBitmap(Sheet.PIXELS_WIDE / 2, Sheet.PIXELS_HIGH / 2, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
            val g = Canvas(page)
            g.scale(0.5f, 0.5f)
            val smooth = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            parts.forEachIndexed { k, part ->
                val fixed = own?.optString("$k").orEmpty().ifEmpty { main.takeIf { k < body } ?: "#ffffff".takeIf { k < body } }
                if (fixed != null) g.drawPath(part, Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor(fixed) })
                else {
                    g.save()
                    g.clipPath(part)
                    g.drawBitmap(egg, null, android.graphics.Rect(0, 0, Sheet.PIXELS_WIDE, Sheet.PIXELS_HIGH), smooth)
                    g.restore()
                }
            }
            g.drawBitmap(FoodPaper(parts).lines, 0f, 0f, smooth)
            return page
        }

        /** M 起点、L 直线、C 三次曲线、Q 二次曲线、Z 收口，E cx cy rx ry 是椭圆，都是 1600×1200 里的绝对坐标。 */
        private fun path(text: String) = Path().apply {
            for (m in Regex("([A-Z])([^A-Z]*)").findAll(text)) {
                val n = Regex("-?[0-9.]+").findAll(m.groupValues[2]).map { it.value.toFloat() }.toList()
                when (m.groupValues[1]) {
                    "M" -> moveTo(n[0], n[1])
                    "L" -> lineTo(n[0], n[1])
                    "C" -> cubicTo(n[0], n[1], n[2], n[3], n[4], n[5])
                    "Q" -> quadTo(n[0], n[1], n[2], n[3])
                    "E" -> addOval(n[0] - n[2], n[1] - n[3], n[0] + n[2], n[1] + n[3], Path.Direction.CW)
                }
            }
            close()
        }
    }
}

/** 现做一个模型：几块网格拼成一份 glb，交给 Filament 装，和内容包里转好的模型一样画。 */
class Glb {
    private val data = ByteArrayOutputStream()
    private val views = JSONArray()
    private val accessors = JSONArray()
    private val materials = JSONArray()
    private val primitives = JSONArray()
    private val images = JSONArray()
    private val textures = JSONArray()

    private fun view(bytes: ByteArray): Int {
        while (data.size() % 4 != 0) data.write(0)
        views.put(JSONObject().put("buffer", 0).put("byteOffset", data.size()).put("byteLength", bytes.size))
        data.write(bytes)
        return views.length() - 1
    }

    private fun floats(all: FloatArray, wide: Int): Int {
        val bytes = ByteBuffer.allocate(all.size * 4).order(ByteOrder.LITTLE_ENDIAN).apply { asFloatBuffer().put(all) }.array()
        val one = JSONObject().put("bufferView", view(bytes)).put("componentType", 5126).put("count", all.size / wide).put("type", "VEC$wide")
        if (wide == 3) {
            val low = FloatArray(3) { Float.MAX_VALUE }
            val high = FloatArray(3) { -Float.MAX_VALUE }
            for (i in all.indices) { low[i % 3] = minOf(low[i % 3], all[i]); high[i % 3] = maxOf(high[i % 3], all[i]) }
            one.put("min", JSONArray(low.map { it.toDouble() })).put("max", JSONArray(high.map { it.toDouble() }))
        }
        accessors.put(one)
        return accessors.length() - 1
    }

    /** 有 uvs 的贴她的画（先占个白色的位置，画由 WorldView 贴上去）；没有就是一种颜色。isFlat：不管光，永远这个颜色。 */
    fun add(points: FloatArray, normals: FloatArray, faces: IntArray, color: Int = Color.WHITE, uvs: FloatArray? = null, isFlat: Boolean = false, isClear: Boolean = false, isDouble: Boolean = false) {
        val look = JSONObject().put("metallicFactor", 0).put("roughnessFactor", 1)
        if (uvs != null) {
            val white = Bitmap.createBitmap(4, 4, Bitmap.Config.ARGB_8888).apply { eraseColor(Color.WHITE) }
            val png = ByteArrayOutputStream().also { white.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
            images.put(JSONObject().put("bufferView", view(png)).put("mimeType", "image/png"))
            textures.put(JSONObject().put("source", images.length() - 1))
            look.put("baseColorTexture", JSONObject().put("index", textures.length() - 1))
        } else look.put("baseColorFactor", JSONArray(listOf(Color.red(color), Color.green(color), Color.blue(color)).map { (it / 255.0).pow(2.2) } + 1.0))
        val material = JSONObject().put("name", if (uvs != null) PAINT else "plain").put("pbrMetallicRoughness", look)
        if (isFlat) material.put("extensions", JSONObject().put("KHR_materials_unlit", JSONObject()))
        if (isClear) material.put("alphaMode", "BLEND")
        if (isDouble) material.put("doubleSided", true)
        materials.put(material)
        val parts = JSONObject().put("POSITION", floats(points, 3)).put("NORMAL", floats(normals, 3))
        uvs?.let { parts.put("TEXCOORD_0", floats(it, 2)) }
        val bytes = ByteBuffer.allocate(faces.size * 4).order(ByteOrder.LITTLE_ENDIAN).apply { asIntBuffer().put(faces) }.array()
        accessors.put(JSONObject().put("bufferView", view(bytes)).put("componentType", 5125).put("count", faces.size).put("type", "SCALAR"))
        primitives.put(JSONObject().put("attributes", parts).put("indices", accessors.length() - 1).put("material", materials.length() - 1))
    }

    /** 描边：往外撑一圈、翻过来的深色外壳。 */
    fun outline(points: FloatArray, normals: FloatArray, faces: IntArray, wide: Float) =
        add(FloatArray(points.size) { points[it] + normals[it] * wide }, normals, faces.copyOf().also { for (i in it.indices step 3) { val a = it[i + 1]; it[i + 1] = it[i + 2]; it[i + 2] = a } }, INK, isFlat = true)

    fun bytes(): ByteArray {
        while (data.size() % 4 != 0) data.write(0)
        val doc = JSONObject().put("asset", JSONObject().put("version", "2.0")).put("extensionsUsed", JSONArray(listOf("KHR_materials_unlit")))
            .put("scene", 0).put("scenes", JSONArray().put(JSONObject().put("nodes", JSONArray(listOf(0))))).put("nodes", JSONArray().put(JSONObject().put("mesh", 0)))
            .put("meshes", JSONArray().put(JSONObject().put("primitives", primitives))).put("materials", materials).put("accessors", accessors)
            .put("bufferViews", views).put("buffers", JSONArray().put(JSONObject().put("byteLength", data.size())))
        if (images.length() > 0) doc.put("images", images).put("textures", textures)
        var text = doc.toString().toByteArray()
        text += ByteArray((4 - text.size % 4) % 4) { ' '.code.toByte() }
        return ByteBuffer.allocate(28 + text.size + data.size()).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(0x46546C67).putInt(2).putInt(28 + text.size + data.size()).putInt(text.size).putInt(0x4E4F534A).put(text)
            .putInt(data.size()).putInt(0x004E4942).put(data.toByteArray()).array()
    }

    companion object {
        const val PAINT = "toy"
        private val INK = Color.parseColor("#2a2333")

        /** 她画好的东西鼓成立体的，正面就是她的画。最长的一边 size 米；什么都没画是 null。 */
        fun toy(paper: FoodPaper, brush: Bitmap?, size: Float): ByteArray? {
            return puffed(paper.mask(brush), size, paper.skip, hasEdge = true)
        }

        /** 一个剪影鼓成立体的。 */
        fun puffed(mask: FloatArray, size: Float, skip: Float, hasEdge: Boolean, isClear: Boolean = false, thin: Float = 0f): ByteArray? {
            val all = Core.puff(mask, size, skip, thin) ?: return null
            val n = all[0].toInt()
            val points = all.copyOfRange(3, 3 + n * 3)
            val normals = all.copyOfRange(3 + n * 3, 3 + n * 6)
            val uvs = all.copyOfRange(3 + n * 6, 3 + n * 8).also { for (i in 1 until it.size step 2) it[i] = 1 - it[i] } // glTF 的 v 从上往下
            val faces = IntArray(all[1].toInt()) { all[3 + n * 8 + it].toInt() }
            return Glb().apply { add(points, normals, faces, uvs = uvs, isFlat = isClear, isClear = isClear); if (hasEdge) outline(points, normals, faces, size * 0.02f) }.bytes()
        }

        /** 一垄土：几个压扁的圆球挨在一起，只做上半个。每个六个数：位置、三个方向多大。 */
        fun mound(balls: FloatArray, color: Int): ByteArray {
            val rows = 6
            val turns = 28
            val points = mutableListOf<Float>()
            val normals = mutableListOf<Float>()
            val faces = mutableListOf<Int>()
            for (b in balls.indices step 6) {
                val first = points.size / 3
                for (i in 0..rows) for (j in 0 until turns) {
                    val up = Math.PI / 2 * i / rows
                    val around = 2 * Math.PI * j / turns
                    val on = floatArrayOf((kotlin.math.cos(up) * kotlin.math.cos(around)).toFloat(), kotlin.math.sin(up).toFloat(), (kotlin.math.cos(up) * kotlin.math.sin(around)).toFloat())
                    val n = FloatArray(3) { on[it] / balls[b + 3 + it] }
                    val long = kotlin.math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2])
                    for (a in 0..2) { points += balls[b + a] + on[a] * balls[b + 3 + a]; normals += n[a] / long }
                }
                for (i in 0 until rows) for (j in 0 until turns) {
                    val a = first + i * turns + j
                    val c = first + i * turns + (j + 1) % turns
                    faces += listOf(a, a + turns, c, c, a + turns, c + turns)
                }
            }
            return Glb().apply { add(points.toFloatArray(), normals.toFloatArray(), faces.toIntArray(), color) }.bytes()
        }

        /** 小玩法里的球、盒子、别的形状：白的，什么颜色、多实由外面每帧说。 */
        fun ball(r: Float, isFlat: Boolean, isClear: Boolean) = Balls(12).apply { add(0f, 0f, 0f, r) }.let { b -> Glb().apply { add(b.points(), b.normals(), b.faces(), isFlat = isFlat, isClear = isClear) }.bytes() }

        fun box(w: Float, h: Float, d: Float, isFlat: Boolean, isClear: Boolean): ByteArray {
            val half = floatArrayOf(w / 2, h / 2, d / 2)
            val points = mutableListOf<Float>()
            val normals = mutableListOf<Float>()
            val faces = mutableListOf<Int>()
            for (axis in 0..2) for (side in listOf(1f, -1f)) {
                val first = points.size / 3
                val u = (axis + 1) % 3
                val v = (axis + 2) % 3
                for ((a, b) in listOf(-1f to -1f, 1f to -1f, 1f to 1f, -1f to 1f)) {
                    val p = FloatArray(3)
                    p[axis] = half[axis] * side; p[u] = half[u] * a * side; p[v] = half[v] * b
                    points += p.toList()
                    normals += FloatArray(3).also { it[axis] = side }.toList()
                }
                faces += listOf(first, first + 1, first + 2, first, first + 2, first + 3)
            }
            return Glb().apply { add(points.toFloatArray(), normals.toFloatArray(), faces.toIntArray(), isFlat = isFlat, isClear = isClear) }.bytes()
        }

        fun mesh(points: FloatArray, normals: FloatArray, faces: IntArray, isFlat: Boolean, isClear: Boolean) =
            Glb().apply { add(points, normals, faces, isFlat = isFlat, isClear = isClear) }.bytes()

        /** 一份 glb 里 names 那几样的三角形，世界里的坐标，九个数一个。只认我们自己导出的那种（没压缩、浮点的点）。 */
        fun triangles(all: ByteArray, names: Set<String>): Map<String, FloatArray> {
            val file = ByteBuffer.wrap(all).order(ByteOrder.LITTLE_ENDIAN)
            val size = file.getInt(12)
            val doc = JSONObject(String(all, 20, size))
            val data = 20 + size + 8
            val nodes = doc.getJSONArray("nodes")
            val accessors = doc.getJSONArray("accessors")
            val views = doc.getJSONArray("bufferViews")
            fun start(a: JSONObject) = data + views.getJSONObject(a.getInt("bufferView")).optInt("byteOffset") + a.optInt("byteOffset")
            val out = mutableMapOf<String, FloatArray>()
            fun walk(k: Int, base: FloatArray, into: MutableList<FloatArray>) {
                val node = nodes.getJSONObject(k)
                fun list(key: String, usual: FloatArray) = node.optJSONArray(key)?.let { a -> FloatArray(a.length()) { a.getDouble(it).toFloat() } } ?: usual
                val own = FloatArray(16)
                if (node.has("matrix")) list("matrix", own).copyInto(own) else {
                    val (x, y, z, w) = list("rotation", floatArrayOf(0f, 0f, 0f, 1f))
                    val s = list("scale", floatArrayOf(1f, 1f, 1f))
                    val t = list("translation", FloatArray(3))
                    floatArrayOf(
                        (1 - 2 * (y * y + z * z)) * s[0], 2 * (x * y + z * w) * s[0], 2 * (x * z - y * w) * s[0], 0f,
                        2 * (x * y - z * w) * s[1], (1 - 2 * (x * x + z * z)) * s[1], 2 * (y * z + x * w) * s[1], 0f,
                        2 * (x * z + y * w) * s[2], 2 * (y * z - x * w) * s[2], (1 - 2 * (x * x + y * y)) * s[2], 0f, t[0], t[1], t[2], 1f,
                    ).copyInto(own)
                }
                val m = FloatArray(16).also { android.opengl.Matrix.multiplyMM(it, 0, base, 0, own, 0) }
                if (node.has("mesh")) {
                    val parts = doc.getJSONArray("meshes").getJSONObject(node.getInt("mesh")).getJSONArray("primitives")
                    for (p in 0 until parts.length()) {
                        val part = parts.getJSONObject(p)
                        val points = accessors.getJSONObject(part.getJSONObject("attributes").getInt("POSITION"))
                        val from = start(points)
                        val stride = views.getJSONObject(points.getInt("bufferView")).optInt("byteStride", 12)
                        val faces = accessors.getJSONObject(part.optInt("indices", -1).takeIf { it >= 0 } ?: continue)
                        val first = start(faces)
                        val isWide = faces.getInt("componentType") == 5125
                        val n = faces.getInt("count")
                        val corners = FloatArray(n * 3)
                        for (i in 0 until n) {
                            val at = from + stride * if (isWide) file.getInt(first + i * 4) else file.getShort(first + i * 2).toInt() and 0xffff
                            val x = file.getFloat(at); val y = file.getFloat(at + 4); val z = file.getFloat(at + 8)
                            for (a in 0..2) corners[i * 3 + a] = m[a] * x + m[4 + a] * y + m[8 + a] * z + m[12 + a]
                        }
                        into += corners
                    }
                }
                node.optJSONArray("children")?.let { c -> for (i in 0 until c.length()) walk(c.getInt(i), m, into) }
            }
            val still = FloatArray(16).also { android.opengl.Matrix.setIdentityM(it, 0) }
            for (k in 0 until nodes.length()) {
                val name = nodes.getJSONObject(k).optString("name").takeIf { it in names } ?: continue
                val found = mutableListOf<FloatArray>()
                walk(k, still, found)
                out[name] = FloatArray(found.sumOf { it.size }).also { all -> var i = 0; for (one in found) { one.copyInto(all, i); i += one.size } }
            }
            return out
        }

        /** 从一份大的 glb 里只留一样东西：里面的数据不动，只换掉「画哪些」。 */
        fun only(all: ByteArray, name: String): ByteArray? {
            val size = ByteBuffer.wrap(all, 12, 4).order(ByteOrder.LITTLE_ENDIAN).int
            val doc = JSONObject(String(all, 20, size))
            val nodes = doc.getJSONArray("nodes")
            val k = (0 until nodes.length()).firstOrNull { nodes.getJSONObject(it).optString("name") == name } ?: return null
            // 不在画面里的节点 Filament 也会装进来，所以别的节点、别的形状都得真的拿掉
            val kept = mutableListOf(k)
            var at = 0
            while (at < kept.size) nodes.getJSONObject(kept[at++]).optJSONArray("children")?.let { a -> for (i in 0 until a.length()) kept += a.getInt(i) }
            val meshes = doc.getJSONArray("meshes")
            val used = kept.mapNotNull { nodes.getJSONObject(it).optInt("mesh", -1).takeIf { it >= 0 } }.distinct()
            doc.put("nodes", JSONArray(kept.map { old ->
                nodes.getJSONObject(old).apply {
                    remove("skin")
                    if (has("mesh")) put("mesh", used.indexOf(getInt("mesh")))
                    optJSONArray("children")?.let { a -> put("children", JSONArray(List(a.length()) { kept.indexOf(a.getInt(it)) })) }
                }
            }))
            doc.put("meshes", JSONArray(used.map(meshes::getJSONObject)))
            doc.remove("skins")
            doc.put("scenes", JSONArray().put(JSONObject().put("nodes", JSONArray(listOf(0))))).put("scene", 0)
            doc.remove("animations")
            var text = doc.toString().toByteArray()
            text += ByteArray((4 - text.size % 4) % 4) { ' '.code.toByte() }
            val rest = all.size - 20 - size
            return ByteBuffer.allocate(20 + text.size + rest).order(ByteOrder.LITTLE_ENDIAN).putInt(0x46546C67).putInt(2).putInt(20 + text.size + rest)
                .putInt(text.size).putInt(0x4E4F534A).put(text).put(all, 20 + size, rest).array()
        }

        /** 平放在地上的一团光，边上慢慢淡掉；多亮由外面每帧说。 */
        fun halo(wide: Float, deep: Float = wide): ByteArray {
            val r = wide / 2
            val d = deep / 2
            return Glb().apply {
                add(floatArrayOf(-r, 0f, -d, r, 0f, -d, r, 0f, d, -r, 0f, d), FloatArray(12) { if (it % 3 == 1) 1f else 0f }, intArrayOf(0, 2, 1, 0, 3, 2),
                    uvs = floatArrayOf(0f, 0f, 1f, 0f, 1f, 1f, 0f, 1f), isFlat = true, isClear = true)
            }.bytes()
        }

        /** 那团光的样子，浓淡和 iPad 的 Mood.light 一样。颜色不预先乘透明，材质自己会乘。 */
        fun light(color: Int): Bitmap = Bitmap.createBitmap(LIGHT, LIGHT, Bitmap.Config.ARGB_8888).also {
            it.isPremultiplied = false
            it.setPixels(IntArray(LIGHT * LIGHT) { i ->
                val r = kotlin.math.hypot(i % LIGHT + 0.5f - LIGHT / 2, i / LIGHT + 0.5f - LIGHT / 2) / (LIGHT / 2)
                val a = when {
                    r < 0.45f -> 1 - 0.25f * r / 0.45f
                    r < 0.7f -> 0.75f - 0.45f * (r - 0.45f) / 0.25f
                    else -> 0.3f * maxOf(0f, 1 - (r - 0.7f) / 0.3f)
                }
                Color.argb((255 * a).toInt(), Color.red(color), Color.green(color), Color.blue(color))
            }, 0, LIGHT, 0, 0, LIGHT, LIGHT)
        }
        private const val LIGHT = 128

        /** 一朵胖乌云，有脸，不吓人。数字照着 iPad 的 WishScene.makeCloud。 */
        fun cloud(): ByteArray {
            val body = Balls(14)
            for ((x, y, z, r) in listOf(
                floatArrayOf(0f, 0.08f, 0f, 0.46f), floatArrayOf(-0.48f, -0.04f, 0f, 0.33f), floatArrayOf(0.5f, -0.03f, 0f, 0.35f), floatArrayOf(-0.24f, 0.26f, -0.05f, 0.33f),
                floatArrayOf(0.28f, 0.24f, -0.05f, 0.34f), floatArrayOf(0f, -0.1f, 0.05f, 0.38f), floatArrayOf(-0.78f, -0.12f, 0f, 0.2f), floatArrayOf(0.82f, -0.1f, 0f, 0.21f),
            )) body.add(x, y, z, r)
            val ink = Balls(6)
            val blush = Balls(6)
            for (side in listOf(-1, 1)) {
                ink.add(side * 0.15f, 0.1f, 0.45f, 0.045f)
                blush.add(side * 0.27f, 0f, 0.41f, 0.06f, 0.4f)
            }
            for (k in 0..24) { // 嘴：一串挨得很紧的小点连成一条笑的弧线
                val a = PI * (1 + k / 24.0)
                ink.add((cos(a) * 0.065).toFloat(), (0.05 + sin(a) * 0.065).toFloat(), 0.47f, 0.013f)
            }
            return Glb().apply {
                add(body.points(), body.normals(), body.faces(), Color.parseColor("#8790ad"))
                outline(body.points(), body.normals(), body.faces(), 0.018f)
                add(ink.points(), ink.normals(), ink.faces(), INK, isFlat = true)
                add(blush.points(), blush.normals(), blush.faces(), Color.parseColor("#f2a0b5"), isFlat = true)
            }.bytes()
        }
    }

    /** 一堆球。 */
    private class Balls(private val rings: Int) {
        private val points = ArrayList<Float>()
        private val normals = ArrayList<Float>()
        private val faces = ArrayList<Int>()
        fun points() = points.toFloatArray()
        fun normals() = normals.toFloatArray()
        fun faces() = faces.toIntArray()

        fun add(x: Float, y: Float, z: Float, r: Float, deep: Float = 1f) {
            val first = points.size / 3
            val wide = rings * 2
            for (i in 0..rings) for (j in 0..wide) {
                val a = PI * i / rings
                val b = 2 * PI * j / wide
                val n = floatArrayOf((sin(a) * sin(b)).toFloat(), cos(a).toFloat(), (sin(a) * cos(b)).toFloat())
                points += listOf(x + n[0] * r, y + n[1] * r, z + n[2] * r * deep)
                normals += n.toList()
                if (i == rings || j == wide) continue
                val k = first + i * (wide + 1) + j
                faces += listOf(k, k + wide + 1, k + 1, k + 1, k + wide + 1, k + wide + 2)
            }
        }
    }
}
