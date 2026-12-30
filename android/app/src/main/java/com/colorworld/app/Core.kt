package com.colorworld.app

import android.content.res.AssetManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

/** 三边共用的规则，Swift 写的（shared/core），编成 libcolorworld.so。 */
object Core {
    init { System.loadLibrary("colorworld") }

    private external fun world(folder: String, world: String): String

    private external fun colors(): String

    /** 画板上的几盒颜色：名字和 #rrggbb。 */
    val boxes: List<Box> by lazy {
        val all = JSONArray(colors())
        List(all.length()) { i ->
            val box = all.getJSONObject(i)
            val pots = box.getJSONArray("colors")
            Box(box.getString("name"), List(pots.length()) { pots.getJSONObject(it).run { getString("name") to getString("hex") } })
        }
    }

    class Box(val name: String, val colors: List<Pair<String, String>>)

    fun open(folder: File, world: String) = WorldLook(JSONObject(world(folder.path, world)))
}

class WorldLook(json: JSONObject) {
    val name: String = json.getString("name")
    val target = json.getJSONArray("target").floats()
    val distance = json.getDouble("distance").toFloat()
    val pitch = json.getDouble("pitch").toFloat()
    val yaw = json.getDouble("yaw").toFloat()
    val things = json.getJSONArray("things").let { all -> List(all.length()) { Thing(all.getJSONObject(it)) } }

    class Thing(json: JSONObject) {
        val id: String = json.getString("id")
        val isActor = json.getBoolean("isActor")
        val sheet: String = json.getString("sheet")
        /** 没涂色时留着模型自带的样子（天空）。 */
        val keepsLook = json.getBoolean("keepsLook")
        val home = json.optJSONArray("home")?.floats()
        val heading = json.optDouble("heading", 0.0).toFloat()
        val scale = json.optDouble("scale", 1.0).toFloat()
        val idle = json.optJSONArray("idle")?.floats()
    }
}

private fun JSONArray.floats() = FloatArray(length()) { getDouble(it).toFloat() }

/** Swift 只会读文件夹，第一次打开时把 APK 里的说明抄出来；涂色纸不抄，Kotlin 直接从 APK 读。 */
fun unpack(assets: AssetManager, to: File) {
    fun copy(path: String) {
        val file = File(to, path)
        file.parentFile?.mkdirs()
        assets.open("content/$path").use { from -> file.outputStream().use { from.copyTo(it) } }
    }
    assets.list("content").orEmpty().filter { it.endsWith(".json") }.forEach(::copy)
    assets.list("content/worlds").orEmpty().forEach { copy("worlds/$it/world.json") }
}
