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
 * Runs Depth Anything V2 Small metric depth via TFLite.
 * Supports two variants: "indoor" (Hypersim) and "outdoor" (VKITTI).
 */
class MetricDepthChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/metric_depth"
        private const val INPUT_SIZE = 518
        private const val GRID_SIZE = 32
        private const val BLOCK_SIZE = INPUT_SIZE / GRID_SIZE

        fun assetPath(variant: String): String = when (variant) {
            "outdoor" -> "assets/models/depth_anything_v2_metric_vkitti_small.tflite"
            else -> "assets/models/depth_anything_v2_metric_hypersim_small.tflite"
        }
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private val interpreters = mutableMapOf<String, Interpreter>()

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> {
                val variant = (call.argument<String>("variant") ?: "indoor").lowercase()
                executor.execute {
                    try {
                        ensureInterpreter(variant)
                        mainHandler.post { result.success(true) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("INIT_FAILED", e.message ?: "Failed to load metric depth model", null) }
                    }
                }
            }
            "estimateFile" -> {
                val path = call.argument<String>("path")
                val variant = (call.argument<String>("variant") ?: "indoor").lowercase()
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing image path", null)
                    return
                }
                executor.execute {
                    try {
                        val payload = runInference(path, variant)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post { result.error("INFERENCE_FAILED", e.message ?: "Metric depth estimation failed", null) }
                    }
                }
            }
            "dispose" -> {
                executor.execute {
                    synchronized(lock) {
                        interpreters.values.forEach { it.close() }
                        interpreters.clear()
                    }
                    mainHandler.post { result.success(true) }
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        executor.execute {
            synchronized(lock) {
                interpreters.values.forEach { it.close() }
                interpreters.clear()
            }
        }
        executor.shutdown()
    }

    private fun ensureInterpreter(variant: String): Interpreter {
        synchronized(lock) {
            interpreters[variant]?.let { return it }
            val modelBuffer = loadModelFile(variant)
            val options = Interpreter.Options().apply {
                setNumThreads(4)
                try { setUseNNAPI(true) } catch (_: Exception) { }
            }
            val created = Interpreter(modelBuffer, options)
            interpreters[variant] = created
            return created
        }
    }

    private fun loadModelFile(variant: String): MappedByteBuffer {
        val path = assetPath(variant)
        val lookupKey = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(path)
        context.assets.openFd(lookupKey).use { afd ->
            FileInputStream(afd.fileDescriptor).use { fis ->
                return fis.channel.map(FileChannel.MapMode.READ_ONLY, afd.startOffset, afd.declaredLength)
            }
        }
    }

    private fun decodeUprightBitmap(path: String): Bitmap {
        val raw = BitmapFactory.decodeFile(path) ?: throw IllegalArgumentException("Unable to decode image file: $path")
        val exif = try { ExifInterface(path) } catch (_: Exception) { return raw }
        val orientation = exif.getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            else -> return raw
        }
        val rotated = Bitmap.createBitmap(raw, 0, 0, raw.width, raw.height, matrix, true)
        if (rotated !== raw) raw.recycle()
        return rotated
    }

    private fun runInference(path: String, variant: String): Map<String, Any> {
        val t0 = System.nanoTime()
        val upright = decodeUprightBitmap(path)
        val srcW = upright.width
        val srcH = upright.height
        val side = minOf(srcW, srcH)
        val x0 = (srcW - side) / 2
        val y0 = (srcH - side) / 2
        val cropped = Bitmap.createBitmap(upright, x0, y0, side, side)
        if (cropped !== upright) upright.recycle()
        val scaled = if (side == INPUT_SIZE) cropped else Bitmap.createScaledBitmap(cropped, INPUT_SIZE, INPUT_SIZE, true).also {
            if (it !== cropped) cropped.recycle()
        }

        val pixels = IntArray(INPUT_SIZE * INPUT_SIZE)
        scaled.getPixels(pixels, 0, INPUT_SIZE, 0, 0, INPUT_SIZE, INPUT_SIZE)
        scaled.recycle()

        val inputBuffer = ByteBuffer.allocateDirect(4 * 3 * INPUT_SIZE * INPUT_SIZE).apply { order(ByteOrder.nativeOrder()) }
        val rPlane = FloatArray(INPUT_SIZE * INPUT_SIZE)
        val gPlane = FloatArray(INPUT_SIZE * INPUT_SIZE)
        val bPlane = FloatArray(INPUT_SIZE * INPUT_SIZE)
        var lumaSum = 0.0
        for (i in pixels.indices) {
            val px = pixels[i]
            val r = ((px shr 16) and 0xFF) / 255.0f
            val g = ((px shr 8) and 0xFF) / 255.0f
            val b = (px and 0xFF) / 255.0f
            lumaSum += 0.299 * r + 0.587 * g + 0.114 * b
            rPlane[i] = (r - 0.485f) / 0.229f
            gPlane[i] = (g - 0.456f) / 0.224f
            bPlane[i] = (b - 0.406f) / 0.225f
        }
        for (v in rPlane) inputBuffer.putFloat(v)
        for (v in gPlane) inputBuffer.putFloat(v)
        for (v in bPlane) inputBuffer.putFloat(v)
        inputBuffer.rewind()

        val output = Array(1) { Array(INPUT_SIZE) { FloatArray(INPUT_SIZE) } }
        val activeInterpreter = ensureInterpreter(variant)
        synchronized(lock) {
            activeInterpreter.run(inputBuffer, output)
        }

        val grid = ArrayList<Double>(GRID_SIZE * GRID_SIZE)
        for (gy in 0 until GRID_SIZE) {
            val yStart = gy * BLOCK_SIZE
            for (gx in 0 until GRID_SIZE) {
                val xStart = gx * BLOCK_SIZE
                var sum = 0.0
                var count = 0
                for (dy in 0 until BLOCK_SIZE) {
                    for (dx in 0 until BLOCK_SIZE) {
                        val v = output[0][yStart + dy][xStart + dx].toDouble()
                        if (v.isFinite() && v in 0.01..100.0) {
                            sum += v; count++
                        }
                    }
                }
                grid.add(if (count > 0) sum / count else 0.0)
            }
        }

        val elapsedMs = ((System.nanoTime() - t0) / 1_000_000L).toInt()
        val meanLuma = lumaSum / pixels.size.toDouble()
        return mapOf(
            "width" to GRID_SIZE,
            "height" to GRID_SIZE,
            "depthMeters" to grid,
            "meanLuma" to meanLuma,
            "inferenceMs" to elapsedMs
        )
    }
}
