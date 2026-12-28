package com.structurezones.alarm

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Preferences, plus secrets encrypted with a key that never leaves the Android Keystore. */
class Store(context: Context) {
    val prefs = context.applicationContext.getSharedPreferences("sz", Context.MODE_PRIVATE)

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey("sz_key", null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(
                KeyGenParameterSpec.Builder("sz_key", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .build()
            )
            generateKey()
        }
    }

    fun putSecret(name: String, value: String?) {
        if (value == null) { prefs.edit().remove(name).apply(); return }
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        val data = c.iv + c.doFinal(value.toByteArray())
        prefs.edit().putString(name, Base64.encodeToString(data, Base64.NO_WRAP)).apply()
    }

    fun secret(name: String): String? = try {
        prefs.getString(name, null)?.let {
            val data = Base64.decode(it, Base64.NO_WRAP)
            val c = Cipher.getInstance("AES/GCM/NoPadding")
            c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
            String(c.doFinal(data, 12, data.size - 12))
        }
    } catch (e: Exception) { null }

    var monitoring: Boolean
        get() = prefs.getBoolean("monitoring", false)
        set(v) { prefs.edit().putBoolean("monitoring", v).commit() }

    fun long(name: String) = prefs.getLong(name, 0L)
    fun setLong(name: String, v: Long) = prefs.edit().putLong(name, v).apply()
    fun set(name: String): Set<String> = prefs.getStringSet(name, emptySet())!!.toSet()

    val interval get() = prefs.getInt("interval", 15)
    val vibrate get() = prefs.getBoolean("vibrate", true)
    val sound: String? get() = prefs.getString("sound", null)
    val rules get() = Rules(set("mutedPairs"), set("mutedTypes"), prefs.getBoolean("silenceLate", false))

    fun list(name: String): MutableList<String> {
        val a = JSONArray(prefs.getString(name, "[]"))
        return MutableList(a.length()) { a.getString(it) }
    }

    fun saveList(name: String, items: List<String>) =
        prefs.edit().putString(name, JSONArray(items).toString()).commit()

    @Synchronized fun ringing(): List<JSONObject> = list("ringing").map { JSONObject(it) }

    @Synchronized fun addRinging(items: List<JSONObject>) {
        saveList("ringing", list("ringing") + items.map { it.toString() })
    }

    /** Clears the ringing list and queues those alerts to be marked read. */
    @Synchronized fun stopRinging() {
        val ids = ringing().map { it.optString("_id") }.filter { it.isNotEmpty() && it != "test" }
        val (local, server) = ids.partition { it.startsWith("local-") }
        LocalData.markRead(this, local)
        saveList("pendingRead", (list("pendingRead") + server).distinct())
        saveList("ringing", emptyList())
    }

    @Synchronized fun sentRead(ids: List<String>) {
        saveList("pendingRead", list("pendingRead") - ids.toSet())
    }
}
