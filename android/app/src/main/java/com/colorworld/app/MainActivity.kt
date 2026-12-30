package com.colorworld.app

import android.app.Activity
import android.os.Bundle
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import java.io.File

class MainActivity : Activity() {
    private lateinit var world: WorldView

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val folder = File(filesDir, "content")
        unpack(assets, folder)
        world = WorldView(this, "forest", Core.open(folder, "forest"), intent.getBooleanExtra("vulkan", false))
        // 截图用：adb shell am start … --ez painted true
        if (intent.getBooleanExtra("painted", false)) world.paintAll()
        setContentView(world)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || android.os.Build.VERSION.SDK_INT < 30) return
        window.insetsController?.run {
            hide(WindowInsets.Type.systemBars())
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        }
    }

    override fun onResume() {
        super.onResume()
        world.resume()
    }

    override fun onPause() {
        world.pause()
        super.onPause()
    }

    override fun onDestroy() {
        world.close()
        super.onDestroy()
    }
}
