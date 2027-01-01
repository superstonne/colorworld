package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Bitmap
import android.opengl.Matrix
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.os.SystemClock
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
import com.google.android.filament.View as FilamentView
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
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** 一个世界的 3D 画面：岛、小动物、她涂的颜色。拖一下转镜头，点一下告诉外面点到了什么。 */
@SuppressLint("ViewConstructor")
class WorldView(context: Context, private val world: String, private val look: WorldLook, private val onTap: (WorldLook.Thing, Float, Float, Boolean) -> Unit, private val onReady: () -> Unit, private val ease: Ease, usesVulkan: Boolean = false) : SurfaceView(context), Choreographer.FrameCallback {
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

    /** 一只小动物的模型，动作由 Life 说放到哪。 */
    private class Performer(val id: String, val animator: Animator, val root: Int)
    /** 会动的布景：原来的位置，外面再乘一层。 */
    private class Prop(val id: String, val entity: Int, val rest: FloatArray)
    private val performers = mutableMapOf<String, Performer>()
    private val props = mutableMapOf<String, Prop>()
    private val bodies = mutableMapOf<String, FloatArray>()
    private var life: Core.Life? = null
    /** 守护者的门：装好先不放进画面，该出现了才放。 */
    private var door: Prop? = null
    private var gate: FilamentAsset? = null
    private var hasDoor = false
    var onDoor: () -> Unit = {}
    /** 点到了惊喜里的第几格；返回 true 就是办了。 */
    var onGift: (Int) -> Boolean = { false }
    /** 这一帧门的那些数，见 Core.Life.step。 */
    private val doorNow = FloatArray(Core.Life.DOOR)
    /** 和 life.names 一样的次序，每帧不用再查名字。 */
    private var cast: List<Any?> = emptyList()
    /** 小任务要给她看的一件件交出去。 */
    var onShow: (Core.Life.Show) -> Unit = {}
    val play get() = life
    private val awake = mutableSetOf<String>()
    private val assets = mutableListOf<FilamentAsset>()
    /** 每样东西贴画的地方，和现在贴的那张。 */
    private val papers = mutableMapOf<String, MutableList<MaterialInstance>>()
    private val pages = mutableMapOf<String, Texture>()
    private val main = Handler(Looper.getMainLooper())
    /** 还没装的模型。每一帧装一样，慢的机器上也不会卡住不响应。 */
    private val todo = ArrayDeque<() -> Unit>()
    private var isClosed = false

    private var last = 0L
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
        todo += { relax() }
        todo += { load("scene")?.let { note(it); calmSky(it); find(it); scenery = it; lush.trace(it, null) } }
        todo += { lush.openNight(moon()) }
        for (one in look.things) if (one.isActor) todo += { load(if (Lush.isFurry(context, world, one.id)) "fur/${one.id}" else one.id)?.let { place(it, one) } }
        todo += {
            look.door?.let { at -> load("door")?.let { asset ->
                scene.removeEntities(asset.entities)
                gate = asset
                door = Prop(Core.Life.DOOR_ID, asset.root, FloatArray(16).also { Matrix.setIdentityM(it, 0); for (a in 0..2) it[12 + a] = at[a] })
            } }
        }
        surface()
        // 草和叶子在后台种，种好一块放一块，不耽误进世界
        main.post { // 等这个世界建好了再开始，不然线程抢跑会闪退
            kotlin.concurrent.thread(name = "lush") {
                val kit = lush.grow() ?: run { main.post { isPlanted = true }; return@thread }
                main.post {
                    if (isClosed) return@post
                    todo.addLast { lush.open(kit) }
                    todo.addLast { scenery?.let { lush.dress(it, kit.plan) { id -> pages[id] ?: blankSky(id) } } }
                    for (one in kit.sprigs) todo.addLast { lush.plant(one, pages[one.paper]) }
                    todo.addLast { isPlanted = true; Log.i(TAG, "草种好了，${kit.sprigs.size} 块") }
                }
            }
        }
    }

    private var scenery: FilamentAsset? = null

    /** 还没涂的天空用自带的底图，云照样飘。 */
    private fun blankSky(id: String): Texture? = look.things.firstOrNull { it.id == id && it.isSky }?.let { sky ->
        try { context.assets.open("content/worlds/$world/${sky.sheet}/base.png").use(android.graphics.BitmapFactory::decodeStream) } catch (_: java.io.IOException) { null }
    }?.let { texture(it) }?.also { pages[id] = it }
    private val still = look.things.filter { !it.isActor }.map { it.id }
    private val lush by lazy { Lush(context, world, engine, scene, look.plot) }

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
        dyes(bytes, asset)
        fetcher.loadResources(asset)
        asset.instance.animator // 要在扔掉原始数据之前拿一次
        asset.releaseSourceData()
        scene.addEntities(asset.entities)
        assets += asset
        return asset
    }

    // MARK: 白天黑夜

    /** 模型自带的一种材质：本来是什么颜色。夜里、晚霞时在这上面乘一层。 */
    private class Stuff(val asset: FilamentAsset, val look: MaterialInstance, val color: FloatArray) { var now = Triple(0f, 0f, false) }
    private val stuff = mutableListOf<Stuff>()

    /** 记下每种材质本来的颜色：glTF 里写着，引擎不让读回来。 */
    private fun dyes(bytes: ByteArray, asset: FilamentAsset) {
        val size = ByteBuffer.wrap(bytes, 12, 4).order(ByteOrder.LITTLE_ENDIAN).int
        val all = org.json.JSONObject(String(bytes, 20, size)).optJSONArray("materials") ?: return
        val colors = (0 until all.length()).map(all::getJSONObject).associate { m ->
            val c = m.optJSONObject("pbrMetallicRoughness")?.optJSONArray("baseColorFactor")
            m.optString("name") to FloatArray(4) { c?.optDouble(it, 1.0)?.toFloat() ?: 1f }
        }
        asset.instance.materialInstances.forEach { m -> stuff += Stuff(asset, m, colors[m.name] ?: floatArrayOf(1f, 1f, 1f, 1f)) }
    }

    /** 模型自带的材质跟着天色变，数和 iPad 的 HourMath.h 一样；没涂的白纸夜里多暗一点，她涂过的更显眼。 */
    private fun tint(night: Float, glow: Float) {
        for (one in stuff) {
            val id = one.look.name.takeIf { it.startsWith("paint_") }?.removePrefix("paint_")
            if (id != null && Lush.glowsOwn(id)) continue
            val isPlain = if (id != null) id !in awake else one.look.name != Glb.PAINT && one.color.min() > 0.8f // 白纸，和没活过来的白云海
            val now = Triple(night, glow, isPlain)
            if (now == one.now) continue
            one.now = now
            val isSky = look.things.any { it.id == id && it.isSky }
            val dusk = if (isSky) DUSK_SKY else DUSK
            val dim = if (isSky) DIM_SKY else if (isPlain) DIM_PLAIN else DIM
            val c = FloatArray(3) { one.color[it] * Math.pow(((1 + (dusk[it] - 1) * glow) * (1 + (dim[it] - 1) * night)).toDouble(), 2.2).toFloat() }
            one.look.setParameter("baseColorFactor", c[0], c[1], c[2], one.color[3])
        }
    }

    /** 月亮在哪、多大。画面里没有的，用内容里写的那一处，大小是 0。 */
    private fun moon(): FloatArray? {
        val asset = scenery ?: return null
        val shapes = engine.renderableManager
        val moves = engine.transformManager
        for (e in asset.renderableEntities) {
            val one = shapes.getInstance(e)
            if ((0 until shapes.getPrimitiveCount(one)).none { shapes.getMaterialInstanceAt(one, it).name.startsWith("paint_moon") }) continue
            val box = shapes.getAxisAlignedBoundingBox(one, null)
            val m = moves.getWorldTransform(moves.getInstance(e), FloatArray(16))
            val c = box.center
            val wide = kotlin.math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
            return floatArrayOf(m[0] * c[0] + m[4] * c[1] + m[8] * c[2] + m[12], m[1] * c[0] + m[5] * c[1] + m[9] * c[2] + m[13], m[2] * c[0] + m[6] * c[1] + m[10] * c[2] + m[14], box.halfExtent.max() * 2 * wide)
        }
        return Core.moon(world)?.let { floatArrayOf(it[0], it[1], it[2], 0f) }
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
        lush.trace(asset, one.id)
        lush.groom(asset, one.id)
        bodies[one.id] = measure(asset)
        performers[one.id] = Performer(one.id, asset.instance.animator, asset.root)
    }

    /** 身体多大：模型自己的坐标里最小的三个数、最大的三个数，脚下的影子不算。 */
    private fun measure(asset: FilamentAsset): FloatArray {
        val out = floatArrayOf(1e9f, 1e9f, 1e9f, -1e9f, -1e9f, -1e9f)
        val shapes = engine.renderableManager
        val moves = engine.transformManager
        val spot = FloatArray(16)
        for (e in asset.renderableEntities) {
            if (asset.getName(e)?.startsWith("shadow_") == true) continue
            val box = shapes.getAxisAlignedBoundingBox(shapes.getInstance(e), null)
            moves.getWorldTransform(moves.getInstance(e), spot)
            for (corner in 0..7) {
                val p = FloatArray(3) { box.center[it] + box.halfExtent[it] * if (corner shr it and 1 == 1) 1 else -1 }
                for (axis in 0..2) {
                    val v = spot[axis] * p[0] + spot[4 + axis] * p[1] + spot[8 + axis] * p[2] + spot[12 + axis]
                    out[axis] = minOf(out[axis], v)
                    out[3 + axis] = maxOf(out[3 + axis], v)
                }
            }
        }
        return out
    }

    /** 布景里每样东西原来在哪。 */
    private fun find(asset: FilamentAsset) {
        val moves = engine.transformManager
        for (one in look.things) {
            val e = asset.getFirstEntityByName(one.entity ?: continue)
            if (e != 0) props[one.id] = Prop(one.id, e, moves.getTransform(moves.getInstance(e), FloatArray(16)))
        }
    }

    /** 系统里关了动画：什么都不晃。 */
    private val isGentle = Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

    /** 都装好了，开始过日子。 */
    private fun begin() {
        val boxes = props.values.mapNotNull { one -> box(one.entity)?.let { one.id to it } }.toMap()
        val new = Core.Life(world, bodies, props.mapValues { it.value.rest.copyOfRange(12, 15) }, boxes, awake, isGentle)
        cast = new.names.map { performers[it] ?: props[it] }
        new.size(width / density, height / density)
        life = new
        measure(new)
    }

    /** 镜头不钻进树冠和屋子里：量一遍岛上不动的东西，要一两秒，在后台；量好之前不躲。 */
    private fun measure(now: Core.Life) {
        val (what, grounds) = Core.obstacles() ?: return
        Thread {
            val began = SystemClock.uptimeMillis()
            val scene = context.assets.open("models/$world/scene.glb").use { it.readBytes() }
            val shapes = Glb.triangles(scene, what.map { "el_$it" }.toSet()).mapKeys { it.key.removePrefix("el_") }
            Core.measure(shapes, grounds)
            post {
                if (isClosed || life !== now) return@post
                Core.avoid()
                Log.i(TAG, "镜头会躲开 ${shapes.size}/${what.size} 样，量了 ${SystemClock.uptimeMillis() - began} 毫秒")
            }
        }.start()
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
                if (hops) life?.awaken(id)
            }
        }
        if (soon) todo.addFirst(put) else todo.addLast(put)
    }

    /** 小动物有多大（米）。 */
    fun size(id: String): Float = bodies[id]?.let { b -> maxOf(b[3] - b[0], b[4] - b[1], b[5] - b[2]) * look.things.first { it.id == id }.scale } ?: 0.8f

    /** 点到了：弹一下；小动物转过来，高兴一下。 */
    fun cheer(id: String) { life?.tapped(id) }

    /** 每样东西的第一张画都交过来了：贴完这些就能给她看。 */
    fun dressed() { todo.addLast { isDressed = true } }
    private var isDressed = false
    private var isPlanted = false
    private var isShown = false
    private var waited = 0f
    private var steady = 0
    /** 东西装好、画法备好、画面连着动了几帧，再把宇宙那一页拿走：她看到的第一眼就是顺的。最多等 WAIT 秒。 */
    private fun open(dt: Float, isDrawn: Boolean) {
        if (!isDressed || isShown) return
        waited += minOf(dt, 0.1f)
        steady = if (isDrawn) steady + 1 else 0
        // 先盖着活过来：草、水第一次画出来的那一下也藏在后面
        if (life == null && (waited > WAIT || isPlanted && lush.isBrewed && todo.isEmpty() && steady >= 3)) { begin(); steady = -3 }
        if (life == null || (steady < 5 && waited < WAIT + 1)) return
        isShown = true
        Log.i(TAG, "装好了：${look.name}，多等了 ${(waited * 1000).toInt()} 毫秒")
        onReady()
    }

    /** 照现在这一档画，见 Ease.kt。 */
    fun relax() {
        view.dynamicResolutionOptions = FilamentView.DynamicResolutionOptions().apply { enabled = ease.scale < 1; minScale = ease.scale; maxScale = ease.scale; homogeneousScaling = true; quality = FilamentView.QualityLevel.MEDIUM }
        view.setShadowingEnabled(ease.hasShadow)
        lush.keep = ease.grass(lush.isSparse)
        Log.i(TAG, "省到第 ${ease.level} 档")
    }

    private fun paste(page: Bitmap, id: String) {
        // 每次换一张新的：正在画的那张上改内容，有的显卡不认
        val texture = texture(page)
        val spots = papers[id].orEmpty()
        spots.forEach { it.setParameter("baseColorMap", texture, SMOOTH) }
        lush.dye(id, texture)
        look.things.firstOrNull { it.id == id && it.isSky }?.let { sky ->
            try { context.assets.open("content/worlds/$world/${sky.sheet}/base.png").use(android.graphics.BitmapFactory::decodeStream) } catch (_: java.io.IOException) { null }?.let { lush.sky(page, it) }
        }
        pages.put(id, texture)?.let(engine::destroyTexture)
        game.forget("art:$world/$id")
        if (id in awake) Log.i(TAG, "涂好 $id，贴在 ${spots.size} 处，第 $frames 帧")
    }

    /** 画纸传到显卡上。 */
    private fun texture(page: Bitmap): Texture {
        val texture = Texture.Builder().width(page.width).height(page.height).levels(minOf(10, 32 - maxOf(page.width, page.height).countLeadingZeroBits())).sampler(Texture.Sampler.SAMPLER_2D)
            .format(Texture.InternalFormat.SRGB8_A8).usage(Texture.Usage.DEFAULT or Texture.Usage.GEN_MIPMAPPABLE).build(engine)
        TextureHelper.setBitmap(engine, texture, 0, page)
        texture.generateMipmaps(engine)
        return texture
    }

    private val density = context.resources.displayMetrics.density
    private var lastX = 0f
    private var lastY = 0f
    /** 按住 1 秒：直接打开它的画板。 */
    private val hold = Runnable { if (touch(Core.Life.Touch.HOLD, 0, lastX, lastY, 0) == Core.Life.LONG) tap(lastX.toInt(), lastY.toInt(), isLong = true) }

    private fun touch(kind: Core.Life.Touch, finger: Int, x: Float, y: Float, time: Long) = life?.touch(kind, finger, x / density, y / density, time / 1000.0) ?: 0

    /** 什么算点、什么算拖、什么算捏，都由 Swift 那边认。 */
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        val i = e.actionIndex
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN, MotionEvent.ACTION_POINTER_DOWN -> {
                touch(Core.Life.Touch.DOWN, e.getPointerId(i), e.getX(i), e.getY(i), e.eventTime)
                main.removeCallbacks(hold)
                if (e.pointerCount == 1) { lastX = e.x; lastY = e.y; main.postDelayed(hold, 1000) }
            }
            MotionEvent.ACTION_MOVE -> for (k in 0 until e.pointerCount) touch(Core.Life.Touch.MOVE, e.getPointerId(k), e.getX(k), e.getY(k), e.eventTime)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_POINTER_UP -> {
                main.removeCallbacks(hold)
                if (touch(Core.Life.Touch.UP, e.getPointerId(i), e.getX(i), e.getY(i), e.eventTime) == Core.Life.TAP) tap(e.getX(i).toInt(), e.getY(i).toInt(), isLong = false)
            }
            MotionEvent.ACTION_CANCEL -> drop()
        }
        return true
    }

    private fun drop() {
        main.removeCallbacks(hold)
        touch(Core.Life.Touch.DROP, 0, 0f, 0f, 0)
    }

    private fun tap(x: Int, y: Int, isLong: Boolean) {
        if (!isLong && gift(x.toFloat(), y.toFloat())?.let(onGift) == true) return
        view.pick(x, height - y, main) { hit ->
            if (isClosed) return@pick
            val shapes = engine.renderableManager
            /** 小玩法台上的先挑：气球、它拿着的东西；底下是谁也告诉它。 */
            fun isGame(id: String?) = !isLong && onGame(x / density, y / density, id)
            if (!shapes.hasComponent(hit.renderable)) { isGame(null); return@pick }
            val one = shapes.getInstance(hit.renderable)
            if (gate?.entities?.contains(hit.renderable) == true) {
                Log.i(TAG, "点到门")
                return@pick onDoor()
            }
            suits.firstOrNull { hit.renderable in it.asset.entities }?.let { suit -> // 点到身上的衣服，就是点到它
                Log.i(TAG, "点到 ${suit.who}")
                if (isGame(suit.who)) return@pick
                look.things.firstOrNull { it.id == suit.who }?.let { onTap(it, x.toFloat(), y.toFloat(), isLong) }
                return@pick
            }
            val leaf = lush.owner(hit.renderable)
            val behind = if (lush.isLow(hit.renderable)) near(x.toFloat(), y.toFloat()) else null
            val names = if (leaf != null) listOf("paint_${behind ?: leaf}") else (0 until shapes.getPrimitiveCount(one)).map { shapes.getMaterialInstanceAt(one, it).name }
            val hitId = names.firstOrNull { it.startsWith("paint_") }?.removePrefix("paint_")
                ?: near(x.toFloat(), y.toFloat()) ?: run { isGame(null); return@pick } // 点在台上的东西上，就算它旁边的小动物
            // 桥栏杆是镂空的，后面的动物看得见，就该点得中
            val id = if (hitId == look.rail) near(x.toFloat(), y.toFloat()) ?: hitId else hitId
            Log.i(TAG, "点到 $id")
            if (isGame(id)) return@pick
            look.things.firstOrNull { it.id == id }?.let { onTap(it, x.toFloat(), y.toFloat(), isLong) }
        }
    }

    // MARK: 每一帧

    private val pulse = if (Pulse.isOn) Pulse() else null
    override fun doFrame(now: Long) {
        Choreographer.getInstance().postFrameCallback(this)
        pulse?.begin()
        todo.removeFirstOrNull()?.invoke()
        pulse?.mark("装")
        val gap = if (last == 0L) 0L else now - last
        val dt = gap / 1e9f
        last = now
        life?.step(dt)?.let { all ->
            pulse?.mark("算")
            pose(all)
            pulse?.mark("摆")
            val sky = Core.Life.CAMERA + cast.size * Core.Life.WIDTH + Core.Life.BITS
            life?.stage { props, n -> game.show(props, n, shade(all[sky], all[sky + 1])) }
            pulse?.mark("台")
            lush.step(dt, awake, still, floatArrayOf(all[0], all[1], all[2]), isGentle) { props[it]?.entity }
            pulse?.mark("草")
            if (isTold) tell(now)
        } ?: home()
        while (true) onShow(life?.next() ?: break)
        pulse?.mark("说")
        val swap = swap ?: return
        val isDrawn = (!isShown || Pulse.allows(now, ease)) && screen.isReadyToRender && renderer.beginFrame(swap, now)
        if (isDrawn) {
            renderer.render(view)
            renderer.endFrame()
            pulse?.drew()
            if (++frames == 1) Log.i(TAG, "第一帧：${look.name}")
        } else pulse?.skip()
        open(dt, isDrawn)
        if (isShown) ease.step(dt, isDrawn)
        pulse?.mark("画")
        pulse?.end(gap)
    }

    /** 照 Life 给的数摆好镜头、每只动物、每样会动的布景。 */
    private fun pose(all: FloatArray) {
        camera.lookAt(all[0].toDouble(), all[1].toDouble(), all[2].toDouble(), all[3].toDouble(), all[4].toDouble(), all[5].toDouble(), 0.0, 1.0, 0.0)
        val moves = engine.transformManager
        moves.openLocalTransformTransaction()
        var feet = 0
        cast.forEachIndexed { i, one ->
            val k = Core.Life.CAMERA + i * Core.Life.WIDTH
            when (one) {
                is Performer -> {
                    turned(all, k, all[k + 7] * scales.getOrPut(i) { look.things.first { it.id == life?.names?.get(i) }.scale })
                    for (axis in 0..2) spot[12 + axis] = all[k + axis]
                    moves.setTransform(moves.getInstance(one.root), spot)
                    bodies[one.id]?.let { b -> lush.foot(feet++, all[k], all[k + 1], all[k + 2], (b[3] - b[0]) * scales[i]!!, (b[4] - b[1]) * scales[i]!!, look.things.any { it.id == one.id && it.swims }) }
                    if (one.animator.animationCount > 0) {
                        one.animator.applyAnimation(0, all[k + 8] + FRAME)
                        if (all[k + 10] < 1) one.animator.applyCrossFade(0, all[k + 9] + FRAME, all[k + 10])
                        one.animator.updateBoneMatrices()
                    }
                    // 衣服和动物同一副骨头、同一条时间轴：摆在一处，播同一段
                    for (suit in suits) if (suit.isOn && suit.who == one.id) {
                        moves.setTransform(moves.getInstance(suit.asset.root), spot)
                        suit.animator.applyAnimation(0, all[k + 8] + FRAME)
                        if (all[k + 10] < 1) suit.animator.applyCrossFade(0, all[k + 9] + FRAME, all[k + 10])
                        suit.animator.updateBoneMatrices()
                    }
                }
                is Prop -> {
                    // 绕自己原来的位置转、放大，再挪开一点
                    turned(all, k, all[k + 7])
                    for (axis in 0..2) spot[12 + axis] = 0f
                    val rest = one.rest.copyOf().also { it[12] = 0f; it[13] = 0f; it[14] = 0f }
                    Matrix.multiplyMM(made, 0, spot, 0, rest, 0)
                    for (axis in 0..2) made[12 + axis] = one.rest[12 + axis] + all[k + axis]
                    moves.setTransform(moves.getInstance(one.entity), made)
                }
            }
        }
        moves.commitLocalTransformTransaction()
        stand(all)
        val from = Core.Life.CAMERA + cast.size * Core.Life.WIDTH
        all.copyInto(bits, 0, from, from + Core.Life.BITS)
        val sky = from + Core.Life.BITS
        tint(all[sky], all[sky + 1])
        lush.hour(all[sky], all[sky + 1], awake.size / look.things.size.toFloat())
        if (bits[0] > 0) {
            val far = maxOf(0.001f, kotlin.math.sqrt((0..2).map { all[it] - all[it + 3] }.fold(0f) { sum, d -> sum + d * d }))
            lean = abs(all[1] - all[4]) / far
            onBits()
        }
        val k = all.size - Core.Life.WISH
        hang(cloud, all, k)
        hang(toy, all, k + 6)
        stage(all, sky + Core.Life.HOUR, feet)
    }

    // MARK: 小玩法台上的（GameStage.kt）

    /** 点在画面上哪里（dp）、底下是哪样东西；返回 true 就是台上的，办了。 */
    var onGame: (Float, Float, String?) -> Boolean = { _, _, _ -> false }
    /** 要她的一张画（key 见 Port/Stage.swift）鼓成多大的，做好了交回来。 */
    var onToy: (String, Float, (ByteArray, Bitmap) -> Unit) -> Unit = { _, _, _ -> }
    private val game by lazy { GameStage(engine, scene, { id -> life?.shape(id) }, { bytes -> make(bytes)?.asset?.also { asset -> stuff.removeAll { it.asset === asset } } }, loader::destroyAsset, ::texture, SMOOTH, { key, size, done ->
        onToy(key, size) { bytes, page -> todo.addLast { if (!isClosed) done(bytes, page) } }
    }, ::copy) }

    /** 她随便画的一张，见 GameStage.paper。 */
    fun paper(name: String, page: Bitmap) = todo.addLast { if (!isClosed) game.paper(name, page) }

    /** 夜里、晚霞时，东西的颜色乘多少（红绿蓝）。 */
    private fun shade(night: Float, glow: Float) = FloatArray(3) { (1 + (DUSK[it] - 1) * glow) * (1 + (DIM[it] - 1) * night) }

    /** 照着世界里的一样东西再装一份，贴上她的画；还回模型，和它原来占的地方。在后台读，不卡住。 */
    private fun copy(id: String, done: (FilamentAsset, FloatArray) -> Unit) {
        val one = look.things.firstOrNull { it.id == id } ?: return
        kotlin.concurrent.thread(name = "copy") {
            val name = if (!one.isActor) "scene" else if (Lush.isFurry(context, world, id)) "fur/$id" else id
            val all = context.assets.open("models/$world/$name.glb").use { it.readBytes() }
            val bytes = (if (one.isActor) all else Glb.only(all, one.entity ?: return@thread)) ?: return@thread
            main.post { if (!isClosed) todo.addLast {
                make(bytes)?.asset?.let { asset ->
                    asset.instance.animator.run { if (animationCount > 0) { applyAnimation(0, FRAME); updateBoneMatrices() } }
                    note(asset)
                    pages[id]?.let { page -> asset.instance.materialInstances.filter { it.name == "paint_$id" }.forEach { it.setParameter("baseColorMap", page, SMOOTH) } }
                    done(asset, measure(asset))
                }
            } }
        }
    }

    // MARK: 每天的惊喜

    /** 每一格里的模型：form 是哪张线稿，换了样子就重做，只换了颜色就重贴。 */
    private class Gift(val form: String, val art: String, val made: Made) { var spot = FloatArray(4); var size = 0f; var grown = 0f; var hasShade = true }
    private val gifts = arrayOfNulls<Gift>(Core.Life.GIFTS + Core.Life.CROPS)
    private var halo: Made? = null
    private var haloLook: MaterialInstance? = null

    /** 第 slot 格摆上她画的那件，最长一边 size 米。模型在外面做好了交进来。art 是哪张画：一次种出来的几个用同一张。 */
    fun put(slot: Int, form: String, bytes: ByteArray, page: Bitmap, size: Float, art: String = "gift:$slot") {
        todo.addLast {
            val old = gifts[slot]?.takeIf { it.form == form && it.art == art }
            val shared = pages[art]?.takeIf { gifts.withIndex().any { (i, it) -> i != slot && it?.art == art } }
            if (old == null) clear(slot)
            val one = old ?: make(bytes)?.let { Gift(form, art, it) } ?: return@addLast
            one.size = size
            gifts[slot] = one
            val map = shared ?: texture(page)
            one.made.asset.instance.materialInstances.filter { it.name == Glb.PAINT }.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
            if (shared == null) pages.put(art, map)?.let(engine::destroyTexture)
            life?.made(slot)
            Log.i(TAG, "摆好惊喜 $slot $form")
        }
    }

    /** 第 slot 格只换她画的颜色，换好了叫 done。 */
    fun repaint(slot: Int, page: Bitmap, done: () -> Unit = {}) {
        todo.addLast {
            gifts[slot]?.let { one ->
                val map = texture(page)
                one.made.asset.instance.materialInstances.filter { it.name == Glb.PAINT }.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
                pages.put("gift:$slot", map)?.let(engine::destroyTexture)
            }
            done()
        }
    }

    /** 第 slot 格空了。 */
    fun clear(slot: Int) {
        val old = gifts[slot] ?: return
        gifts[slot] = null
        scene.removeEntities(old.made.asset.entities)
        stuff.removeAll { it.asset === old.made.asset }
        loader.destroyAsset(old.made.asset)
        if (gifts.none { it?.art == old.art }) pages.remove(old.art)?.let(engine::destroyTexture)
    }

    /** 翻好的土：几个压扁的圆球，每个六个数（位置、三个方向多大）。 */
    fun till(balls: FloatArray) {
        todo.addLast {
            soil = soil ?: make(Glb.mound(balls, android.graphics.Color.parseColor("#a9774f")))?.also {
                it.isIn = true
                scene.addEntities(it.asset.entities)
            }
        }
    }
    private var soil: Made? = null

    private fun stage(all: FloatArray, from: Int, feet: Int) {
        var foot = feet
        for ((slot, one) in gifts.withIndex()) {
            one ?: continue
            val isCrop = slot >= Core.Life.GIFTS
            val k = if (isCrop) from + Core.Life.GIFT + (slot - Core.Life.GIFTS) * 9 else from + slot * 8
            val grown = all[k + 4]
            one.grown = grown
            val isOn = grown > 0.001f
            if (isOn != one.made.isIn) {
                one.made.isIn = isOn
                if (isOn) scene.addEntities(one.made.asset.entities) else scene.removeEntities(one.made.asset.entities)
            }
            if (!isOn) continue
            // 站的地方、朝着她、多大；再跳起来、歪一点、压扁一点
            val m = FloatArray(16)
            Matrix.setIdentityM(m, 0)
            Matrix.translateM(m, 0, all[k], all[k + 1], all[k + 2])
            Matrix.rotateM(m, 0, Math.toDegrees(all[k + 3].toDouble()).toFloat(), 0f, 1f, 0f)
            Matrix.scaleM(m, 0, grown, grown, grown)
            Matrix.translateM(m, 0, 0f, all[k + 5], 0f)
            Matrix.rotateM(m, 0, Math.toDegrees(all[k + 6].toDouble()).toFloat(), 0f, 0f, 1f)
            Matrix.scaleM(m, 0, 1 + all[k + 7] * 0.6f, 1 - all[k + 7], 1 + all[k + 7] * 0.6f)
            engine.transformManager.run { setTransform(getInstance(one.made.asset.root), m) }
            one.spot = floatArrayOf(all[k], all[k + 1] + one.size * grown / 2, all[k + 2], 1f)
            val hasShade = !isCrop || all[k + 8] > 0 // 篮子里的不落影子在半空
            if (hasShade != one.hasShade) {
                one.hasShade = hasShade
                engine.renderableManager.run { for (e in one.made.asset.renderableEntities) setCastShadows(getInstance(e), hasShade) }
            }
            if (hasShade) lush.foot(foot++, all[k], all[k + 1], all[k + 2], one.size * grown * 0.8f, one.size * grown, false)
        }
        lush.bare(foot)
        glow(all, from + Core.Life.GIFTS * 8)
    }

    /** 门口的惊喜脚下亮一圈。 */
    private fun glow(all: FloatArray, k: Int) {
        val bright = all[k + 3]
        if (bright > 0 && halo == null) {
            halo = make(Glb.halo(1.5f))
            stuff.removeAll { it.asset === halo?.asset } // 光不跟着天色变暗
            haloLook = halo?.asset?.instance?.materialInstances?.firstOrNull()?.also { look ->
                look.setParameter("baseColorMap", texture(Glb.light(android.graphics.Color.parseColor("#ffe9a0"))).also { pages["halo"] = it }, SMOOTH)
            }
        }
        val one = halo ?: return
        val isOn = bright > 0
        if (isOn != one.isIn) {
            one.isIn = isOn
            if (isOn) scene.addEntities(one.asset.entities) else scene.removeEntities(one.asset.entities)
        }
        if (!isOn) return
        haloLook?.setParameter("baseColorFactor", 1f, 1f, 1f, bright)
        val m = FloatArray(16)
        Matrix.setIdentityM(m, 0)
        Matrix.translateM(m, 0, all[k], all[k + 1] + 0.02f, all[k + 2])
        engine.transformManager.run { setTransform(getInstance(one.asset.root), m) }
    }

    /** 手指点的是哪一件；旁边有只小动物离手指更近，就算它的。 */
    private fun gift(x: Float, y: Float): Int? {
        val best = gifts.indices.mapNotNull { i -> spot("gift:$i")?.let { Triple(i, kotlin.math.hypot(x - it[0], y - it[1]), it[2]) } }
            .filter { it.second < maxOf(it.third * 1.1f, 40 * density) }.minWithOrNull(compareBy({ gifts[it.first]?.form == "crate" }, { it.second })) ?: return null // 篮子里的先于篮子
        val animal = near(x, y)?.let(::spot)?.let { kotlin.math.hypot(x - it[0], y - it[1]) } ?: Float.MAX_VALUE
        return best.first.takeIf { best.second <= animal }
    }

    // MARK: 小故事的水花、泡泡、爱心

    private val bits = FloatArray(Core.Life.BITS)
    /** 平放在水面上的圈看起来有多扁。 */
    var lean = 0.6f
        private set
    /** 这一帧有东西要画。 */
    var onBits: () -> Unit = {}

    /** 正冒着的每一个：哪一种（1 水珠 2 泡泡 3 水圈 4 爱心）、屏幕上哪里、多大、多实。 */
    fun storyBits(body: (Int, Float, Float, Float, Float) -> Unit) {
        for (k in bits.indices step 6) {
            if (bits[k] == 0f) return
            val p = project(floatArrayOf(bits[k + 1], bits[k + 2], bits[k + 3], 1f), bits[k + 4]) ?: continue
            body(bits[k].toInt(), p[0], p[1], p[2], bits[k + 5])
        }
    }

    // MARK: 穿着的衣服

    /** 一件穿着的：key 是 "衣服:哪一版"。读好了先不放进画面，轮到穿才放。 */
    private class Suit(val who: String, val key: String, val asset: FilamentAsset, val animator: Animator, val map: Texture) { var isOn = false }
    private val suits = mutableListOf<Suit>()
    /** 每只该穿哪几件。 */
    private val outfits = mutableMapOf<String, List<String>>()

    fun hasSuit(who: String, key: String) = suits.any { it.who == who && it.key == key }

    /** 读好一件，page 是她画的那一版。 */
    fun tailor(who: String, key: String, bytes: ByteArray, page: Bitmap) = todo.addLast {
        if (hasSuit(who, key)) return@addLast
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
        val asset = loader.createAsset(buffer) ?: return@addLast
        dyes(bytes, asset)
        fetcher.loadResources(asset)
        val animator = asset.instance.animator
        asset.releaseSourceData()
        lush.trace(asset, who)
        val map = texture(page)
        asset.instance.materialInstances.filter { it.name == "paint_" + key.substringBefore(':') }.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
        suits += Suit(who, key, asset, animator, map)
        change(who, clears = false) // 先读好、还没轮到穿的留着
    }

    /** 身上就穿这几件，没读好的读好了再穿上；worn 是占着哪几类。 */
    fun wear(who: String, keys: List<String>, worn: Int) = todo.addLast {
        outfits[who] = keys
        lush.tuck(who, worn)
        change(who, clears = true)
    }

    private fun change(who: String, clears: Boolean) {
        val keys = outfits[who] ?: return
        for (one in suits.filter { it.who == who }) {
            if (one.key in keys) {
                if (!one.isOn) scene.addEntities(one.asset.entities)
                one.isOn = true
            } else if (clears) {
                if (one.isOn) scene.removeEntities(one.asset.entities)
                lush.forget(one.asset)
                stuff.removeAll { it.asset === one.asset }
                loader.destroyAsset(one.asset)
                engine.destroyTexture(one.map)
                suits -= one
            }
        }
        Log.i(TAG, "$who 穿着 ${suits.filter { it.who == who && it.isOn }.joinToString(" ") { it.key.substringBefore(':') }}")
    }

    // MARK: 许愿送来的

    /** 现做的模型：乌云，和她画的吃的。大小是 0 的时候不在画面里。 */
    private class Made(val asset: FilamentAsset) { var isIn = false }
    private var cloud: Made? = null
    private var toy: Made? = null

    private fun make(bytes: ByteArray): Made? {
        val buffer = ByteBuffer.allocateDirect(bytes.size).order(ByteOrder.nativeOrder()).put(bytes).apply { flip() }
        val asset = loader.createAsset(buffer) ?: return null.also { Log.e(TAG, "做好的模型打不开") }
        dyes(bytes, asset)
        fetcher.loadResources(asset)
        asset.releaseSourceData()
        return Made(asset)
    }

    /** 她画的吃的装进画面，page 是她的画；装好了叫 done，再让乌云送来。 */
    fun bring(bytes: ByteArray, page: Bitmap, done: () -> Unit) {
        todo.addLast {
            if (cloud == null) cloud = make(Glb.cloud())
            toy?.let { old ->
                scene.removeEntities(old.asset.entities)
                stuff.removeAll { it.asset === old.asset }
                loader.destroyAsset(old.asset)
            }
            toy = make(bytes)
            val map = texture(page)
            toy?.asset?.instance?.materialInstances?.filter { it.name == Glb.PAINT }?.forEach { it.setParameter("baseColorMap", map, SMOOTH) }
            pages.put(Glb.PAINT, map)?.let(engine::destroyTexture)
            done()
        }
    }

    private fun hang(one: Made?, all: FloatArray, k: Int) {
        one ?: return
        val isOn = all[k + 3] > 0.001f
        if (isOn != one.isIn) {
            one.isIn = isOn
            if (isOn) scene.addEntities(one.asset.entities) else scene.removeEntities(one.asset.entities)
        }
        if (!isOn) return
        val yaw = all[all.size - 1]
        val m = FloatArray(16)
        m[0] = cos(yaw) * all[k + 3]; m[2] = -sin(yaw) * all[k + 3]
        m[5] = all[k + 4]
        m[8] = sin(yaw) * all[k + 5]; m[10] = cos(yaw) * all[k + 5]
        for (a in 0..2) m[12 + a] = all[k + a]
        m[15] = 1f
        engine.transformManager.run { setTransform(getInstance(one.asset.root), m) }
        if (one === toy) toyAt = floatArrayOf(all[k], all[k + 1] + 0.3f * all[k + 4], all[k + 2], 1f)
    }
    private var toyAt: FloatArray? = null

    /** 吃的在屏幕上哪里、大概多大。 */
    fun toySpot() = toyAt?.let { project(it.copyOf(), 0.3f) }

    /** 门多大：长出来的时候从小变大。 */
    private fun stand(all: FloatArray) {
        all.copyInto(doorNow, 0, all.size - Core.Life.DOOR - Core.Life.WISH, all.size - Core.Life.WISH)
        val one = door ?: return
        val size = doorNow[0]
        if (size <= 0) return
        if (!hasDoor) { hasDoor = true; gate?.let { scene.addEntities(it.entities) }; Log.i(TAG, "门出现了") }
        val m = FloatArray(16).also { it[0] = size; it[5] = size; it[10] = size; it[15] = 1f }
        for (a in 0..2) m[12 + a] = one.rest[12 + a]
        engine.transformManager.run { setTransform(getInstance(one.entity), m) }
    }

    /** 门打开了几成。 */
    val doorOpen get() = if (hasDoor) doorNow[1] else 0f

    /** 门上和正飞着的星星，在屏幕上哪里、多大、哪一种。 */
    fun doorStars(body: (Float, Float, Float, Int) -> Unit) {
        if (!hasDoor) return
        for (i in 0 until doorNow[2].toInt()) {
            val k = 3 + i * 5
            val p = project(floatArrayOf(doorNow[k], doorNow[k + 1], doorNow[k + 2], 1f), doorNow[k + 3]) ?: continue
            body(p[0], p[1], p[2], doorNow[k + 4].toInt())
        }
    }

    private val spot = FloatArray(16).also { it[15] = 1f }
    private val made = FloatArray(16)
    private val scales = mutableMapOf<Int, Float>()

    /** 四元数加放大，写进 spot 的左上角。 */
    private fun turned(all: FloatArray, k: Int, size: Float) {
        val x = all[k + 3]; val y = all[k + 4]; val z = all[k + 5]; val w = all[k + 6]
        spot[0] = (1 - 2 * (y * y + z * z)) * size; spot[1] = 2 * (x * y + z * w) * size; spot[2] = 2 * (x * z - y * w) * size
        spot[4] = 2 * (x * y - z * w) * size; spot[5] = (1 - 2 * (x * x + z * z)) * size; spot[6] = 2 * (y * z + x * w) * size
        spot[8] = 2 * (x * z + y * w) * size; spot[9] = 2 * (y * z - x * w) * size; spot[10] = (1 - 2 * (x * x + y * y)) * size
    }

    private val see = FloatArray(16)
    private val flat = DoubleArray(16)

    /** 一样东西在屏幕上哪里、大概多大：x、y、半径。看不见就是 null。 */
    fun spot(id: String): FloatArray? {
        if (id.startsWith("at:")) return id.drop(3).split(",").map(String::toFloat).let { (x, y, z, size) -> project(floatArrayOf(x, y, z, 1f), size) }
        if (id.startsWith("gift:")) return gifts.getOrNull(id.drop(5).toInt())?.takeIf { it.grown > 0.05f }?.let { project(it.spot.copyOf(), it.size * it.grown / 2) }
        val one = if (id == Core.Life.DOOR_ID) door.takeIf { hasDoor } else cast.firstOrNull { it is Performer && it.id == id || it is Prop && it.id == id }
        val moves = engine.transformManager
        val at = FloatArray(4)
        val size: Float
        when (one) {
            is Performer -> {
                val body = bodies.getValue(id)
                val m = moves.getTransform(moves.getInstance(one.root), FloatArray(16))
                Matrix.multiplyMV(at, 0, m, 0, floatArrayOf((body[0] + body[3]) / 2, (body[1] + body[4]) / 2, (body[2] + body[5]) / 2, 1f), 0)
                size = maxOf(body[3] - body[0], body[4] - body[1], body[5] - body[2]) / 2 * kotlin.math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2])
            }
            is Prop -> {
                val b = box(one.entity) ?: return null
                for (a in 0..2) at[a] = (b[a] + b[3 + a]) / 2
                at[3] = 1f
                size = maxOf(b[3] - b[0], b[4] - b[1], b[5] - b[2]) / 2
            }
            else -> return null
        }
        return project(at, size)
    }

    /** 一样布景现在在世界里从哪到哪：最小的三个数、最大的三个数。 */
    private fun box(root: Int): FloatArray? {
        val moves = engine.transformManager
        val shapes = engine.renderableManager
        val out = floatArrayOf(1e9f, 1e9f, 1e9f, -1e9f, -1e9f, -1e9f)
        for (e in parts(root)) if (shapes.hasComponent(e)) {
            val box = shapes.getAxisAlignedBoundingBox(shapes.getInstance(e), null)
            val m = moves.getWorldTransform(moves.getInstance(e), FloatArray(16))
            for (a in 0..2) {
                val c = m[a] * box.center[0] + m[4 + a] * box.center[1] + m[8 + a] * box.center[2] + m[12 + a]
                val h = abs(m[a]) * box.halfExtent[0] + abs(m[4 + a]) * box.halfExtent[1] + abs(m[8 + a]) * box.halfExtent[2]
                out[a] = minOf(out[a], c - h)
                out[3 + a] = maxOf(out[3 + a], c + h)
            }
        }
        return out.takeIf { it[0] <= it[3] }
    }

    /** 屏幕这里是哪只小动物：草尖挡在它脚前面，点它的脚也算点它。 */
    /** 画面上这一点落在哪只涂好的小动物身上，旁边一点也算。 */
    fun actorNear(x: Float, y: Float, awake: Set<String>, least: Float): String? = look.things.filter { it.isActor && it.id in awake }.mapNotNull { one ->
        spot(one.id)?.let { Triple(one.id, kotlin.math.hypot(x - it[0], y - it[1]), maxOf(it[2] * 1.3f, least)) }
    }.filter { it.second < it.third }.minByOrNull { it.second }?.first

    private fun near(x: Float, y: Float): String? = look.things.filter { it.isActor }.mapNotNull { one ->
        spot(one.id)?.let { one.id to kotlin.math.hypot(x - it[0], y - it[1]) / maxOf(it[2], 1f) }
    }.filter { it.second < 0.8f }.minByOrNull { it.second }?.first

    private fun project(at: FloatArray, size: Float): FloatArray? {
        camera.getViewMatrix(see)
        camera.getProjectionMatrix(flat)
        val p = FloatArray(4)
        Matrix.multiplyMV(p, 0, see, 0, at, 0)
        val far = -p[2]
        if (far < 0.1f) return null
        val high = (flat[5] / far).toFloat() * height / 2
        return floatArrayOf(((flat[0] * p[0] / far + 1) / 2 * width).toFloat(), ((1 - flat[5] * p[1] / far) / 2 * height).toFloat(), size * high)
    }

    private fun parts(root: Int): List<Int> {
        val moves = engine.transformManager
        return listOf(root) + moves.getChildren(moves.getInstance(root), null).flatMap { parts(it) }
    }

    /** 自动试玩用：每半秒在日志里说一次每只动物在屏幕的哪里，它们会走，写死的位置点不着。 */
    var isTold = false
    private var told = 0L

    private fun tell(now: Long) {
        if (now - told < 500_000_000) return
        told = now
        for (id in look.things.map { it.id } + Core.Life.DOOR_ID + gifts.indices.map { "gift:$it" }) spot(id)?.let { Log.i(TAG, "在 $id ${it[0].toInt()} ${it[1].toInt()}") }
        if (game.count > 0) Log.i(TAG, "台上有 ${game.count} 件")
        if (look.plot != null) Log.i(TAG, "菜地该点 gift:${life?.wants(false)} 别的 gift:${life?.wants(true)}")
    }

    /** 还没装完时镜头先放好，那时宇宙那一页还盖着。 */
    private fun home() {
        val p = Math.toRadians(-look.pitch.toDouble())
        val y = Math.toRadians(look.yaw.toDouble())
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
                life?.size(width / density, height / density)
                camera.setProjection(40.0, width.toDouble() / height, 0.1, 200.0, Camera.Fov.VERTICAL)
            }
        }
        screen.attachTo(this)
    }

    fun resume() {
        if (isClosed) return
        pause() // 不会排进去两次
        last = 0L // 停着的时间不算
        Choreographer.getInstance().postFrameCallback(this)
    }
    fun pause() {
        drop()
        Choreographer.getInstance().removeFrameCallback(this)
    }

    fun close() {
        isClosed = true
        pause()
        life?.close()
        life = null
        screen.detach()
        lush.close()
        assets.forEach(loader::destroyAsset)
        suits.forEach { loader.destroyAsset(it.asset) }
        (listOfNotNull(cloud, toy, halo, soil) + gifts.mapNotNull { it?.made }).forEach { loader.destroyAsset(it.asset) }
        game.close()
        materials.destroyMaterials()
        materials.destroy()
        loader.destroy()
        fetcher.destroy()
        engine.destroy() // 剩下的跟着一起收走
    }

    companion object {
        private val SMOOTH by lazy { TextureSampler(TextureSampler.MinFilter.LINEAR_MIPMAP_LINEAR, TextureSampler.MagFilter.LINEAR, TextureSampler.WrapMode.CLAMP_TO_EDGE) } // 画图的库装好了才能建
        const val TAG = "ColorWorld"
        /** 都装好以后最多再等几秒。 */
        private const val WAIT = 6f
        /** 晚霞、夜里乘的颜色：地上的、天空、没涂的白纸。 */
        private val DUSK = floatArrayOf(1.05f, 0.93f, 0.85f)
        private val DUSK_SKY = floatArrayOf(0.97f, 0.82f, 0.86f)
        private val DIM = floatArrayOf(0.66f, 0.70f, 0.93f)
        private val DIM_PLAIN = floatArrayOf(0.46f, 0.52f, 0.78f)
        private val DIM_SKY = floatArrayOf(0.28f, 0.32f, 0.56f)
        /** 模型的时间轴从第 1 帧开始，第 1 帧在 1/24 秒。 */
        private const val FRAME = 1 / 24f

        // 下面的属性一建就要用 Filament，所以类一加载就先把它的库装进来
        init { Utils.init() }
    }
}
