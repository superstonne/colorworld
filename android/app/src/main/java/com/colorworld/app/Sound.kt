package com.colorworld.app

import android.animation.ValueAnimator
import android.content.res.AssetManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.io.IOException
import java.security.MessageDigest
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** 说话、提示音、背景音乐。照着 iPad 的 Sound.swift 和 RecordedSpeech.swift；录音都在安装包里，不用联网。 */
class Sound(private val assets: AssetManager) {
    private val main = Handler(Looper.getMainLooper())
    private val how = AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()

    /** 打开安装包里的一段录音；没有就是 null。 */
    private fun player(path: String): MediaPlayer? {
        val file = try { assets.openFd("content/$path") } catch (_: IOException) { return null }
        val player = MediaPlayer()
        return try {
            file.use { player.setAudioAttributes(how); player.setDataSource(it) }
            player.prepare()
            player
        } catch (e: Exception) { // 解不开的一段不能让整个 App 停下
            Log.e(WorldView.TAG, "放不了 $path", e)
            player.release()
            null
        }
    }

    // MARK: 说话

    private val waiting = ArrayDeque<String>()
    private var talking: MediaPlayer? = null
    private var isResting = false

    /** 说一句，打断正在说的。先英文，中文跟在后面。 */
    fun say(said: Core.Said?) {
        said ?: return
        hush()
        said.en?.let { waiting += "en-US|normal|$it" }
        said.zh?.let { zh -> "zh-CN|normal|$zh".let { if (said.isLater) main.postDelayed({ waiting += it; next() }, LATER, 4000) else waiting += it } }
        next()
    }

    /** 不说了，也不说等着的那句。 */
    fun hush() {
        main.removeCallbacksAndMessages(LATER)
        waiting.clear()
        talking?.release()
        talking = null
    }

    private fun next() {
        if (talking != null || isResting) return
        val line = waiting.removeFirstOrNull() ?: return
        val voice = player("voices/shared/${number(line)}.m4a")
        Log.i(WorldView.TAG, (if (voice == null) "没有录音 " else "说 ") + line.substringAfterLast('|'))
        if (voice == null) return next()
        talking = voice
        voice.setOnCompletionListener {
            it.release()
            if (talking === it) { talking = null; next() }
        }
        voice.start()
    }

    /** 录音的文件名从这句话算出来，和 iPad 一样。 */
    private fun number(line: String) = MessageDigest.getInstance("SHA-256").digest(line.toByteArray()).take(8).joinToString("") { "%02x".format(it) }

    // MARK: 录好的声音和音乐

    private var music: MediaPlayer? = null
    private var tune = ""
    private var volume = 0f

    /** 放一个录好的声音，没有这个文件就不响。 */
    fun play(name: String, volume: Float) {
        if (isResting) return
        player("sounds/$name.m4a")?.run {
            setVolume(volume, volume)
            setOnCompletionListener { it.release() }
            start()
        }
    }

    /** 世界的背景音乐，很轻，一直循环，慢慢响起来。没有就安静。 */
    fun startMusic(name: String) {
        if (tune == name) return
        tune = name
        music?.release()
        val now = player("sounds/$name.m4a")
        music = now
        now ?: return
        now.isLooping = true
        now.setVolume(0f, 0f)
        if (!isResting) now.start()
        ValueAnimator.ofFloat(0f, MUSIC).apply {
            duration = 3000
            addUpdateListener { if (music === now) { volume = it.animatedValue as Float; now.setVolume(volume, volume) } else it.cancel() }
            start()
        }
    }

    // MARK: 提示音

    /** 代码合成的一声。slide 是滑到的频率。 */
    fun tone(frequency: Double, seconds: Double = 0.12, volume: Float = 0.16f, slide: Double? = null) {
        if (isResting) return
        val count = (seconds * RATE).toInt()
        val samples = ShortArray(count)
        var phase = 0.0
        for (i in 0 until count) {
            val t = i.toDouble() / count
            phase += 2 * PI * (slide?.let { frequency * (it / frequency).pow(t) } ?: frequency) / RATE
            samples[i] = (sin(phase) * volume * min(1.0, i / 120.0) * 0.005.pow(t) * Short.MAX_VALUE).toInt().toShort() // 开头渐入，避免爆音
        }
        val track = try {
            AudioTrack.Builder().setAudioAttributes(how).setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(count * 2)
                .setAudioFormat(AudioFormat.Builder().setEncoding(AudioFormat.ENCODING_PCM_16BIT).setSampleRate(RATE).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .build()
        } catch (_: UnsupportedOperationException) { return }
        if (track.write(samples, 0, count) == count) track.play()
        main.postDelayed(track::release, (seconds * 1000).toLong() + 200)
    }

    // MARK: 进出

    fun rest() {
        isResting = true
        hush()
        music?.pause()
    }

    fun resume() {
        isResting = false
        music?.start()
    }

    fun close() {
        hush()
        music?.release()
        music = null
    }

    private companion object {
        const val RATE = 44100
        const val MUSIC = 0.16f
        val LATER = Any()
    }
}
