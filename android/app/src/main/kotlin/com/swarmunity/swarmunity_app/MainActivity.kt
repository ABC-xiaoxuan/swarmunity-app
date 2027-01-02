package com.swarmunity.swarmunity_app

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.PowerManager
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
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
        private const val VOICE_CALL_CHANNEL = "com.swarmunity.swarmunity_app/voice_call"
        private const val VOICE_CALL_EVENTS = "com.swarmunity.swarmunity_app/voice_call_events"
        private const val OTA_CHANNEL = "com.swarmunity.swarmunity_app/ota"
        private const val SYSTEM_CHANNEL = "com.swarmunity.swarmunity_app/system"
        private const val MAX_SHARED_IMAGE_BYTES = 15L * 1024L * 1024L
        private const val MAX_PICKED_FILE_BYTES = 50L * 1024L * 1024L
        private const val REQUEST_PICK_DOCUMENT = 9401
    }

    private var notificationChannel: MethodChannel? = null
    private var audioChannel: MethodChannel? = null
    private var voiceCallChannel: MethodChannel? = null
    private var voiceCallEventChannel: EventChannel? = null
    private var voiceCallEventSink: EventChannel.EventSink? = null
    private var downloadChannel: MethodChannel? = null
    private var otaChannel: MethodChannel? = null
    private var systemChannel: MethodChannel? = null
    private var pendingWorkId: String? = null
    private var pendingSharePayload: Map<String, String>? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var audioRecorder: NativeAudioRecorder? = null
    private var voiceCallEngine: NativeVoiceCallEngine? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureWorkId(intent, notifyFlutter = false)
        captureShareIntent(intent, notifyFlutter = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureWorkId(intent, notifyFlutter = true)
        captureShareIntent(intent, notifyFlutter = true)
    }

    private fun captureShareIntent(intent: Intent?, notifyFlutter: Boolean) {
        if (intent == null || intent.action != Intent.ACTION_SEND) return
        val mime = intent.type ?: ""
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim() ?: ""
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim() ?: ""

        var imagePath = ""
        var imageName = ""
        var imageMime = if (mime.startsWith("image/")) mime else ""

        val streamUri: Uri? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }

        if (streamUri != null && (mime.startsWith("image/") || mime.isEmpty() || mime == "*/*")) {
            val copied = copySharedImageToCache(streamUri, imageMime)
            if (copied != null) {
                imagePath = copied.first
                imageName = copied.second
                imageMime = copied.third
            }
        }

        if (text.isEmpty() && subject.isEmpty() && imagePath.isEmpty()) return

        val payload = mapOf(
            "text" to text,
            "subject" to subject,
            "imagePath" to imagePath,
            "imageName" to imageName,
            "mimeType" to imageMime
        )
        pendingSharePayload = payload
        if (notifyFlutter) {
            systemChannel?.invokeMethod("onSharedContent", payload)
        }
    }

    private fun copySharedImageToCache(uri: Uri, fallbackMime: String): Triple<String, String, String>? {
        return try {
            val resolver = applicationContext.contentResolver
            val resolvedMime = resolver.getType(uri)?.takeIf { it.isNotBlank() }
                ?: fallbackMime.ifBlank { "image/jpeg" }
            if (!resolvedMime.startsWith("image/")) return null

            var displayName = ""
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) displayName = c.getString(idx) ?: ""
                }
            }
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolvedMime)
                ?.takeIf { it.isNotBlank() } ?: "jpg"
            val safeName = if (displayName.isNotBlank()) {
                displayName.replace(Regex("[^a-zA-Z0-9._\\-\\u4e00-\\u9fa5]"), "_")
            } else {
                "shared_${System.currentTimeMillis()}.$ext"
            }

            val dir = File(cacheDir, "shared_inbox")
            if (!dir.exists()) dir.mkdirs()
            // 仅保留最近 5 张分享中转图，避免缓存堆积
            dir.listFiles()?.sortedByDescending { it.lastModified() }?.drop(4)?.forEach {
                try { it.delete() } catch (_: Exception) {}
            }

            val target = File(dir, "${System.currentTimeMillis()}_$safeName")
            resolver.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { out ->
                    val buf = ByteArray(16 * 1024)
                    var total = 0L
                    var read = input.read(buf)
                    while (read > 0) {
                        total += read
                        if (total > MAX_SHARED_IMAGE_BYTES) {
                            throw IllegalStateException("分享图片超过 15MB 上限")
                        }
                        out.write(buf, 0, read)
                        read = input.read(buf)
                    }
                    out.flush()
                }
            } ?: return null

            Triple(target.absolutePath, safeName, resolvedMime)
        } catch (_: Exception) {
            null
        }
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
        voiceCallEngine = NativeVoiceCallEngine(
            context = applicationContext,
            activityProvider = { this },
            emitEvent = { payload -> voiceCallEventSink?.success(payload) }
        )

        val vcEventCh = EventChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CALL_EVENTS)
        voiceCallEventChannel = vcEventCh
        vcEventCh.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                voiceCallEventSink = events
            }

            override fun onCancel(arguments: Any?) {
                voiceCallEventSink = null
            }
        })

        val vcCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOICE_CALL_CHANNEL)
        voiceCallChannel = vcCh
        vcCh.setMethodCallHandler { call, result ->
            val engine = voiceCallEngine
            if (engine == null) {
                result.error("ENGINE_UNAVAILABLE", "语音引擎未初始化", null)
                return@setMethodCallHandler
            }
            when (call.method) {
                "enterSession" -> {
                    val speakerOn = call.argument<Boolean>("speakerOn") ?: true
                    val keepAlive = call.argument<Boolean>("keepAliveInBackground") ?: true
                    result.success(engine.enterSession(speakerOn, keepAlive))
                }
                "setKeepAliveInBackground" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: true
                    result.success(engine.setKeepAliveInBackground(enabled))
                }
                "setSpeaker" -> {
                    val speakerOn = call.argument<Boolean>("speakerOn") ?: true
                    result.success(engine.setSpeaker(speakerOn))
                }
                "startCapture" -> {
                    val mode = call.argument<String>("mode") ?: "tap"
                    try {
                        result.success(engine.startCapture(mode))
                    } catch (e: Exception) {
                        result.error("CAPTURE_FAILED", e.message ?: "无法打开麦克风", null)
                    }
                }
                "stopCaptureAndGetWav" -> {
                    result.success(engine.stopCaptureAndGetWav())
                }
                "pauseCapture" -> {
                    engine.pauseCapture()
                    result.success(true)
                }
                "playAudioBytes" -> {
                    val bytes = call.argument<ByteArray>("bytes")
                    val playbackId = call.argument<Int>("playbackId") ?: 0
                    if (bytes == null || bytes.isEmpty()) {
                        result.success(false)
                    } else {
                        result.success(engine.playAudioBytes(bytes, playbackId))
                    }
                }
                "stopPlayback" -> {
                    engine.stopPlayback()
                    result.success(true)
                }
                "playCue" -> {
                    val kind = call.argument<String>("kind") ?: "start"
                    engine.playCue(kind)
                    result.success(true)
                }
                "exitSession" -> {
                    engine.exitSession()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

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
                        val tag = call.argument<String>("tag")
                        val badgeCount = call.argument<Int>("badgeCount")
                        val shown = SwarmunityNotificationHelper.showAlertNotification(
                            context = applicationContext,
                            title = title,
                            body = body,
                            dedupKey = dedupKey,
                            workId = workId,
                            tag = tag,
                            badgeCount = badgeCount
                        )
                        result.success(shown)
                    }

                    "clearNotificationsByTag" -> {
                        val tag = call.argument<String>("tag") ?: ""
                        SwarmunityNotificationHelper.clearNotificationsByTag(applicationContext, tag)
                        result.success(true)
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
                        val isPlus = call.argument<Boolean>("isPlus") ?: false
                        val portalUrl = call.argument<String>("portalUrl") ?: ""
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
                            putExtra(SwarmunityMonitorService.EXTRA_IS_PLUS, isPlus)
                            putExtra(SwarmunityMonitorService.EXTRA_PORTAL_URL, portalUrl)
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

        val sCh = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SYSTEM_CHANNEL)
        systemChannel = sCh
        sCh.setMethodCallHandler { call, result ->
            when (call.method) {
                "consumePendingShare" -> {
                    val payload = pendingSharePayload
                    pendingSharePayload = null
                    result.success(payload)
                }

                "isIgnoringBatteryOptimizations" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                            result.success(pm.isIgnoringBatteryOptimizations(packageName))
                        } else {
                            result.success(true)
                        }
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                "openBatteryOptimizationSettings" -> {
                    val opened = try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        } else {
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        }
                        startActivity(intent)
                        true
                    } catch (_: Exception) {
                        try {
                            val fallback = Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(fallback)
                            true
                        } catch (_: Exception) {
                            false
                        }
                    }
                    result.success(opened)
                }

                "openAppNotificationSettings" -> {
                    val opened = try {
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        } else {
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        }
                        startActivity(intent)
                        true
                    } catch (_: Exception) {
                        false
                    }
                    result.success(opened)
                }

                "getAppCacheBytes" -> {
                    result.success(measureSafeAppCacheBytes())
                }

                "clearAppCache" -> {
                    val freed = clearSafeAppCache()
                    result.success(freed)
                }

                "pickDocumentFile" -> {
                    if (pendingPickResult != null) {
                        result.error("PICK_BUSY", "已有文件选择窗口正在打开", null)
                        return@setMethodCallHandler
                    }
                    val mimeList = call.argument<List<String>>("mimeTypes")
                        ?.map { it.trim() }
                        ?.filter { it.isNotEmpty() }
                    try {
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = if (mimeList != null && mimeList.size == 1) mimeList[0] else "*/*"
                            if (mimeList != null && mimeList.size > 1) {
                                putExtra(Intent.EXTRA_MIME_TYPES, mimeList.toTypedArray())
                            }
                        }
                        pendingPickResult = result
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQUEST_PICK_DOCUMENT)
                    } catch (e: Exception) {
                        pendingPickResult = null
                        result.error("PICK_FAILED", e.message ?: "无法打开系统文件选择器", null)
                    }
                }

                "deleteTempFile" -> {
                    val rawPath = call.argument<String>("path")?.trim() ?: ""
                    val deleted = try {
                        val f = File(rawPath)
                        val pickedDir = File(cacheDir, "picked_docs").canonicalPath
                        if (rawPath.isNotEmpty() && f.canonicalPath.startsWith(pickedDir) && f.isFile) {
                            f.delete()
                        } else {
                            false
                        }
                    } catch (_: Exception) {
                        false
                    }
                    result.success(deleted)
                }

                else -> result.notImplemented()
            }
        }
    }

    @Deprecated("Overrides FlutterActivity onActivityResult for lightweight document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_PICK_DOCUMENT) {
            val cb = pendingPickResult
            pendingPickResult = null
            if (cb == null) return
            val uri = if (resultCode == RESULT_OK) data?.data else null
            if (uri == null) {
                cb.success(null)
                return
            }
            Thread {
                try {
                    val payload = copyPickedDocumentToCache(uri)
                    runOnUiThread { cb.success(payload) }
                } catch (e: Exception) {
                    runOnUiThread {
                        cb.error("PICK_READ_FAILED", e.message ?: "读取文件失败", null)
                    }
                }
            }.start()
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun copyPickedDocumentToCache(uri: Uri): Map<String, Any> {
        val resolver = applicationContext.contentResolver
        var displayName = ""
        var reportedSize = -1L
        resolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0) displayName = cursor.getString(nameIdx) ?: ""
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    reportedSize = cursor.getLong(sizeIdx)
                }
            }
        }
        if (reportedSize > MAX_PICKED_FILE_BYTES) {
            throw IllegalStateException("所选文件超过 50 MB 上限，请压缩后再发送")
        }

        val resolvedMime = resolver.getType(uri)?.takeIf { it.isNotBlank() }
            ?: run {
                val ext = displayName.substringAfterLast('.', "").lowercase()
                MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            }
            ?: "application/octet-stream"

        val extFallback = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolvedMime)
            ?.takeIf { it.isNotBlank() } ?: "bin"
        val cleanName = if (displayName.isNotBlank()) {
            displayName.replace(Regex("[\\\\/:*?\"<>|]"), "_").trim()
        } else {
            "file_${System.currentTimeMillis()}.$extFallback"
        }

        val dir = File(cacheDir, "picked_docs")
        if (!dir.exists()) dir.mkdirs()
        // 清理 2 小时前的残留临时文件
        val expireBefore = System.currentTimeMillis() - 2L * 3600L * 1000L
        dir.listFiles()?.forEach { old ->
            if (old.lastModified() < expireBefore) {
                try { old.delete() } catch (_: Exception) {}
            }
        }

        val target = File(dir, "${System.currentTimeMillis()}_${cleanName.takeLast(80)}")
        var total = 0L
        resolver.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { out ->
                val buf = ByteArray(32 * 1024)
                var read = input.read(buf)
                while (read > 0) {
                    total += read
                    if (total > MAX_PICKED_FILE_BYTES) {
                        try { out.close() } catch (_: Exception) {}
                        try { target.delete() } catch (_: Exception) {}
                        throw IllegalStateException("所选文件超过 50 MB 上限，请压缩后再发送")
                    }
                    out.write(buf, 0, read)
                    read = input.read(buf)
                }
                out.flush()
            }
        } ?: throw IllegalStateException("无法读取所选文件内容")

        if (total <= 0L) {
            try { target.delete() } catch (_: Exception) {}
            throw IllegalStateException("不能上传空文件")
        }

        return mapOf(
            "path" to target.absolutePath,
            "name" to cleanName,
            "mimeType" to resolvedMime,
            "size" to total
        )
    }

    private fun measureDirBytes(dir: File?): Long {
        if (dir == null || !dir.exists()) return 0L
        var total = 0L
        dir.walkTopDown().forEach { f ->
            if (f.isFile) {
                total += f.length()
            }
        }
        return total
    }

    private fun measureSafeAppCacheBytes(): Long {
        var total = 0L
        cacheDir?.listFiles()?.forEach { child ->
            if (child.name.startsWith("swarmunity_pet_sprites_")) return@forEach
            total += if (child.isDirectory) measureDirBytes(child) else child.length()
        }
        val webViewDir = File(dataDir, "app_webview/Default/Cache")
        total += measureDirBytes(webViewDir)
        return total
    }

    private fun clearSafeAppCache(): Long {
        val before = measureSafeAppCacheBytes()
        try {
            cacheDir?.listFiles()?.forEach { child ->
                // 跳过系统或灵宠目录（灵宠目录在 Dart 层单独清理并统计）
                if (child.name.startsWith("swarmunity_pet_sprites_")) return@forEach
                try {
                    child.deleteRecursively()
                } catch (_: Exception) {}
            }
            val webViewCache = File(dataDir, "app_webview/Default/Cache")
            if (webViewCache.exists()) {
                try {
                    webViewCache.deleteRecursively()
                } catch (_: Exception) {}
            }
        } catch (_: Exception) {}
        val after = measureSafeAppCacheBytes()
        return (before - after).coerceAtLeast(0L)
    }

    override fun onDestroy() {
        notificationChannel?.setMethodCallHandler(null)
        notificationChannel = null
        audioChannel?.setMethodCallHandler(null)
        audioChannel = null
        voiceCallChannel?.setMethodCallHandler(null)
        voiceCallChannel = null
        voiceCallEventChannel?.setStreamHandler(null)
        voiceCallEventChannel = null
        voiceCallEventSink = null
        downloadChannel?.setMethodCallHandler(null)
        downloadChannel = null
        otaChannel?.setMethodCallHandler(null)
        otaChannel = null
        systemChannel?.setMethodCallHandler(null)
        systemChannel = null
        audioRecorder?.cancel()
        audioRecorder = null
        voiceCallEngine?.exitSession()
        voiceCallEngine = null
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
