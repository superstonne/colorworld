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
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** 会长的草、小花、树叶。长在哪由内容包的 lush.json、lush.bin 给，颜色从孩子的画上取；怎么伸、怎么晃在 android/materials/plant.mat，和 iPad 是同一套算法。 */
class Lush(private val context: Context, private val world: String, private val engine: Engine, private val scene: Scene) {
    /** 画多少：iPad 的「中」和「低」两档。grass、bloom 是种几成。 */
    private class Plenty(val grass: Float, val bloom: Float, val thick: Float, val isFolded: Boolean, val isRich: Boolean)

    private val plenty: Plenty = run {
        val memory = ActivityManager.MemoryInfo().also { (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(it) }.totalMem / 1e9
        if (if (tested.isEmpty()) memory < 3.5 else tested == "low") Plenty(0.32f, 0.15f, 2.6f, isFolded = false, isRich = false) else Plenty(0.75f, 0.8f, 1.9f, isFolded = true, isRich = true)
    }

    /** 种好的一块，还没交给显卡。 */
    class Sprig(val kind: Int, val paper: String, val follow: String?, val points: ByteBuffer, val corners: ByteBuffer, val low: FloatArray, val high: FloatArray)
    class Kit(val sprigs: List<Sprig>, val ground: ByteBuffer, val groundSide: Int, val light: ByteBuffer, val lightWide: Int, val lightHigh: Int)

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
    /** 还留前几成，太卡就少画一些。 */
    private var keep = WHOLE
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
        return Kit(sprigs, shore(land, bin, side), land.width, raw(land = sun), sun.width, sun.height)
    }

    private fun read(path: String) = try { context.assets.open(path).use { it.readBytes() } } catch (_: java.io.IOException) { null }
    private fun pixels(path: String): Bitmap? = read(path)?.let {
        BitmapFactory.decodeByteArray(it, 0, it.size, BitmapFactory.Options().apply { inPremultiplied = false; inScaled = false })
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
        val bytes = read("materials/plant.filamat") ?: return Unit.also { Log.e(WorldView.TAG, "没有草的材质") }
        material = Material.Builder().payload(room(bytes.size).put(bytes).apply { flip() }, bytes.size).build(engine)
        ground = texture(kit.ground, kit.groundSide, kit.groundSide)
        light = texture(kit.light, kit.lightWide, kit.lightHigh)
    }

    private fun texture(bytes: ByteBuffer, wide: Int, high: Int) =
        Texture.Builder().width(wide).height(high).levels(1).sampler(Texture.Sampler.SAMPLER_2D).format(Texture.InternalFormat.RGBA8).build(engine)
            .also { it.setImage(engine, 0, Texture.PixelBufferDescriptor(bytes, Texture.Format.RGBA, Texture.Type.UBYTE)) }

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
    fun dye(id: String, paper: Texture) = beds.filter { it.sprig.paper == id }.forEach { dye(it, paper) }

    /** 点到草，就是点到它长在上面的那样东西。 */
    fun owner(entity: Int) = beds.firstOrNull { it.entity == entity }?.sprig?.paper

    // MARK: 每一帧

    /** 第 i 只小动物在哪、多宽、多高。 */
    fun foot(i: Int, x: Float, y: Float, z: Float, wide: Float, tall: Float) {
        if (i >= 8) return
        animals[i * 8] = x; animals[i * 8 + 1] = y; animals[i * 8 + 2] = z; animals[i * 8 + 3] = max(wide / 2, 0.06f)
        animals[i * 8 + 4] = tall
    }

    init { for (i in 0 until 8) { animals[i * 8 + 1] = -99f; animals[i * 8 + 3] = 0.06f } }

    /** awake 是涂好了的；tree 给出一样东西在布景里的实体，叶子跟着它晃。 */
    fun step(dt: Float, awake: Set<String>, eye: FloatArray, isStill: Boolean, tree: (String) -> Int?) {
        if (beds.isEmpty()) return
        if (!isStill) clock += min(dt, 0.1f)
        val moves = engine.transformManager
        for (id in beds.map { it.sprig.paper }.toSet()) alive[id] = ((alive[id] ?: 0f) + (if (id in awake) dt / 1.8f else -dt / 0.9f)).coerceIn(0f, 1f)
        for (bed in beds) {
            val t = alive[bed.sprig.paper]!!
            val isOn = t > 0
            if (isOn != bed.isIn) {
                bed.isIn = isOn
                if (isOn) scene.addEntity(bed.entity) else scene.removeEntity(bed.entity)
            }
            if (!isOn) continue
            bed.look.setParameter("look", t * t * (3 - 2 * t), if (plenty.isRich) 1f else 0f, plenty.thick, keep)
            bed.look.setParameter("eye", eye[0], eye[1], eye[2], clock)
            if (bed.sprig.kind != LEAF) bed.look.setParameter("animals", MaterialInstance.FloatElement.FLOAT4, animals, 0, 16)
            val follow = bed.sprig.follow?.let(tree) ?: continue
            val now = moves.getWorldTransform(moves.getInstance(follow), FloatArray(16))
            val back = bed.back ?: FloatArray(16).also { Matrix.invertM(it, 0, now, 0); bed.back = it }
            moves.setTransform(moves.getInstance(bed.entity), FloatArray(16).also { Matrix.multiplyMM(it, 0, now, 0, back, 0) })
        }
        pace(dt)
    }

    // 太卡了怎么办：平稳以后连着 8 秒每秒不到 20 帧，就少画一半；还卡就再少，最后不画
    private var time = 0f
    private var count = 0
    private var bad = 0f
    private var settle = 10f
    private fun pace(dt: Float) {
        if (dt > 2 || keep <= 0) { time = 0f; count = 0; return }
        if (settle > 0) { settle -= dt; return }
        time += dt
        count++
        if (time < 1) return
        bad = if (count / time < 20) bad + time else 0f
        time = 0f
        count = 0
        if (bad < 8) return
        bad = 0f
        settle = 10f
        keep = if (keep > 0.6f) 0.5f else if (keep > 0.3f) 0.25f else 0f
        Log.i(WorldView.TAG, "有点卡，草留 $keep")
    }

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
        material?.let(engine::destroyMaterial)
        listOfNotNull(ground, light).forEach(engine::destroyTexture)
        material = null
        ground = null
        light = null
    }

    companion object {
        /** 测试用：--es lush low 或 middle，不看机器。 */
        var tested = ""
        private const val PI = 3.1415927f
        private const val RECORD = 16
        private const val STRIDE = 36
        private const val WHOLE = 1.15f
        private const val GRASS = 0
        private const val BLOOM = 1
        private const val LEAF = 2
        private val KINDS = listOf("grass", "bloom", "leaf")
    }
}
