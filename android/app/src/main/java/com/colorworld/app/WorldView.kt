package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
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
import com.google.android.filament.Skybox
import com.google.android.filament.SwapChain
import com.google.android.filament.Texture
import com.google.android.filament.TextureSampler
import com.google.android.filament.ToneMapper
import com.google.android.filament.Viewport
import com.google.android.filament.android.DisplayHelper
import com.google.android.filament.android.TextureHelper
import com.google.android.filament.android.UiHelper
import com.google.android.filament.gltfio.Animator
import com.google.android.filament.gltfio.AssetLoader
import com.google.android.filament.gltfio.FilamentAsset
import com.google.android.filament.gltfio.ResourceLoader
import com.google.android.filament.gltfio.UbershaderProvider
import com.google.android.filament.utils.Utils
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

/** 一个世界的 3D 画面：岛、小动物、她涂的颜色。拖一下转镜头，点一下告诉外面点到了什么。 */
@SuppressLint("ViewConstructor")
class WorldView(context: Context, private val world: String, private val look: WorldLook, private val onTap: (WorldLook.Thing, Float, Float) -> Unit, private val onReady: () -> Unit, usesVulkan: Boolean = false) : SurfaceView(context), Choreographer.FrameCallback {
    private val engine: Engine
    private val renderer by lazy { engine.createRenderer() }
    private val scene by lazy { engine.createScene() }
    private val view by lazy { engine.createView() }
    private val eye = EntityManager.get().create()
    private val camera: Camera
    private val loader: AssetLoader
    private val fetcher: ResourceLoader
    private val materials: UbershaderProvider
    private val screen = UiHelper(UiHelper.ContextErrorPolicy.DONT_CHECK)
    private val pace = DisplayHelper(context)
    private var swap: SwapChain? = null

    /** 一只小动物，没涂色时也是活的。happy 是高兴的那一段，点到、画好时演一遍；没有就跳两下。 */
    private class Performer(val animator: Animator, val idle: Clip, val happy: Clip?, val root: Int, val spot: FloatArray) {
        var joyAt = Float.NaN
    }

    /** 时间轴上的一段，秒。 */
    private class Clip(frames: FloatArray) {
        val from = (frames[0] - 1) / FPS
        val length = max((frames[1] - frames[0]) / FPS, 0.1f)
    }
    private val performers = mutableMapOf<String, Performer>()
    private val awake = mutableSetOf<String>()
    private val assets = mutableListOf<FilamentAsset>()
    /** 每样东西贴画的地方，和现在贴的那张。 */
    private val papers = mutableMapOf<String, MutableList<MaterialInstance>>()
    private val pages = mutableMapOf<String, Texture>()
    private val main = Handler(Looper.getMainLooper())
    /** 还没装的模型。每一帧装一样，慢的机器上也不会卡住不响应。 */
    private val todo = ArrayDeque<() -> Unit>()
    private var isClosed = false

    private var yaw = look.yaw
    private var began = 0L
    private var frames = 0

    init {
        engine = Engine.Builder().backend(if (usesVulkan) Engine.Backend.VULKAN else Engine.Backend.DEFAULT).build()
        camera = engine.createCamera(eye)
        materials = UbershaderProvider(engine)
        loader = AssetLoader(engine, materials, EntityManager.get())
        fetcher = ResourceLoader(engine)
        view.scene = scene
        view.camera = camera
        view.colorGrading = ColorGrading.Builder().toneMapper(ToneMapper.Linear()).build(engine) // 颜色是孩子挑的，不替她调
        lights()
        todo += { load("scene")?.let { note(it); calmSky(it) } }
        for (one in look.things) if (one.isActor) todo += { load(one.id)?.let { place(it, one) } }
        surface()
    }

    private fun lights() {
        val sun = EntityManager.get().create()
        LightManager.Builder(LightManager.Type.DIRECTIONAL).color(1f, 0.96f, 0.9f).intensity(55_000f).direction(-0.45f, -1f, -0.5f).castShadows(true).build(engine, sun)
        scene.addEntity(sun)
        scene.indirectLight = IndirectLight.Builder().irradiance(1, floatArrayOf(0.95f, 0.98f, 1f)).intensity(32_000f).build(engine)
        scene.skybox = Skybox.Builder().color(0.62f, 0.84f, 0.97f, 1f).build(engine)
        camera.setExposure(16f, 1f / 125f, 100f)
    }

    private fun load(name: String): FilamentAsset? {
        val bytes = context.assets.open("models/$world/$name.glb").use { it.readBytes() }
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
        val asset = loader.createAsset(buffer) ?: return null.also { Log.e(TAG, "$name 打不开") }
        fetcher.loadResources(asset)
        asset.instance.animator // 要在扔掉原始数据之前拿一次
        asset.releaseSourceData()
        scene.addEntities(asset.entities)
        assets += asset
        return asset
    }

    /** 记下哪种材质是哪样东西的：材质名是 paint_<id>。 */
    private fun note(asset: FilamentAsset) {
        for (m in asset.instance.materialInstances) {
            if (m.name.startsWith("paint_")) papers.getOrPut(m.name.removePrefix("paint_")) { mutableListOf() } += m
        }
    }

    /** 天空离得远，岛上的影子不落在上面。 */
    private fun calmSky(asset: FilamentAsset) {
        val skies = look.things.filter { it.isSky }.map { "paint_" + it.id }
        val shapes = engine.renderableManager
        for (e in asset.renderableEntities) {
            val one = shapes.getInstance(e)
            if ((0 until shapes.getPrimitiveCount(one)).none { shapes.getMaterialInstanceAt(one, it).name in skies }) continue
            shapes.setReceiveShadows(one, false)
            shapes.setCastShadows(one, false)
        }
    }

    private fun place(asset: FilamentAsset, one: WorldLook.Thing) {
        note(asset)
        val at = one.home ?: return
        val a = Math.toRadians(one.heading.toDouble())
        val c = cos(a).toFloat() * one.scale
        val s = sin(a).toFloat() * one.scale
        val moves = engine.transformManager
        val spot = floatArrayOf(c, 0f, -s, 0f, 0f, one.scale, 0f, 0f, s, 0f, c, 0f, at[0], at[1], at[2], 1f)
        moves.setTransform(moves.getInstance(asset.root), spot)
        val idle = one.idle ?: return
        performers[one.id] = Performer(asset.instance.animator, Clip(idle), one.happy?.let(::Clip), asset.root, spot)
    }

    // MARK: 上色

    /** 每样东西贴到第几张了。慢的那张后到，就不贴了。 */
    private val turns = mutableMapOf<String, Int>()

    /** 换上一张画。soon：她刚画完的，排到最前面贴。hops：刚画好，活过来跳一下。 */
    fun show(id: String, page: Bitmap, isAwake: Boolean, soon: Boolean = false, hops: Boolean = false) {
        if (isClosed || (!soon && id in turns)) return
        val turn = (turns[id] ?: 0) + 1
        turns[id] = turn
        if (isAwake) awake += id
        val put = {
            if (turns[id] == turn) {
                paste(page, id)
                if (hops) cheer(id)
            }
        }
        if (soon) todo.addFirst(put) else todo.addLast(put)
    }

    /** 高兴一下。 */
    fun cheer(id: String) { performers[id]?.joyAt = -1f }

    /** 每样东西的第一张画都交过来了：贴完这些就能给她看。 */
    fun dressed() { todo.addLast { Log.i(TAG, "装好了：${look.name}"); onReady() } }

    private fun paste(page: Bitmap, id: String) {
        // 每次换一张新的：正在画的那张上改内容，有的显卡不认
        val texture = Texture.Builder().width(page.width).height(page.height).levels(10).sampler(Texture.Sampler.SAMPLER_2D)
            .format(Texture.InternalFormat.SRGB8_A8).usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE).build(engine)
        TextureHelper.setBitmap(engine, texture, 0, page)
        texture.generateMipmaps(engine)
        val smooth = TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE)
        val spots = papers[id].orEmpty()
        spots.forEach { it.setParameter("baseColorMap", texture, smooth) }
        pages.put(id, texture)?.let(engine::destroyTexture)
        if (id in awake) Log.i(TAG, "涂好 $id，贴在 ${spots.size} 处，第 $frames 帧")
    }

    private var downX = 0f
    private var lastX = 0f
    private var isDrag = false

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> { downX = e.x; lastX = e.x; isDrag = false }
            MotionEvent.ACTION_MOVE -> {
                if (abs(e.x - downX) > 12 * context.resources.displayMetrics.density) isDrag = true
                if (isDrag) yaw -= (e.x - lastX) / width * 120
                lastX = e.x
            }
            MotionEvent.ACTION_UP -> if (!isDrag) tap(e.x.toInt(), e.y.toInt())
        }
        return true
    }

    private fun tap(x: Int, y: Int) {
        view.pick(x, height - y, main) { hit ->
            if (isClosed) return@pick
            val shapes = engine.renderableManager
            if (!shapes.hasComponent(hit.renderable)) return@pick
            val one = shapes.getInstance(hit.renderable)
            val names = (0 until shapes.getPrimitiveCount(one)).map { shapes.getMaterialInstanceAt(one, it).name }
            val id = names.firstOrNull { it.startsWith("paint_") }?.removePrefix("paint_") ?: return@pick
            Log.i(TAG, "点到 $id")
            look.things.firstOrNull { it.id == id }?.let { onTap(it, x.toFloat(), y.toFloat()) }
        }
    }

    // MARK: 每一帧

    override fun doFrame(now: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        if (began == 0L) began = now
        todo.removeFirstOrNull()?.invoke()
        val t = (now - began) / 1e9f
        performers.values.forEachIndexed { i, one ->
            if (one.joyAt < 0) one.joyAt = t
            if (one.animator.animationCount > 0) {
                val joy = one.happy?.takeIf { t - one.joyAt < it.length }
                one.animator.applyAnimation(0, if (joy != null) joy.from + t - one.joyAt else one.idle.from + (t + i * 0.7f) % one.idle.length)
                one.animator.updateBoneMatrices()
            }
            if (one.happy == null && !one.joyAt.isNaN()) hop(one, t)
        }
        aim()
        val swap = swap ?: return
        if (screen.isReadyToRender && renderer.beginFrame(swap, now)) {
            renderer.render(view)
            renderer.endFrame()
            if (++frames == 1) Log.i(TAG, "第一帧：${look.name}")
        }
    }

    /** 跳两下，第二下矮一点。 */
    private fun hop(one: Performer, t: Float) {
        val k = (t - one.joyAt) / 0.45f
        val up = if (k < 2) abs(sin(k * PI.toFloat())) * if (k < 1) 0.5f else 0.25f else 0f
        if (k >= 2) one.joyAt = Float.NaN
        val moves = engine.transformManager
        moves.setTransform(moves.getInstance(one.root), one.spot.copyOf().also { it[13] += up * one.spot[5] })
    }

    private fun aim() {
        val p = Math.toRadians(-look.pitch.toDouble())
        val y = Math.toRadians(yaw.toDouble())
        val (tx, ty, tz) = look.target.map { it.toDouble() }
        val d = look.distance
        camera.lookAt(tx + d * sin(y) * cos(p), ty + d * sin(p), tz + d * cos(y) * cos(p), tx, ty, tz, 0.0, 1.0, 0.0)
    }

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
                camera.setProjection(40.0, width.toDouble() / height, 0.1, 200.0, Camera.Fov.VERTICAL)
            }
        }
        screen.attachTo(this)
    }

    fun resume() {
        if (isClosed) return
        pause() // 不会排进去两次
        Choreographer.getInstance().postFrameCallback(this)
    }
    fun pause() = Choreographer.getInstance().removeFrameCallback(this)

    fun close() {
        isClosed = true
        pause()
        screen.detach()
        assets.forEach(loader::destroyAsset)
        materials.destroyMaterials()
        materials.destroy()
        loader.destroy()
        fetcher.destroy()
        engine.destroy() // 剩下的跟着一起收走
    }

    companion object {
        const val TAG = "ColorWorld"
        private const val FPS = 24f

        // 下面的属性一建就要用 Filament，所以类一加载就先把它的库装进来
        init { Utils.init() }
    }
}
