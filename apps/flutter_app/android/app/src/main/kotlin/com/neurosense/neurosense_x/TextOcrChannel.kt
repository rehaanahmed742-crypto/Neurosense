package com.neurosense.neurosense_x

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.Text
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.TextRecognizer
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Runs offline Google ML Kit Latin text recognition (OCR) off the UI thread.
 *
 * Supports both still image files (with EXIF orientation handled by InputImage)
 * and live YUV420 camera frames converted to packed NV21 byte arrays.
 */
class TextOcrChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/ocr"
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var recognizer: TextRecognizer? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> executor.execute {
                try {
                    ensureRecognizer()
                    mainHandler.post { result.success(true) }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error(
                            "INIT_FAILED",
                            e.message ?: "Failed to initialize ML Kit text recognizer",
                            null
                        )
                    }
                }
            }
            "recognizeFile" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing image path", null)
                    return
                }
                executor.execute {
                    try {
                        val payload = recognizeImageFile(path)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error(
                                "OCR_FAILED",
                                e.message ?: "Text recognition failed for file",
                                null
                            )
                        }
                    }
                }
            }
            "recognizeYuvFrame" -> {
                val yPlane = call.argument<ByteArray>("yPlane")
                val uPlane = call.argument<ByteArray>("uPlane")
                val vPlane = call.argument<ByteArray>("vPlane")
                val width = call.argument<Number>("width")?.toInt() ?: 0
                val height = call.argument<Number>("height")?.toInt() ?: 0
                val yRowStride = call.argument<Number>("yRowStride")?.toInt() ?: 0
                val uvRowStride = call.argument<Number>("uvRowStride")?.toInt() ?: 0
                val vRowStride = call.argument<Number>("vRowStride")?.toInt() ?: uvRowStride
                val uvPixelStride = call.argument<Number>("uvPixelStride")?.toInt() ?: 0
                val vPixelStride = call.argument<Number>("vPixelStride")?.toInt() ?: uvPixelStride
                val rotationDegrees = call.argument<Number>("rotationDegrees")?.toInt() ?: 0
                @Suppress("UNUSED_VARIABLE")
                val mirror = call.argument<Boolean>("mirror") ?: false

                if (yPlane == null || uPlane == null || vPlane == null ||
                    width <= 0 || height <= 0 ||
                    yRowStride < width || uvRowStride <= 0 || vRowStride <= 0 ||
                    uvPixelStride <= 0 || vPixelStride <= 0
                ) {
                    result.error(
                        "INVALID_ARGS",
                        "Invalid YUV420 frame arguments for OCR",
                        null
                    )
                    return
                }

                executor.execute {
                    try {
                        val payload = recognizeYuv420Frame(
                            yPlane = yPlane,
                            uPlane = uPlane,
                            vPlane = vPlane,
                            width = width,
                            height = height,
                            yRowStride = yRowStride,
                            uRowStride = uvRowStride,
                            vRowStride = vRowStride,
                            uPixelStride = uvPixelStride,
                            vPixelStride = vPixelStride,
                            rotationDegrees = rotationDegrees
                        )
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error(
                                "OCR_FAILED",
                                e.message ?: "Live frame text recognition failed",
                                null
                            )
                        }
                    }
                }
            }
            "dispose" -> executor.execute {
                closeRecognizer()
                mainHandler.post { result.success(true) }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.execute { closeRecognizer() }
        executor.shutdown()
    }

    private fun ensureRecognizer(): TextRecognizer {
        synchronized(lock) {
            recognizer?.let { return it }
            val created = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS)
            recognizer = created
            return created
        }
    }

    private fun closeRecognizer() {
        synchronized(lock) {
            recognizer?.close()
            recognizer = null
        }
    }

    private fun recognizeImageFile(path: String): Map<String, Any> {
        val t0 = System.nanoTime()
        val file = File(path)
        if (!file.exists()) {
            throw IllegalArgumentException("Image file does not exist: $path")
        }
        val image = InputImage.fromFilePath(context, Uri.fromFile(file))
        val visionText = Tasks.await(ensureRecognizer().process(image))
        return buildResultMap(visionText, t0)
    }

    private fun recognizeYuv420Frame(
        yPlane: ByteArray,
        uPlane: ByteArray,
        vPlane: ByteArray,
        width: Int,
        height: Int,
        yRowStride: Int,
        uRowStride: Int,
        vRowStride: Int,
        uPixelStride: Int,
        vPixelStride: Int,
        rotationDegrees: Int
    ): Map<String, Any> {
        val t0 = System.nanoTime()
        val nv21 = yuv420ToNv21(
            yPlane = yPlane,
            uPlane = uPlane,
            vPlane = vPlane,
            width = width,
            height = height,
            yRowStride = yRowStride,
            uRowStride = uRowStride,
            vRowStride = vRowStride,
            uPixelStride = uPixelStride,
            vPixelStride = vPixelStride
        )
        val normRot = normalizeRotationDegrees(rotationDegrees)
        val image = InputImage.fromByteArray(
            nv21,
            width,
            height,
            normRot,
            InputImage.IMAGE_FORMAT_NV21
        )
        val visionText = Tasks.await(ensureRecognizer().process(image))
        return buildResultMap(visionText, t0)
    }

    private fun yuv420ToNv21(
        yPlane: ByteArray,
        uPlane: ByteArray,
        vPlane: ByteArray,
        width: Int,
        height: Int,
        yRowStride: Int,
        uRowStride: Int,
        vRowStride: Int,
        uPixelStride: Int,
        vPixelStride: Int
    ): ByteArray {
        val ySize = width * height
        val uvWidth = (width + 1) / 2
        val uvHeight = (height + 1) / 2
        val nv21 = ByteArray(ySize + uvWidth * uvHeight * 2)

        if (yRowStride == width && yPlane.size >= ySize) {
            System.arraycopy(yPlane, 0, nv21, 0, ySize)
        } else {
            var outY = 0
            for (row in 0 until height) {
                val srcOffset = row * yRowStride
                if (srcOffset + width > yPlane.size) {
                    throw IllegalArgumentException(
                        "Y plane buffer too small for ${width}x${height} at row $row"
                    )
                }
                System.arraycopy(yPlane, srcOffset, nv21, outY, width)
                outY += width
            }
        }

        var outUv = ySize
        for (row in 0 until uvHeight) {
            val uRowBase = row * uRowStride
            val vRowBase = row * vRowStride
            for (col in 0 until uvWidth) {
                val vIdx = vRowBase + col * vPixelStride
                val uIdx = uRowBase + col * uPixelStride
                if (vIdx >= vPlane.size || uIdx >= uPlane.size) {
                    throw IllegalArgumentException(
                        "UV plane buffer too small for ${width}x${height} at ($col, $row)"
                    )
                }
                nv21[outUv++] = vPlane[vIdx]
                nv21[outUv++] = uPlane[uIdx]
            }
        }
        return nv21
    }

    private fun normalizeRotationDegrees(rotationDegrees: Int): Int {
        val norm = ((rotationDegrees % 360) + 360) % 360
        return when {
            norm == 0 || norm == 90 || norm == 180 || norm == 270 -> norm
            else -> ((norm + 45) / 90 * 90) % 360
        }
    }

    private fun buildResultMap(visionText: Text, t0Ns: Long): Map<String, Any> {
        val fullText = visionText.text.trim()
        val blocks = ArrayList<String>(visionText.textBlocks.size)
        for (block in visionText.textBlocks) {
            val trimmed = block.text.trim()
            if (trimmed.isNotEmpty()) {
                blocks.add(trimmed)
            }
        }
        val elapsedMs = ((System.nanoTime() - t0Ns) / 1_000_000L).toInt()
        return mapOf(
            "text" to fullText,
            "blocks" to blocks,
            "inferenceMs" to elapsedMs
        )
    }
}
