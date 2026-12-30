package com.colorworld.app

import android.content.res.AssetManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** 三边共用的规则，Swift 写的（shared/core），编成 libcolorworld.so。只在主线程上用。 */
object Core {
    init { System.loadLibrary("colorworld") }

    private external fun start(content: ByteArray, book: ByteArray)
    private external fun worlds(): ByteArray
    private external fun world(world: ByteArray): ByteArray
    private external fun name(world: ByteArray, id: ByteArray, color: ByteArray, waking: Boolean, again: Boolean): ByteArray
    private external fun color(hex: ByteArray, again: Boolean): ByteArray
    private external fun opened(world: ByteArray, id: ByteArray)
    private external fun colors(): ByteArray

    /** 最先叫：内容文件夹，和学习记录存在哪。 */
    fun begin(content: File, book: File) = start(content.path.toByteArray(), book.path.toByteArray())

    fun open(world: String) = WorldLook(JSONObject(String(world(world.toByteArray()))))

    /** 能去的世界，按等级排。 */
    val all: List<Planet> by lazy {
        JSONArray(String(worlds())).items { Planet(it.getString("id"), it.getInt("level"), it.getString("name"), it.getString("en")) }
    }

    class Planet(val id: String, val level: Int, val name: String, val en: String)

    /** 点到或刚涂好（waking）时念什么。 */
    fun name(world: String, id: String, color: String? = null, waking: Boolean = false, again: Boolean = false) =
        said(name(world.toByteArray(), id.toByteArray(), color.orEmpty().toByteArray(), waking, again))

    fun nameColor(hex: String, again: Boolean) = said(color(hex.toByteArray(), again))

    fun paints(world: String, id: String) = opened(world.toByteArray(), id.toByteArray())

    private fun said(text: ByteArray): Said? = String(text).takeIf { it != "null" }?.let(::JSONObject)?.run {
        Said(optString("en").ifEmpty { null }, optString("zh").ifEmpty { null }, optBoolean("isLater"))
    }

    /** 先说英文，中文跟在后面；isLater 是等几秒、她没有别的动作再说。 */
    class Said(val en: String?, val zh: String?, val isLater: Boolean = false)

    /** 画板上的几盒颜色：名字和 #rrggbb。 */
    val boxes: List<Box> by lazy {
        JSONArray(String(colors())).items { box ->
            Box(box.getString("name"), box.getJSONArray("colors").items { it.getString("name") to it.getString("hex") })
        }
    }

    class Box(val name: String, val colors: List<Pair<String, String>>)
}

class WorldLook(json: JSONObject) {
    val name: String = json.getString("name")
    val en: String = json.getString("en")
    val target = json.getJSONArray("target").floats()
    val distance = json.getDouble("distance").toFloat()
    val pitch = json.getDouble("pitch").toFloat()
    val yaw = json.getDouble("yaw").toFloat()
    val things = json.getJSONArray("things").items(::Thing)

    class Thing(json: JSONObject) {
        val id: String = json.getString("id")
        val isActor = json.getBoolean("isActor")
        /** 主角：没涂过的点一下就进画板；别的先冒小画笔。 */
        val isHero = json.getBoolean("isHero")
        val isBackdrop = json.getBoolean("isBackdrop")
        val isSky = json.getBoolean("isSky")
        val sheet: String = json.getString("sheet")
        /** 没涂色时留着模型自带的样子（天空）。 */
        val keepsLook = json.getBoolean("keepsLook")
        val home = json.optJSONArray("home")?.floats()
        val heading = json.optDouble("heading", 0.0).toFloat()
        val scale = json.optDouble("scale", 1.0).toFloat()
        val idle = json.optJSONArray("idle")?.floats()
        val happy = json.optJSONArray("happy")?.floats()
    }
}

fun <T> JSONArray.items(body: (JSONObject) -> T): List<T> = List(length()) { body(getJSONObject(it)) }
private fun JSONArray.floats() = FloatArray(length()) { getDouble(it).toFloat() }

/** Swift 只会读文件夹，打开时把 APK 里的说明抄出来；涂色纸和声音不抄，Kotlin 直接从 APK 读。 */
fun unpack(assets: AssetManager, to: File) {
    fun copy(path: String) {
        val file = File(to, path)
        file.parentFile?.mkdirs()
        assets.open("content/$path").use { from -> file.outputStream().use { from.copyTo(it) } }
    }
    assets.list("content").orEmpty().filter { it.endsWith(".json") }.forEach(::copy)
    assets.list("content/worlds").orEmpty().forEach { copy("worlds/$it/world.json") }
}
