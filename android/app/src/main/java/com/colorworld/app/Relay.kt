package com.colorworld.app

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** 和中转说话，规则和 iPad 的 BuddyLink.swift 一样：只走 https，只带文字。凭证用系统的钥匙锁着，不进备份、不进日志。 */
class Relay(context: Context) {
    private val memory = context.getSharedPreferences("relay", Context.MODE_PRIVATE)
    private val line = Executors.newCachedThreadPool()

    /** 问一次。status 是 0 就是没连上。done 在后台线上叫。voice 是回答里的声音，只留在这边。 */
    fun ask(address: String, path: String, body: String, done: (status: Int, body: String, voice: ByteArray?) -> Unit) = line.execute {
        val (status, text) = try { post(address, path, body) } catch (e: Exception) {
            Log.w(WorldView.TAG, "中转没连上：${e.javaClass.simpleName}")
            0 to ""
        }
        var voice: ByteArray? = null
        val reply = if (status != 200) text else try {
            JSONObject(text).run {
                if (path == "pair") {
                    val token = optString("token")
                    JSONObject().put("isKept", token.isNotEmpty() && keep(token)).toString()
                } else {
                    optString("audio").takeIf { it.isNotEmpty() && !isNull("audio") }?.let {
                        voice = Base64.decode(it, Base64.DEFAULT)
                        put("audio", "AA==")
                    }
                    toString()
                }
            }
        } catch (_: Exception) { "" }
        done(status, reply, voice)
    }

    private fun post(address: String, path: String, body: String): Pair<Int, String> {
        val url = URL(address.trimEnd('/') + "/" + path)
        require(url.protocol == "https")
        val call = url.openConnection() as HttpURLConnection
        try {
            call.requestMethod = "POST"
            call.instanceFollowRedirects = false // 凭证不跟着跳去别处
            call.connectTimeout = 15000
            call.readTimeout = 15000
            call.useCaches = false
            call.doOutput = true
            call.setRequestProperty("Content-Type", "application/json")
            call.setRequestProperty("User-Agent", "ColorWorld")
            if (path != "pair") token()?.let { call.setRequestProperty("Authorization", "Bearer $it") }
            call.outputStream.use { it.write(body.toByteArray()) }
            val status = call.responseCode
            val from = if (status < 400) call.inputStream else call.errorStream
            return status to from?.use { it.readBytes().toString(Charsets.UTF_8) }.orEmpty()
        } finally { call.disconnect() }
    }

    fun forget() { memory.edit().clear().apply() }
    fun close() { line.shutdown() }

    // MARK: 凭证

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(KEY, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT).setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    @Synchronized private fun keep(token: String): Boolean = try {
        val lock = Cipher.getInstance(HOW).apply { init(Cipher.ENCRYPT_MODE, key()) }
        val shut = lock.doFinal(token.toByteArray())
        memory.edit().putString("iv", Base64.encodeToString(lock.iv, Base64.NO_WRAP)).putString("pass", Base64.encodeToString(shut, Base64.NO_WRAP)).commit()
    } catch (e: Exception) { Log.w(WorldView.TAG, "凭证没存上：${e.javaClass.simpleName}"); false }

    @Synchronized private fun token(): String? = try {
        val iv = memory.getString("iv", null)
        val shut = memory.getString("pass", null)
        if (iv == null || shut == null) null
        else Cipher.getInstance(HOW).run { init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(iv, Base64.NO_WRAP))); String(doFinal(Base64.decode(shut, Base64.NO_WRAP))) }
    } catch (e: Exception) { Log.w(WorldView.TAG, "凭证打不开：${e.javaClass.simpleName}"); null }

    private companion object {
        const val KEY = "relay"
        const val HOW = "AES/GCM/NoPadding"
    }
}
