package com.colorworld.app

import android.graphics.Bitmap
import android.graphics.Color
import android.opengl.Matrix
import android.util.Log
import com.google.android.filament.Engine
import com.google.android.filament.MaterialInstance
import com.google.android.filament.Scene
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.gltfio.FilamentAsset
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.max
import kotlin.math.pow

/**
 * 小玩法台上的东西：水珠、气球、盖子、她的画鼓成的吃的。摆在哪、什么颜色都由 Swift 那边每帧说（Port/Stage.swift），这边只照着画。
 * 一样的形状用过就留着，下次接着用。
 */
class GameStage(
    private val engine: Engine, private val scene: Scene, private val shape: (Int) -> JSONObject?,
    private val make: (ByteArray) -> FilamentAsset?, private val destroy: (FilamentAsset) -> Unit,
    private val texture: (Bitmap) -> Texture, private val smooth: TextureSampler,
    private val toy: (String, Float, (ByteArray, Bitmap) -> Unit) -> Unit, private val copy: (String, (FilamentAsset, FloatArray) -> Unit) -> Unit,
) {
    /** 一个形状。art 是贴哪张画，空着是一种颜色。 */
    private class Form(val key: String, val kind: String, val size: FloatArray, val name: String, val json: JSONObject) {
        val bytes = mutableMapOf<Pair<Boolean, Boolean>, ByteArray>()
        var isAsked = false
    }
    /** rest：模型自己的坐标要先挪正、放大多少。 */
    private class Piece(val key: String, val asset: FilamentAsset, val rest: FloatArray?, val art: String?) {
        val looks: Array<MaterialInstance> = asset.instance.materialInstances
        var isIn = false
        var turn = 0
        val look = FloatArray(7)
    }

    private val forms = mutableMapOf<Int, Form?>()
    /** 她的画，几件一起用一张。 */
    private val papers = mutableMapOf<String, Texture>()
    private val molds = mutableMapOf<String, ByteArray>()
    private val live = mutableMapOf<Int, Piece>()
    private val spare = mutableListOf<Piece>()
    private var turn = 0
    private val light by lazy { texture(Glb.light(Color.WHITE)) }
    var count = 0
        private set

    fun show(all: FloatArray, n: Int, shade: FloatArray) {
        count = n
        if (n == 0 && live.isEmpty()) return
        turn++
        val moves = engine.transformManager
        val spot = FloatArray(16)
        val made = FloatArray(16)
        for (i in 0 until n) {
            val k = i * Core.Life.STAGE
            val form = forms.getOrPut(all[k + 1].toInt()) { shape(all[k + 1].toInt())?.let(::form) } ?: continue
            val isClear = all[k + 5] < 0.999f
            val isFlat = all[k + 6] > 0
            val number = all[k].toInt()
            val key = "${form.key} $isClear $isFlat"
            val old = live[number]
            val piece = old?.takeIf { it.key == key || form.kind == "toy" || form.kind == "copy" || form.kind == "skin" } ?: run {
                old?.let { put(it); live.remove(number) }
                take(form, key, isFlat, isClear)?.also { live[number] = it }
            } ?: continue
            piece.turn = turn
            if (!piece.isIn) { piece.isIn = true; scene.addEntities(piece.asset.entities) }
            dye(piece, all, k, shade)
            all.copyInto(spot, 0, k + 7, k + 23)
            val m = if (piece.rest == null) spot else made.also { Matrix.multiplyMM(it, 0, spot, 0, piece.rest, 0) }
            moves.setTransform(moves.getInstance(piece.asset.root), m)
        }
        val gone = live.filterValues { it.turn != turn }
        for ((number, piece) in gone) { live.remove(number); put(piece) }
    }

    private fun form(json: JSONObject): Form {
        val size = json.getJSONArray("size").floats()
        val name = json.optString("name")
        val kind = json.getString("kind")
        val key = "$kind ${size.joinToString(" ")} $name" + if (kind == "mesh" || kind == "skin") json.getJSONArray("points").toString().hashCode() else ""
        return Form(key, kind, size, name, json)
    }

    /** 颜色跟着天色变；自己发光的不变。只在变了的时候告诉显卡。 */
    private fun dye(piece: Piece, all: FloatArray, k: Int, shade: FloatArray) {
        val now = FloatArray(7) { if (it < 5) all[k + 2 + it] else shade[it - 5] }
        if (now.contentEquals(piece.look)) return
        now.copyInto(piece.look)
        val isFlat = now[4] > 0
        val c = FloatArray(3) { ((if (piece.art != null) 1f else now[it]) * if (isFlat) 1f else shade[it]).pow(2.2f) }
        for (one in piece.looks) if (piece.art == null || one.name == Glb.PAINT) one.setParameter("baseColorFactor", c[0], c[1], c[2], now[3])
    }

    private fun take(form: Form, key: String, isFlat: Boolean, isClear: Boolean): Piece? {
        val name = if (form.kind == "toy" || form.kind == "copy" || form.kind == "skin") form.key else key
        spare.indexOfFirst { it.key == name }.takeIf { it >= 0 }?.let { return spare.removeAt(it).also { it.look.fill(-1f) } }
        val piece = when (form.kind) {
            "toy" -> {
                val bytes = molds[form.key]
                if (bytes == null) {
                    if (!form.isAsked) { form.isAsked = true; toy(form.name, form.size[0]) { mold, page ->
                        molds[form.key] = mold
                        if (form.name !in papers) papers[form.name] = texture(page)
                    } }
                    return null
                }
                val asset = make(bytes) ?: return null
                asset.instance.materialInstances.filter { it.name == Glb.PAINT }.forEach { it.setParameter("baseColorMap", papers.getValue(form.name), smooth) }
                Piece(name, asset, null, form.name)
            }
            "skin" -> {
                val paper = papers[form.name] ?: return null
                val asset = make(form.bytes.getOrPut(false to false) { skin(form) }) ?: return null
                asset.instance.materialInstances.filter { it.name == Glb.PAINT }.forEach { it.setParameter("baseColorMap", paper, smooth) }
                Piece(name, asset, null, form.name)
            }
            "copy" -> {
                // 一次只装一份；装好了先放在备用的里面，下一帧就拿得到
                if (!form.isAsked) { form.isAsked = true; copy(form.name) { asset, b ->
                    form.isAsked = false
                    val k = form.size[0] / max(max(b[3] - b[0], b[4] - b[1]), max(b[5] - b[2], 0.01f))
                    val rest = FloatArray(16)
                    Matrix.setIdentityM(rest, 0)
                    Matrix.scaleM(rest, 0, k, k, k)
                    Matrix.translateM(rest, 0, -(b[0] + b[3]) / 2, -b[1], -(b[2] + b[5]) / 2)
                    val root = engine.transformManager.run { getTransform(getInstance(asset.root), FloatArray(16)) }
                    spare += Piece(form.key, asset, FloatArray(16).also { Matrix.multiplyMM(it, 0, rest, 0, root, 0) }, form.name)
                } }
                return null
            }
            else -> {
                val bytes = form.bytes.getOrPut(isFlat to isClear) { shape(form, isFlat, isClear) }
                val asset = make(bytes) ?: return null
                if (form.kind == "plane") asset.instance.materialInstances.forEach { it.setParameter("baseColorMap", light, smooth) }
                Piece(name, asset, null, null)
            }
        }
        piece.look.fill(-1f)
        if (isFlat || isClear) engine.renderableManager.run { for (e in piece.asset.renderableEntities) { setCastShadows(getInstance(e), false); setReceiveShadows(getInstance(e), false) } }
        return piece
    }

    /** 她随便画的一张，形状那边已经鼓好了，等着贴。 */
    fun paper(name: String, page: Bitmap) { if (name !in papers) papers[name] = texture(page) }

    private fun skin(form: Form): ByteArray {
        val points = form.json.getJSONArray("points").floats()
        val normals = form.json.getJSONArray("normals").floats()
        val faces = form.json.getJSONArray("faces").let { a -> IntArray(a.length(), a::getInt) }
        val uvs = form.json.getJSONArray("uvs").floats().also { for (i in 1 until it.size step 2) it[i] = 1 - it[i] } // glTF 的 v 从上往下
        return Glb().apply { add(points, normals, faces, uvs = uvs); outline(points, normals, faces, 0.008f) }.bytes()
    }

    private fun shape(form: Form, isFlat: Boolean, isClear: Boolean): ByteArray = when (form.kind) {
        "sphere" -> Glb.ball(form.size[0], isFlat, isClear)
        "box" -> Glb.box(form.size[0], form.size[1], form.size[2], isFlat, isClear)
        "plane" -> Glb.halo(form.size[0], form.size[1])
        else -> Glb.mesh(form.json.getJSONArray("points").floats(), form.json.getJSONArray("normals").floats(), form.json.getJSONArray("faces").let { a -> IntArray(a.length(), a::getInt) }, isFlat, isClear)
    }

    /** 收起来；攒得太多，最早收的扔掉。 */
    private fun put(piece: Piece) {
        if (piece.isIn) scene.removeEntities(piece.asset.entities)
        piece.isIn = false
        spare += piece
        while (spare.size > KEEP) spare.removeAt(0).let { old -> if (old.rest == null) destroy(old.asset) else spare += old } // 照着做的那几样还挂着她的画，留着
    }

    /** 她又改了这张画：没在台上的那些丢掉，下次重做。 */
    fun forget(art: String) {
        if (live.values.any { it.art == art }) return
        spare.filter { it.art == art && it.rest == null }.forEach { destroy(it.asset); spare -= it }
        molds.keys.removeAll { it.endsWith(" $art") }
        forms.values.forEach { if (it?.name == art && it.kind == "toy") it.isAsked = false }
        papers.remove(art)?.let(engine::destroyTexture)
    }

    fun close() {
        Log.i(WorldView.TAG, "台上收了 ${live.size + spare.size} 件")
        (live.values + spare).forEach { destroy(it.asset) }
        live.clear()
        spare.clear()
    }

    private companion object { const val KEEP = 60 }
}

private fun JSONArray.floats() = FloatArray(length()) { getDouble(it).toFloat() }
