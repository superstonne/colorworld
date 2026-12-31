package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.opengl.Matrix
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Choreographer
import android.view.MotionEvent
import android.view.Surface
import android.view.SurfaceView
import com.google.android.filament.Camera
import com.google.android.filament.ColorGrading
import com.google.android.filament.Engine
import com.google.android.filament.EntityManager
import com.google.android.filament.IndirectLight
import com.google.android.filament.LightManager
import com.google.android.filament.MaterialInstance
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.ToneMapper
import com.google.android.filament.View
import com.google.android.filament.Viewport
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.android.UiHelper
import com.google.android.filament.gltfio.Animator
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.tan

/** 我的小岛的 3D 画面：天空、草地、她搭的东西、来玩的小动物。有哪些网格、摆在哪都由 Swift 说（Port/IsleScene.swift），这边只画。 */
@SuppressLint("ViewConstructor")
class IslandStage(context: Context, private val isle: Core.Isle, usesVulkan: Boolean, private val onShow: (JSONObject) -> Unit, private val onFrame: (FloatArray) -> Unit) : SurfaceView(context), Choreographer.FrameCallback {
    private val engine = Engine.Builder().backend(if (usesVulkan) Engine.Backend.VULKAN else Engine.Backend.DEFAULT).build()
    private val renderer = engine.createRenderer()
    private val scene = engine.createScene()
    private val view = engine.createView()
    private val camera = engine.createCamera(EntityManager.get().create())
    private val materials = UbershaderProvider(engine)
    private val loader = AssetLoader(engine, materials, EntityManager.get())
    private val fetcher = ResourceLoader(engine)
    private val screen = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
    private val pace = DisplayHelper(context)
    private var swap: SwapChain? = null
    private val moves get() = engine.transformManager
    private val density = context.resources.displayMetrics.density
    private val main = Handler(Looper.getMainLooper())
    private val todo = ArrayDeque<() -> Unit>()
    private var isClosed = false
    private var last = 0L

    /** 画面上的一件。带来的东西要先鼓好，没鼓好时 asset 是空的，先记着该摆在哪。 */
    private class Piece(val look: String, val isClear: Boolean, var isHidden: Boolean) {
        var asset: FilamentAsset? = null
        var isIn = false
        val spot = FloatArray(16).also { Matrix.setIdentityM(it, 0) }
    }
    private val pieces = mutableMapOf<Int, Piece>()
    /** 每种样子贴的画。 */
    private val pages = mutableMapOf<String, Texture>()
    /** 带来的东西鼓好的模型：实的、半透明的。 */
    private val molds = mutableMapOf<String, Pair<ByteArray, ByteArray>>()
    private class Guest(val asset: FilamentAsset, val animator: Animator)
    private val guests = mutableListOf<Guest>()
    /** 小动物的毛和会变细的描边，和世界里同一套画法。 */
    private val lush by lazy { Lush(context, "", engine, scene, null) }
    private val awake = mutableSetOf<String>()
    private var sky: FilamentAsset? = null

    init {
        view.scene = scene
        view.camera = camera
        view.colorGrading = ColorGrading.Builder().toneMapper(ToneMapper.Linear()).build(engine) // 颜色是孩子挑的，不替她调
        val sun = EntityManager.get().create()
        LightManager.Builder(LightManager.Type.DIRECTIONAL).color(1f, 0.96f, 0.9f).intensity(55_000f).direction(-0.45f, -1f, -0.5f).castShadows(true).build(engine, sun)
        scene.addEntity(sun)
        scene.indirectLight = IndirectLight.Builder().irradiance(1, floatArrayOf(0.95f, 0.98f, 1f)).intensity(32_000f).build(engine)
        camera.setExposure(16f, 1f / 125f, 100f)
        makeSky()
        surface()
    }

    // MARK: 模型

    private fun make(bytes: ByteArray): FilamentAsset? {
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
        val asset = loader.createAsset(buffer) ?: return null.also { Log.e(WorldView.TAG, "小岛的模型打不开") }
        fetcher.loadResources(asset)
        return asset
    }

    private fun texture(page: Bitmap): Texture {
        val texture = Texture.Builder().width(page.width).height(page.height).levels(minOf(10, 32 - maxOf(page.width, page.height).countLeadingZeroBits())).sampler(Texture.Sampler.SAMPLER_2D)
            .format(Texture.InternalFormat.SRGB8_A8).usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE).build(engine)
        TextureHelper.setBitmap(engine, texture, 0, page)
        texture.generateMipmaps(engine)
        return texture
    }

    /** 天空是远处的一张大图，一直正对着镜头，上蓝下黄。 */
    private fun makeSky() {
        val asset = make(Glb().apply {
            add(floatArrayOf(-1f, -1f, 0f, 1f, -1f, 0f, 1f, 1f, 0f, -1f, 1f, 0f), FloatArray(12) { if (it % 3 == 2) 1f else 0f }, intArrayOf(0, 1, 2, 0, 2, 3), uvs = floatArrayOf(0f, 1f, 1f, 1f, 1f, 0f, 0f, 0f), isFlat = true)
        }.bytes()) ?: return
        val page = Bitmap.createBitmap(4, 256, Bitmap.Config.ARGB_8888)
        android.graphics.Canvas(page).drawPaint(android.graphics.Paint().apply {
            shader = android.graphics.LinearGradient(0f, 0f, 0f, 256f, intArrayOf(Color.parseColor("#8fd3ff"), Color.parseColor("#cdeeff"), Color.parseColor("#fff3dc")), null, android.graphics.Shader.TileMode.CLAMP)
        })
        val map = texture(page)
        pages["sky"] = map
        asset.instance.materialInstances.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
        engine.renderableManager.run { for (e in asset.renderableEntities) getInstance(e).let { setCastShadows(it, false); setReceiveShadows(it, false); setCulling(it, false) } }
        asset.releaseSourceData()
        scene.addEntities(asset.entities)
        sky = asset
    }

    /** 这种样子贴这张画，已经摆着的也换上。 */
    fun paint(look: String, page: Bitmap) {
        if (isClosed) return
        val new = texture(page)
        val old = pages.put(look, new)
        for (one in pieces.values) if (one.look == look) one.asset?.let { stick(it, new, one.isClear) }
        old?.let(engine::destroyTexture)
    }

    /** 带来的一样东西鼓好了：岛上等着的都摆出来。 */
    fun mold(thing: String, solid: ByteArray, clear: ByteArray, page: Bitmap) {
        if (isClosed) return
        val look = "thing:$thing"
        molds[look] = solid to clear
        paint(look, page)
        for (one in pieces.values) if (one.look == look && one.asset == null) build(one, null)
    }

    private fun stick(asset: FilamentAsset, map: Texture, isClear: Boolean) = asset.instance.materialInstances.forEach {
        if (it.name != Glb.PAINT) return@forEach
        it.setParameter("baseColorMap", map, SMOOTH)
        if (isClear) it.setParameter("baseColorFactor", 1f, 1f, 1f, 0.7f)
    }

    private fun build(one: Piece, shape: FloatArray?) {
        val bytes = if (one.look.startsWith("thing:")) molds[one.look]?.let { if (one.isClear) it.second else it.first } ?: return else {
            val all = shape ?: return
            val n = all[0].toInt()
            val m = all[1].toInt()
            if (m == 0) return
            val uvs = all.copyOfRange(2 + n * 6, 2 + n * 8).also { for (i in 1 until it.size step 2) it[i] = 1 - it[i] } // glTF 的 v 从上往下
            val isPlain = one.look.startsWith("#")
            Glb().apply {
                add(all.copyOfRange(2, 2 + n * 3), all.copyOfRange(2 + n * 3, 2 + n * 6), IntArray(m) { all[2 + n * 8 + it].toInt() },
                    if (isPlain) Color.parseColor(one.look) else Color.WHITE, uvs.takeIf { !isPlain }, isFlat = one.isClear, isClear = one.isClear)
            }.bytes()
        }
        val asset = make(bytes) ?: return
        asset.releaseSourceData()
        pages[one.look]?.let { stick(asset, it, one.isClear) }
        if (one.isClear) engine.renderableManager.run { for (e in asset.renderableEntities) setCastShadows(getInstance(e), false) }
        moves.setTransform(moves.getInstance(asset.root), one.spot)
        one.asset = asset
        appear(one)
    }

    private fun appear(one: Piece) {
        val asset = one.asset ?: return
        val isOn = !one.isHidden && !(detail >= 2 && one.look == CLOUD)
        if (isOn == one.isIn) return
        one.isIn = isOn
        if (isOn) scene.addEntities(asset.entities) else scene.removeEntities(asset.entities)
    }

    private fun drop(one: Piece) {
        val asset = one.asset ?: return
        if (one.isIn) scene.removeEntities(asset.entities)
        loader.destroyAsset(asset)
    }

    /** 画得多细：1 起边缘不再磨平，2 起没有影子和云。 */
    var detail = 0
        set(new) {
            if (field == new) return
            field = new
            view.antiAliasing = if (new >= 1) View.AntiAliasing.NONE else View.AntiAliasing.FXAA
            view.setShadowingEnabled(new < 2)
            pieces.values.forEach(::appear)
        }

    /** 一只小动物，page 是她涂的样子。每帧装一只，不卡住画面。 */
    fun invite(one: Core.Isle.Guest, bytes: ByteArray, page: Bitmap) = todo.addLast {
        val asset = make(bytes) ?: return@addLast
        val animator = asset.instance.animator
        asset.releaseSourceData()
        if (!isle.welcome(one, measure(asset))) return@addLast loader.destroyAsset(asset)
        val map = texture(page)
        pages["guest:${one.world}/${one.id}"] = map
        asset.instance.materialInstances.filter { it.name == "paint_${one.id}" }.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
        lush.trace(asset, one.id)
        lush.groom(asset, one.id)
        lush.dye(one.id, map)
        awake += one.id
        guests += Guest(asset, animator)
        Log.i(WorldView.TAG, "小岛来了 ${one.id}")
    }
    private fun measure(asset: FilamentAsset): FloatArray {
        val out = floatArrayOf(1e9f, 1e9f, 1e9f, -1e9f, -1e9f, -1e9f)
        val spot = FloatArray(16)
        for (e in asset.renderableEntities) {
            if (asset.getName(e)?.startsWith("shadow_") == true) continue
            val box = engine.renderableManager.run { getAxisAlignedBoundingBox(getInstance(e), null) }
            moves.getWorldTransform(moves.getInstance(e), spot)
            for (corner in 0..7) {
                val p = FloatArray(3) { box.center[it] + box.halfExtent[it] * if (corner shr it and 1 == 1) 1 else -1 }
                for (a in 0..2) {
                    val v = spot[a] * p[0] + spot[4 + a] * p[1] + spot[8 + a] * p[2] + spot[12 + a]
                    out[a] = minOf(out[a], v)
                    out[3 + a] = maxOf(out[3 + a], v)
                }
            }
        }
        return out
    }

    // MARK: 每一帧

    override fun doFrame(now: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        todo.removeFirstOrNull()?.invoke()
        val dt = if (last == 0L) 0f else (now - last) / 1e9f
        last = now
        val isOn = isle.step(dt)
        // 新的网格先做好，再照这一帧的数摆，换一块的时候不会闪
        while (true) show(isle.next() ?: break)
        if (isOn) {
            pose(isle.numbers)
            lush.hour(0f, 0f, 1f)
            lush.step(dt, awake, emptyList(), isle.numbers.copyOf(3), isStill = true) { null }
            onFrame(isle.numbers)
        }
        val swap = swap ?: return
        if (screen.isReadyToRender && renderer.beginFrame(swap, now)) {
            renderer.render(view)
            renderer.endFrame()
        }
    }

    private fun show(one: JSONObject) {
        when (one.getString("kind")) {
            "put" -> {
                val id = one.getInt("id")
                val piece = Piece(one.getString("look"), one.optBoolean("isClear"), one.optBoolean("isHidden"))
                pieces.put(id, piece)?.let(::drop)
                build(piece, isle.shape(id))
            }
            "drop" -> pieces.remove(one.getInt("id"))?.let(::drop)
            "hide" -> pieces[one.getInt("id")]?.let { it.isHidden = one.getBoolean("isHidden"); appear(it) }
            else -> onShow(one)
        }
    }

    private fun pose(all: FloatArray) {
        camera.lookAt(all[0].toDouble(), all[1].toDouble(), all[2].toDouble(), all[3].toDouble(), all[4].toDouble(), all[5].toDouble(), 0.0, 1.0, 0.0)
        sky?.let {
            val m = camera.getModelMatrix(FloatArray(16))
            val high = (tan(Math.toRadians(FOV / 2)) * FAR * 1.02).toFloat()
            Matrix.translateM(m, 0, 0f, 0f, -FAR.toFloat())
            Matrix.scaleM(m, 0, high * width / height.coerceAtLeast(1), high, 1f)
            moves.setTransform(moves.getInstance(it.root), m)
        }
        for (i in 0 until minOf(all[Core.Isle.CAST].toInt(), guests.size)) {
            val k = Core.Isle.CAST + 1 + i * 11
            val one = guests[i]
            moves.setTransform(moves.getInstance(one.asset.root), spot(all, k, FloatArray(16)))
            // 摆好了才放进画面，不会先在原点露一下
            if (one !in here) { here += one; scene.addEntities(one.asset.entities) }
            if (one.animator.animationCount > 0) {
                one.animator.applyAnimation(0, all[k + 8] + FRAME)
                if (all[k + 10] < 1) one.animator.applyCrossFade(0, all[k + 9] + FRAME, all[k + 10])
                one.animator.updateBoneMatrices()
            }
        }
        for (i in 0 until all[Core.Isle.MOVES].toInt()) {
            val k = Core.Isle.MOVES + 1 + i * 9
            val one = pieces[all[k].toInt()] ?: continue
            spot(all, k + 1, one.spot)
            one.asset?.let { moves.setTransform(moves.getInstance(it.root), one.spot) }
        }
    }
    private val here = mutableSetOf<Guest>()

    /** 位置三个、四元数四个、大小一个，写成矩阵。 */
    private fun spot(all: FloatArray, k: Int, out: FloatArray): FloatArray {
        val x = all[k + 3]; val y = all[k + 4]; val z = all[k + 5]; val w = all[k + 6]; val size = maxOf(all[k + 7], 0.0001f)
        out[0] = (1 - 2 * (y * y + z * z)) * size; out[1] = 2 * (x * y + z * w) * size; out[2] = 2 * (x * z - y * w) * size; out[3] = 0f
        out[4] = 2 * (x * y - z * w) * size; out[5] = (1 - 2 * (x * x + z * z)) * size; out[6] = 2 * (y * z + x * w) * size; out[7] = 0f
        out[8] = 2 * (x * z + y * w) * size; out[9] = 2 * (y * z - x * w) * size; out[10] = (1 - 2 * (x * x + y * y)) * size; out[11] = 0f
        out[12] = all[k]; out[13] = all[k + 1]; out[14] = all[k + 2]; out[15] = 1f
        return out
    }

    // MARK: 手指

    private var lastX = 0f
    private var lastY = 0f
    /** 按住一小会儿就拿起来，和 iPad 的 Fingers.liftSeconds 一样。 */
    private val hold = Runnable { touch(Core.Life.Touch.HOLD, 0, lastX, lastY, 0) }
    private fun touch(kind: Core.Life.Touch, finger: Int, x: Float, y: Float, time: Long) = isle.touch(kind, finger, x / density, y / density, time / 1000.0)

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val i = e.actionIndex
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                touch(Core.Life.Touch.DOWN, e.getPointerId(i), e.getX(i), e.getY(i), e.eventTime)
                main.removeCallbacks(hold)
                if (e.pointerCount == 1) { lastX = e.x; lastY = e.y; main.postDelayed(hold, 400) }
            }
            MotionEvent.ACTION_MOVE -> for (k in 0 until e.pointerCount) touch(Core.Life.Touch.MOVE, e.getPointerId(k), e.getX(k), e.getY(k), e.eventTime)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                main.removeCallbacks(hold)
                touch(Core.Life.Touch.UP, e.getPointerId(i), e.getX(i), e.getY(i), e.eventTime)
            }
            MotionEvent.ACTION_CANCEL -> drop()
        }
        return true
    }

    private fun drop() {
        main.removeCallbacks(hold)
        touch(Core.Life.Touch.DROP, 0, 0f, 0f, 0)
    }

    // MARK: 进出

    private fun surface() {
        screen.renderCallback = object : UiHelper.RendererCallback {
            override fun onNativeWindowChanged(surface: Surface) {
                swap?.let(engine::destroySwapChain)
                swap = engine.createSwapChain(surface, screen.swapChainFlags)
                pace.attach(renderer, display)
            }
            override fun onDetachedFromSurface() {
                pace.detach()
                swap?.let {
                    engine.destroySwapChain(it)
                    engine.flushAndWait()
                    swap = null
                }
            }
            override fun onResized(width: Int, height: Int) {
                view.viewport = Viewport(0, 0, width, height)
                isle.size(width / density, height / density)
                camera.setProjection(FOV, width.toDouble() / height, 0.1, 200.0, Camera.Fov.VERTICAL)
            }
        }
        screen.attachTo(this)
    }

    fun resume() {
        if (isClosed) return
        pause()
        last = 0L // 停着的时间不算
        Choreographer.getInstance().postFrameCallback(this)
    }
    fun pause() {
        if (isClosed) return
        drop()
        Choreographer.getInstance().removeFrameCallback(this)
    }

    fun close() {
        pause()
        isClosed = true
        screen.detach()
        pieces.values.forEach(::drop)
        pieces.clear()
        guests.forEach { loader.destroyAsset(it.asset) }
        sky?.let(loader::destroyAsset)
        lush.close()
        materials.destroyMaterials()
        materials.destroy()
        loader.destroy()
        fetcher.destroy()
        engine.destroy() // 剩下的跟着一起收走
    }

    private companion object {
        init { com.google.android.filament.utils.Utils.init() }
        const val FOV = 40.0
        const val FAR = 150.0
        const val FRAME = 1 / 24f
        const val CLOUD = "#ffffff"
        val SMOOTH by lazy { TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE) }
    }
}
