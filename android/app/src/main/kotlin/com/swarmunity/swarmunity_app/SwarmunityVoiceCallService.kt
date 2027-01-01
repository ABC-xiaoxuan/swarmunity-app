package com.swarmunity.swarmunity_app

import android.Manifest
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * 语音通话锁屏/后台保活前台服务（Android 14+ foregroundServiceType="microphone"）：
 * - 仅在已授予 RECORD_AUDIO 权限且通话开启「锁屏保活」时启动；
 * - 通知栏常驻静音低打扰卡片，点通知一键回到通话页，点「挂断」按钮通知 Dart 挂断并结束服务。
 */
class SwarmunityVoiceCallService : Service() {
    companion object {
        const val ACTION_START = "com.swarmunity.swarmunity_app.ACTION_START_VOICE_CALL"
        const val ACTION_STOP = "com.swarmunity.swarmunity_app.ACTION_STOP_VOICE_CALL"
        const val ACTION_HANGUP = "com.swarmunity.swarmunity_app.ACTION_HANGUP_VOICE_CALL"
        const val EXTRA_STATUS = "statusText"

        @Volatile
        var isRunning: Boolean = false

        @Volatile
        var onHangupRequested: (() -> Unit)? = null

        fun hasMicrophonePermission(context: Context): Boolean {
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                context.checkSelfPermission(Manifest.permission.RECORD_AUDIO) ==
                    PackageManager.PERMISSION_GRANTED
            } else {
                true
            }
        }

        fun startSafely(context: Context, statusText: String = "语音通话进行中 · 锁屏不断开"): Boolean {
            if (!hasMicrophonePermission(context)) return false
            return try {
                val intent = Intent(context.applicationContext, SwarmunityVoiceCallService::class.java).apply {
                    action = ACTION_START
                    putExtra(EXTRA_STATUS, statusText)
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.applicationContext.startForegroundService(intent)
                } else {
                    context.applicationContext.startService(intent)
                }
                true
            } catch (_: Exception) {
                false
            }
        }

        fun stopSafely(context: Context) {
            try {
                val intent = Intent(context.applicationContext, SwarmunityVoiceCallService::class.java).apply {
                    action = ACTION_STOP
                }
                context.applicationContext.stopService(intent)
            } catch (_: Exception) {
            } finally {
                isRunning = false
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopForegroundSafely()
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_HANGUP -> {
                val cb = onHangupRequested
                stopForegroundSafely()
                stopSelf()
                try {
                    cb?.invoke()
                } catch (_: Exception) {}
                return START_NOT_STICKY
            }
        }

        if (!hasMicrophonePermission(this)) {
            stopForegroundSafely()
            stopSelf()
            return START_NOT_STICKY
        }

        val statusText = intent?.getStringExtra(EXTRA_STATUS)?.trim().orEmpty()
            .ifEmpty { "语音通话进行中 · 支持锁屏与蓝牙耳机按键" }
        val notification = SwarmunityNotificationHelper.buildVoiceCallNotification(
            this,
            statusText
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(
                    SwarmunityNotificationHelper.VOICE_CALL_NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
                )
            } else {
                startForeground(
                    SwarmunityNotificationHelper.VOICE_CALL_NOTIFICATION_ID,
                    notification
                )
            }
            isRunning = true
        } catch (_: Exception) {
            isRunning = false
            stopSelf()
            return START_NOT_STICKY
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        isRunning = false
        super.onDestroy()
    }

    private fun stopForegroundSafely() {
        isRunning = false
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Exception) {}
    }
}
