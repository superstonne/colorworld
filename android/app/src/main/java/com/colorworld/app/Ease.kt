package com.colorworld.app

/**
 * 画不过来的时候自己省着画。数的是真画出来的帧，显卡没跟上、跳过去的不算。
 * 一档一档省：先把画面画小一点再放大（几乎看不出来），还不行才少画草，再不行收影子，最后不画草。
 * 省到哪一档记在这台设备上，下次进世界直接用；隔一天松一档再试试，免得哪天手机发烫就一直省下去。
 */
class Ease(var level: Int, private val onChange: (Int) -> Unit) {
    private var settle = CALM
    private var time = 0f
    private var drawn = 0
    private var slow = 0f

    /** 每一帧叫一次：离上一帧几秒、这一帧画出来没有。 */
    fun step(dt: Float, isDrawn: Boolean) {
        if (level >= MOST) return
        if (dt > 2) { time = 0f; drawn = 0; slow = 0f; return } // 刚回来，停着的不算
        if (settle > 0) { settle -= dt; return }
        time += dt
        if (isDrawn) drawn++
        if (time < 1) return
        // 第一档看不大出来，不够顺就省；往后会少东西，真的卡才省
        slow = if (drawn / time < (if (level == 0) 45 else 27)) slow + time else 0f
        time = 0f
        drawn = 0
        if (slow < 4) return
        slow = 0f
        settle = CALM
        level++
        onChange(level)
    }

    /** 画面画几成大。 */
    val scale get() = if (level == 0) 1f else if (level < 3) 0.75f else 0.6f
    /** 草留几成；已经少种了的（isSparse）晚一档再减。 */
    fun grass(isSparse: Boolean) = when (level - if (isSparse) 1 else 0) { in -1..1 -> 1.15f; 2 -> 0.5f; 3 -> 0.25f; else -> if (level >= MOST) 0f else 0.25f }
    val hasShadow get() = level < 3

    companion object {
        /** 刚进来、刚换一档，先等几秒再数。 */
        private const val CALM = 5f
        const val MOST = 4
        /** 到了这一档，下次进世界小动物用光滑的、草少种。 */
        const val POOR = 2

        /** 上次记下的是 level，那天是第 day 天；今天从哪一档开始。 */
        fun start(level: Int, day: Long, today: Long) = (if (today > day) level - 1 else level).coerceIn(0, MOST)
    }
}
