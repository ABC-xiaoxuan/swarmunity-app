package com.swarmunity.swarmunity_app

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

object SwarmunityNotificationHelper {
    const val CHANNEL_ALERTS = "swarmunity_alerts_v1"
    const val CHANNEL_MONITOR = "swarmunity_bg_monitor_v1"
    const val MONITOR_NOTIFICATION_ID = 1001
    const val VOICE_CALL_NOTIFICATION_ID = 1002
    const val EXTRA_WORK_ID = "swarmunity_work_id"

    private const val DEDUP_WINDOW_MS = 15_000L
    private const val ACCENT_COLOR = 0xFFF2A93B.toInt()

    private val nextNotificationId = AtomicInteger(2000)
    private val recentSignatures = ConcurrentHashMap<String, Long>()

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (manager.getNotificationChannel(CHANNEL_ALERTS) == null) {
            val defaultSound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            val audioAttrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()

            val alertChannel = NotificationChannel(
                CHANNEL_ALERTS,
                "Swarmunity 节点提醒",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "任务完成、待批权限、新站内信、异常告警等实时系统通知"
                setShowBadge(true)
                enableLights(true)
                lightColor = Color.rgb(242, 169, 59)
                enableVibration(true)
                vibrationPattern = longArrayOf(0, 220, 140, 220)
                setSound(defaultSound, audioAttrs)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            }
            manager.createNotificationChannel(alertChannel)
        }

        if (manager.getNotificationChannel(CHANNEL_MONITOR) == null) {
            val monitorChannel = NotificationChannel(
                CHANNEL_MONITOR,
                "后台通知监听服务",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "锁屏或切后台时保持节点实时提醒连接（静音低打扰）"
                setShowBadge(false)
                enableVibration(false)
                setSound(null, null)
            }
            manager.createNotificationChannel(monitorChannel)
        }
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
    }

    /**
     * 前台 JS 桥接与后台 SSE 服务共用去重窗口，避免同一提醒弹两次。
     */
    @Synchronized
    fun shouldNotify(dedupKey: String?, title: String, body: String): Boolean {
        val now = System.currentTimeMillis()
        // 清理过期记录
        val it = recentSignatures.entries.iterator()
        while (it.hasNext()) {
            if (now - it.next().value > DEDUP_WINDOW_MS) {
                it.remove()
            }
        }

        val normalizedContent = "content:${title.trim()}|${body.trim()}"
        if (recentSignatures.containsKey(normalizedContent)) {
            return false
        }
        val normalizedKey = dedupKey?.trim()?.takeIf { it.isNotEmpty() }?.let { "id:$it" }
        if (normalizedKey != null && recentSignatures.containsKey(normalizedKey)) {
            return false
        }

        recentSignatures[normalizedContent] = now
        if (normalizedKey != null) {
            recentSignatures[normalizedKey] = now
        }
        return true
    }

    fun showAlertNotification(
        context: Context,
        title: String,
        body: String,
        dedupKey: String? = null,
        workId: String? = null,
        tag: String? = null,
        badgeCount: Int? = null
    ): Boolean {
        if (!hasNotificationPermission(context)) return false
        val safeTitle = title.trim().ifEmpty { "Swarmunity 提醒" }
        val safeBody = body.trim()
        if (!shouldNotify(dedupKey, safeTitle, safeBody)) {
            return false
        }

        ensureChannels(context)
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val id = nextNotificationId.getAndIncrement()
        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            val cleanWorkId = workId?.trim().orEmpty()
            if (cleanWorkId.isNotEmpty()) {
                putExtra(EXTRA_WORK_ID, cleanWorkId)
            }
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(context, id, openIntent, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_ALERTS)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
        }

        if (badgeCount != null && badgeCount > 0) {
            builder.setNumber(badgeCount)
        }

        val notification = builder
            .setSmallIcon(R.drawable.ic_stat_swarmunity)
            .setColor(ACCENT_COLOR)
            .setContentTitle(safeTitle)
            .setContentText(safeBody.ifEmpty { "点击查看 Swarmunity 工作台" })
            .setStyle(
                Notification.BigTextStyle()
                    .bigText(safeBody.ifEmpty { "点击查看 Swarmunity 工作台" })
            )
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setShowWhen(true)
            .setWhen(System.currentTimeMillis())
            .build()

        val cleanTag = tag?.trim().orEmpty()
        if (cleanTag.isNotEmpty()) {
            manager.notify(cleanTag, id, notification)
        } else {
            manager.notify(id, notification)
        }
        return true
    }

    fun clearNotificationsByTag(context: Context, tag: String) {
        val cleanTag = tag.trim()
        if (cleanTag.isEmpty()) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                for (active in manager.activeNotifications) {
                    if (active.tag == cleanTag) {
                        manager.cancel(cleanTag, active.id)
                    }
                }
            } catch (_: Exception) {}
        }
    }

    fun buildMonitorNotification(
        context: Context,
        nodeName: String,
        statusText: String
    ): Notification {
        ensureChannels(context)

        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(context, 1, openIntent, piFlags)

        val stopIntent = Intent(context, SwarmunityMonitorService::class.java).apply {
            action = SwarmunityMonitorService.ACTION_STOP
        }
        val stopPendingIntent = PendingIntent.getService(context, 2, stopIntent, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_MONITOR)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }

        val stopAction = Notification.Action.Builder(
            null,
            "停止监听",
            stopPendingIntent
        ).build()

        return builder
            .setSmallIcon(R.drawable.ic_stat_swarmunity)
            .setColor(ACCENT_COLOR)
            .setContentTitle("Swarmunity · $nodeName")
            .setContentText(statusText)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(stopAction)
            .build()
    }

    fun buildVoiceCallNotification(
        context: Context,
        statusText: String
    ): Notification {
        ensureChannels(context)

        val openIntent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_MAIN
            addCategory(Intent.CATEGORY_LAUNCHER)
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val piFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val contentIntent = PendingIntent.getActivity(context, 3, openIntent, piFlags)

        val hangupIntent = Intent(context, SwarmunityVoiceCallService::class.java).apply {
            action = SwarmunityVoiceCallService.ACTION_HANGUP
        }
        val hangupPendingIntent = PendingIntent.getService(context, 4, hangupIntent, piFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, CHANNEL_MONITOR)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(context).setPriority(Notification.PRIORITY_LOW)
        }

        val hangupAction = Notification.Action.Builder(
            null,
            "挂断通话",
            hangupPendingIntent
        ).build()

        return builder
            .setSmallIcon(R.drawable.ic_stat_swarmunity)
            .setColor(ACCENT_COLOR)
            .setContentTitle("Swarmunity · 语音通话中")
            .setContentText(statusText)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .addAction(hangupAction)
            .build()
    }
}
