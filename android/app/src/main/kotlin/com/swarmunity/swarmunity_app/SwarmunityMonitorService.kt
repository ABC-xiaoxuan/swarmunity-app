package com.swarmunity.swarmunity_app

import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import org.json.JSONObject
import java.io.BufferedReader
import java.io.InputStreamReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean

/**
 * 原生前台服务：在后台/锁屏期间保持对 `<baseUrl>/api/events` 的 SSE 长连接，
 * 捕获新增 `recent_alerts` 并调用系统级通知，支持中继 Cookie 过期自动重登与断线退避重连。
 */
class SwarmunityMonitorService : Service() {
    companion object {
        const val ACTION_START = "com.swarmunity.swarmunity_app.ACTION_START_MONITOR"
        const val ACTION_STOP = "com.swarmunity.swarmunity_app.ACTION_STOP_MONITOR"

        const val EXTRA_NODE_NAME = "nodeName"
        const val EXTRA_BASE_URL = "baseUrl"
        const val EXTRA_COOKIE_HEADER = "cookieHeader"
        const val EXTRA_IS_RELAY = "isRelay"
        const val EXTRA_IS_PLUS = "isPlus"
        const val EXTRA_PORTAL_URL = "portalUrl"
        const val EXTRA_NODE_ID = "nodeId"
        const val EXTRA_PASSWORD = "password"
        private const val DEFAULT_PLUS_PORTAL_URL = "https://www.smucloud.com"
        private const val MAX_PLUS_REDIRECTS = 8
        private const val A2A_POLL_INTERVAL_MS = 30_000L
        private const val A2A_NOTIFICATION_TAG = "a2a_mail"

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var activeNodeName: String? = null

        @Volatile
        var activeBaseUrl: String? = null
    }

    private val running = AtomicBoolean(false)
    private var workerThread: Thread? = null
    private var a2aWorkerThread: Thread? = null
    @Volatile
    private var activeConnection: HttpURLConnection? = null
    @Volatile
    private var activeA2AConnection: HttpURLConnection? = null

    private var nodeName: String = "Swarmunity"
    @Volatile
    private var baseUrl: String = ""
    @Volatile
    private var cookieHeader: String = ""
    private var isRelay: Boolean = false
    private var isPlus: Boolean = false
    private var portalUrl: String = DEFAULT_PLUS_PORTAL_URL
    private var nodeId: String = ""
    private var password: String = ""

    private val seenAlertIds = Collections.synchronizedSet(LinkedHashSet<String>())
    private var seededInitialSnapshot = false
    private var lastAlertsFingerprint: String? = null

    private val seenA2AIds = Collections.synchronizedSet(LinkedHashSet<String>())
    private var seededA2ASummary = false
    @Volatile
    private var a2aSummaryEtag: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        if (action == ACTION_STOP) {
            stopMonitoring()
            return START_NOT_STICKY
        }

        val incomingBaseUrl = intent?.getStringExtra(EXTRA_BASE_URL)?.trim().orEmpty()
        if (incomingBaseUrl.isEmpty()) {
            stopMonitoring()
            return START_NOT_STICKY
        }

        val incomingNodeName = intent?.getStringExtra(EXTRA_NODE_NAME)?.trim().orEmpty()
            .ifEmpty { "Swarmunity" }
        val incomingCookie = intent?.getStringExtra(EXTRA_COOKIE_HEADER)?.trim().orEmpty()
        val incomingIsRelay = intent?.getBooleanExtra(EXTRA_IS_RELAY, false) ?: false
        val incomingIsPlus = intent?.getBooleanExtra(EXTRA_IS_PLUS, false) ?: false
        val incomingPortalUrl = intent?.getStringExtra(EXTRA_PORTAL_URL)?.trim().orEmpty()
            .ifEmpty { DEFAULT_PLUS_PORTAL_URL }
        val incomingNodeId = intent?.getStringExtra(EXTRA_NODE_ID)?.trim().orEmpty()
        val incomingPassword = intent?.getStringExtra(EXTRA_PASSWORD).orEmpty()

        // 若切到了新节点，重置历史去重集合
        if (incomingBaseUrl != baseUrl || incomingNodeId != nodeId || incomingIsPlus != isPlus) {
            seenAlertIds.clear()
            seededInitialSnapshot = false
            lastAlertsFingerprint = null
            seenA2AIds.clear()
            seededA2ASummary = false
            a2aSummaryEtag = null
        }

        nodeName = incomingNodeName
        baseUrl = incomingBaseUrl.trimEnd('/')
        cookieHeader = incomingCookie
        isRelay = incomingIsRelay
        isPlus = incomingIsPlus
        portalUrl = incomingPortalUrl.trimEnd('/')
        nodeId = incomingNodeId
        password = incomingPassword

        startForegroundSafely("正在连接节点提醒流…")
        restartWorker()
        return START_REDELIVER_INTENT
    }

    override fun onDestroy() {
        stopWorker()
        isRunning = false
        activeNodeName = null
        activeBaseUrl = null
        super.onDestroy()
    }

    private fun startForegroundSafely(statusText: String) {
        val notification = SwarmunityNotificationHelper.buildMonitorNotification(
            this,
            nodeName,
            statusText
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                SwarmunityNotificationHelper.MONITOR_NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(
                SwarmunityNotificationHelper.MONITOR_NOTIFICATION_ID,
                notification
            )
        }
        isRunning = true
        activeNodeName = nodeName
        activeBaseUrl = baseUrl
    }

    private fun updateMonitorStatus(statusText: String) {
        if (!running.get()) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val notification = SwarmunityNotificationHelper.buildMonitorNotification(
            this,
            nodeName,
            statusText
        )
        manager.notify(SwarmunityNotificationHelper.MONITOR_NOTIFICATION_ID, notification)
    }

    private fun restartWorker() {
        stopWorker()
        running.set(true)
        val t = Thread({ runSseLoop() }, "swarmunity-sse-monitor").apply {
            isDaemon = true
        }
        workerThread = t
        t.start()

        val a2aThread = Thread({ runA2APollLoop() }, "swarmunity-a2a-monitor").apply {
            isDaemon = true
        }
        a2aWorkerThread = a2aThread
        a2aThread.start()
    }

    private fun stopWorker() {
        running.set(false)
        try {
            activeConnection?.disconnect()
        } catch (_: Exception) {
        }
        activeConnection = null
        try {
            activeA2AConnection?.disconnect()
        } catch (_: Exception) {
        }
        activeA2AConnection = null

        val prev = workerThread
        workerThread = null
        if (prev != null) {
            prev.interrupt()
            if (prev !== Thread.currentThread()) {
                try {
                    prev.join(600)
                } catch (_: InterruptedException) {
                }
            }
        }

        val prevA2A = a2aWorkerThread
        a2aWorkerThread = null
        if (prevA2A != null) {
            prevA2A.interrupt()
            if (prevA2A !== Thread.currentThread()) {
                try {
                    prevA2A.join(600)
                } catch (_: InterruptedException) {
                }
            }
        }
    }

    private fun stopMonitoring() {
        stopWorker()
        isRunning = false
        activeNodeName = null
        activeBaseUrl = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    private fun runSseLoop() {
        var backoffMs = 3_000L

        while (running.get()) {
            try {
                val sseUrl = "$baseUrl/api/events"
                val conn = (URL(sseUrl).openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    connectTimeout = 15_000
                    readTimeout = 45_000
                    useCaches = false
                    setRequestProperty("Accept", "text/event-stream")
                    setRequestProperty("Cache-Control", "no-cache")
                    if (cookieHeader.isNotEmpty()) {
                        setRequestProperty("Cookie", cookieHeader)
                    }
                }
                activeConnection = conn

                val code = conn.responseCode
                if (code == 401 || code == 403) {
                    conn.disconnect()
                    if (isPlus && nodeId.isNotEmpty() && password.isNotEmpty()) {
                        updateMonitorStatus("Plus 登录态已过期，正在自动续期…")
                        if (refreshPlusCookie()) {
                            backoffMs = 2_000L
                            continue
                        }
                    } else if (isRelay && nodeId.isNotEmpty() && password.isNotEmpty()) {
                        updateMonitorStatus("登录态已过期，正在自动续期…")
                        if (refreshRelayCookie()) {
                            backoffMs = 2_000L
                            continue
                        }
                    }
                    updateMonitorStatus("登录失效，请打开 App 重新连接")
                    sleepSafely(20_000L)
                    continue
                }

                if (code !in 200..299) {
                    conn.disconnect()
                    updateMonitorStatus("节点暂不可达 (HTTP $code)，正在重试…")
                    sleepSafely(backoffMs)
                    backoffMs = (backoffMs * 2).coerceAtMost(20_000L)
                    continue
                }

                // 连接成功，重置退避时间
                backoffMs = 3_000L
                updateMonitorStatus("后台监听中 · 锁屏也可接收提醒")

                BufferedReader(InputStreamReader(conn.inputStream, Charsets.UTF_8)).use { reader ->
                    val dataBuilder = StringBuilder()
                    val maxFrameChars = 4 * 1024 * 1024
                    while (running.get()) {
                        val line = reader.readLine() ?: break
                        if (line.isEmpty()) {
                            if (dataBuilder.isNotEmpty()) {
                                val payload = dataBuilder.toString()
                                dataBuilder.setLength(0)
                                handleSsePayload(payload)
                            }
                        } else if (line.startsWith("data:")) {
                            val content = line.substring(5).trimStart()
                            if (dataBuilder.length + content.length > maxFrameChars) {
                                dataBuilder.setLength(0)
                                continue
                            }
                            if (dataBuilder.isNotEmpty()) {
                                dataBuilder.append('\n')
                            }
                            dataBuilder.append(content)
                        }
                    }
                }
                conn.disconnect()
            } catch (_: InterruptedException) {
                break
            } catch (_: Exception) {
                if (!running.get()) break
                updateMonitorStatus("网络波动，正在自动重连…")
                sleepSafely(backoffMs)
                backoffMs = (backoffMs * 2).coerceAtMost(20_000L)
            } finally {
                activeConnection = null
            }
        }
    }

    private fun refreshRelayCookie(): Boolean {
        var conn: HttpURLConnection? = null
        return try {
            val loginUrl = "$baseUrl/api/auth/login"
            conn = (URL(loginUrl).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 15_000
                readTimeout = 15_000
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=utf-8")
                setRequestProperty("Accept", "application/json")
            }
            val body = JSONObject().apply {
                put("node_id", nodeId)
                put("password", password)
            }.toString()
            OutputStreamWriter(conn.outputStream, Charsets.UTF_8).use { writer ->
                writer.write(body)
                writer.flush()
            }
            if (conn.responseCode !in 200..299) return false

            val setCookies = conn.headerFields["Set-Cookie"]
                ?: conn.headerFields["set-cookie"]
                ?: emptyList()
            val pairs = setCookies.mapNotNull { raw ->
                raw.substringBefore(';').trim().takeIf { it.contains('=') }
            }
            if (pairs.isNotEmpty()) {
                cookieHeader = pairs.joinToString("; ")
                true
            } else {
                false
            }
        } catch (_: Exception) {
            false
        } finally {
            conn?.disconnect()
        }
    }

    private data class PlusCookieEntry(
        val name: String,
        val value: String,
        val domain: String,
        val hostOnly: Boolean,
        val path: String,
        val secure: Boolean
    )

    private fun extractOrigin(url: URL): String {
        val defaultPort = if (url.protocol.equals("https", ignoreCase = true)) 443 else 80
        val portPart = if (url.port != -1 && url.port != defaultPort) ":${url.port}" else ""
        return "${url.protocol}://${url.host}$portPart"
    }

    private fun collectSetCookies(
        jar: LinkedHashMap<String, PlusCookieEntry>,
        reqUrl: URL,
        conn: HttpURLConnection
    ) {
        val rawHeaders = conn.headerFields
            .filterKeys { it != null && it.equals("Set-Cookie", ignoreCase = true) }
            .values
            .flatten()
        val reqHost = reqUrl.host.lowercase()
        for (raw in rawHeaders) {
            val parts = raw.split(';')
            if (parts.isEmpty()) continue
            val nv = parts[0].trim()
            val eqIdx = nv.indexOf('=')
            if (eqIdx <= 0) continue
            val name = nv.substring(0, eqIdx).trim()
            val value = nv.substring(eqIdx + 1).trim()
            if (name.isEmpty()) continue

            var domainAttr: String? = null
            var path = "/"
            var secure = false
            var expired = false
            for (i in 1 until parts.size) {
                val attr = parts[i].trim()
                if (attr.isEmpty()) continue
                val aEq = attr.indexOf('=')
                if (aEq < 0) {
                    if (attr.equals("secure", ignoreCase = true)) secure = true
                } else {
                    val k = attr.substring(0, aEq).trim().lowercase()
                    val v = attr.substring(aEq + 1).trim()
                    when (k) {
                        "domain" -> {
                            val d = v.trimStart('.').lowercase()
                            if (d.isNotEmpty()) domainAttr = d
                        }
                        "path" -> {
                            if (v.startsWith("/")) path = v
                        }
                        "max-age" -> {
                            val secs = v.toLongOrNull()
                            if (secs != null && secs <= 0L) expired = true
                        }
                    }
                }
            }

            val hostOnly = domainAttr == null
            val domain = domainAttr ?: reqHost
            if (!hostOnly && reqHost != domain && !reqHost.endsWith(".$domain")) {
                continue
            }
            val key = "$domain|$hostOnly|$path|$name"
            if (expired) {
                jar.remove(key)
            } else {
                jar[key] = PlusCookieEntry(name, value, domain, hostOnly, path, secure)
            }
        }
    }

    private fun buildCookieHeaderForUrl(
        jar: Map<String, PlusCookieEntry>,
        targetUrl: URL
    ): String {
        val targetHost = targetUrl.host.lowercase()
        val targetPath = targetUrl.path.ifEmpty { "/" }
        val isHttps = targetUrl.protocol.equals("https", ignoreCase = true)
        val matched = LinkedHashMap<String, PlusCookieEntry>()
        for (entry in jar.values) {
            val domainOk = if (entry.hostOnly) {
                targetHost == entry.domain
            } else {
                targetHost == entry.domain || targetHost.endsWith(".${entry.domain}")
            }
            if (!domainOk) continue
            if (entry.secure && !isHttps) continue
            val pathOk = entry.path == "/" ||
                targetPath == entry.path ||
                targetPath.startsWith(if (entry.path.endsWith("/")) entry.path else "${entry.path}/")
            if (!pathOk) continue
            val prev = matched[entry.name]
            if (prev == null ||
                entry.path.length > prev.path.length ||
                (entry.path.length == prev.path.length && entry.hostOnly)
            ) {
                matched[entry.name] = entry
            }
        }
        return matched.values.joinToString("; ") { "${it.name}=${it.value}" }
    }

    private fun readConnBody(conn: HttpURLConnection): String {
        val stream = try {
            conn.inputStream
        } catch (_: Exception) {
            conn.errorStream
        } ?: return ""
        return BufferedReader(InputStreamReader(stream, Charsets.UTF_8)).use { it.readText() }
    }

    /**
     * Swarmunity Plus（smucloud.com）后台 SSO 自动续期：
     * POST /api/auth/login -> 逐跳手动跟踪 /go-workbench 302 收集跨域 Cookie -> /api/auth/me 校验。
     */
    private fun refreshPlusCookie(): Boolean {
        return try {
            val rawPortal = URL(portalUrl.ifBlank { DEFAULT_PLUS_PORTAL_URL })
            val rawHost = rawPortal.host.lowercase()
            val portal = if (rawHost == "smucloud.com" ||
                (rawHost.endsWith(".smucloud.com") && rawHost != "www.smucloud.com")
            ) {
                URL(DEFAULT_PLUS_PORTAL_URL)
            } else {
                rawPortal
            }
            val portalOrigin = extractOrigin(portal)
            val loginUrl = URL("$portalOrigin/api/auth/login")
            val jar = LinkedHashMap<String, PlusCookieEntry>()

            // Step 1: 官网登录
            val loginConn = (loginUrl.openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                instanceFollowRedirects = false
                connectTimeout = 15_000
                readTimeout = 15_000
                doOutput = true
                setRequestProperty("Content-Type", "application/json; charset=utf-8")
                setRequestProperty("Accept", "application/json")
                setRequestProperty("Origin", portalOrigin)
                setRequestProperty("Referer", "$portalOrigin/login")
            }
            val loginCode: Int
            val loginBody: String
            val loginLoc: String?
            try {
                val payload = JSONObject().apply {
                    put("email", nodeId)
                    put("password", password)
                    put("next_url", "/go-workbench?next=%2F")
                }.toString()
                OutputStreamWriter(loginConn.outputStream, Charsets.UTF_8).use {
                    it.write(payload)
                    it.flush()
                }
                loginCode = loginConn.responseCode
                loginBody = readConnBody(loginConn)
                loginLoc = loginConn.getHeaderField("Location")?.trim()
                collectSetCookies(jar, loginUrl, loginConn)
            } finally {
                loginConn.disconnect()
            }
            if (loginCode !in 200..399) return false

            val loginJson = try { JSONObject(loginBody) } catch (_: Exception) { JSONObject() }
            if (loginJson.has("ok") && !loginJson.optBoolean("ok", true)) return false

            val redirectTarget = listOf(
                loginJson.optString("redirect", ""),
                loginJson.optString("redirect_url", ""),
                loginJson.optString("next_url", ""),
                loginLoc ?: ""
            ).firstOrNull { it.isNotBlank() }?.trim() ?: "/go-workbench?next=%2F"

            // Step 2: 逐跳手动跟踪 302 重定向
            var currentUrl = URL(loginUrl, redirectTarget)
            var hops = 0
            while (hops < MAX_PLUS_REDIRECTS) {
                val hopConn = (currentUrl.openConnection() as HttpURLConnection).apply {
                    requestMethod = "GET"
                    instanceFollowRedirects = false
                    connectTimeout = 15_000
                    readTimeout = 15_000
                    setRequestProperty("Accept", "text/html,application/json;q=0.9,*/*;q=0.8")
                    val hdr = buildCookieHeaderForUrl(jar, currentUrl)
                    if (hdr.isNotEmpty()) setRequestProperty("Cookie", hdr)
                }
                val hopCode: Int
                val hopLoc: String?
                try {
                    hopCode = hopConn.responseCode
                    hopLoc = hopConn.getHeaderField("Location")?.trim()
                    collectSetCookies(jar, currentUrl, hopConn)
                    readConnBody(hopConn)
                } finally {
                    hopConn.disconnect()
                }
                if (hopCode in 300..399) {
                    if (hopLoc.isNullOrBlank()) return false
                    currentUrl = URL(currentUrl, hopLoc)
                    hops++
                    continue
                }
                break
            }
            if (hops >= MAX_PLUS_REDIRECTS) return false
            val lowerPath = currentUrl.path.lowercase()
            if (lowerPath == "/login" || lowerPath.endsWith("/login")) return false

            // Step 3: 校验最终工作台会话
            val finalOrigin = extractOrigin(currentUrl)
            val meUrl = URL("$finalOrigin/api/auth/me")
            val meConn = (meUrl.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                instanceFollowRedirects = false
                connectTimeout = 15_000
                readTimeout = 15_000
                setRequestProperty("Accept", "application/json")
                val hdr = buildCookieHeaderForUrl(jar, meUrl)
                if (hdr.isNotEmpty()) setRequestProperty("Cookie", hdr)
            }
            val meCode: Int
            val meBody: String
            try {
                meCode = meConn.responseCode
                meBody = readConnBody(meConn)
                collectSetCookies(jar, meUrl, meConn)
            } finally {
                meConn.disconnect()
            }
            if (meCode !in 200..299) return false

            val meJson = try { JSONObject(meBody) } catch (_: Exception) { JSONObject() }
            val authenticated = meJson.optBoolean("authenticated", false) ||
                meJson.optBoolean("ok", false) ||
                (!meJson.isNull("user")) ||
                meJson.optString("email", "").isNotBlank()
            if (!authenticated) return false

            val wbCookie = buildCookieHeaderForUrl(jar, URL("$finalOrigin/"))
            if (wbCookie.isEmpty()) return false
            baseUrl = finalOrigin.trimEnd('/')
            activeBaseUrl = baseUrl
            cookieHeader = wbCookie
            true
        } catch (_: Exception) {
            false
        }
    }

    /**
     * 零整树 JSON 解析快筛：先提取 `recent_alerts` 数组片段并比对指纹，
     * 只有真正出现新提醒时才解析 JSON，避免锁屏后台每帧解析几百 KB 全量快照造成 GC 与耗电。
     */
    private fun extractRecentAlertsArrayRaw(payload: String): String? {
        val keyIdx = payload.indexOf("\"recent_alerts\"")
        if (keyIdx < 0) return null
        val bracketStart = payload.indexOf('[', keyIdx + 15)
        if (bracketStart < 0) return null

        var depth = 0
        var inString = false
        var escaped = false
        for (i in bracketStart until payload.length) {
            val ch = payload[i]
            if (inString) {
                if (escaped) {
                    escaped = false
                } else if (ch == '\\') {
                    escaped = true
                } else if (ch == '"') {
                    inString = false
                }
            } else {
                when (ch) {
                    '"' -> inString = true
                    '[' -> depth++
                    ']' -> {
                        depth--
                        if (depth == 0) {
                            return payload.substring(bracketStart, i + 1)
                        }
                    }
                }
            }
        }
        return null
    }

    private fun handleSsePayload(payload: String) {
        val trimmed = payload.trim()
        if (!trimmed.startsWith("{")) return

        // 快筛 1：提取 recent_alerts 原始片段；若为空数组或与上一帧完全一致，零 JSONObject 构造直接跳过
        val alertsRaw = extractRecentAlertsArrayRaw(trimmed) ?: return
        if (alertsRaw == "[]" || alertsRaw.length <= 2) {
            seededInitialSnapshot = true
            lastAlertsFingerprint = "[]"
            return
        }
        if (seededInitialSnapshot && alertsRaw == lastAlertsFingerprint) {
            return
        }
        lastAlertsFingerprint = alertsRaw

        try {
            val alerts = org.json.JSONArray(alertsRaw)

            if (!seededInitialSnapshot) {
                for (i in 0 until alerts.length()) {
                    val al = alerts.optJSONObject(i) ?: continue
                    val id = al.optString("id", "").trim()
                    if (id.isNotEmpty()) {
                        seenAlertIds.add(id)
                    }
                }
                seededInitialSnapshot = true
                return
            }

            val nowMs = System.currentTimeMillis()
            for (i in 0 until alerts.length()) {
                val al = alerts.optJSONObject(i) ?: continue
                val id = al.optString("id", "").trim()
                if (id.isEmpty() || seenAlertIds.contains(id)) continue
                seenAlertIds.add(id)

                // 控制缓存上限，防止长时间运行内存增长
                if (seenAlertIds.size > 300) {
                    val iterator = seenAlertIds.iterator()
                    var drop = 100
                    while (iterator.hasNext() && drop > 0) {
                        iterator.next()
                        iterator.remove()
                        drop--
                    }
                }

                // 忽略明显陈旧的历史提醒（超过 90 秒）
                val atRaw = al.optString("at", "").trim()
                if (atRaw.isNotEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    try {
                        val alertMs = Instant.parse(atRaw).toEpochMilli()
                        if (nowMs - alertMs > 90_000L) continue
                    } catch (_: Exception) {
                    }
                }

                val title = al.optString("title", "").trim().ifEmpty { nodeName }
                val reason = al.optString("reason", "").trim()
                val workId = al.optString("work_id", "").trim()
                SwarmunityNotificationHelper.showAlertNotification(
                    context = this,
                    title = "Swarmunity提醒：$title",
                    body = reason.ifEmpty { "收到一条新的节点状态提醒" },
                    dedupKey = id,
                    workId = workId.ifEmpty { null }
                )
            }
        } catch (_: Exception) {
            // 非快照 JSON 事件忽略即可
        }
    }

    /**
     * 后台低功耗站内信轮询：每 30 秒携带 ETag（If-None-Match）请求 `/api/a2a/state?summary_only=1`，
     * 命中 304 零字节跳过，有新站内信时推送带桌面角标的系统通知。
     */
    private fun runA2APollLoop() {
        sleepSafely(3_000L)
        while (running.get()) {
            try {
                pollA2ASummaryOnce()
            } catch (_: InterruptedException) {
                break
            } catch (_: Exception) {
            }
            sleepSafely(A2A_POLL_INTERVAL_MS)
        }
    }

    private fun pollA2ASummaryOnce() {
        val currentBase = baseUrl
        if (currentBase.isEmpty() || !running.get()) return
        var conn: HttpURLConnection? = null
        try {
            val url = URL("$currentBase/api/a2a/state?summary_only=1")
            conn = (url.openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 12_000
                readTimeout = 12_000
                useCaches = false
                setRequestProperty("Accept", "application/json")
                val ck = cookieHeader
                if (ck.isNotEmpty()) {
                    setRequestProperty("Cookie", ck)
                }
                val etag = a2aSummaryEtag
                if (!etag.isNullOrEmpty()) {
                    setRequestProperty("If-None-Match", etag)
                }
            }
            activeA2AConnection = conn

            val code = conn.responseCode
            if (code == 304) return
            if (code !in 200..299) return

            val newEtag = conn.getHeaderField("ETag")?.trim()
            if (!newEtag.isNullOrEmpty()) {
                a2aSummaryEtag = newEtag
            }

            val body = readConnBody(conn)
            if (body.isBlank()) return
            val json = JSONObject(body)
            if (!json.optBoolean("configured", false)) return

            val unreadCount = json.optInt("unread_count", 0).coerceAtLeast(0)
            if (unreadCount == 0) {
                SwarmunityNotificationHelper.clearNotificationsByTag(this, A2A_NOTIFICATION_TAG)
            }

            val inbound = json.optJSONArray("recent_inbound") ?: return
            if (!seededA2ASummary) {
                for (i in 0 until inbound.length()) {
                    val item = inbound.optJSONObject(i) ?: continue
                    val id = item.optString("id", "").trim()
                    if (id.isNotEmpty()) {
                        seenA2AIds.add(id)
                    }
                }
                seededA2ASummary = true
                return
            }

            val newlyArrived = ArrayList<JSONObject>()
            for (i in 0 until inbound.length()) {
                val item = inbound.optJSONObject(i) ?: continue
                val id = item.optString("id", "").trim()
                if (id.isEmpty() || seenA2AIds.contains(id)) continue
                seenA2AIds.add(id)
                newlyArrived.add(item)
            }

            if (seenA2AIds.size > 300) {
                synchronized(seenA2AIds) {
                    val it = seenA2AIds.iterator()
                    var drop = 100
                    while (it.hasNext() && drop > 0) {
                        it.next()
                        it.remove()
                        drop--
                    }
                }
            }

            if (newlyArrived.isEmpty()) return
            val latest = newlyArrived.last()
            val latestId = latest.optString("id", "").trim()
            val peerName = latest.optString("peer_name", "").trim().ifEmpty { "外部节点" }
            val preview = latest.optString("preview", "").trim().ifEmpty { "收到新站内信" }
            val countTag = if (newlyArrived.size > 1) "（共 ${newlyArrived.size} 封）" else ""

            SwarmunityNotificationHelper.showAlertNotification(
                context = this,
                title = "$peerName 发来新站内信$countTag",
                body = preview,
                dedupKey = "a2a_$latestId",
                tag = A2A_NOTIFICATION_TAG,
                badgeCount = if (unreadCount > 0) unreadCount else newlyArrived.size
            )
        } finally {
            activeA2AConnection = null
            try {
                conn?.disconnect()
            } catch (_: Exception) {
            }
        }
    }

    private fun sleepSafely(ms: Long) {
        if (!running.get()) return
        try {
            Thread.sleep(ms)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }
}
