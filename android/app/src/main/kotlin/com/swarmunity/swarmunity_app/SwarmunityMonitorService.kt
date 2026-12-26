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
        const val EXTRA_NODE_ID = "nodeId"
        const val EXTRA_PASSWORD = "password"

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var activeNodeName: String? = null

        @Volatile
        var activeBaseUrl: String? = null
    }

    private val running = AtomicBoolean(false)
    private var workerThread: Thread? = null
    @Volatile
    private var activeConnection: HttpURLConnection? = null

    private var nodeName: String = "Swarmunity"
    private var baseUrl: String = ""
    private var cookieHeader: String = ""
    private var isRelay: Boolean = false
    private var nodeId: String = ""
    private var password: String = ""

    private val seenAlertIds = Collections.synchronizedSet(LinkedHashSet<String>())
    private var seededInitialSnapshot = false
    private var lastAlertsFingerprint: String? = null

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
        val incomingNodeId = intent?.getStringExtra(EXTRA_NODE_ID)?.trim().orEmpty()
        val incomingPassword = intent?.getStringExtra(EXTRA_PASSWORD).orEmpty()

        // 若切到了新节点，重置历史去重集合
        if (incomingBaseUrl != baseUrl || incomingNodeId != nodeId) {
            seenAlertIds.clear()
            seededInitialSnapshot = false
            lastAlertsFingerprint = null
        }

        nodeName = incomingNodeName
        baseUrl = incomingBaseUrl.trimEnd('/')
        cookieHeader = incomingCookie
        isRelay = incomingIsRelay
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
    }

    private fun stopWorker() {
        running.set(false)
        try {
            activeConnection?.disconnect()
        } catch (_: Exception) {
        }
        activeConnection = null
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
                    if (isRelay && nodeId.isNotEmpty() && password.isNotEmpty()) {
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

    private fun sleepSafely(ms: Long) {
        if (!running.get()) return
        try {
            Thread.sleep(ms)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        }
    }
}
