package com.swarmunity.swarmunity_app

import android.content.Context
import android.media.MediaRecorder
import android.os.Build
import java.io.File

/**
 * 零第三方依赖的原生 AAC/M4A 录音器，用于按住说话转文字或直接发送原声给助理。
 */
class NativeAudioRecorder(private val context: Context) {
    private var recorder: MediaRecorder? = null
    private var outputFile: File? = null
    private var startTimeMs: Long = 0L

    @Synchronized
    fun start(): Boolean {
        cancel()
        val file = File(context.cacheDir, "swarmunity_voice_${System.currentTimeMillis()}.m4a")
        val rec = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(context)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }

        try {
            rec.setAudioSource(MediaRecorder.AudioSource.MIC)
            rec.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            rec.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            rec.setAudioSamplingRate(16000)
            rec.setAudioEncodingBitRate(64000)
            rec.setAudioChannels(1)
            rec.setOutputFile(file.absolutePath)
            rec.prepare()
            rec.start()
            recorder = rec
            outputFile = file
            startTimeMs = System.currentTimeMillis()
            return true
        } catch (e: Exception) {
            try {
                rec.reset()
                rec.release()
            } catch (_: Exception) {
            }
            file.delete()
            recorder = null
            outputFile = null
            throw e
        }
    }

    @Synchronized
    fun stop(): Map<String, Any>? {
        val rec = recorder ?: return null
        val file = outputFile
        val durationMs = (System.currentTimeMillis() - startTimeMs).coerceAtLeast(0L)
        recorder = null
        outputFile = null
        startTimeMs = 0L

        return try {
            rec.stop()
            rec.reset()
            rec.release()
            if (file == null || !file.exists() || file.length() <= 0L) {
                file?.delete()
                null
            } else {
                val bytes = file.readBytes()
                val name = file.name
                file.delete()
                mapOf(
                    "bytes" to bytes,
                    "fileName" to name,
                    "mimeType" to "audio/mp4",
                    "durationMs" to durationMs
                )
            }
        } catch (_: Exception) {
            try {
                rec.reset()
                rec.release()
            } catch (_: Exception) {
            }
            file?.delete()
            null
        }
    }

    @Synchronized
    fun cancel() {
        val rec = recorder
        val file = outputFile
        recorder = null
        outputFile = null
        startTimeMs = 0L
        if (rec != null) {
            try {
                rec.stop()
            } catch (_: Exception) {
            }
            try {
                rec.reset()
                rec.release()
            } catch (_: Exception) {
            }
        }
        file?.delete()
    }
}
