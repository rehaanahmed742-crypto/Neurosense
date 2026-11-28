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
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Runs Apple MobileCLIP-S2 image encoder (`mobileclip_s2_image.tflite`) off the UI thread.
 *
 * Input tensor `serving_default_args_0:0` expects `[1, 3, 256, 256]` float32 in NCHW
 * (channels-first) layout scaled strictly to `[0.0, 1.0]` (`pixel / 255.0`).
 * Output tensor `StatefulPartitionedCall:0` is `[1, 512]` float32, L2-normalized here.
 */
class MobileClipChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/mobileclip"
        private const val MODEL_ASSET_PATH = "assets/models/mobileclip_s2_image.tflite"
        private const val INPUT_SIZE = 256
        private const val PLANE_SIZE = INPUT_SIZE * INPUT_SIZE
        private const val EMBEDDING_DIM = 512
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
                    mainHandler.post {
                        result.success(
                            mapOf(
                                "embeddingDim" to EMBEDDING_DIM,
                                "inputSize" to INPUT_SIZE
                            )
                        )
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error(
                            "INIT_FAILED",
                            e.message ?: "Failed to load MobileCLIP-S2 model",
                            null
                        )
                    }
                }
            }
            "embedFile" -> {
                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("INVALID_ARGS", "Missing image path", null)
                    return
                }
                executor.execute {
                    try {
                        val payload = embedImageFile(path)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error(
                                "INFERENCE_FAILED",
                                e.message ?: "MobileCLIP file embedding failed",
                                null
                            )
                        }
                    }
                }
            }
            "embedYuvFrame" -> {
                val yPlane = call.argument<ByteArray>("yPlane")
                val uPlane = call.argument<ByteArray>("uPlane")
                val vPlane = call.argument<ByteArray>("vPlane")
                val width = call.argument<Number>("width")?.toInt() ?: 0
                val height = call.argument<Number>("height")?.toInt() ?: 0
                val yRowStride = call.argument<Number>("yRowStride")?.toInt() ?: 0
                val uvRowStride = call.argument<Number>("uvRowStride")?.toInt() ?: 0
                val uvPixelStride = call.argument<Number>("uvPixelStride")?.toInt() ?: 0
                val rotationDegrees = call.argument<Number>("rotationDegrees")?.toInt() ?: 0
                val mirror = call.argument<Boolean>("mirror") ?: false

                if (yPlane == null || uPlane == null || vPlane == null ||
                    width <= 0 || height <= 0 ||
                    yRowStride < width || uvRowStride <= 0 || uvPixelStride <= 0
                ) {
                    result.error(
                        "INVALID_ARGS",
                        "Invalid YUV420 frame arguments for MobileCLIP embedding",
                        null
                    )
                    return
                }

                executor.execute {
                    try {
                        val payload = embedYuv420Frame(
                            yPlane = yPlane,
                            uPlane = uPlane,
                            vPlane = vPlane,
                            width = width,
                            height = height,
                            yRowStride = yRowStride,
                            uvRowStride = uvRowStride,
                            uvPixelStride = uvPixelStride,
                            rotationDegrees = rotationDegrees,
                            mirror = mirror
                        )
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error(
                                "INFERENCE_FAILED",
                                e.message ?: "MobileCLIP YUV embedding failed",
                                null
                            )
                        }
                    }
                }
            }
            "dispose" -> executor.execute {
                closeInterpreter()
                mainHandler.post { result.success(true) }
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

    private fun embedImageFile(path: String): Map<String, Any> {
        val t0 = System.nanoTime()
        val upright = decodeUprightBitmap(path)
        val square = if (upright.width == upright.height) {
            upright
        } else {
            val side = min(upright.width, upright.height)
            val x0 = (upright.width - side) / 2
            val y0 = (upright.height - side) / 2
            Bitmap.createBitmap(upright, x0, y0, side, side).also {
                if (it !== upright) upright.recycle()
            }
        }
        val scaled = if (square.width == INPUT_SIZE && square.height == INPUT_SIZE) {
            square
        } else {
            Bitmap.createScaledBitmap(square, INPUT_SIZE, INPUT_SIZE, true).also {
                if (it !== square) square.recycle()
            }
        }

        val pixels = IntArray(PLANE_SIZE)
        scaled.getPixels(pixels, 0, INPUT_SIZE, 0, 0, INPUT_SIZE, INPUT_SIZE)
        scaled.recycle()

        val nchw = FloatArray(3 * PLANE_SIZE)
        for (i in 0 until PLANE_SIZE) {
            val px = pixels[i]
            nchw[i] = ((px shr 16) and 0xFF) / 255.0f
            nchw[PLANE_SIZE + i] = ((px shr 8) and 0xFF) / 255.0f
            nchw[2 * PLANE_SIZE + i] = (px and 0xFF) / 255.0f
        }
        return inferFromNchw(nchw, t0)
    }

    private fun embedYuv420Frame(
        yPlane: ByteArray,
        uPlane: ByteArray,
        vPlane: ByteArray,
        width: Int,
        height: Int,
        yRowStride: Int,
        uvRowStride: Int,
        uvPixelStride: Int,
        rotationDegrees: Int,
        mirror: Boolean
    ): Map<String, Any> {
        val t0 = System.nanoTime()
        val normRot = ((rotationDegrees % 360) + 360) % 360
        val rotW = if (normRot == 90 || normRot == 270) height else width
        val rotH = if (normRot == 90 || normRot == 270) width else height
        val cropSide = min(rotW, rotH)
        val cropX0 = (rotW - cropSide) / 2
        val cropY0 = (rotH - cropSide) / 2
        val halfCrop = cropSide / 2
        val uvMaxX = ((width + 1) / 2) - 1
        val uvMaxY = ((height + 1) / 2) - 1

        val nchw = FloatArray(3 * PLANE_SIZE)
        var outIdx = 0
        for (ty in 0 until INPUT_SIZE) {
            val uy = (cropY0 + (ty * cropSide + halfCrop) / INPUT_SIZE).coerceIn(0, rotH - 1)
            for (tx in 0 until INPUT_SIZE) {
                val effX = if (mirror) (INPUT_SIZE - 1 - tx) else tx
                val ux = (cropX0 + (effX * cropSide + halfCrop) / INPUT_SIZE).coerceIn(0, rotW - 1)

                val sx: Int
                val sy: Int
                when (normRot) {
                    90 -> {
                        sx = uy
                        sy = (height - 1) - ux
                    }
                    180 -> {
                        sx = (width - 1) - ux
                        sy = (height - 1) - uy
                    }
                    270 -> {
                        sx = (width - 1) - uy
                        sy = ux
                    }
                    else -> {
                        sx = ux
                        sy = uy
                    }
                }

                val yIdx = sy * yRowStride + sx
                val uvIdx = (sy / 2).coerceIn(0, uvMaxY) * uvRowStride +
                    (sx / 2).coerceIn(0, uvMaxX) * uvPixelStride

                if (yIdx >= yPlane.size || uvIdx >= uPlane.size || uvIdx >= vPlane.size) {
                    throw IllegalArgumentException(
                        "YUV buffer too small for ${width}x${height} at ($sx, $sy)"
                    )
                }

                val y = yPlane[yIdx].toInt() and 0xFF
                val u = (uPlane[uvIdx].toInt() and 0xFF) - 128
                val v = (vPlane[uvIdx].toInt() and 0xFF) - 128

                val r = (y + 1.402f * v).coerceIn(0f, 255f) / 255.0f
                val g = (y - 0.344136f * u - 0.714136f * v).coerceIn(0f, 255f) / 255.0f
                val b = (y + 1.772f * u).coerceIn(0f, 255f) / 255.0f

                nchw[outIdx] = r
                nchw[PLANE_SIZE + outIdx] = g
                nchw[2 * PLANE_SIZE + outIdx] = b
                outIdx++
            }
        }
        return inferFromNchw(nchw, t0)
    }

    private fun inferFromNchw(nchw: FloatArray, t0Ns: Long): Map<String, Any> {
        val inputBuffer = ByteBuffer.allocateDirect(4 * 3 * PLANE_SIZE).apply {
            order(ByteOrder.nativeOrder())
            asFloatBuffer().put(nchw)
            rewind()
        }
        val output = Array(1) { FloatArray(EMBEDDING_DIM) }
        val activeInterpreter = ensureInterpreter()
        synchronized(lock) {
            activeInterpreter.run(inputBuffer, output)
        }

        val raw = output[0]
        var normSq = 0.0
        for (i in 0 until EMBEDDING_DIM) {
            val v = raw[i].toDouble()
            if (v.isFinite()) {
                normSq += v * v
            }
        }
        val invNorm = if (normSq > 0.0) 1.0 / sqrt(normSq) else 0.0
        val embedding = ArrayList<Double>(EMBEDDING_DIM)
        for (i in 0 until EMBEDDING_DIM) {
            val v = raw[i].toDouble()
            embedding.add(if (v.isFinite() && invNorm > 0.0) v * invNorm else 0.0)
        }

        val elapsedMs = ((System.nanoTime() - t0Ns) / 1_000_000L).toInt()
        return mapOf(
            "embedding" to embedding,
            "inferenceMs" to elapsedMs
        )
    }
}
