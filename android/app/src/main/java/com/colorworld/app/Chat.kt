package com.colorworld.app

import android.media.AudioAttributes
import android.media.MediaDataSource
import android.media.MediaPlayer
import android.media.audiofx.Visualizer
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin

/** 和小动物聊天的手脚：规则在 shared/core（iPad 的 Buddy.swift 那一份），它要听、要联网、要出声时在这里做，做完了告诉它。 */
class Chat(private val activity: MainActivity, private val sound: Sound, private val askMic: ((Boolean) -> Unit) -> Unit) {
    class Look(json: JSONObject) {
        /** none、ready、hearing、thinking、speaking、asleep。 */
        val stage: String = json.getString("stage")
        val who: String? = json.optString("who").ifEmpty { null }
        val isOpen = json.getBoolean("isOpen")
        val loudness = json.getDouble("loudness").toFloat()
        val isActive get() = stage != "none"
    }

    private val main = Handler(Looper.getMainLooper())
    private val relay = Relay(activity)
    val ear = ChatEar(activity) { loud, seconds -> tell("loud", "loud" to loud.toDouble(), "seconds" to seconds) }
    private var voice: ByteArray? = null
    private var isClosed = false

    fun tell(what: String, vararg all: Pair<String, Any?>) { if (!isClosed) Core.friendTell(what, JSONObject(all.toMap())) }

    /** 看看两种语言能不能在本机认，告诉规则。 */
    fun check(done: () -> Unit = {}) = ear.check {
        tell("able", "missing" to JSONArray(ear.missing), "isOn" to Listener.isAllowed(activity))
        done()
    }

    /** 取一次：现在什么样；要做的事都做了。 */
    fun look(): Look {
        val news = Core.friendNews()
        val orders = news.getJSONArray("orders")
        for (i in 0 until orders.length()) obey(orders.getJSONObject(i))
        return Look(news.getJSONObject("look"))
    }

    private fun obey(one: JSONObject) {
        when (one.getString("what")) {
            "ask" -> {
                val id = one.getInt("id")
                val path = one.getString("path")
                relay.ask(one.getString("address"), path, one.getString("body")) { status, body, heard ->
                    main.post {
                        if (path == "talk") voice = heard
                        Log.i(WorldView.TAG, "中转 $path $status")
                        tell("reply", "id" to id, "status" to status, "body" to body)
                    }
                }
            }
            "forget" -> relay.forget()
            "mic" -> askMic { isOn -> tell("mic", "isOn" to isOn) }
            "listen" -> ear.start(one.optJSONArray("words")?.let { a -> List(a.length()) { a.getString(it) } }.orEmpty(), one.optBoolean("isWaiting"))
            "begin" -> ear.begin()
            "finish" -> ear.finish { zh, en, code ->
                fun part(one: ChatEar.Heard?) = JSONObject().put("text", one?.text.orEmpty()).put("sure", (one?.sure ?: 0f).toDouble())
                if (zh == null && en == null) tell("deaf", "status" to code) else tell("heard", "zh" to part(zh), "en" to part(en))
            }
            "unlisten" -> ear.stop()
            "play" -> play(one.optString("text"))
            "say" -> say(one.getString("text"))
            "stop" -> hush()
        }
    }

    // MARK: 出声

    private var player: MediaPlayer? = null
    private var meter: Visualizer? = null
    /** 正演着没有声音的一段，到什么时候。 */
    private var quietUntil = 0L
    private var isSaying = false

    private fun play(text: String) {
        hush()
        if (text.startsWith("silence:")) {
            quietUntil = SystemClock.uptimeMillis() + (text.substringAfter(':').toLongOrNull() ?: 1) * 1000
            main.postDelayed(watch, 50)
            return
        }
        val bytes = voice ?: return over()
        voice = null
        val new = MediaPlayer()
        player = new
        try {
            new.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            new.setDataSource(object : MediaDataSource() {
                override fun readAt(at: Long, out: ByteArray, from: Int, size: Int): Int {
                    if (at >= bytes.size) return -1
                    val count = minOf(size.toLong(), bytes.size - at).toInt()
                    System.arraycopy(bytes, at.toInt(), out, from, count)
                    return count
                }
                override fun getSize() = bytes.size.toLong()
                override fun close() {}
            })
            new.setOnCompletionListener { if (player === it) over() }
            new.setOnErrorListener { it, _, _ -> if (player === it) over(); true }
            new.setOnPreparedListener {
                if (player !== it) return@setOnPreparedListener
                // 量多响，嘴跟着动；有的机器不给量，就自己编一个张合
                meter = runCatching { Visualizer(it.audioSessionId).apply { measurementMode = Visualizer.MEASUREMENT_MODE_PEAK_RMS; enabled = true } }.getOrNull()
                it.start()
                watch.run()
            }
            new.prepareAsync()
        } catch (e: Exception) { Log.w(WorldView.TAG, "放不了回答：${e.javaClass.simpleName}"); over() }
    }

    private fun say(text: String) {
        hush()
        isSaying = true
        sound.say(Core.Said(null, text))
        main.postDelayed(watch, 200)
    }

    private val watch = object : Runnable {
        override fun run() {
            main.removeCallbacks(this)
            val time = SystemClock.uptimeMillis()
            val made = 0.03f + 0.17f * abs(sin(time / 90f))
            when {
                player != null -> {
                    val now = Visualizer.MeasurementPeakRms()
                    val isMeasured = runCatching { meter?.getMeasurementPeakRms(now) == Visualizer.SUCCESS }.getOrDefault(false)
                    tell("sound", "loud" to if (isMeasured) 10.0.pow(now.mRms / 2000.0) else made.toDouble())
                }
                quietUntil > 0 -> if (time < quietUntil) tell("sound", "loud" to made.toDouble()) else return over()
                isSaying -> if (!sound.isTalking) return over()
                else -> return
            }
            main.postDelayed(this, 50)
        }
    }

    private fun silence() {
        main.removeCallbacks(watch)
        runCatching { meter?.release() }
        meter = null
        player?.release()
        player = null
        quietUntil = 0
    }

    private fun over() {
        silence()
        isSaying = false
        tell("played")
    }

    private fun hush() {
        silence()
        if (isSaying) sound.hush()
        isSaying = false
    }

    /** App 要关了。 */
    fun close() {
        tell("cancel")
        look()
        isClosed = true
        silence()
        ear.stop()
        relay.close()
    }
}
