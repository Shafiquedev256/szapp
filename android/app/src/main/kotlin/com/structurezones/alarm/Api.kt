package com.structurezones.alarm

import android.content.Context
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class ApiException(val status: Int, message: String) : Exception(message)

class Api(context: Context) {
    private val store = Store(context)

    companion object {
        const val BASE = "https://contoler.vercel.app"
        private val lock = Any()
    }

    fun login(username: String, password: String) = synchronized(lock) {
        val wait = store.long("lockedUntil") - System.currentTimeMillis()
        if (wait > 0) throw ApiException(429, "Sign-in is locked. Try again in ${wait / 60000 + 1} min.")
        val body = JSONObject().put("username", username).put("password", password).toString()
        try {
            send("POST", "/api/auth/login", body)
        } catch (e: ApiException) {
            if (e.status == 429) store.setLong("lockedUntil", System.currentTimeMillis() + 15 * 60_000)
            throw e
        }
        if (store.secret("cookie") == null) throw ApiException(500, "Server did not return a session.")
        store.putSecret("username", username)
        store.putSecret("password", password)
        store.prefs.edit().putBoolean("rejected", false).apply()
    }

    fun logout() {
        try { send("POST", "/api/auth/logout", "{}") } catch (_: Exception) {}
        listOf("cookie", "username", "password").forEach { store.putSecret(it, null) }
    }

    /** Sends a request; on 401 signs in again once. A rejected password is never retried. */
    fun request(method: String, path: String, body: String? = null): String {
        val used = store.secret("cookie")
        return try {
            send(method, path, body)
        } catch (e: ApiException) {
            if (e.status != 401) throw e
            relogin(used)
            send(method, path, body)
        }
    }

    private fun relogin(expired: String?) = synchronized(lock) {
        val current = store.secret("cookie")
        if (current != null && current != expired) return@synchronized // another thread already did it
        val user = store.secret("username")
        val pass = store.secret("password")
        if (user == null || pass == null || store.prefs.getBoolean("rejected", false)) {
            throw ApiException(401, "Please sign in again.")
        }
        try {
            login(user, pass)
        } catch (e: ApiException) {
            if (e.status == 400 || e.status == 401 || e.status == 403) {
                store.prefs.edit().putBoolean("rejected", true).apply()
                throw ApiException(401, "Please sign in again: ${e.message}")
            }
            throw e
        }
    }

    private fun send(method: String, path: String, body: String?): String {
        val c = URL(BASE + path).openConnection() as HttpURLConnection
        try {
            c.requestMethod = method
            c.connectTimeout = 10_000
            c.readTimeout = 10_000
            c.instanceFollowRedirects = false
            c.useCaches = false
            c.setRequestProperty("Accept", "application/json")
            store.secret("cookie")?.let { c.setRequestProperty("Cookie", it) }
            if (method != "GET") c.setRequestProperty("Origin", BASE)
            if (body != null) {
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.outputStream.use { it.write(body.toByteArray()) }
            }
            val status = c.responseCode
            if (c.date > 0) store.setLong("clockOffset", c.date - System.currentTimeMillis())
            c.headerFields.entries.filter { it.key.equals("Set-Cookie", true) }
                .flatMap { it.value }
                .firstOrNull { it.startsWith("mssd_session=") }
                ?.let { store.putSecret("cookie", it.substringBefore(';')) }
            val stream = if (status < 400) c.inputStream else c.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() } ?: ""
            if (status !in 200..299) {
                val message = try { JSONObject(text).optString("error") } catch (_: Exception) { "" }
                throw ApiException(status, message.ifEmpty { "Server error $status" })
            }
            return text
        } finally {
            c.disconnect()
        }
    }
}
