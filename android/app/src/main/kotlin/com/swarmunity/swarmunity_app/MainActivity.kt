package com.swarmunity.swarmunity_app

import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.security.MessageDigest

class MainActivity : FlutterActivity() {
    companion object {
        private const val DOWNLOAD_CHANNEL = "com.swarmunity.swarmunity_app/downloads"
        private const val NOTIFICATION_CHANNEL = "com.swarmunity.swarmunity_app/notifications"
        private const val AUDIO_CHANNEL = "com.swarmunity.swarmunity_app/audio"
        private const val OTA_CHANNEL = "com.swarmunity.swarmunity_app/ota"
    }

    private var notificationChannel: MethodChannel? = null
    private var audioChannel: MethodChannel? = null
    private var downloadChannel: MethodChannel? = null
    private var otaChannel: MethodChannel? = null
    private var pendingWorkId: String? = null
    private var audioRecorder: NativeAudioRecorder? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureWorkId(intent, notifyFlutter = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWorkId(intent, notifyFlutter = true)
    }

    private fun captureWorkId(intent: Intent?, notifyFlutter: Boolean) {
        val wid = intent?.getStringExtra(SwarmunityNotificationHelper.EXTRA_WORK_ID)?.trim()
        if (!wid.isNullOrEmpty()) {
            pendingWorkId = wid
            if (notifyFlutter) {
                notificationChannel?.invokeMethod(
                    "onNotificationTap",
                    mapOf("workId" to wid)
                )
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        SwarmunityNotificationHelper.ensureChannels(this)

        audioRecorder = NativeAudioRecorder(applicationContext)
        val aCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
        audioChannel = aCh
        aCh.setMethodCallHandler { call, result ->
                when (call.method) {
                    "startRecording" -> {
                        try {
                            audioRecorder?.start()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("RECORD_START_FAILED", e.message ?: "录音启动失败", null)
                        }
                    }

                    "stopRecording" -> {
                        val payload = audioRecorder?.stop()
                        result.success(payload)
                    }

                    "cancelRecording" -> {
                        audioRecorder?.cancel()
                        result.success(true)
                    }

                    else -> result.notImplemented()
                }
            }

        val dCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DOWNLOAD_CHANNEL)
        downloadChannel = dCh
        dCh.setMethodCallHandler { call, result ->
                if (call.method == "saveToDownloads") {
                    val fileName = call.argument<String>("fileName") ?: "swarmunity_download"
                    val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                    val bytes = call.argument<ByteArray>("bytes")
                    if (bytes == null) {
                        result.error("INVALID_ARGS", "Missing bytes payload", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val savedName = saveBytesToDownloads(fileName, mimeType, bytes)
                        result.success(mapOf("fileName" to savedName))
                    } catch (e: Exception) {
                        result.error("SAVE_FAILED", e.message ?: "Failed to save file", null)
                    }
                } else {
                    result.notImplemented()
                }
            }

        val notifCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NOTIFICATION_CHANNEL)
        notificationChannel = notifCh
        notifCh.setMethodCallHandler { call, result ->
                when (call.method) {
                    "showNotification" -> {
                        val title = call.argument<String>("title") ?: "Swarmunity 提醒"
                        val body = call.argument<String>("body") ?: ""
                        val dedupKey = call.argument<String>("dedupKey")
                        val workId = call.argument<String>("workId")
                        val shown = SwarmunityNotificationHelper.showAlertNotification(
                            context = applicationContext,
                            title = title,
                            body = body,
                            dedupKey = dedupKey,
                            workId = workId
                        )
                        result.success(shown)
                    }

                    "consumePendingNotificationWorkId" -> {
                        val wid = pendingWorkId
                        pendingWorkId = null
                        result.success(wid)
                    }

                    "startBackgroundMonitor" -> {
                        val nodeName = call.argument<String>("nodeName") ?: "Swarmunity"
                        val baseUrl = call.argument<String>("baseUrl") ?: ""
                        val cookieHeader = call.argument<String>("cookieHeader") ?: ""
                        val isRelay = call.argument<Boolean>("isRelay") ?: false
                        val nodeId = call.argument<String>("nodeId") ?: ""
                        val password = call.argument<String>("password") ?: ""

                        if (baseUrl.isBlank()) {
                            result.error("INVALID_ARGS", "baseUrl is empty", null)
                            return@setMethodCallHandler
                        }

                        val intent = Intent(applicationContext, SwarmunityMonitorService::class.java).apply {
                            action = SwarmunityMonitorService.ACTION_START
                            putExtra(SwarmunityMonitorService.EXTRA_NODE_NAME, nodeName)
                            putExtra(SwarmunityMonitorService.EXTRA_BASE_URL, baseUrl)
                            putExtra(SwarmunityMonitorService.EXTRA_COOKIE_HEADER, cookieHeader)
                            putExtra(SwarmunityMonitorService.EXTRA_IS_RELAY, isRelay)
                            putExtra(SwarmunityMonitorService.EXTRA_NODE_ID, nodeId)
                            putExtra(SwarmunityMonitorService.EXTRA_PASSWORD, password)
                        }
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            applicationContext.startForegroundService(intent)
                        } else {
                            applicationContext.startService(intent)
                        }
                        result.success(true)
                    }

                    "stopBackgroundMonitor" -> {
                        val intent = Intent(applicationContext, SwarmunityMonitorService::class.java).apply {
                            action = SwarmunityMonitorService.ACTION_STOP
                        }
                        applicationContext.stopService(intent)
                        SwarmunityMonitorService.isRunning = false
                        SwarmunityMonitorService.activeNodeName = null
                        SwarmunityMonitorService.activeBaseUrl = null
                        result.success(true)
                    }

                    "isBackgroundMonitorRunning" -> {
                        result.success(
                            mapOf(
                                "running" to SwarmunityMonitorService.isRunning,
                                "nodeName" to SwarmunityMonitorService.activeNodeName,
                                "baseUrl" to SwarmunityMonitorService.activeBaseUrl
                            )
                        )
                    }

                    else -> result.notImplemented()
                }
            }

        val oCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, OTA_CHANNEL)
        otaChannel = oCh
        oCh.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAppVersion" -> {
                        try {
                            val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0)
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pkgInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pkgInfo.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (pkgInfo.versionName ?: "1.2.0"),
                                    "versionCode" to vCode
                                )
                            )
                        } catch (e: Exception) {
                            result.error("VERSION_ERR", e.message ?: "读取版本失败", null)
                        }
                    }

                    "getOtaCacheDir" -> {
                        try {
                            val dir = File(cacheDir, "ota")
                            if (!dir.exists()) dir.mkdirs()
                            result.success(dir.absolutePath)
                        } catch (e: Exception) {
                            result.error("CACHE_DIR_ERR", e.message ?: "无法创建缓存目录", null)
                        }
                    }

                    "computeSha256" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "filePath is empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val digest = MessageDigest.getInstance("SHA-256")
                            FileInputStream(File(filePath)).use { fis ->
                                val buf = ByteArray(16 * 1024)
                                var read = fis.read(buf)
                                while (read > 0) {
                                    digest.update(buf, 0, read)
                                    read = fis.read(buf)
                                }
                            }
                            val hex = digest.digest().joinToString("") { "%02x".format(it) }
                            result.success(hex)
                        } catch (e: Exception) {
                            result.error("SHA_ERR", e.message ?: "校验失败", null)
                        }
                    }

                    "installApk" -> {
                        val filePath = call.argument<String>("filePath")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "filePath is empty", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(filePath)
                        if (!apkFile.exists()) {
                            result.error("FILE_NOT_FOUND", "安装包文件不存在", null)
                            return@setMethodCallHandler
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                                !packageManager.canRequestPackageInstalls()
                            ) {
                                val permIntent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(permIntent)
                                result.success("need_permission")
                                return@setMethodCallHandler
                            }

                            val contentUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(
                                    contentUri,
                                    "application/vnd.android.package-archive"
                                )
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(installIntent)
                            result.success("launched")
                        } catch (e: Exception) {
                            result.error("INSTALL_ERR", e.message ?: "启动安装器失败", null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        notificationChannel?.setMethodCallHandler(null)
        notificationChannel = null
        audioChannel?.setMethodCallHandler(null)
        audioChannel = null
        downloadChannel?.setMethodCallHandler(null)
        downloadChannel = null
        otaChannel?.setMethodCallHandler(null)
        otaChannel = null
        audioRecorder?.cancel()
        audioRecorder = null
        super.onDestroy()
    }

    private fun saveBytesToDownloads(fileName: String, mimeType: String, bytes: ByteArray): String {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = applicationContext.contentResolver
            val contentValues = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.MIME_TYPE, mimeType)
                put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }

            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, contentValues)
                ?: throw IllegalStateException("无法创建系统下载记录")

            try {
                resolver.openOutputStream(uri)?.use { out ->
                    out.write(bytes)
                    out.flush()
                } ?: throw IllegalStateException("无法写入下载流")

                val doneValues = ContentValues().apply {
                    put(MediaStore.Downloads.IS_PENDING, 0)
                }
                resolver.update(uri, doneValues, null, null)

                var finalName = fileName
                resolver.query(
                    uri,
                    arrayOf(MediaStore.Downloads.DISPLAY_NAME),
                    null,
                    null,
                    null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(MediaStore.Downloads.DISPLAY_NAME)
                        if (idx >= 0) {
                            finalName = cursor.getString(idx) ?: fileName
                        }
                    }
                }
                return finalName
            } catch (e: Exception) {
                resolver.delete(uri, null, null)
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val downloadsDir = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            if (!downloadsDir.exists()) {
                downloadsDir.mkdirs()
            }
            var targetFile = File(downloadsDir, fileName)
            var counter = 1
            val dotIdx = fileName.lastIndexOf('.')
            val baseName = if (dotIdx > 0) fileName.substring(0, dotIdx) else fileName
            val ext = if (dotIdx > 0) fileName.substring(dotIdx) else ""
            while (targetFile.exists()) {
                targetFile = File(downloadsDir, "$baseName ($counter)$ext")
                counter++
            }
            FileOutputStream(targetFile).use { out ->
                out.write(bytes)
                out.flush()
            }
            return targetFile.name
        }
    }
}
