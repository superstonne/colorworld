package com.colorworld.app

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log
import kotlin.concurrent.thread
import kotlin.math.sqrt

/**
 * 聊天时的耳朵：自己录，边录边报多响；说完了交给系统在本机认两遍，一遍当中文、一遍当英语（和 iPad 一样，挑哪份由共用的规则定）。
 * 只用系统的离线识别，绝不改用联网的。录音只在内存里，认完就扔，不存、不发。都在主线程上叫。
 */
class ChatEar(private val context: Context, private val onLoud: (Float, Double) -> Unit) {
    class Heard(val text: String, val sure: Float)

    private val main = Handler(Looper.getMainLooper())
    /** 系统里中文、英语叫什么（有的写 zh-CN，有的写 cmn-Hans-CN）；没装好就是空的。 */
    private var chinese: String? = null
    private var english: String? = null
    /** 系统有、还没下载的那几种。 */
    private var wanted = emptyList<String>()
    val canDownload get() = wanted.isNotEmpty()
    val missing get() = listOfNotNull("中文".takeIf { chinese == null }, "英语".takeIf { english == null })

    companion object {
        /** 把录好的一段交给系统认，安卓 13 才有。 */
        val isNew = Build.VERSION.SDK_INT >= 33
        private const val RATE = 16000
        private const val PIECE = RATE / 10
        /** 还没开口时，留着前面多少段（一段 0.1 秒），免得第一个字被切掉。 */
        private const val LEAD = 8
    }

    /** 看看两种语言装好没有。done 一定会叫。 */
    @SuppressLint("NewApi")
    fun check(done: () -> Unit) {
        chinese = null
        english = null
        wanted = emptyList()
        if (!isNew || !SpeechRecognizer.isOnDeviceRecognitionAvailable(context)) return done()
        val one = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        var isOver = false
        fun finish() {
            if (isOver) return
            isOver = true
            one.destroy()
            Log.i(WorldView.TAG, "离线语音 中文 $chinese 英语 $english 能下载 $wanted")
            done()
        }
        main.postDelayed(::finish, 5000)
        try {
            one.checkRecognitionSupport(ask("en-US"), context.mainExecutor, object : RecognitionSupportCallback {
                override fun onSupportResult(all: RecognitionSupport) {
                    val have = all.installedOnDeviceLanguages
                    chinese = pick(have, listOf("zh-CN", "cmn-Hans-CN"), listOf("zh", "cmn"))
                    english = pick(have, listOf("en-US"), listOf("en"))
                    val more = all.supportedOnDeviceLanguages + all.pendingOnDeviceLanguages
                    wanted = listOfNotNull(if (chinese == null) pick(more, listOf("zh-CN", "cmn-Hans-CN"), listOf("zh", "cmn")) else null, if (english == null) pick(more, listOf("en-US"), listOf("en")) else null)
                    finish()
                }
                override fun onError(code: Int) { Log.w(WorldView.TAG, "问不到离线语音 $code"); finish() }
            })
        } catch (e: Exception) { Log.w(WorldView.TAG, "问不到离线语音", e); finish() }
    }

    private fun pick(all: List<String>, first: List<String>, like: List<String>) =
        first.firstNotNullOfOrNull { want -> all.firstOrNull { it.equals(want, true) } } ?: all.firstOrNull { one -> like.any { one.startsWith("$it-", true) || one.equals(it, true) } }

    /** 家长点了下载：系统自己去下，可能会弹出它的确认。 */
    @SuppressLint("NewApi")
    fun download() {
        if (!isNew) return
        for (one in wanted) SpeechRecognizer.createOnDeviceSpeechRecognizer(context).run {
            triggerModelDownload(ask(one))
            main.postDelayed(::destroy, 60000)
        }
    }

    // MARK: 录

    private class Take(val isWaiting: Boolean, val words: List<String>) {
        val pieces = ArrayDeque<ShortArray>()
        @Volatile var isBegun = !isWaiting
        @Volatile var isOpen = true
        @Volatile var isBroken = false
    }
    private var take: Take? = null
    /** 第几次认；停了的那次，结果就不要了。 */
    private var turn = 0
    private var reader: SpeechRecognizer? = null

    @SuppressLint("MissingPermission")
    fun start(words: List<String>, isWaiting: Boolean) {
        stop()
        val now = Take(isWaiting, words)
        take = now
        if (!Listener.isAllowed(context)) { now.isBroken = true; return }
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

    /** 她开口了：从刚才留着的那几段起都要。 */
    fun begin() { take?.isBegun = true }

    /** 不听了，录的扔掉。 */
    fun stop() {
        turn++
        take?.isOpen = false
        take = null
        reader?.run { cancel(); destroy() }
        reader = null
    }

    /** 说完了：关麦克风，认出来。做不成时 done 收到 null 和系统报的编号。 */
    fun finish(done: (zh: Heard?, en: Heard?, code: Int) -> Unit) {
        val now = take ?: return done(null, null, -1)
        now.isOpen = false
        take = null
        val mine = ++turn
        val (zh, en) = (chinese to english)
        if (now.isBroken || zh == null || en == null) return done(null, null, -2)
        val sound = synchronized(now.pieces) { now.pieces.toList() }
        val began = SystemClock.uptimeMillis()
        read(sound, zh, now.words, mine) { one, first ->
            read(sound, en, now.words, mine) { two, second ->
                Log.i(WorldView.TAG, "听写用了 ${SystemClock.uptimeMillis() - began} 毫秒，录了 ${sound.size / 10.0} 秒，中文 $first 英语 $second")
                done(one, two, if (one == null && two == null) first else 0)
            }
        }
    }

    private fun ask(language: String) = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
        putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        putExtra(RecognizerIntent.EXTRA_LANGUAGE, language)
        putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
    }

    /** 认一遍。没听出字是空的一句，真的坏了才是 null。日志里只写编号，不写她说了什么。 */
    @SuppressLint("NewApi")
    private fun read(sound: List<ShortArray>, language: String, words: List<String>, mine: Int, done: (Heard?, Int) -> Unit) {
        if (mine != turn) return
        val (tail, head) = ParcelFileDescriptor.createPipe()
        val one = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        reader = one
        var isOver = false
        fun finish(heard: Heard?, code: Int) {
            if (isOver) return
            isOver = true
            if (reader === one) { reader = null; one.destroy() }
            runCatching { tail.close() }
            if (mine == turn) done(heard, code)
        }
        one.setRecognitionListener(object : RecognitionListener {
            override fun onResults(all: Bundle?) {
                val text = all?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION)?.firstOrNull().orEmpty()
                val sure = all?.getFloatArray(SpeechRecognizer.CONFIDENCE_SCORES)?.firstOrNull() ?: 0f
                finish(Heard(text, sure.coerceIn(0f, 1f)), 0)
            }
            override fun onError(code: Int) = if (code == SpeechRecognizer.ERROR_NO_MATCH || code == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) finish(Heard("", 0f), 0) else finish(null, code)
            override fun onReadyForSpeech(all: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onRmsChanged(db: Float) {}
            override fun onBufferReceived(all: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onPartialResults(all: Bundle?) {}
            override fun onEvent(what: Int, all: Bundle?) {}
        })
        one.startListening(ask(language).apply {
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE, tail)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_CHANNEL_COUNT, 1)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            putExtra(RecognizerIntent.EXTRA_AUDIO_SOURCE_SAMPLING_RATE, RATE)
            putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, ArrayList(words))
        })
        thread(name = "ear-out") {
            runCatching {
                ParcelFileDescriptor.AutoCloseOutputStream(head).use { out ->
                    for (piece in sound) out.write(ByteArray(piece.size * 2).also { all -> piece.forEachIndexed { i, v -> all[i * 2] = v.toByte(); all[i * 2 + 1] = (v.toInt() shr 8).toByte() } })
                    out.write(ByteArray(RATE)) // 后面垫半秒安静，最后一个字才认得全
                }
            }
        }
        main.postDelayed({ finish(null, -3) }, 8000)
    }
}
