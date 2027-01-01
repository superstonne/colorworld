package com.colorworld.app

import android.app.ActivityManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.opengl.Matrix
import android.util.Log
import com.google.android.filament.Box
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndexBuffer
import com.google.android.filament.Material
import com.google.android.filament.MaterialInstance
import com.google.android.filament.RenderableManager
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.VertexBuffer
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** 会长的草、小花、树叶。长在哪由内容包的 lush.json、lush.bin 给，颜色从孩子的画上取；怎么伸、怎么晃在 android/materials/plant.mat，和 iPad 是同一套算法。 */
class Lush(private val context: Context, private val world: String, private val engine: Engine, private val scene: Scene, private val plot: FloatArray?) {
    /** 画多少：iPad 的「中」和「低」两档。grass、bloom 是种几成。 */
    private class Plenty(val grass: Float, val bloom: Float, val thick: Float, val isFolded: Boolean, val isRich: Boolean)

    private val plenty: Plenty = run {
        if (isLow(context)) Plenty(0.32f, 0.15f, 2.6f, isFolded = false, isRich = false) else Plenty(0.75f, 0.8f, 1.9f, isFolded = true, isRich = true)
    }

    /** 种好的一块，还没交给显卡。 */
    class Sprig(val kind: Int, val paper: String, val follow: String?, val points: ByteBuffer, val corners: ByteBuffer, val low: FloatArray, val high: FloatArray)
    class Kit(val plan: JSONObject, val clouds: ByteBuffer, val cloudsWide: Int, val sprigs: List<Sprig>, val ground: ByteBuffer, val groundSide: Int, val light: ByteBuffer, val lightWide: Int, val lightHigh: Int)

    private class Bed(val sprig: Sprig, val entity: Int, val look: MaterialInstance, val points: VertexBuffer, val corners: IndexBuffer) {
        var isIn = false
        var back: FloatArray? = null
    }
    private val beds = mutableListOf<Bed>()
    /** 每张画活过来几成。 */
    private val alive = mutableMapOf<String, Float>()
    private var material: Material? = null
    private var ground: Texture? = null
    private var light: Texture? = null
    private var clock = 0f
    /** 还留前几成，太卡就少画一些，见 Ease.kt。 */
    var keep = WHOLE
    val isSparse get() = !plenty.isRich
    private val animals = FloatArray(64)

    // MARK: 种（在后台做）

    /** 读文件、种好。没有这几个文件的世界是 null。 */
    fun grow(): Kit? {
        val folder = "content/worlds/$world"
        val plan = JSONObject(read("$folder/lush.json")?.decodeToString() ?: return null)
        val bin = read("$folder/lush.bin") ?: return null
        val side = plan.getInt("shorePixels")
        val start = side * side
        if (bin.size != start + plan.getInt("records") * RECORD) return null.also { Log.e(WorldView.TAG, "lush.bin 不对") }
        val patches = plan.getJSONArray("patches")
        val groups = (0 until patches.length()).map(patches::getJSONObject).groupBy { "${it.getString("kind")} ${it.getString("paper")}" }
        val sprigs = groups.values.mapNotNull { plant(it, bin, start) }
        val land = pixels("$folder/lush-ground.png") ?: return null
        val sun = pixels("$folder/light.png") ?: return null
        val sky = clouds(pixels("$folder/lush-clouds.jpg", if (plenty.isRich) 1536 else 1024) ?: return null)
        return Kit(plan, sky.first, sky.second, sprigs, shore(land, bin, side), land.width, raw(land = sun), sun.width, sun.height)
    }

    private fun read(path: String) = try { context.assets.open(path).use { it.readBytes() } } catch (_: java.io.IOException) { null }
    /** least：大图可以缩小着读，但不小于这么宽。 */
    private fun pixels(path: String, least: Int = 0): Bitmap? = read(path)?.let {
        val how = BitmapFactory.Options().apply { inPremultiplied = false; inScaled = false }
        if (least > 0) {
            how.inJustDecodeBounds = true
            BitmapFactory.decodeByteArray(it, 0, it.size, how)
            how.inJustDecodeBounds = false
            how.inSampleSize = max(1, how.outWidth / least)
        }
        BitmapFactory.decodeByteArray(it, 0, it.size, how)
    }

    /** 云图：上半张是颜色（已经乘过厚度），下半张是多厚，合成一张带厚度的。 */
    private fun clouds(all: Bitmap): Pair<ByteBuffer, Int> {
        val wide = all.width
        val from = IntArray(wide * wide).also { all.getPixels(it, 0, wide, 0, 0, wide, wide) }
        val half = wide * (wide / 2)
        val out = ByteArray(half * 4)
        for (i in 0 until half) {
            out[i * 4] = (from[i] shr 16).toByte()
            out[i * 4 + 1] = (from[i] shr 8).toByte()
            out[i * 4 + 2] = from[i].toByte()
            out[i * 4 + 3] = (from[half + i] shr 8).toByte()
        }
        return room(out.size).put(out).apply { flip() } to wide
    }

    private fun raw(land: Bitmap): ByteBuffer = room(land.width * land.height * 4).also { land.copyPixelsToBuffer(it); it.flip() }

    /** 一片草、一朵花、一片叶子的样子：每个点在哪、是第几片。和 LushMesh.swift 的 Shape 一样。 */
    private class Shape(val points: List<FloatArray>, val corners: IntArray)

    private fun shape(kind: Int): Shape {
        val points = mutableListOf<FloatArray>()
        val corners = mutableListOf<Int>()
        fun add(part: Int, link: List<Int>, vararg at: Pair<Float, Float>) {
            corners += link.map { it + points.size }
            points += at.map { floatArrayOf(it.first, it.second, part.toFloat()) }
        }
        when (kind) {
            GRASS -> for (blade in 0..4 step 2) add(blade, listOf(0, 1, 2), -1f to 0f, 1f to 0f, 0f to 1f)
            BLOOM -> {
                for (k in 0 until 5) {
                    val a = k / 5f * 2 * PI
                    fun at(r: Float, d: Float) = cos(a + d) * r to sin(a + d) * r
                    add(0, listOf(0, 1, 2, 0, 2, 3, 0, 3, 4), 0f to 0f, at(0.72f, -0.5f), at(1f, -0.17f), at(1f, 0.17f), at(0.72f, 0.5f))
                }
                add(1, (0 until 6).flatMap { listOf(0, 1 + it, 1 + (it + 1) % 6) }, 0f to 0f, *Array(6) { cos(it * PI / 3) * 0.32f to sin(it * PI / 3) * 0.32f })
                add(2, listOf(0, 1, 2), -0.12f to 0f, 0.12f to 0f, 0f to 1f)
            }
            else -> if (plenty.isFolded) add(0, listOf(0, 1, 3, 0, 3, 2), 0f to 0f, -0.34f to 0.45f, 0.34f to 0.45f, 0f to 1f)
            else add(0, listOf(0, 1, 2), -0.34f to 0.15f, 0.34f to 0.15f, 0f to 1f)
        }
        return Shape(points, corners.toIntArray())
    }

    /** 同一张画上的同一种合成一块，一次画完。跟着不同的树晃的分开。 */
    private fun plant(patches: List<JSONObject>, bin: ByteArray, start: Int): Sprig? {
        val kind = KINDS.indexOf(patches[0].getString("kind"))
        if (kind < 0) return null
        val share = when (kind) { GRASS -> plenty.grass; BLOOM -> plenty.bloom; else -> 1f }
        val shape = shape(kind)
        val counts = patches.map { (it.getInt("count") * share).toInt() }
        val all = counts.sum()
        if (all == 0) return null
        val from = ByteBuffer.wrap(bin).order(ByteOrder.LITTLE_ENDIAN)
        val points = room(all * shape.points.size * STRIDE)
        val corners = room(all * shape.corners.size * 4)
        val low = floatArrayOf(1e9f, 1e9f, 1e9f)
        val high = floatArrayOf(-1e9f, -1e9f, -1e9f)
        var n = 0
        patches.forEachIndexed { k, patch ->
            for (i in 0 until counts[k]) {
                val o = start + (patch.getInt("first") + i) * RECORD
                fun word(j: Int) = (from.getShort(o + j * 2).toInt() and 0xffff) / 65535f
                val root = FloatArray(3) { (word(it) - 0.5f) * 16 }
                if (plot != null && kind != LEAF && root[0] > plot[0] && root[0] < plot[2] && root[2] > plot[1] && root[2] < plot[3]) continue // 翻好的土里不长草
                for (a in 0..2) { low[a] = min(low[a], root[a]); high[a] = max(high[a], root[a]) }
                val extra = bin[o + 10].toInt() and 255
                val more = if (extra == 0 || kind == BLOOM) 0f else if (kind == GRASS) 10f else 10f * (extra + 1)
                for (p in shape.points) {
                    points.putFloat(root[0]).putFloat(root[1]).putFloat(root[2])
                    points.put(bin[o + 13]).put(bin[o + 14]).put(bin[o + 15]).put(0)
                    points.put(bin[o + 11]).put((p[2] / 4 * 255).toInt().toByte()).put(bin[o + 12]).put((i * 255 / counts[k]).toByte())
                    points.putFloat(word(3)).putFloat(word(4)).putFloat(p[0] + more).putFloat(p[1])
                }
                for (c in shape.corners) corners.putInt(n * shape.points.size + c)
                n++
            }
        }
        points.flip()
        corners.flip()
        return Sprig(kind, patches[0].getString("paper"), patches[0].optString("follow").ifEmpty { null }, points, corners, low, high)
    }

    /** 地面图：红是离岸多远（从小图放大），绿蓝 a 是 lush-ground.png 的红绿蓝。同 LushAir.ground。 */
    private fun shore(land: Bitmap, bin: ByteArray, side: Int): ByteBuffer {
        val wide = land.width
        val from = IntArray(wide * wide).also { land.getPixels(it, 0, wide, 0, 0, wide, wide) }
        val out = ByteArray(wide * wide * 4)
        for (y in 0 until wide) for (x in 0 until wide) {
            val u = ((x + 0.5f) * side / wide - 0.5f).coerceIn(0f, side - 1.001f)
            val v = ((y + 0.5f) * side / wide - 0.5f).coerceIn(0f, side - 1.001f)
            val k = v.toInt() * side + u.toInt()
            fun at(j: Int) = (bin[j].toInt() and 255).toFloat()
            val a = at(k) + (at(k + 1) - at(k)) * (u % 1)
            val b = at(k + side) + (at(k + side + 1) - at(k + side)) * (u % 1)
            val c = from[y * wide + x]
            val o = (y * wide + x) * 4
            out[o] = (a + (b - a) * (v % 1) + 0.5f).toInt().toByte()
            out[o + 1] = (c shr 16).toByte()
            out[o + 2] = (c shr 8).toByte()
            out[o + 3] = c.toByte()
        }
        return room(out.size).put(out).apply { flip() }
    }

    private fun room(size: Int) = ByteBuffer.allocateDirect(size).order(ByteOrder.nativeOrder())

    // MARK: 放进画面（在画图的线上）

    fun open(kit: Kit) {
        material = material("plant")
        clouds = texture(kit.clouds, kit.cloudsWide, kit.cloudsWide / 2)
        ground = texture(kit.ground, kit.groundSide, kit.groundSide)
        light = texture(kit.light, kit.lightWide, kit.lightHigh)
        coats.forEach { it.look.setParameter("light", light!!, NEAR) }
    }

    private fun texture(bytes: ByteBuffer, wide: Int, high: Int) =
        Texture.Builder().width(wide).height(high).levels(1).sampler(Texture.Sampler.SAMPLER_2D).format(Texture.InternalFormat.RGBA8).build(engine)
            .also { it.setImage(engine, 0, Texture.PixelBufferDescriptor(bytes, Texture.Format.RGBA, Texture.Type.UBYTE)) }

    private fun material(name: String): Material? {
        val bytes = read("materials/$name.filamat") ?: return null.also { Log.e(WorldView.TAG, "没有材质 $name") }
        return Material.Builder().payload(room(bytes.size).put(bytes).apply { flip() }, bytes.size).build(engine).also {
            made += it
            // 先让显卡把画法备好：不然第一次用到（她涂好第一样、草长出来）的那一下，画面会停住
            brewing++
            it.compile(Material.CompilerPriorityQueue.HIGH, KINDS_OF_USE, hand) { brewing-- }
        }
    }
    private val made = mutableListOf<Material>()
    private val hand = android.os.Handler(android.os.Looper.getMainLooper())
    private var brewing = 0
    /** 画法都备好了。 */
    val isBrewed get() = brewing == 0
    private var clouds: Texture? = null

    /** 换了画法的一处：河、池塘、天空、云海。没活过来的时候用原来的。 */
    private class Skin(val id: String, val shape: Int, val part: Int, val old: MaterialInstance, val look: MaterialInstance, val grain: Float) {
        var hasPaper = false
        var isOn = false
    }
    private val waters = mutableListOf<Skin>()
    private val skies = mutableListOf<Skin>()
    private var ink: Texture? = null
    private var mine = FloatArray(4)
    /** 整个世界活过来几成：涂到六成就全活了，天空和云海跟着它亮起来。 */
    private var life = 0f

    /** 布景里的水、天空、云海换上会动的画法。paper 给出一样东西现在的画。 */
    fun dress(asset: FilamentAsset, plan: JSONObject, paper: (String) -> Texture?) {
        val shapes = engine.renderableManager
        val wet = plan.getJSONArray("water").let { a -> List(a.length()) { a.getString(it) } }
        val sky = plan.optString("sky")
        val water = material("water")
        val heaven = material("sky")
        val below = material("sea")
        val near = TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE)
        val round = TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.REPEAT)
        val grains = plan.getJSONObject("grain")
        for (e in asset.renderableEntities) {
            val one = shapes.getInstance(e)
            for (k in 0 until shapes.getPrimitiveCount(one)) {
                val old = shapes.getMaterialInstanceAt(one, k)
                val id = old.name.removePrefix("paint_")
                val base = id.trimEnd { it.isDigit() }
                val isWet = old.name.startsWith("paint_") && base in wet
                val isSky = old.name == "paint_$sky"
                val from = (if (isWet) water else if (isSky) heaven else if (old.name == plan.optString("sea")) below else null) ?: continue
                val look = from.createInstance(old.name) // 名字不变，点到它还认得是谁
                look.setParameter("clouds", clouds!!, round)
                if (isWet) {
                    look.setParameter("ground", ground!!, near)
                    look.setParameter("light", light!!, near)
                }
                val skin = Skin(id, e, k, old, look, grains.optDouble(base, grains.optDouble("usual", 0.6)).toFloat())
                (if (isWet) waters else skies) += skin
                if (from === below) skin.hasPaper = true
                if (isSky) stain(null)
                paper(id)?.let { dye(skin, it) }
            }
        }
    }

    private fun dye(skin: Skin, paper: Texture) {
        skin.hasPaper = true
        skin.look.setParameter("paper", paper, TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE))
    }

    /** 她在天空上涂了哪里：和没涂时的底图比一比就知道。同 iPad 的 LushSkyInk。 */
    fun sky(page: Bitmap, base: Bitmap) {
        fun cells(b: Bitmap) = IntArray(SKY_WIDE * SKY_HIGH).also { Bitmap.createScaledBitmap(b, SKY_WIDE, SKY_HIGH, true).getPixels(it, 0, SKY_WIDE, 0, 0, SKY_WIDE, SKY_HIGH) }
        // 一半一半地缩，细的一笔也留得住
        var small = page
        while (small.width >= SKY_WIDE * 4) small = Bitmap.createScaledBitmap(small, small.width / 2, small.height / 2, true)
        val now = cells(small)
        val was = cells(base)
        val out = room(now.size * 4)
        val sum = FloatArray(4)
        for (i in now.indices) {
            val b = FloatArray(3) { (was[i] shr (16 - it * 8) and 255) / 255f }
            val d = FloatArray(3) { (now[i] shr (16 - it * 8) and 255) / 255f - b[it] }
            val far = d.maxOf { kotlin.math.abs(it) }
            val a = if (far > 0.012f) min((far - 0.012f) / (0.25f - 0.012f), 1f) else 0f
            for (k in 0..2) {
                val c = if (a > 0) (b[k] + d[k] / max(a, 0.05f)).coerceIn(0f, 1f) * a else 0f
                sum[k] += c
                out.put((c * 255 + 0.5f).toInt().toByte())
            }
            sum[3] += a
            out.put((a * 255 + 0.5f).toInt().toByte())
        }
        out.flip()
        mine = if (sum[3] > 0) floatArrayOf(sum[0] / sum[3], sum[1] / sum[3], sum[2] / sum[3], sum[3] / now.size) else FloatArray(4)
        stain(out)
    }
    private var drops: ByteBuffer? = null

    /** 长毛的小动物：毛、毛底下的皮、眼珠。 */
    private val coats = mutableListOf<Skin>()
    private val cloths = mutableMapOf<String, Material?>()
    /** 光还没读好时先当哪里都亮。 */
    private val bright by lazy { texture(room(16).apply { repeat(16) { put(-1) }; flip() }, 2, 2) }

    /** 模型装好了，毛、皮、眼珠换上各自的画法。不长毛的什么也不做。 */
    fun groom(asset: FilamentAsset, id: String) {
        val shapes = engine.renderableManager
        for (e in asset.renderableEntities) {
            val one = shapes.getInstance(e)
            val parts = (0 until shapes.getPrimitiveCount(one)).map { shapes.getMaterialInstanceAt(one, it) }
            if (parts.none { it.name == "fur" }) continue
            parts.forEachIndexed { k, old ->
                val kind = if (old.name == "paint_$id") "pelt" else old.name
                if (kind != "pelt" && kind != "fur" && kind != "eye") return@forEachIndexed
                val from = cloths.getOrPut(kind) { material(kind) } ?: return@forEachIndexed
                val look = from.createInstance("paint_$id") // 点到毛也是点到它
                look.setParameter("light", light ?: bright, NEAR)
                look.setParameter("paper", bright, NEAR)
                coats += Skin(id, e, k, old, look, 0f)
                shapes.setMaterialInstanceAt(one, k, look)
            }
        }
    }

    /** 一处描边。id 是它描的东西，空的是岛和云这些不能涂的；soft 是没涂时退到后面几成。 */
    private class Line(val id: String?, val shape: Int, val part: Int, val old: MaterialInstance, val look: MaterialInstance, val soft: Float) { var warm = 0f }
    private val lines = mutableListOf<Line>()
    private val pen by lazy { material("ink") }

    /** 模型装好了，描边换成会变细变暖的。actor 是哪只小动物，布景是 null。 */
    fun trace(asset: FilamentAsset, actor: String?) {
        val shapes = engine.renderableManager
        for (e in asset.renderableEntities) {
            val one = shapes.getInstance(e)
            val parts = (0 until shapes.getPrimitiveCount(one)).map { shapes.getMaterialInstanceAt(one, it) }
            val id = actor ?: parts.firstOrNull { it.name.startsWith("paint_") }?.name?.removePrefix("paint_")
            parts.forEachIndexed { k, old ->
                if (old.name != "ink") return@forEachIndexed
                val look = (pen ?: return).createInstance("ink")
                lines += Line(id, e, k, old, look, if (actor == null) 1f else 0.5f)
                look.setParameter("line", BOLD, 0f, 0f, 0f)
                shapes.setMaterialInstanceAt(one, k, look)
            }
        }
    }

    /** 模型要拿走了：它的描边不用再管。 */
    fun forget(asset: FilamentAsset) {
        val gone = lines.filter { it.shape in asset.entities }
        lines -= gone.toSet()
        for (one in gone) {
            engine.renderableManager.run { setMaterialInstanceAt(getInstance(one.shape), one.part, one.old) }
            engine.destroyMaterialInstance(one.look)
        }
    }

    /** 穿上了哪几类衣服（每类一位，次序同 Wear.Slot）：压在底下的毛收起来。 */
    fun tuck(id: String, worn: Int) = coats.filter { it.id == id && it.look.material.hasParameter("worn") }.forEach { it.look.setParameter("worn", worn.toFloat()) }

    private fun draw(dt: Float, awake: Set<String>) {
        for (one in lines) {
            one.warm = if (one.id == null) life else (one.warm + if (one.id in awake) dt / 1.8f else -dt / 0.9f).coerceIn(0f, 1f)
            val warm = smooth(one.warm)
            val wide = BOLD + (SOFT - BOLD) * one.soft
            one.look.setParameter("line", wide + (WARM - wide) * warm, one.soft * (1 - warm), warm, 0f)
            one.look.hour(one.id)
        }
    }

    private fun stain(bytes: ByteBuffer?) {
        if (bytes != null) drops = bytes
        if (skies.isEmpty()) return
        val new = texture((drops ?: room(SKY_WIDE * SKY_HIGH * 4)).duplicate(), SKY_WIDE, SKY_HIGH)
        val smooth = TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE)
        skies.filter { it.id == "sky" || it.old.name.startsWith("paint_") }.forEach { it.look.setParameter("ink", new, smooth) }
        ink?.let(engine::destroyTexture)
        ink = new
    }

    private fun wear(skin: Skin, isOn: Boolean) {
        if (isOn == skin.isOn) return
        skin.isOn = isOn
        engine.renderableManager.run { setMaterialInstanceAt(getInstance(skin.shape), skin.part, if (isOn) skin.look else skin.old) }
    }

    /** 种下一块。paper 是它取颜色的那张画。 */
    fun plant(one: Sprig, paper: Texture?) {
        val material = material ?: return
        val look = material.createInstance()
        val smooth = TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE)
        look.setParameter("ground", ground!!, smooth)
        look.setParameter("light", light!!, smooth)
        look.setParameter("kind", one.kind)
        val count = one.points.remaining() / STRIDE
        val points = VertexBuffer.Builder().vertexCount(count).bufferCount(1)
            .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, STRIDE)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM0, 0, VertexBuffer.AttributeType.BYTE4, 12, STRIDE).normalized(VertexBuffer.VertexAttribute.CUSTOM0)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM2, 0, VertexBuffer.AttributeType.UBYTE4, 16, STRIDE).normalized(VertexBuffer.VertexAttribute.CUSTOM2)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM3, 0, VertexBuffer.AttributeType.FLOAT2, 20, STRIDE)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM1, 0, VertexBuffer.AttributeType.FLOAT2, 28, STRIDE).build(engine)
        points.setBufferAt(engine, 0, one.points)
        val corners = IndexBuffer.Builder().indexCount(one.corners.remaining() / 4).bufferType(IndexBuffer.Builder.IndexType.UINT).build(engine)
        corners.setBuffer(engine, one.corners)
        val entity = EntityManager.get().create()
        // 点都在根上，画的时候才伸出去：四周多留一点
        val box = Box(FloatArray(3) { (one.low[it] + one.high[it]) / 2 }, FloatArray(3) { (one.high[it] - one.low[it]) / 2 + 0.4f })
        RenderableManager.Builder(1).geometry(0, RenderableManager.PrimitiveType.TRIANGLES, points, corners).material(0, look)
            .boundingBox(box).castShadows(false).receiveShadows(false).build(engine, entity)
        engine.transformManager.create(entity)
        beds += Bed(one, entity, look, points, corners).also { bed -> paper?.let { dye(bed, it) } }
    }

    private fun dye(bed: Bed, paper: Texture) = bed.look.setParameter("paper", paper,
        TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE))

    /** 她换了颜色。 */
    fun dye(id: String, paper: Texture) {
        beds.filter { it.sprig.paper == id }.forEach { dye(it, paper) }
        (waters + skies + coats).filter { it.id == id }.forEach { dye(it, paper) }
    }

    /** 点到草，就是点到它长在上面的那样东西。 */
    fun owner(entity: Int) = beds.firstOrNull { it.entity == entity }?.sprig?.paper

    /** 是不是地上的草和花（树叶不算）：点到它们，多半是想点后面的小动物。 */
    fun isLow(entity: Int) = beds.any { it.entity == entity && it.sprig.kind != LEAF }

    // MARK: 每一帧

    /** 第 i 只小动物在哪、多宽、多高。 */
    fun foot(i: Int, x: Float, y: Float, z: Float, wide: Float, tall: Float, swims: Boolean) {
        if (i >= 8) return
        animals[i * 8] = x; animals[i * 8 + 1] = y; animals[i * 8 + 2] = z; animals[i * 8 + 3] = max(wide / 2, 0.06f)
        animals[i * 8 + 4] = tall
        animals[i * 8 + 5] = if (swims) 1f else 0f
    }

    /** 从第几个起没有人踩着。 */
    fun bare(from: Int) { for (i in from until 8) { animals[i * 8 + 1] = -99f; animals[i * 8 + 3] = 0.06f } }

    init { for (i in 0 until 8) { animals[i * 8 + 1] = -99f; animals[i * 8 + 3] = 0.06f } }

    // MARK: 白天黑夜

    /** 夜里几成、晚霞几成。 */
    private var night = 0f
    private var dusk = 0f
    private var share = 0f
    /** share 这个世界活过来几成：越多萤火虫越多。 */
    fun hour(night: Float, glow: Float, share: Float) { this.night = night; dusk = glow; this.share = share }
    /** id 是哪样东西：月亮、星星夜里不变暗。 */
    private fun MaterialInstance.hour(id: String?) = setParameter("hour", night, dusk, if (id != null && glowsOwn(id)) 1f else 0f, 0f)

    /** 星星、月亮的光晕、萤火虫：一整块，天黑了才放进画面。 */
    private class Glow(val entity: Int, val look: MaterialInstance, val points: VertexBuffer, val corners: IndexBuffer) { var isIn = false }
    private var glow: Glow? = null

    /** moon 是月亮在哪、多大（米，0 是画面里没有月亮，自己亮一轮）。 */
    fun openNight(moon: FloatArray?) {
        val material = material("glow") ?: return
        val spots = mutableListOf<FloatArray>() // 位置、多大、哪一种、第几个
        fun part(x: Float) = x - kotlin.math.floor(x)
        for (k in 0 until 3) for (i in 0 until 26) {
            val n = (i * 3 + k).toFloat()
            fun roll(by: Float) = part(sin(n * by + 4.1f) * 43758.547f)
            val a = roll(12.9898f) * 2 * PI
            val high = -0.5f + 1.45f * roll(78.233f)
            spots += floatArrayOf(cos(a) * cos(high) * 50, sin(high) * 50, sin(a) * cos(high) * 50, 0.35f + 0.55f * roll(39.425f), 0f, k.toFloat())
        }
        moon?.let { m ->
            val far = kotlin.math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
            val back = if (m[3] > 0) 1 + 1 / far else 1f // 退到月亮后面一点，光从它身后透出来
            spots += floatArrayOf(m[0] * back, m[1] * back, m[2] * back, if (m[3] > 0) m[3] * 2.6f else 5f, 1f, 0f)
            if (m[3] == 0f) spots += floatArrayOf(m[0], m[1], m[2], 1.9f, 2f, 0f)
        }
        for (k in 0 until FLIES) {
            val a = k * 2.39996f
            val r = 1.2f + 3.6f * (k + 0.5f) / FLIES
            spots += floatArrayOf(cos(a) * r, 0.45f + (k % 4) * 0.22f, sin(a) * r, 0.13f, 3f, k.toFloat())
        }
        val points = room(spots.size * 4 * 36)
        val corners = room(spots.size * 6 * 4)
        spots.forEachIndexed { i, s ->
            for ((x, y) in listOf(-1f to -1f, 1f to -1f, 1f to 1f, -1f to 1f)) floatArrayOf(s[0], s[1], s[2], x, y, s[3], 0f, s[4], s[5]).forEach(points::putFloat)
            for (c in intArrayOf(0, 1, 2, 0, 2, 3)) corners.putInt(i * 4 + c)
        }
        points.flip()
        corners.flip()
        val all = VertexBuffer.Builder().vertexCount(spots.size * 4).bufferCount(1)
            .attribute(VertexBuffer.VertexAttribute.POSITION, 0, VertexBuffer.AttributeType.FLOAT3, 0, 36)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM0, 0, VertexBuffer.AttributeType.FLOAT4, 12, 36)
            .attribute(VertexBuffer.VertexAttribute.CUSTOM1, 0, VertexBuffer.AttributeType.FLOAT2, 28, 36).build(engine)
        all.setBufferAt(engine, 0, points)
        val links = IndexBuffer.Builder().indexCount(spots.size * 6).bufferType(IndexBuffer.Builder.IndexType.UINT).build(engine)
        links.setBuffer(engine, corners)
        val look = material.createInstance()
        val entity = EntityManager.get().create()
        RenderableManager.Builder(1).geometry(0, RenderableManager.PrimitiveType.TRIANGLES, all, links).material(0, look)
            .boundingBox(Box(floatArrayOf(0f, 0f, 0f), floatArrayOf(60f, 60f, 60f))).culling(false).castShadows(false).receiveShadows(false).build(engine, entity)
        engine.transformManager.create(entity)
        glow = Glow(entity, look, all, links)
    }

    private var twinkle = 0f
    private fun shine(dt: Float, isStill: Boolean) {
        val one = glow ?: return
        val dark = smooth(((night - 0.35f) / 0.65f).coerceIn(0f, 1f))
        val isOn = dark > 0
        if (isOn != one.isIn) {
            one.isIn = isOn
            if (isOn) scene.addEntity(one.entity) else scene.removeEntity(one.entity)
            Log.i(WorldView.TAG, if (isOn) "天黑了" else "天亮了")
        }
        if (!isOn) return
        twinkle += min(dt, 0.1f)
        one.look.setParameter("look", dark, twinkle, 5 + (FLIES - 5) * share, if (isStill) 0f else 1f)
    }

    /** awake 是涂好了的；tree 给出一样东西在布景里的实体，叶子跟着它晃。 */
    fun step(dt: Float, awake: Set<String>, still: List<String>, eye: FloatArray, isStill: Boolean, tree: (String) -> Int?) {
        draw(dt, awake)
        shine(dt, isStill)
        coats.forEach { it.look.setParameter("eye", eye[0], eye[1], eye[2], 0f); it.look.hour(null) }
        if (clouds == null) return
        if (!isStill) clock += min(dt, 0.1f)
        val moves = engine.transformManager
        for (id in still) alive[id] = ((alive[id] ?: 0f) + (if (id in awake) dt / 1.8f else -dt / 0.9f)).coerceIn(0f, 1f)
        for (bed in beds) {
            val t = alive[bed.sprig.paper] ?: 0f
            val isOn = t > 0
            if (isOn != bed.isIn) {
                bed.isIn = isOn
                if (isOn) scene.addEntity(bed.entity) else scene.removeEntity(bed.entity)
            }
            if (!isOn) continue
            bed.look.setParameter("look", t * t * (3 - 2 * t), if (plenty.isRich) 1f else 0f, plenty.thick, keep)
            bed.look.setParameter("eye", eye[0], eye[1], eye[2], clock)
            bed.look.hour(null)
            if (bed.sprig.kind != LEAF) bed.look.setParameter("animals", MaterialInstance.FloatElement.FLOAT4, animals, 0, 16)
            val follow = bed.sprig.follow?.let(tree) ?: continue
            val now = moves.getWorldTransform(moves.getInstance(follow), FloatArray(16))
            val back = bed.back ?: FloatArray(16).also { Matrix.invertM(it, 0, now, 0); bed.back = it }
            moves.setTransform(moves.getInstance(bed.entity), FloatArray(16).also { Matrix.multiplyMM(it, 0, now, 0, back, 0) })
        }
        for (one in waters) {
            val t = smooth(alive[one.id] ?: 0f)
            wear(one, t > 0 && one.hasPaper)
            if (!one.isOn) continue
            one.look.setParameter("look", t, if (plenty.isRich) 1f else 0f, one.grain, 0f)
            one.look.hour(null)
            one.look.setParameter("eye", eye[0], eye[1], eye[2], clock)
            one.look.setParameter("animals", MaterialInstance.FloatElement.FLOAT4, animals, 0, 16)
        }
        life = min(1f, still.map { smooth(alive[it]!!) }.sum() / max(still.size, 1) / 0.6f)
        for (one in skies) {
            wear(one, life > 0 && one.hasPaper)
            if (!one.isOn) continue
            one.look.setParameter("mine", mine[0], mine[1], mine[2], mine[3])
            one.look.setParameter("look", life, 1f, 0f, 0f)
            one.look.hour(null)
            one.look.setParameter("eye", eye[0], eye[1], eye[2], clock)
        }
    }
    private fun smooth(t: Float) = t * t * (3 - 2 * t)

    /** 离开世界：先收草，再收材质，不然关引擎时会闪退。 */
    fun close() {
        for (bed in beds) {
            scene.removeEntity(bed.entity)
            engine.destroyEntity(bed.entity)
            EntityManager.get().destroy(bed.entity)
            engine.destroyMaterialInstance(bed.look)
            engine.destroyVertexBuffer(bed.points)
            engine.destroyIndexBuffer(bed.corners)
        }
        beds.clear()
        glow?.let {
            scene.removeEntity(it.entity)
            engine.destroyEntity(it.entity)
            EntityManager.get().destroy(it.entity)
            engine.destroyMaterialInstance(it.look)
            engine.destroyVertexBuffer(it.points)
            engine.destroyIndexBuffer(it.corners)
        }
        glow = null
        for (one in waters + skies) {
            wear(one, false)
            engine.destroyMaterialInstance(one.look)
        }
        for (one in coats) {
            engine.renderableManager.run { setMaterialInstanceAt(getInstance(one.shape), one.part, one.old) }
            engine.destroyMaterialInstance(one.look)
        }
        if (coats.isNotEmpty()) engine.destroyTexture(bright)
        coats.clear()
        for (one in lines) {
            engine.renderableManager.run { setMaterialInstanceAt(getInstance(one.shape), one.part, one.old) }
            engine.destroyMaterialInstance(one.look)
        }
        lines.clear()
        waters.clear()
        skies.clear()
        made.forEach(engine::destroyMaterial)
        made.clear()
        listOfNotNull(ground, light, clouds, ink).forEach(engine::destroyTexture)
        material = null
        ground = null
        light = null
        clouds = null
        ink = null
    }

    companion object {
        /** 测试用：--es lush low 或 middle，不看机器。 */
        var tested = ""
        /** 上次在这台设备上太卡（Ease.POOR）：按内存小的那样来。只在进世界时换，一个世界里不变。 */
        var isPoor = false
        private val NEAR by lazy { TextureSampler(TextureSampler.MinFilter.LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE) }

        /** 内存不到 3.5 GB 的机器：草少种一点，小动物用光滑的。和 iPad 同一条线。 */
        fun isLow(context: Context): Boolean {
            if (tested.isNotEmpty()) return tested == "low"
            if (isPoor) return true
            val all = ActivityManager.MemoryInfo().also { (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(it) }
            return all.totalMem / 1e9 < 3.5
        }

        /** 这只动物用不用长毛的那一份。 */
        fun isFurry(context: Context, world: String, id: String) =
            !isLow(context) && furry.getOrPut(world) { context.assets.list("models/$world/fur").orEmpty().toSet() }.contains("$id.glb")
        private val furry = java.util.concurrent.ConcurrentHashMap<String, Set<String>>()
        /** 夜里自己亮着的：月亮、星星。 */
        fun glowsOwn(id: String) = id.startsWith("moon") || id.startsWith("star")
        private val KINDS_OF_USE = Material.UserVariantFilterBit.DIRECTIONAL_LIGHTING or Material.UserVariantFilterBit.SHADOW_RECEIVER or Material.UserVariantFilterBit.SKINNING
        private const val FLIES = 16
        private const val PI = 3.1415927f
        private const val RECORD = 16
        private const val STRIDE = 36
        private const val BOLD = 0.0014f
        private const val SOFT = 0.0012f
        private const val WARM = 0.0007f
        private const val SKY_WIDE = 80
        private const val SKY_HIGH = 60
        private const val WHOLE = 1.15f
        private const val GRASS = 0
        private const val BLOOM = 1
        private const val LEAF = 2
        private val KINDS = listOf("grass", "bloom", "leaf")
    }
}
