package com.colorworld.app

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import java.io.File

/** 世界和画板。点世界里的一样东西打开它的涂色纸，画好了回到世界活过来。 */
class MainActivity : Activity() {
    private lateinit var frame: FrameLayout
    private lateinit var world: WorldView
    private lateinit var look: WorldLook
    private lateinit var store: ArtStore
    private val main = Handler(Looper.getMainLooper())
    private val undoFolder by lazy { File(filesDir, "undo") }

    private class Board(val id: String, val engine: PaintEngine, val view: BoardView, var isAwake: Boolean)
    private var board: Board? = null
    /** 正在打开画板，再点别的不算。 */
    private var isOpening = false

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        if (Build.VERSION.SDK_INT >= 30) { // 刘海那边也画满
            window.setDecorFitsSystemWindows(false)
            window.attributes = window.attributes.apply { layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS }
        }
        val folder = File(filesDir, "content")
        unpack(assets, folder)
        look = Core.open(folder, WORLD)
        store = ArtStore(File(filesDir, "worlds"))
        undoFolder.deleteRecursively() // 上次运行留下的撤销记录没用了
        world = WorldView(this, WORLD, look, ::open, intent.getBooleanExtra("vulkan", false))
        frame = FrameLayout(this).apply { addView(world) }
        setContentView(frame)
        // 截图用：adb shell am start … --ez painted true
        dress(isDemo = intent.getBooleanExtra("painted", false))
    }

    private fun sheet(one: WorldLook.Thing) = Sheet(assets, "content/worlds/$WORLD/${one.sheet}")

    /** 每样东西贴上她上次画的；没画过的是白纸。 */
    private fun dress(isDemo: Boolean) {
        for (one in look.things) if (!one.keepsLook) store.line.execute {
            val sheet = sheet(one)
            val saved = if (isDemo) null else store.read(WORLD, one.id)
            val fills = if (isDemo) demo(sheet, one.id) else saved?.first?.fills.orEmpty()
            val page = sheet.page(fills, saved?.second)
            main.post { world.show(one.id, page, isAwake = isDemo || saved?.first?.isAwake == true) }
        }
    }

    private fun demo(sheet: Sheet, id: String): Map<String, String> {
        val colors = Core.boxes[0].colors
        return sheet.inside.associate { it.toString() to colors[(id.hashCode() + it * 3).mod(10)].second }
    }

    // MARK: 画板

    private fun open(one: WorldLook.Thing) {
        if (board != null || isOpening) return
        isOpening = true
        store.line.execute {
            val saved = store.read(WORLD, one.id)
            val engine = PaintEngine(sheet(one), saved?.first, saved?.second, undoFolder)
            engine.sheet.silhouette // 在后台先算好，打开就能画
            engine.sheet.lines
            main.post { if (!isDestroyed) present(one.id, engine, saved?.first?.isAwake == true) }
        }
    }

    private fun present(id: String, engine: PaintEngine, isAwake: Boolean) {
        isOpening = false
        val view = BoardView(this, engine, ::close)
        board = Board(id, engine, view, isAwake)
        engine.onEdit = {
            view.refresh()
            main.removeCallbacks(save)
            main.postDelayed(save, 600)
        }
        frame.addView(view)
        view.alpha = 0f
        view.animate().alpha(1f).setDuration(220).withEndAction { if (board?.view === view) world.pause() }.start() // 盖住了就不用再画 3D
        listenBack(true)
        Log.i(WorldView.TAG, "打开画板 $id")
    }

    private val save = Runnable { keep() }

    private fun keep() {
        val board = board ?: return
        main.removeCallbacks(save)
        store.save(WORLD, board.id, board.engine.art(board.isAwake), board.engine.brushCopy())
    }

    /** 没点「画好了」就退出的，也把画贴上、存下，留着下次接着画。 */
    private fun close(isDone: Boolean) {
        val board = board ?: return
        board.view.finish()
        if (isDone) board.isAwake = true
        keep()
        this.board = null
        listenBack(false)
        world.resume()
        val engine = board.engine
        store.line.execute {
            val page = engine.page()
            engine.close()
            main.post { if (!isDestroyed) world.show(board.id, page, board.isAwake, soon = true, hops = isDone) }
        }
        board.view.animate().alpha(0f).setDuration(220).withEndAction { frame.removeView(board.view) }.start()
    }

    private val back: Any? = if (Build.VERSION.SDK_INT >= 33) OnBackInvokedCallback { close(false) } else null

    private fun listenBack(on: Boolean) {
        if (Build.VERSION.SDK_INT < 33) return
        val to = onBackInvokedDispatcher
        if (on) to.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, back as OnBackInvokedCallback)
        else to.unregisterOnBackInvokedCallback(back as OnBackInvokedCallback)
    }

    @Deprecated("安卓 12 和更早的返回键")
    @Suppress("DEPRECATION")
    override fun onBackPressed() = if (board != null) close(false) else super.onBackPressed()

    // MARK: 进出

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || Build.VERSION.SDK_INT < 30) return
        window.insetsController?.run {
            hide(WindowInsets.Type.systemBars())
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun onResume() {
        super.onResume()
        if (board == null) world.resume()
    }

    override fun onPause() {
        world.pause()
        board?.view?.finish()
        keep()
        store.flush() // 离开之前写完，后台被收走也不丢
        super.onPause()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        store.line.shutdown()
        world.close()
        super.onDestroy()
    }

    private companion object { const val WORLD = "forest" }
}
