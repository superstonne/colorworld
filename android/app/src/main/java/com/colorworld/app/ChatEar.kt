package com.colorworld.app

import android.annotation.SuppressLint
import android.app.ActivityManager
import android.content.Context
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.OfflineSenseVoiceModelConfig
import java.util.concurrent.Executors
import kotlin.concurrent.thread
import kotlin.math.sqrt

/**
 * 聊天时的耳朵：自己录，边录边报多响；说完了在本机认成字。认的程序和模型装在 App 里（sherpa-onnx + SenseVoice），
 * 不靠手机系统，也绝不联网。录音只在内存里，认完就扔，不存、不发。都在主线程上叫。
 */
class ChatEar(private val context: Context, private val onLoud: (Float, Double) -> Unit) {
    class Heard(val text: String, val sure: Float)

    private val main = Handler(Looper.getMainLooper())
    /** 认字的那条线：装模型、认，一件一件来。 */
    private val line = Executors.newSingleThreadExecutor { Thread(it, "hear") }
    private var mind: OfflineRecognizer? = null
    /** 内存太小的机器装不下模型，聊天就不开。 */
    val isFit = ActivityManager.MemoryInfo().also { context.getSystemService(ActivityManager::class.java).getMemoryInfo(it) }.totalMem > LEAST
    val missing get() = if (isFit && !isBroken) emptyList() else listOf("中文", "英语")
    @Volatile private var isBroken = false

    companion object {
        private const val RATE = 16000
        private const val PIECE = RATE / 10
        /** 还没开口时，留着前面多少段（一段 0.1 秒），免得第一个字被切掉。 */
        private const val LEAD = 8
        private const val LEAST = 2_700_000_000L
        private val HAN = Regex("[\\u4e00-\\u9fff]")
        private val KANA = Regex("[\\u3040-\\u30ff\\uac00-\\ud7af]")
    }

    /** 先把模型装好，等她开口时就不用等。 */
    fun warm() {
        main.removeCallbacks(rest)
        if (isFit) line.execute(::load)
    }

    /** 聊完一会儿，把模型占的内存还回去。 */
    fun cool() { main.postDelayed(rest, 60000) }
    private val rest = Runnable { line.execute { mind?.release(); mind = null } }

    private fun load(): OfflineRecognizer? {
        mind?.let { return it }
        val began = SystemClock.uptimeMillis()
        try { mind = OfflineRecognizer(context.assets, recipe("auto")) } catch (e: Throwable) {
            isBroken = true
            Log.w(WorldView.TAG, "听写装不起来", e)
        }
        Log.i(WorldView.TAG, "听写装好了，用了 ${SystemClock.uptimeMillis() - began} 毫秒")
        return mind
    }

    private fun recipe(language: String) = OfflineRecognizerConfig(modelConfig = OfflineModelConfig(
        senseVoice = OfflineSenseVoiceModelConfig("hear/model.int8.onnx", language, true),
        tokens = "hear/tokens.txt",
        numThreads = (Runtime.getRuntime().availableProcessors() / 2).coerceIn(1, 4),
    ))

    // MARK: 录

    private class Take(isWaiting: Boolean) {
        val pieces = ArrayDeque<ShortArray>()
        @Volatile var isBegun = !isWaiting
        @Volatile var isOpen = true
        @Volatile var isBroken = false
    }
    private var take: Take? = null
    /** 第几次认；停了的那次，结果就不要了。 */
    private var turn = 0

    @SuppressLint("MissingPermission")
    fun start(isWaiting: Boolean) {
        stop()
        val now = Take(isWaiting)
        take = now
        if (!Listener.isAllowed(context)) { now.isBroken = true; return }
        if (stand.isNotEmpty()) return act(now, stand.removeFirst())
        thread(name = "ear") {
            val room = maxOf(AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT), PIECE * 4)
            val mic = try { AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, room) } catch (_: Exception) { null }
            if (mic?.state != AudioRecord.STATE_INITIALIZED) {
                now.isBroken = true
                mic?.release()
                return@thread
            }
            try {
                mic.startRecording()
                while (now.isOpen) {
                    val piece = ShortArray(PIECE)
                    val count = mic.read(piece, 0, PIECE)
                    if (count <= 0) { now.isBroken = true; break }
                    val part = if (count == PIECE) piece else piece.copyOf(count)
                    synchronized(now.pieces) {
                        now.pieces += part
                        if (!now.isBegun) while (now.pieces.size > LEAD) now.pieces.removeFirst()
                    }
                    var sum = 0.0
                    for (v in part) sum += v.toDouble() * v
                    val loud = (sqrt(sum / count) / 32768).toFloat()
                    main.post { if (take === now && now.isOpen) onLoud(loud, count / RATE.toDouble()) }
                }
                mic.stop()
            } catch (e: IllegalStateException) { now.isBroken = true; Log.w(WorldView.TAG, "麦克风没能打开", e) }
            mic.release()
        }
    }

    /** 试玩时代替麦克风的录音，轮到她说一次就用掉一段。模拟器没有麦克风，只有调试版会放。 */
    val stand = ArrayDeque<ShortArray>()

    private fun act(now: Take, words: ShortArray) = thread(name = "ear") {
        val all = ShortArray(RATE / 2) + words + ShortArray(RATE * 10)
        for (at in 0 until all.size - PIECE step PIECE) {
            if (!now.isOpen) break
            val part = all.copyOfRange(at, at + PIECE)
            synchronized(now.pieces) {
                now.pieces += part
                if (!now.isBegun) while (now.pieces.size > LEAD) now.pieces.removeFirst()
            }
            val loud = (sqrt(part.sumOf { it.toDouble() * it } / PIECE) / 32768).toFloat()
            main.post { if (take === now && now.isOpen) onLoud(loud, 0.1) }
            Thread.sleep(100)
        }
    }.let {}

    /** 她开口了：从刚才留着的那几段起都要。 */
    fun begin() { take?.isBegun = true }

    /** 不听了，录的扔掉。 */
    fun stop() {
        turn++
        take?.isOpen = false
        take = null
    }

    /** 说完了：关麦克风，认出来。做不成时 done 收到 null 和编号。 */
    fun finish(done: (zh: Heard?, en: Heard?, code: Int) -> Unit) {
        val now = take ?: return done(null, null, -1)
        now.isOpen = false
        take = null
        if (now.isBroken) return done(null, null, -2)
        val pieces = synchronized(now.pieces) { now.pieces.toList() }
        read(FloatArray(pieces.sumOf { it.size } + RATE / 2).also { all -> var at = 0; for (p in pieces) for (v in p) all[at++] = v / 32768f }, done)
    }

    /** 认一段（16 kHz，-1 到 1）。日志里只写用了多久，不写她说了什么。 */
    fun read(sound: FloatArray, done: (zh: Heard?, en: Heard?, code: Int) -> Unit) {
        val mine = ++turn
        line.execute {
            val began = SystemClock.uptimeMillis()
            var zh: Heard? = null
            var en: Heard? = null
            try {
                if (isHush(sound)) { zh = Heard("", 0f); en = zh } else load()?.let { mind ->
                    // 自己听出是哪种语言；听成日语、韩语的（小孩一个词一个词说时会有），再按中文、英语各认一遍
                    val (text, language) = decode(mind, sound, "auto")
                    if (("zh" in language || "yue" in language || "en" in language) && !KANA.containsMatchIn(text)) {
                        val isChinese = HAN.containsMatchIn(text)
                        zh = Heard(if (isChinese) text else "", if (isChinese) 0.9f else 0f)
                        en = Heard(if (isChinese) "" else text, if (isChinese) 0f else 0.9f)
                    } else {
                        zh = Heard(decode(mind, sound, "zh").first, 0.5f)
                        en = Heard(decode(mind, sound, "en").first, 0.5f)
                        // 没人说话、只有杂音时，它会凭空听出一个「我」「I」
                        if (zh.text.count(Char::isLetterOrDigit) <= 1 && en.text.count(Char::isLetterOrDigit) <= 1) { zh = Heard("", 0f); en = zh }
                    }
                    Log.i(WorldView.TAG, "听写用了 ${SystemClock.uptimeMillis() - began} 毫秒，录了 ${sound.size * 10 / RATE / 10.0} 秒，像 $language")
                }
            } catch (e: Throwable) { Log.w(WorldView.TAG, "听写坏了", e) }
            main.post { if (mine == turn) done(zh, en, if (zh == null) -3 else 0) }
        }
    }

    /** 从头到尾都没有声音：最响的那 0.1 秒也不到 -46 分贝。 */
    private fun isHush(sound: FloatArray) = (0 until sound.size / PIECE).none { i ->
        var sum = 0f
        for (k in i * PIECE until (i + 1) * PIECE) sum += sound[k] * sound[k]
        sqrt(sum / PIECE) > 0.005f
    }

    private fun decode(mind: OfflineRecognizer, sound: FloatArray, language: String): Pair<String, String> {
        mind.setConfig(recipe(language))
        val stream = mind.createStream()
        try {
            stream.acceptWaveform(sound, RATE)
            mind.decode(stream)
            val out = mind.getResult(stream)
            return out.text.trim().takeIf { text -> text.any(Char::isLetterOrDigit) }.orEmpty() to out.lang
        } finally { stream.release() }
    }

    fun close() {
        stop()
        main.removeCallbacks(rest)
        line.execute { mind?.release(); mind = null }
        line.shutdown()
    }
}
