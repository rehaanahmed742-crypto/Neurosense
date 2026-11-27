package com.neurosense.neurosense_x

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.tensorflow.lite.Interpreter
import java.io.ByteArrayInputStream
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.MappedByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.zip.ZipInputStream
import kotlin.math.max
import kotlin.math.roundToInt

/**
 * Runs Google AudioSet YAMNet (`yamnet.tflite`, 521 classes) inference off the UI thread.
 *
 * Extracts `yamnet_label_list.txt` directly from the bundled `.tflite` ZIP metadata so
 * class indices always match the model weights without maintaining a separate label asset.
 */
class YamnetAudioChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/yamnet"
        private const val MODEL_ASSET_PATH = "assets/models/yamnet.tflite"
        private const val LABEL_ENTRY_NAME = "yamnet_label_list.txt"
        private const val TARGET_SAMPLE_RATE = 16000
        private const val WINDOW_SAMPLES = 15600
        private const val HOP_SAMPLES = 7800
        private const val NUM_CLASSES = 521
        private const val TOP_K = 12
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var interpreter: Interpreter? = null
    private var labels: List<String>? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "initialize" -> executor.execute {
                try {
                    val (_, activeLabels) = ensureModelAndLabels()
                    mainHandler.post {
                        result.success(
                            mapOf("supportedClassCount" to activeLabels.size)
                        )
                    }
                } catch (e: Exception) {
                    mainHandler.post {
                        result.error(
                            "INIT_FAILED",
                            e.message ?: "Failed to load YAMNet model",
                            null
                        )
                    }
                }
            }
            "classifySamples" -> {
                val samples = extractSamples(call.argument<Any>("samples"))
                val sampleRate = call.argument<Number>("sampleRate")?.toInt() ?: 0
                if (samples == null || samples.isEmpty() || sampleRate <= 0) {
                    result.error(
                        "INVALID_ARGS",
                        "Expected non-empty audio samples and positive sampleRate",
                        null
                    )
                    return
                }
                executor.execute {
                    try {
                        val payload = runInference(samples, sampleRate)
                        mainHandler.post { result.success(payload) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error(
                                "INFERENCE_FAILED",
                                e.message ?: "YAMNet classification failed",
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

    private fun ensureModelAndLabels(): Pair<Interpreter, List<String>> {
        synchronized(lock) {
            val existingInterpreter = interpreter
            val existingLabels = labels
            if (existingInterpreter != null && existingLabels != null) {
                return existingInterpreter to existingLabels
            }

            val loadedLabels = existingLabels ?: loadLabels().also { labels = it }
            val activeInterpreter = existingInterpreter ?: run {
                val modelBuffer = loadModelFile()
                val options = Interpreter.Options().apply {
                    setNumThreads(2)
                }
                Interpreter(modelBuffer, options).also { interpreter = it }
            }
            return activeInterpreter to loadedLabels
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

    private fun loadLabels(): List<String> {
        val lookupKey = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(MODEL_ASSET_PATH)
        val bytes = context.assets.open(lookupKey).use { it.readBytes() }

        // TFLite models store metadata as a ZIP archive appended after the FlatBuffer payload.
        // Scan for the local file header signature (PK\x03\x04) and verify via ZipInputStream.
        for (i in 0..(bytes.size - 4)) {
            if (bytes[i] == 0x50.toByte() &&
                bytes[i + 1] == 0x4B.toByte() &&
                bytes[i + 2] == 0x03.toByte() &&
                bytes[i + 3] == 0x04.toByte()
            ) {
                val parsed = tryReadLabelEntry(bytes, i)
                if (parsed != null) {
                    return parsed
                }
            }
        }
        throw IllegalStateException("Failed to extract $LABEL_ENTRY_NAME from $MODEL_ASSET_PATH")
    }

    private fun tryReadLabelEntry(bytes: ByteArray, offset: Int): List<String>? {
        return try {
            ZipInputStream(ByteArrayInputStream(bytes, offset, bytes.size - offset)).use { zis ->
                var entry = zis.nextEntry
                while (entry != null) {
                    if (entry.name == LABEL_ENTRY_NAME) {
                        val parsed = zis.bufferedReader(Charsets.UTF_8)
                            .readLines()
                            .map { it.trim() }
                            .filter { it.isNotEmpty() }
                        return if (parsed.size == NUM_CLASSES) parsed else null
                    }
                    entry = zis.nextEntry
                }
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun extractSamples(raw: Any?): FloatArray? {
        return when (raw) {
            is DoubleArray -> FloatArray(raw.size) { i -> raw[i].toFloat() }
            is FloatArray -> raw
            is List<*> -> {
                val out = FloatArray(raw.size)
                for (i in raw.indices) {
                    val value = (raw[i] as? Number)?.toFloat() ?: return null
                    out[i] = value
                }
                out
            }
            else -> null
        }
    }

    private fun resampleTo16kHz(samples: FloatArray, sampleRate: Int): FloatArray {
        if (sampleRate == TARGET_SAMPLE_RATE) {
            return FloatArray(samples.size) { i ->
                val v = samples[i]
                if (v.isFinite()) v.coerceIn(-1.0f, 1.0f) else 0.0f
            }
        }
        val outLen = max(1, ((samples.size.toDouble() * TARGET_SAMPLE_RATE) / sampleRate).roundToInt())
        val out = FloatArray(outLen)
        val lastIndex = samples.size - 1
        for (i in 0 until outLen) {
            val srcPos = i.toDouble() * sampleRate / TARGET_SAMPLE_RATE
            val idx0 = srcPos.toInt().coerceIn(0, lastIndex)
            val idx1 = (idx0 + 1).coerceAtMost(lastIndex)
            val frac = (srcPos - idx0).toFloat()
            val s0 = if (samples[idx0].isFinite()) samples[idx0] else 0.0f
            val s1 = if (samples[idx1].isFinite()) samples[idx1] else 0.0f
            out[i] = (s0 * (1.0f - frac) + s1 * frac).coerceIn(-1.0f, 1.0f)
        }
        return out
    }

    private fun computeWindowStarts(sampleCount: Int): List<Int> {
        if (sampleCount <= WINDOW_SAMPLES) {
            return listOf(0)
        }
        val starts = ArrayList<Int>()
        var start = 0
        while (start + WINDOW_SAMPLES <= sampleCount) {
            starts.add(start)
            start += HOP_SAMPLES
        }
        val lastCoveredEnd = starts.last() + WINDOW_SAMPLES
        if (sampleCount - lastCoveredEnd > WINDOW_SAMPLES / 4) {
            starts.add(sampleCount - WINDOW_SAMPLES)
        }
        return starts
    }

    private fun runInference(rawSamples: FloatArray, sampleRate: Int): Map<String, Any> {
        val t0 = System.nanoTime()
        val (activeInterpreter, activeLabels) = ensureModelAndLabels()
        val resampled = resampleTo16kHz(rawSamples, sampleRate)
        val windowStarts = computeWindowStarts(resampled.size)

        val inputBuffer = ByteBuffer.allocateDirect(4 * WINDOW_SAMPLES).apply {
            order(ByteOrder.nativeOrder())
        }
        val output = Array(1) { FloatArray(NUM_CLASSES) }
        val scoreSums = DoubleArray(NUM_CLASSES)

        for (windowStart in windowStarts) {
            inputBuffer.clear()
            for (i in 0 until WINDOW_SAMPLES) {
                val idx = windowStart + i
                val sample = if (idx < resampled.size) resampled[idx] else 0.0f
                inputBuffer.putFloat(sample)
            }
            inputBuffer.rewind()

            synchronized(lock) {
                activeInterpreter.run(inputBuffer, output)
            }
            val windowScores = output[0]
            for (c in 0 until NUM_CLASSES) {
                val v = windowScores[c].toDouble()
                if (v.isFinite()) {
                    scoreSums[c] += v
                }
            }
        }

        val windowCount = windowStarts.size
        val averaged = ArrayList<Pair<String, Double>>(NUM_CLASSES)
        for (c in 0 until NUM_CLASSES) {
            averaged.add(activeLabels[c] to (scoreSums[c] / windowCount.toDouble()))
        }
        averaged.sortByDescending { it.second }

        val topList = averaged.take(TOP_K).map { (label, score) ->
            mapOf(
                "label" to label,
                "confidence" to score
            )
        }
        val elapsedMs = ((System.nanoTime() - t0) / 1_000_000L).toInt()
        return mapOf(
            "predictions" to topList,
            "supportedClassCount" to activeLabels.size,
            "windowsEvaluated" to windowCount,
            "inferenceMs" to elapsedMs
        )
    }
}
