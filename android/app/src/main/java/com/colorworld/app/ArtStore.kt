package com.colorworld.app

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.AtomicFile
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/** 孩子给一样东西画的样子。存的格式和 iPad 的 ElementArt 一样。 */
class Art(
    val fills: Map<String, String> = emptyMap(),
    val painted: Set<String> = emptySet(),
    val log: List<JSONObject> = emptyList(),
    /** 点过「画好了」，已经活过来。 */
    val isAwake: Boolean = false,
    /** 用得最多的颜色，点到时念出来。 */
    val mainColor: String? = null,
) {
    fun json(hasBrush: Boolean): String = JSONObject()
        .put("fills", JSONObject(fills)).put("painted", JSONArray(painted.toList())).put("log", JSONArray(log))
        .put("hasBrush", hasBrush).put("isAwake", isAwake).put("look", 5)
        .putOpt("mainColor", mainColor)
        .put("updated", System.currentTimeMillis() / 1000.0 - 978_307_200) // 苹果从 2001 年算起
        .toString()

    /** 用到的每一种颜色，橡皮不算。 */
    val used: Set<String> get() = fills.values.toSet() + log.filter { it.optString("tool") != "eraser" }.map { it.optString("color") }.filter { it.startsWith("#") }

    companion object {
        /** 哪一项读不懂，就只有那一项从头来，别的都还在。 */
        fun read(text: String): Art {
            val all = JSONObject(text)
            val fills = all.optJSONObject("fills")?.let { f -> f.keys().asSequence().associateWith { f.getString(it) } }.orEmpty()
            val painted = all.optJSONArray("painted")?.let { p -> (0 until p.length()).mapTo(mutableSetOf()) { p.getString(it) } }.orEmpty()
            val log = all.optJSONArray("log")?.let { l -> (0 until l.length()).mapNotNull(l::optJSONObject) }.orEmpty()
            return Art(fills, painted, log, all.optBoolean("isAwake"), all.optString("mainColor").ifEmpty { null })
        }
    }
}

/**
 * 作品存在 App 自己的文件夹，不上传：worlds/<世界>/<东西>/art.json 和 brush.png（笔迹层）。
 * 读和写都排在同一条线上，刚存完马上读也不会读到旧的。
 */
class ArtStore(private val root: File) {
    val line = Executors.newSingleThreadExecutor()

    private fun folder(world: String, id: String) = File(root, "$world/$id")

    /** 只在 line 上调用。 */
    fun read(world: String, id: String): Pair<Art, Bitmap?>? {
        val dir = folder(world, id)
        val brush = AtomicFile(File(dir, "brush.png")).let { file ->
            runCatching { file.openRead().use { BitmapFactory.decodeStream(it) } }.getOrNull()
        }
        val art = runCatching { Art.read(AtomicFile(File(dir, "art.json")).openRead().use { it.reader().readText() }) }.getOrNull()
        // 说明读不出来，笔迹还在：照着它补，画不会没了
        return if (art == null && brush == null) null else (art ?: Art(isAwake = true)) to brush
    }

    fun save(world: String, id: String, art: Art, brush: Bitmap?) = line.execute {
        val dir = folder(world, id).apply { mkdirs() }
        val picture = AtomicFile(File(dir, "brush.png"))
        if (brush == null) picture.delete()
        else write(picture) { brush.compress(Bitmap.CompressFormat.PNG, 100, it) }
        // art.json 最后写：它在，前面的就都在
        write(AtomicFile(File(dir, "art.json"))) { it.write(art.json(brush != null).toByteArray()) }
    }

    /** 涂好、活过来了没有。只看说明，不解笔迹。只在 line 上调用。 */
    fun isAwake(world: String, id: String) =
        runCatching { JSONObject(AtomicFile(File(folder(world, id), "art.json")).openRead().use { it.reader().readText() }).optBoolean("isAwake") }.getOrDefault(false)


    /** 涂好的一样用得最多的颜色，没有就是空的；没涂好是 null。只看说明，不解笔迹。只在 line 上调用。 */
    fun color(world: String, id: String): String? =
        runCatching { JSONObject(AtomicFile(File(folder(world, id), "art.json")).openRead().use { it.reader().readText() }) }.getOrNull()?.takeIf { it.optBoolean("isAwake") }?.optString("mainColor")

    /** 一整张画：衣柜里的每一版（_wardrobe/<世界>/<衣服>/<编号>.png）。在 line 上叫。 */
    fun picture(path: String): Bitmap? = android.graphics.BitmapFactory.decodeFile(File(root, "$path.png").path)
    fun keep(path: String, page: Bitmap) {
        val file = File(root, "$path.png").apply { parentFile?.mkdirs() }
        write(AtomicFile(file)) { page.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    /** 家长清空：画全删掉。 */
    fun clear() = line.execute { root.deleteRecursively() }

    /** 补上最多的那种颜色。只在 line 上调用。 */
    fun note(world: String, id: String, mainColor: String?) {
        val file = AtomicFile(File(folder(world, id), "art.json"))
        val art = runCatching { JSONObject(file.openRead().use { it.reader().readText() }) }.getOrNull() ?: return
        write(file) { it.write(art.put("mainColor", mainColor).toString().toByteArray()) }
    }

    private fun write(file: AtomicFile, body: (java.io.OutputStream) -> Unit) {
        val out = try { file.startWrite() } catch (e: java.io.IOException) {
            Log.e(WorldView.TAG, "存不了 ${file.baseFile}", e)
            return
        }
        try {
            body(out)
            file.finishWrite(out)
        } catch (e: java.io.IOException) {
            file.failWrite(out)
            Log.e(WorldView.TAG, "没存成", e)
        }
    }

    /** 离开 App 前等它写完。 */
    fun flush() { runCatching { line.submit {}.get(2, TimeUnit.SECONDS) } }
}
