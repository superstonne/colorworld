package com.colorworld.app

import android.animation.ValueAnimator
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.media.MediaPlayer
import android.os.Handler
import android.os.HandlerThread
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

/** 说话、提示音、背景音乐。照着 iPad 的 Sound.swift 和 RecordedSpeech.swift；录音都在安装包里，不用联网。
 * 全在自己的线程上做：打开录音、问系统有哪些声音都要等，等的时候她画的线不能断。 */
class Sound(context: Context) {
    private val assets = context.assets
    private val room = HandlerThread("sound").apply { start() }
    private val desk = Handler(room.looper)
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
    /** 正和小动物聊天：音乐、音效都停下，一说话就能听清。 */
    @Volatile var isLow = false
        set(new) { if (field != new) { field = new; desk.post { if (new) music?.pause() else if (hasSound && !isResting) music?.start() } } }
    /** 家长关了音效和音乐、关了朗读。 */
    @Volatile var hasVoice = true
    @Volatile var hasSound = true
        set(new) { field = new; desk.post { if (new && !isResting && !isLow) music?.start() else music?.pause() } }

    /** 正说着话。别的线程也能看。 */
    @Volatile var isTalking = false
        private set
    /** 没录的那几句让系统读，和 iPad 一样。reading 是正在读的编号，0 是没在读。 */
    private var reading = 0
    private var count = 0
    private var hasReader = false
    private val reader: TextToSpeech = TextToSpeech(context.applicationContext) { state -> desk.post { hasReader = state == TextToSpeech.SUCCESS } }

    init {
        reader.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(id: String) {}
            override fun onDone(id: String) = over(id)
            @Deprecated("旧的") override fun onError(id: String) = over(id)
            override fun onError(id: String, code: Int) = over(id)
            private fun over(id: String) { desk.post { if (reading.toString() == id) { reading = 0; next() } } }
        })
    }

    /** 只用装在机器里的声音，不联网。没有就不读。 */
    private fun read(line: String): Boolean {
        if (!hasReader) return false
        val language = if (line.startsWith("en")) Locale.US else Locale.CHINA
        val voice = runCatching { reader.voices }.getOrNull().orEmpty()
            .filter { it.locale.language == language.language && !it.isNetworkConnectionRequired && TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in it.features }
            .maxWithOrNull(compareBy({ it.locale.country == language.country }, { it.quality })) ?: return false
        reader.setAudioAttributes(how)
        reader.voice = voice
        reading = ++count
        return (reader.speak(line.substringAfterLast('|'), TextToSpeech.QUEUE_FLUSH, null, reading.toString()) == TextToSpeech.SUCCESS).also { if (!it) reading = 0 }
    }

    /** 说一句，打断正在说的。先英文，中文跟在后面。 */
    fun say(said: Core.Said?) {
        said ?: return
        desk.post { talk(said) }
    }

    /** 慢慢再说一遍；没录慢的就不说。 */
    fun saySlowly(en: String) { desk.post { waiting += "en-US|slow|$en"; next() } }

    /** 跟在后面补一句中文。 */
    fun addChinese(zh: String) { desk.post { waiting += "zh-CN|normal|$zh"; next() } }

    /** 接在正在说的后面。 */
    fun add(en: String?, zh: String?) { desk.post { en?.let { waiting += "en-US|normal|$it" }; zh?.let { waiting += "zh-CN|normal|$it" }; next() } }

    /** 不说了，也不说等着的那句。 */
    fun hush() { desk.post(::quiet) }

    private fun talk(said: Core.Said) {
        quiet()
        said.en?.let { waiting += "en-US|normal|$it" }
        said.zh?.let { zh -> "zh-CN|normal|$zh".let { if (said.isLater) desk.postDelayed({ waiting += it; next() }, LATER, 4000) else waiting += it } }
        next()
    }

    private fun quiet() {
        desk.removeCallbacksAndMessages(LATER)
        waiting.clear()
        if (reading != 0) reader.stop()
        reading = 0
        talking?.release()
        talking = null
        isTalking = false
    }

    private fun next() {
        if (talking != null || reading != 0 || isResting) return
        if (!hasVoice) { waiting.clear(); isTalking = false; return }
        val line = waiting.removeFirstOrNull()
        isTalking = line != null
        line ?: return
        val voice = player("voices/shared/${number(line)}.m4a")
        val reads = voice == null && read(line)
        Log.i(WorldView.TAG, (if (voice != null) "说 " else if (reads) "系统读 " else "没有录音 ") + line.substringAfterLast('|'))
        if (voice == null) return if (reads) Unit else next()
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
    fun play(name: String, volume: Float) { desk.post { ring(name, volume) } }

    private fun ring(name: String, volume: Float) {
        if (isResting || isLow || !hasSound) return
        player("sounds/$name.m4a")?.run {
            setVolume(volume, volume)
            setOnCompletionListener { it.release() }
            start()
        }
    }

    /** 世界的背景音乐，很轻，一直循环，慢慢响起来。没有就安静。 */
    fun startMusic(name: String) { desk.post { sing(name) } }

    private fun sing(name: String) {
        if (tune == name) return
        tune = name
        music?.release()
        val now = player("sounds/$name.m4a")
        music = now
        now ?: return
        now.isLooping = true
        now.setVolume(0f, 0f)
        if (!isResting && !isLow && hasSound) now.start()
        ValueAnimator.ofFloat(0f, MUSIC).apply {
            duration = 3000
            addUpdateListener { if (music === now) { volume = it.animatedValue as Float; now.setVolume(volume, volume) } else it.cancel() }
            start()
        }
    }

    // MARK: 提示音

    /** 代码合成的一声。slide 是滑到的频率。 */
    fun tone(frequency: Double, seconds: Double = 0.12, volume: Float = 0.16f, slide: Double? = null) { desk.post { beep(frequency, seconds, volume, slide) } }

    private fun beep(frequency: Double, seconds: Double, volume: Float, slide: Double?) {
        if (isResting || isLow || !hasSound) return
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
        desk.postDelayed(track::release, (seconds * 1000).toLong() + 200)
    }

    // MARK: 进出

    fun rest() {
        desk.post {
            isResting = true
            quiet()
            music?.pause()
        }
    }

    fun resume() {
        desk.post {
            isResting = false
            if (hasSound && !isLow) music?.start()
        }
    }

    fun close() {
        desk.post {
            quiet()
            music?.release()
            music = null
            reader.shutdown()
        }
        room.quitSafely()
    }

    private companion object {
        const val RATE = 44100
        const val MUSIC = 0.16f
        val LATER = Any()
    }
}
