package com.neurosense.neurosense_x

import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import android.util.Base64
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Decodes a local ISL video into small ordered JPEG keyframes for the SAME
 * open-vocabulary translation pipeline used by the camera tab. Frames never
 * leave the device except as part of an explicit translation request, and no
 * raw video is uploaded.
 */
class VideoKeyframeChannel : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/video_keyframes"
        private const val MAX_FRAMES = 120
        private val mainHandler = Handler(Looper.getMainLooper())
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "extract") {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")
        if (path.isNullOrEmpty()) {
            result.error("invalid_path", "Video path is empty", null)
            return
        }
        val fps = (call.argument<Number>("fps")?.toDouble() ?: 5.0).coerceIn(1.0, 10.0)
        val maxDimension = (call.argument<Number>("maxDimension")?.toInt() ?: 512).coerceIn(128, 1024)

        Thread {
            try {
                val retriever = MediaMetadataRetriever()
                retriever.setDataSource(path)
                val durationMs =
                    retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                        ?.toLongOrNull() ?: 0L
                val timestamps = mutableListOf<Int>()
                val frames = mutableListOf<String>()
                val stepMs = (1000.0 / fps).toLong().coerceAtLeast(1L)
                var t = 0L
                while (t < durationMs && frames.size < MAX_FRAMES) {
                    val bitmap = retriever.getFrameAtTime(
                        t * 1000L,
                        MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                    )
                    if (bitmap != null) {
                        val scale = maxDimension.toFloat() / maxOf(bitmap.width, bitmap.height)
                        val scaled = if (scale < 1f) {
                            Bitmap.createScaledBitmap(
                                bitmap,
                                maxOf(1, (bitmap.width * scale).toInt()),
                                maxOf(1, (bitmap.height * scale).toInt()),
                                true,
                            )
                        } else bitmap
                        val output = java.io.ByteArrayOutputStream()
                        scaled.compress(Bitmap.CompressFormat.JPEG, 80, output)
                        frames.add(Base64.encodeToString(output.toByteArray(), Base64.NO_WRAP))
                        timestamps.add(t.toInt())
                        if (scaled !== bitmap) scaled.recycle()
                        bitmap.recycle()
                    }
                    t += stepMs
                }
                retriever.release()
                val payload = mapOf(
                    "timestamps_ms" to timestamps,
                    "frames_b64" to frames,
                    "duration_ms" to durationMs,
                )
                mainHandler.post { result.success(payload) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("video_decode_failed", e.message ?: "decode failed", null)
                }
            }
        }.start()
    }
}
