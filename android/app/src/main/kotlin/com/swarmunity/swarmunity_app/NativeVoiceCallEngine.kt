package com.swarmunity.swarmunity_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFocusRequest
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.media.audiofx.AutomaticGainControl
import android.media.audiofx.NoiseSuppressor
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.KeyEvent
import android.view.WindowManager
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.PI
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin
import kotlin.math.sqrt

/**
 * 零第三方依赖的原生 Android 语音通话音频引擎：
 * - 16kHz 单声道 PCM 采集 + 硬件 AEC/NS/AGC + 自适应底噪 VAD（带 384ms 预录缓冲不吞首字）
 * - 原生 MediaPlayer 队列播报 + AudioFocus 管理 + 蓝牙/外放/听筒智能路由
 * - 轻柔正弦提示音（开始 / 已发送 / 打断）与通话期防熄屏锁
 */
class NativeVoiceCallEngine(
    private val context: Context,
    private val activityProvider: () -> Activity?,
    private val emitEvent: (Map<String, Any?>) -> Unit
) {
    companion object {
        private const val SAMPLE_RATE = 16000
        private const val FRAME_SAMPLES = 1024 // 64ms @ 16kHz
        private const val PRE_ROLL_FRAMES = 6  // ~384ms pre-roll
        private const val MAX_TAP_DURATION_MS = 45_000L
        private const val MAX_VAD_DURATION_MS = 35_000L
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private val captureRunning = AtomicBoolean(false)
    private val captureGen = AtomicInteger(0)
    private var captureThread: Thread? = null
    private val captureLock = Any()
    private var capturedPcm = ByteArrayOutputStream()
    private var captureStartMs: Long = 0L

    private val playerLock = Any()
    private var mediaPlayer: MediaPlayer? = null
    private var activePlaybackId: Int = -1
    private var activeTempAudioFile: File? = null

    private var focusRequest: AudioFocusRequest? = null
    private var inSession: Boolean = false
    private var speakerPreferred: Boolean = true
    private var keepAliveInBackground: Boolean = true
    private var previousAudioMode: Int = AudioManager.MODE_NORMAL
    private var mediaSession: MediaSession? = null
    private var lastMediaButtonMs: Long = 0L

    fun enterSession(
        speakerOn: Boolean,
        keepAliveInBackground: Boolean = true
    ): Map<String, Any> {
        speakerPreferred = speakerOn
        this.keepAliveInBackground = keepAliveInBackground
        if (!inSession) {
            previousAudioMode = audioManager.mode
            inSession = true
            requestAudioFocus()
        }
        applyAudioRoute(speakerOn)
        setKeepScreenOn(true)
        SwarmunityVoiceCallService.onHangupRequested = {
            postEvent(mapOf("type" to "hangup_requested"))
        }
        startMediaSession()
        if (keepAliveInBackground) {
            SwarmunityVoiceCallService.startSafely(context)
        } else {
            SwarmunityVoiceCallService.stopSafely(context)
        }
        return mapOf(
            "speakerOn" to speakerPreferred,
            "externalHeadset" to hasExternalHeadset(),
            "keepAliveInBackground" to this.keepAliveInBackground
        )
    }

    fun setKeepAliveInBackground(enabled: Boolean): Boolean {
        keepAliveInBackground = enabled
        if (inSession) {
            if (enabled) {
                SwarmunityVoiceCallService.startSafely(context)
            } else {
                SwarmunityVoiceCallService.stopSafely(context)
            }
        }
        return keepAliveInBackground
    }

    fun setSpeaker(speakerOn: Boolean): Map<String, Any> {
        speakerPreferred = speakerOn
        if (inSession) {
            applyAudioRoute(speakerOn)
        }
        return mapOf(
            "speakerOn" to speakerPreferred,
            "externalHeadset" to hasExternalHeadset()
        )
    }

    fun startCapture(mode: String): Boolean {
        stopCaptureInternal(discard = true)
        if (inSession && keepAliveInBackground && !SwarmunityVoiceCallService.isRunning) {
            SwarmunityVoiceCallService.startSafely(context)
        }

        val minBufBytes = AudioRecord.getMinBufferSize(
            SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        ).coerceAtLeast(FRAME_SAMPLES * 2 * 4)

        val record = createAudioRecord(minBufBytes) ?: return false

        val aec = attachAec(record.audioSessionId)
        val ns = attachNs(record.audioSessionId)
        val agc = attachAgc(record.audioSessionId)

        synchronized(captureLock) {
            capturedPcm = ByteArrayOutputStream()
            captureStartMs = System.currentTimeMillis()
        }

        val myGen = captureGen.incrementAndGet()
        captureRunning.set(true)

        val isVad = mode == "vad"
        val worker = Thread({
            val shortBuf = ShortArray(FRAME_SAMPLES)
            val preRoll = ArrayDeque<ByteArray>(PRE_ROLL_FRAMES + 1)
            var noiseFloor = 0.014
            var calibFrames = 0
            var speechActive = false
            var speechStartMs = 0L
            var lastSpeechMs = 0L
            var aboveCount = 0
            var lastLevelEmitMs = 0L
            var autoWavToEmit: Pair<ByteArray, Long>? = null
            var autoReason = ""

            try {
                record.startRecording()
                while (captureRunning.get() && captureGen.get() == myGen) {
                    val read = record.read(shortBuf, 0, shortBuf.size)
                    if (read <= 0) {
                        if (read == AudioRecord.ERROR_INVALID_OPERATION || read == AudioRecord.ERROR_BAD_VALUE) {
                            break
                        }
                        continue
                    }

                    var sumSq = 0.0
                    val frameBytes = ByteArray(read * 2)
                    val bb = ByteBuffer.wrap(frameBytes).order(ByteOrder.LITTLE_ENDIAN)
                    for (i in 0 until read) {
                        val s = shortBuf[i]
                        bb.putShort(s)
                        val norm = s.toDouble() / 32768.0
                        sumSq += norm * norm
                    }
                    val rms = sqrt(sumSq / read.toDouble())
                    val level = min(1.0, rms * 5.2)
                    val nowMs = System.currentTimeMillis()

                    if (nowMs - lastLevelEmitMs >= 60L) {
                        lastLevelEmitMs = nowMs
                        postEvent(mapOf("type" to "level", "level" to level))
                    }

                    if (!isVad) {
                        var elapsed: Long
                        synchronized(captureLock) {
                            if (captureGen.get() == myGen) {
                                capturedPcm.write(frameBytes)
                            }
                            elapsed = nowMs - captureStartMs
                        }
                        if (elapsed >= MAX_TAP_DURATION_MS) {
                            val pcmBytes = synchronized(captureLock) {
                                val out = capturedPcm.toByteArray()
                                capturedPcm.reset()
                                out
                            }
                            if (pcmBytes.size >= 3200) {
                                autoWavToEmit = wrapPcmAsWav16k(pcmBytes) to elapsed
                                autoReason = "max_duration"
                            }
                            captureRunning.set(false)
                            break
                        }
                        continue
                    }

                    // Adaptive Noise-Floor VAD (matches Web VoiceCallOverlay.jsx semantics)
                    preRoll.addLast(frameBytes)
                    while (preRoll.size > PRE_ROLL_FRAMES) {
                        preRoll.removeFirst()
                    }

                    if (calibFrames < 5) {
                        noiseFloor = if (calibFrames == 0) {
                            max(0.008, rms)
                        } else {
                            noiseFloor * 0.6 + rms * 0.4
                        }
                        calibFrames++
                        continue
                    }

                    val speechThresh = max(0.026, noiseFloor * 2.5)
                    val holdThresh = max(0.017, noiseFloor * 1.75)

                    if (!speechActive) {
                        if (rms > speechThresh) {
                            aboveCount++
                            if (aboveCount >= 2) {
                                speechActive = true
                                speechStartMs = nowMs
                                lastSpeechMs = nowMs
                                synchronized(captureLock) {
                                    capturedPcm.reset()
                                    for (chunk in preRoll) {
                                        capturedPcm.write(chunk)
                                    }
                                    captureStartMs = nowMs
                                }
                                postEvent(mapOf("type" to "vad_speech", "active" to true))
                            }
                        } else {
                            aboveCount = 0
                            noiseFloor = noiseFloor * 0.94 + min(rms, 0.08) * 0.06
                        }
                    } else {
                        synchronized(captureLock) {
                            if (captureGen.get() == myGen) {
                                capturedPcm.write(frameBytes)
                            }
                        }
                        if (rms > holdThresh) {
                            lastSpeechMs = nowMs
                        }
                        val spokenDur = nowMs - speechStartMs
                        val silenceDur = nowMs - lastSpeechMs
                        val needSilence = if (spokenDur < 1800L) 1350L else 1050L

                        if (silenceDur >= needSilence || spokenDur >= MAX_VAD_DURATION_MS) {
                            speechActive = false
                            aboveCount = 0
                            postEvent(mapOf("type" to "vad_speech", "active" to false))
                            postEvent(mapOf("type" to "level", "level" to 0.0))

                            if (spokenDur >= 420L) {
                                val pcmBytes = synchronized(captureLock) {
                                    val out = capturedPcm.toByteArray()
                                    capturedPcm.reset()
                                    out
                                }
                                if (pcmBytes.size >= 3200) {
                                    autoWavToEmit = wrapPcmAsWav16k(pcmBytes) to spokenDur
                                    autoReason = "vad_end"
                                    captureRunning.set(false)
                                    break
                                }
                            } else {
                                synchronized(captureLock) { capturedPcm.reset() }
                            }
                        }
                    }
                }
            } catch (e: Exception) {
                if (captureRunning.get() && captureGen.get() == myGen) {
                    postEvent(
                        mapOf(
                            "type" to "capture_error",
                            "message" to (e.message ?: "麦克风采集异常")
                        )
                    )
                }
            } finally {
                try {
                    if (record.recordingState == AudioRecord.RECORDSTATE_RECORDING) {
                        record.stop()
                    }
                } catch (_: Exception) {}
                try { record.release() } catch (_: Exception) {}
                try { aec?.release() } catch (_: Exception) {}
                try { ns?.release() } catch (_: Exception) {}
                try { agc?.release() } catch (_: Exception) {}

                val emitPair = autoWavToEmit
                if (emitPair != null && captureGen.get() == myGen) {
                    postEvent(
                        mapOf(
                            "type" to "wav_ready",
                            "wav" to emitPair.first,
                            "durationMs" to emitPair.second,
                            "reason" to autoReason
                        )
                    )
                }
            }
        }, "swarmunity-voice-capture").apply { isDaemon = true }

        captureThread = worker
        worker.start()
        return true
    }

    fun stopCaptureAndGetWav(): Map<String, Any>? {
        val result = stopCaptureInternal(discard = false)
        postEvent(mapOf("type" to "level", "level" to 0.0))
        postEvent(mapOf("type" to "vad_speech", "active" to false))
        return result
    }

    fun pauseCapture() {
        stopCaptureInternal(discard = true)
        postEvent(mapOf("type" to "level", "level" to 0.0))
        postEvent(mapOf("type" to "vad_speech", "active" to false))
    }

    private fun stopCaptureInternal(discard: Boolean): Map<String, Any>? {
        captureGen.incrementAndGet()
        captureRunning.set(false)
        val prev = captureThread
        captureThread = null
        if (prev != null && prev !== Thread.currentThread()) {
            try {
                prev.join(450L)
            } catch (_: InterruptedException) {}
        }

        val pcmBytes: ByteArray
        val durationMs: Long
        synchronized(captureLock) {
            pcmBytes = if (discard) ByteArray(0) else capturedPcm.toByteArray()
            durationMs = if (captureStartMs > 0L) {
                (System.currentTimeMillis() - captureStartMs).coerceAtLeast(0L)
            } else {
                0L
            }
            capturedPcm.reset()
            captureStartMs = 0L
        }

        if (discard || pcmBytes.size < 1600) {
            return null
        }
        return mapOf(
            "wav" to wrapPcmAsWav16k(pcmBytes),
            "durationMs" to durationMs
        )
    }

    fun playAudioBytes(bytes: ByteArray, playbackId: Int): Boolean {
        if (bytes.isEmpty()) return false
        stopPlayback()

        val tempFile = File(context.cacheDir, "swarmunity_voice_tts_$playbackId.mp3")
        return try {
            FileOutputStream(tempFile).use { it.write(bytes) }
            val useEarpiece = !speakerPreferred && !hasExternalHeadset()
            val attrs = AudioAttributes.Builder()
                .setUsage(
                    if (useEarpiece) AudioAttributes.USAGE_VOICE_COMMUNICATION
                    else AudioAttributes.USAGE_MEDIA
                )
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build()

            val mp = MediaPlayer().apply {
                setAudioAttributes(attrs)
                setDataSource(tempFile.absolutePath)
                setOnCompletionListener { player ->
                    val finishedId: Int
                    synchronized(playerLock) {
                        finishedId = if (mediaPlayer === player) activePlaybackId else -1
                        if (mediaPlayer === player) {
                            mediaPlayer = null
                            activePlaybackId = -1
                        }
                    }
                    try { player.release() } catch (_: Exception) {}
                    try { tempFile.delete() } catch (_: Exception) {}
                    if (finishedId == playbackId) {
                        postEvent(mapOf("type" to "playback_done", "playbackId" to playbackId))
                    }
                }
                setOnErrorListener { player, what, extra ->
                    val failedId: Int
                    synchronized(playerLock) {
                        failedId = if (mediaPlayer === player) activePlaybackId else -1
                        if (mediaPlayer === player) {
                            mediaPlayer = null
                            activePlaybackId = -1
                        }
                    }
                    try { player.release() } catch (_: Exception) {}
                    try { tempFile.delete() } catch (_: Exception) {}
                    if (failedId == playbackId) {
                        postEvent(
                            mapOf(
                                "type" to "playback_done",
                                "playbackId" to playbackId,
                                "error" to "MediaPlayer error ($what/$extra)"
                            )
                        )
                    }
                    true
                }
                prepare()
                start()
            }

            synchronized(playerLock) {
                mediaPlayer = mp
                activePlaybackId = playbackId
                activeTempAudioFile = tempFile
            }
            true
        } catch (e: Exception) {
            try { tempFile.delete() } catch (_: Exception) {}
            postEvent(
                mapOf(
                    "type" to "playback_done",
                    "playbackId" to playbackId,
                    "error" to (e.message ?: "音频播放失败")
                )
            )
            false
        }
    }

    fun stopPlayback() {
        val prevPlayer: MediaPlayer?
        val prevFile: File?
        synchronized(playerLock) {
            prevPlayer = mediaPlayer
            prevFile = activeTempAudioFile
            mediaPlayer = null
            activeTempAudioFile = null
            activePlaybackId = -1
        }
        if (prevPlayer != null) {
            try { prevPlayer.stop() } catch (_: Exception) {}
            try { prevPlayer.reset() } catch (_: Exception) {}
            try { prevPlayer.release() } catch (_: Exception) {}
        }
        try { prevFile?.delete() } catch (_: Exception) {}
    }

    fun playCue(kind: String) {
        Thread({
            var track: AudioTrack? = null
            try {
                val durationMs = if (kind == "interrupt") 55 else 75
                val numSamples = SAMPLE_RATE * durationMs / 1000
                val pcm = ShortArray(numSamples)
                val startFreq: Double
                val endFreq: Double
                val peakAmp: Double
                when (kind) {
                    "start" -> {
                        startFreq = 520.0
                        endFreq = 680.0
                        peakAmp = 0.14
                    }
                    "sent" -> {
                        startFreq = 440.0
                        endFreq = 560.0
                        peakAmp = 0.12
                    }
                    else -> {
                        startFreq = 320.0
                        endFreq = 300.0
                        peakAmp = 0.10
                    }
                }

                var phase = 0.0
                for (i in 0 until numSamples) {
                    val t = i.toDouble() / numSamples.toDouble()
                    val freq = startFreq + (endFreq - startFreq) * t
                    val env = when {
                        t < 0.15 -> t / 0.15
                        else -> (1.0 - t) / 0.85
                    }.coerceIn(0.0, 1.0)
                    phase += 2.0 * PI * freq / SAMPLE_RATE.toDouble()
                    pcm[i] = (sin(phase) * env * peakAmp * 32767.0).toInt().toShort()
                }

                val useEarpiece = !speakerPreferred && !hasExternalHeadset()
                val attrs = AudioAttributes.Builder()
                    .setUsage(
                        if (useEarpiece) AudioAttributes.USAGE_VOICE_COMMUNICATION
                        else AudioAttributes.USAGE_MEDIA
                    )
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val format = AudioFormat.Builder()
                    .setSampleRate(SAMPLE_RATE)
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()

                track = AudioTrack.Builder()
                    .setAudioAttributes(attrs)
                    .setAudioFormat(format)
                    .setTransferMode(AudioTrack.MODE_STATIC)
                    .setBufferSizeInBytes(pcm.size * 2)
                    .build()
                track.write(pcm, 0, pcm.size)
                track.play()
                Thread.sleep((durationMs + 40).toLong())
            } catch (_: Exception) {
            } finally {
                try { track?.stop() } catch (_: Exception) {}
                try { track?.release() } catch (_: Exception) {}
            }
        }, "swarmunity-voice-cue").apply { isDaemon = true }.start()
    }

    fun exitSession() {
        stopCaptureInternal(discard = true)
        stopPlayback()
        setKeepScreenOn(false)
        releaseMediaSession()
        SwarmunityVoiceCallService.onHangupRequested = null
        SwarmunityVoiceCallService.stopSafely(context)
        if (inSession) {
            inSession = false
            clearAudioRoute()
            abandonAudioFocus()
        }
        // Clean up any leftover temp TTS files
        try {
            context.cacheDir.listFiles()?.forEach { f ->
                if (f.isFile && f.name.startsWith("swarmunity_voice_tts_")) {
                    f.delete()
                }
            }
        } catch (_: Exception) {}
    }

    private fun emitMediaButtonToggle() {
        val now = System.currentTimeMillis()
        if (now - lastMediaButtonMs < 450L) return
        lastMediaButtonMs = now
        postEvent(mapOf("type" to "media_button", "action" to "toggle"))
    }

    private fun startMediaSession() {
        mainHandler.post {
            try {
                if (mediaSession != null) return@post
                val session = MediaSession(context, "SwarmunityVoiceCall")
                session.setCallback(object : MediaSession.Callback() {
                    override fun onMediaButtonEvent(mediaButtonIntent: Intent): Boolean {
                        val keyEvent: KeyEvent? =
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                mediaButtonIntent.getParcelableExtra(
                                    Intent.EXTRA_KEY_EVENT,
                                    KeyEvent::class.java
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                mediaButtonIntent.getParcelableExtra(Intent.EXTRA_KEY_EVENT)
                            }
                        if (keyEvent != null &&
                            keyEvent.action == KeyEvent.ACTION_DOWN &&
                            keyEvent.repeatCount == 0
                        ) {
                            when (keyEvent.keyCode) {
                                KeyEvent.KEYCODE_HEADSETHOOK,
                                KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE,
                                KeyEvent.KEYCODE_MEDIA_PLAY,
                                KeyEvent.KEYCODE_MEDIA_PAUSE,
                                KeyEvent.KEYCODE_MEDIA_STOP -> {
                                    emitMediaButtonToggle()
                                    return true
                                }
                            }
                        }
                        return super.onMediaButtonEvent(mediaButtonIntent)
                    }

                    override fun onPlay() {
                        emitMediaButtonToggle()
                    }

                    override fun onPause() {
                        emitMediaButtonToggle()
                    }

                    override fun onStop() {
                        emitMediaButtonToggle()
                    }
                })
                val state = PlaybackState.Builder()
                    .setActions(
                        PlaybackState.ACTION_PLAY_PAUSE or
                            PlaybackState.ACTION_PLAY or
                            PlaybackState.ACTION_PAUSE or
                            PlaybackState.ACTION_STOP
                    )
                    .setState(PlaybackState.STATE_PLAYING, 0L, 1.0f)
                    .build()
                session.setPlaybackState(state)
                session.isActive = true
                mediaSession = session
            } catch (_: Exception) {}
        }
    }

    private fun releaseMediaSession() {
        mainHandler.post {
            try {
                mediaSession?.isActive = false
                mediaSession?.release()
            } catch (_: Exception) {}
            mediaSession = null
        }
    }

    private fun createAudioRecord(bufferSize: Int): AudioRecord? {
        val sources = intArrayOf(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            MediaRecorder.AudioSource.MIC
        )
        for (src in sources) {
            try {
                val rec = AudioRecord(
                    src,
                    SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    bufferSize
                )
                if (rec.state == AudioRecord.STATE_INITIALIZED) {
                    return rec
                }
                rec.release()
            } catch (_: Exception) {}
        }
        return null
    }

    private fun attachAec(sessionId: Int): AcousticEchoCanceler? {
        return try {
            if (AcousticEchoCanceler.isAvailable()) {
                AcousticEchoCanceler.create(sessionId)?.apply { enabled = true }
            } else null
        } catch (_: Exception) {
            null
        }
    }

    private fun attachNs(sessionId: Int): NoiseSuppressor? {
        return try {
            if (NoiseSuppressor.isAvailable()) {
                NoiseSuppressor.create(sessionId)?.apply { enabled = true }
            } else null
        } catch (_: Exception) {
            null
        }
    }

    private fun attachAgc(sessionId: Int): AutomaticGainControl? {
        return try {
            if (AutomaticGainControl.isAvailable()) {
                AutomaticGainControl.create(sessionId)?.apply { enabled = true }
            } else null
        } catch (_: Exception) {
            null
        }
    }

    private fun hasExternalHeadset(): Boolean {
        return try {
            val devices = audioManager.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            devices.any { d ->
                when (d.type) {
                    AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                    AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                    AudioDeviceInfo.TYPE_WIRED_HEADSET,
                    AudioDeviceInfo.TYPE_WIRED_HEADPHONES,
                    AudioDeviceInfo.TYPE_USB_HEADSET -> true
                    else -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        d.type == AudioDeviceInfo.TYPE_BLE_HEADSET
                }
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun applyAudioRoute(speakerOn: Boolean) {
        try {
            val external = hasExternalHeadset()
            if (external) {
                audioManager.mode = AudioManager.MODE_NORMAL
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    audioManager.clearCommunicationDevice()
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.isSpeakerphoneOn = false
                }
                return
            }

            if (speakerOn) {
                audioManager.mode = AudioManager.MODE_NORMAL
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val speaker = audioManager.availableCommunicationDevices
                        .firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER }
                    if (speaker != null) {
                        audioManager.setCommunicationDevice(speaker)
                    } else {
                        audioManager.clearCommunicationDevice()
                    }
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.isSpeakerphoneOn = true
                }
            } else {
                audioManager.mode = AudioManager.MODE_IN_COMMUNICATION
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                    val earpiece = audioManager.availableCommunicationDevices
                        .firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE }
                    if (earpiece != null) {
                        audioManager.setCommunicationDevice(earpiece)
                    }
                } else {
                    @Suppress("DEPRECATION")
                    audioManager.isSpeakerphoneOn = false
                }
            }
        } catch (_: Exception) {}
    }

    private fun clearAudioRoute() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                audioManager.clearCommunicationDevice()
            } else {
                @Suppress("DEPRECATION")
                audioManager.isSpeakerphoneOn = false
            }
            audioManager.mode = previousAudioMode
        } catch (_: Exception) {}
    }

    private fun requestAudioFocus() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                    .build()
                val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                    .setAudioAttributes(attrs)
                    .setAcceptsDelayedFocusGain(false)
                    .build()
                focusRequest = req
                audioManager.requestAudioFocus(req)
            } else {
                @Suppress("DEPRECATION")
                audioManager.requestAudioFocus(
                    null,
                    AudioManager.STREAM_MUSIC,
                    AudioManager.AUDIOFOCUS_GAIN_TRANSIENT
                )
            }
        } catch (_: Exception) {}
    }

    private fun abandonAudioFocus() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                focusRequest?.let { audioManager.abandonAudioFocusRequest(it) }
                focusRequest = null
            } else {
                @Suppress("DEPRECATION")
                audioManager.abandonAudioFocus(null)
            }
        } catch (_: Exception) {}
    }

    private fun setKeepScreenOn(enable: Boolean) {
        mainHandler.post {
            try {
                val window = activityProvider()?.window ?: return@post
                if (enable) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
            } catch (_: Exception) {}
        }
    }

    private fun postEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            try {
                emitEvent(payload)
            } catch (_: Exception) {}
        }
    }

    private fun wrapPcmAsWav16k(pcmData: ByteArray): ByteArray {
        val totalDataLen = pcmData.size + 36
        val byteRate = SAMPLE_RATE * 2
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put('R'.code.toByte()); put('I'.code.toByte()); put('F'.code.toByte()); put('F'.code.toByte())
            putInt(totalDataLen)
            put('W'.code.toByte()); put('A'.code.toByte()); put('V'.code.toByte()); put('E'.code.toByte())
            put('f'.code.toByte()); put('m'.code.toByte()); put('t'.code.toByte()); put(' '.code.toByte())
            putInt(16) // PCM chunk size
            putShort(1.toShort()) // PCM format
            putShort(1.toShort()) // Mono
            putInt(SAMPLE_RATE)
            putInt(byteRate)
            putShort(2.toShort()) // Block align
            putShort(16.toShort()) // Bits per sample
            put('d'.code.toByte()); put('a'.code.toByte()); put('t'.code.toByte()); put('a'.code.toByte())
            putInt(pcmData.size)
        }.array()

        val out = ByteArray(44 + pcmData.size)
        System.arraycopy(header, 0, out, 0, 44)
        System.arraycopy(pcmData, 0, out, 44, pcmData.size)
        return out
    }
}
