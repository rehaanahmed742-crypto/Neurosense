package com.neurosense.neurosense_x

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.tensorflow.lite.Interpreter
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Runs MiDaS v2.1 Small TFLite relative disparity inference off the UI thread.
 *
 * Output values are relative inverse depth disparity (never metric meters).
 */
class MidasDepthChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/depth"
        private const val MODEL_ASSET_PATH = "assets/models/midas_v2_1_small.tflite"
        private const val INPUT_SIZE = 256
        private const val GRID_SIZE = 32
        private const val BLOCK_SIZE = INPUT_SIZE / GRID_SIZE
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var interpreter: Interpreter? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> executor.execute {
                try {
                    ensureInterpreter()
                    mainHandler.post { result.success(true) }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error("INIT_FAILED", e.message ?: "Failed to load MiDaS model", null)
                    }
                }
            }
            "estimateFile" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing image path", null)
                    return
                }
                executor.execute {
                    try {
                        val payload = runInference(path)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("INFERENCE_FAILED", e.message ?: "Depth estimation failed", null)
                        }
                    }
                }
            }
            "dispose" -> {
                executor.execute {
                    closeInterpreter()
                    mainHandler.post { result.success(true) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.execute { closeInterpreter() }
        executor.shutdown()
    }

    private fun ensureInterpreter(): Interpreter {
        synchronized(lock) {
            interpreter?.let { return it }
            val modelBuffer = loadModelFile()
            val options = Interpreter.Options().apply {
                setNumThreads(2)
            }
            val created = Interpreter(modelBuffer, options)
            interpreter = created
            return created
        }
    }

    private fun closeInterpreter() {
        synchronized(lock) {
            interpreter?.close()
            interpreter = null
        }
    }

    private fun loadModelFile(): MappedByteBuffer {
        val lookupKey = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(MODEL_ASSET_PATH)
        context.assets.openFd(lookupKey).use { afd ->
            FileInputStream(afd.fileDescriptor).use { fis ->
                return fis.channel.map(FileChannel.MapMode.READ_ONLY, afd.startOffset, afd.declaredLength)
            }
        }
    }

    private fun decodeUprightBitmap(path: String): Bitmap {
        val raw = BitmapFactory.decodeFile(path)
            ?: throw IllegalArgumentException("Unable to decode image file: $path")
        val exif = try {
            ExifInterface(path)
        } catch (_: Exception) {
            return raw
        }
        val orientation = exif.getAttributeInt(
            ExifInterface.TAG_ORIENTATION,
            ExifInterface.ORIENTATION_NORMAL
        )
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.preScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.preScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.preScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.preScale(-1f, 1f)
            }
            else -> return raw
        }
        val rotated = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        if (rotated !== raw) raw.recycle()
        return rotated
    }

    private fun runInference(path: String): Map<String, Any> {
        val t0 = System.nanoTime()
        val upright = decodeUprightBitmap(path)
        val scaled = if (upright.width == INPUT_SIZE && upright.height == INPUT_SIZE) {
            upright
        } else {
            Bitmap.createScaledBitmap(upright, INPUT_SIZE, INPUT_SIZE, true).also {
                if (it !== upright) upright.recycle()
            }
        }

        val pixels = IntArray(INPUT_SIZE * INPUT_SIZE)
        scaled.getPixels(pixels, 0, INPUT_SIZE, 0, 0, INPUT_SIZE, INPUT_SIZE)
        scaled.recycle()

        val inputBuffer = ByteBuffer.allocateDirect(4 * INPUT_SIZE * INPUT_SIZE * 3).apply {
            order(ByteOrder.nativeOrder())
        }
        var lumaSum = 0.0
        for (px in pixels) {
            val r = ((px shr 16) and 0xFF) / 255.0f
            val g = ((px shr 8) and 0xFF) / 255.0f
            val b = (px and 0xFF) / 255.0f
            lumaSum += 0.299 * r + 0.587 * g + 0.114 * b
            inputBuffer.putFloat((r - 0.485f) / 0.229f)
            inputBuffer.putFloat((g - 0.456f) / 0.224f)
            inputBuffer.putFloat((b - 0.406f) / 0.225f)
        }
        inputBuffer.rewind()

        val output = Array(1) { Array(INPUT_SIZE) { Array(INPUT_SIZE) { FloatArray(1) } } }
        val activeInterpreter = ensureInterpreter()
        synchronized(lock) {
            activeInterpreter.run(inputBuffer, output)
        }

        val grid = ArrayList<Double>(GRID_SIZE * GRID_SIZE)
        val blockArea = (BLOCK_SIZE * BLOCK_SIZE).toDouble()
        for (gy in 0 until GRID_SIZE) {
            val yStart = gy * BLOCK_SIZE
            for (gx in 0 until GRID_SIZE) {
                val xStart = gx * BLOCK_SIZE
                var sum = 0.0
                for (dy in 0 until BLOCK_SIZE) {
                    val row = output[0][yStart + dy]
                    for (dx in 0 until BLOCK_SIZE) {
                        val v = row[xStart + dx][0].toDouble()
                        sum += if (v.isFinite()) v else 0.0
                    }
                }
                grid.add(sum / blockArea)
            }
        }

        val elapsedMs = ((System.nanoTime() - t0) / 1_000_000L).toInt()
        val meanLuma = lumaSum / pixels.size.toDouble()
        return mapOf(
            "width" to GRID_SIZE,
            "height" to GRID_SIZE,
            "disparity" to grid,
            "meanLuma" to meanLuma,
            "inferenceMs" to elapsedMs
        )
    }
}
