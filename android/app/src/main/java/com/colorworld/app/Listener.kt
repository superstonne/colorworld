package com.colorworld.app

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.speech.RecognitionListener
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import android.util.Log

/**
 * 听她说英语。只用系统在本机识别的那种，绝不改用联网的：没有就不开麦克风。不存录音，不存听写的句子。
 * 只在耳朵亮着时开（Port/Talking.swift 说开就开、说关就关）。都在主线程上用。
 */
class Listener(private val context: Context, private val onHeard: (lines: List<String>, loud: Float, seconds: Double) -> Unit) {
    private var ear: SpeechRecognizer? = null
    private var last = 0L
    /** 连着几次没工作；三次就该关掉，告诉家长。 */
    var failures = 0
        private set

    companion object {
        fun isSupported(context: Context) = Build.VERSION.SDK_INT >= 31 && SpeechRecognizer.isOnDeviceRecognitionAvailable(context)
        fun isAllowed(context: Context) = context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED
    }

    /** words 是可能说的词，新一点的系统会先往这些上猜。 */
    @SuppressLint("NewApi")
    fun start(words: List<String>) {
        stop()
        if (!isSupported(context) || !isAllowed(context)) return
        val new = SpeechRecognizer.createOnDeviceSpeechRecognizer(context)
        ear = new
        last = SystemClock.uptimeMillis()
        new.setRecognitionListener(object : RecognitionListener {
            override fun onRmsChanged(db: Float) {
                if (ear !== new) return
                val now = SystemClock.uptimeMillis()
                // 系统给的是分贝，安静时在 0 上下，说话时 3 到 10；换成规则认的 0–1
                onHeard(emptyList(), maxOf(0f, db) / 100, (now - last) / 1000.0)
                last = now
            }
            override fun onPartialResults(all: Bundle?) = hear(all, isOver = false)
            override fun onResults(all: Bundle?) = hear(all, isOver = true)
            private fun hear(all: Bundle?, isOver: Boolean) {
                if (ear !== new) return
                failures = 0
                onHeard(all?.getStringArrayList(SpeechRecognizer.RESULTS_RECOGNITION).orEmpty(), 0f, if (isOver) 1.5 else 0.0)
            }
            override fun onError(code: Int) {
                if (ear !== new) return
                // 没听清、没人说都不算坏了
                if (code == SpeechRecognizer.ERROR_NO_MATCH || code == SpeechRecognizer.ERROR_SPEECH_TIMEOUT) return onHeard(emptyList(), 0f, 1.5)
                failures++
                Log.w(WorldView.TAG, "识别没有工作 $code")
            }
            override fun onReadyForSpeech(all: Bundle?) {}
            override fun onBeginningOfSpeech() {}
            override fun onBufferReceived(all: ByteArray?) {}
            override fun onEndOfSpeech() {}
            override fun onEvent(what: Int, all: Bundle?) {}
        })
        new.startListening(Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
            putExtra(RecognizerIntent.EXTRA_LANGUAGE, "en-US")
            putExtra(RecognizerIntent.EXTRA_PARTIAL_RESULTS, true)
            putExtra(RecognizerIntent.EXTRA_MAX_RESULTS, 5)
            putExtra(RecognizerIntent.EXTRA_PREFER_OFFLINE, true)
            if (Build.VERSION.SDK_INT >= 33) putStringArrayListExtra(RecognizerIntent.EXTRA_BIASING_STRINGS, ArrayList(words))
        })
    }

    fun stop() {
        val old = ear ?: return
        ear = null
        old.cancel()
        old.destroy()
    }
}
