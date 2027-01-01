package com.colorworld.app

import android.os.Debug
import android.util.Log

/** 查哪里卡：--ez pulse true 才有。哪一帧晚了，是哪一步花的时间；每 10 秒报一次总账。 */
class Pulse {
    private val steps = mutableListOf<Pair<String, Long>>()
    private var start = 0L
    private var at = 0L
    private var frames = 0
    private var skips = 0
    private var late = 0
    private var all = 0L
    private var work = 0L
    private var longest = 0L
    private var shown = 0L
    private var gcs = 0L

    fun begin() { start = System.nanoTime(); at = start; steps.clear() }
    fun mark(name: String) { val now = System.nanoTime(); steps += name to now - at; at = now }
    private var stuck = 0
    /** 显卡还没忙完，这一帧没画。连着几帧就是画面停住了。 */
    fun skip() { skips++; stuck++ }
    fun drew() { if (stuck > 2) Log.i(WorldView.TAG, "画面停了 ${stuck} 帧"); stuck = 0 }

    /** gap 是离上一帧多久（纳秒）。 */
    fun end(gap: Long) {
        val spent = System.nanoTime() - start
        frames++; all += gap; work += spent
        if (gap > longest) longest = gap
        val gc = Debug.getRuntimeStat("art.gc.gc-count").toLongOrNull() ?: 0
        if (gap > 40_000_000 || spent > 25_000_000) {
            late++
            Log.i(WorldView.TAG, "晚了 隔${gap / 1_000_000}毫秒 这帧忙了${spent / 1_000_000} 收垃圾${gc - gcs}次 " + steps.filter { it.second > 2_000_000 }.joinToString(" ") { "${it.first}${it.second / 1_000_000}" })
        }
        gcs = gc
        shown += gap
        if (shown < 10_000_000_000) return
        Log.i(WorldView.TAG, "脉搏 每秒${"%.1f".format(frames * 1e9 / all)}帧 平均忙${"%.1f".format(work / 1e6 / frames)}毫秒 最久隔${longest / 1_000_000} 晚了${late}次 显卡没跟上${skips}次 收垃圾共${gc}次 分了${Debug.getRuntimeStat("art.gc.bytes-allocated").toLong() / 1_000_000}MB")
        frames = 0; skips = 0; late = 0; all = 0; work = 0; longest = 0; shown = 0
    }

    companion object {
        var isOn = false
        /** 试省着画：--ei slow 60 装成一张画面要画 60 毫秒的慢显卡；省下来的草和画面大小会让它快一点。0 是不装。 */
        var slow = 0
        private var free = 0L
        fun allows(now: Long, ease: Ease): Boolean {
            if (slow == 0) return true
            if (now < free) return false
            val cost = slow * ease.scale * ease.scale * (0.5f + 0.5f * ease.grass(false).coerceAtMost(1f)) * (if (ease.hasShadow) 1f else 0.85f)
            free = now + (cost * 1_000_000).toLong()
            return true
        }
    }
}
