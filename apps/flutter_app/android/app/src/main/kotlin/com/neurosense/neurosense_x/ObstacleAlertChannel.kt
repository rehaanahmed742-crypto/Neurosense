package com.neurosense.neurosense_x

import android.content.Context
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Provides hardware vibration pulses and accessible audio warning tones
 * for SafePath 2.0 obstacle alerts without blocking the UI thread.
 */
class ObstacleAlertChannel(private val context: Context) : MethodChannel.MethodCallHandler {
    companion object {
        const val CHANNEL = "com.neurosense.neurosense_x/obstacle_alert"
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val lock = Any()

    @Volatile
    private var isShutdown = false
    private var toneGenerator: ToneGenerator? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "vibrate" -> {
                val intensity = call.argument<String>("intensity") ?: "medium"
                result.success(triggerVibrate(intensity))
            }
            "playTone" -> {
                val urgency = call.argument<String>("urgency") ?: "medium"
                if (isShutdown) {
                    result.success(false)
                    return
                }
                try {
                    executor.execute {
                        val played = playToneInternal(urgency)
                        mainHandler.post { result.success(played) }
                    }
                } catch (_: Exception) {
                    result.success(false)
                }
            }
            "dispose" -> {
                if (isShutdown) {
                    result.success(true)
                    return
                }
                try {
                    executor.execute {
                        releaseToneGenerator()
                        mainHandler.post { result.success(true) }
                    }
                } catch (_: Exception) {
                    releaseToneGenerator()
                    result.success(true)
                }
            }
            else -> result.notImplemented()
        }
    }

    fun shutdown() {
        if (isShutdown) return
        isShutdown = true
        try {
            executor.execute { releaseToneGenerator() }
        } catch (_: Exception) {
            releaseToneGenerator()
        }
        executor.shutdown()
    }

    private fun triggerVibrate(intensity: String): Boolean {
        return try {
            val vibrator = resolveVibrator() ?: return false
            if (!vibrator.hasVibrator()) return false
            val effect = if (intensity == "high") {
                VibrationEffect.createWaveform(longArrayOf(0L, 180L, 70L, 220L), -1)
            } else {
                VibrationEffect.createOneShot(120L, VibrationEffect.DEFAULT_AMPLITUDE)
            }
            vibrator.vibrate(effect)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun resolveVibrator(): Vibrator? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            val manager = context.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? VibratorManager
            manager?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            context.getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
        }
    }

    private fun playToneInternal(urgency: String): Boolean {
        if (isShutdown) return false
        return try {
            val tg = synchronized(lock) {
                if (isShutdown) return false
                toneGenerator ?: ToneGenerator(AudioManager.STREAM_ACCESSIBILITY, 90).also {
                    toneGenerator = it
                }
            }
            if (urgency == "high") {
                tg.startTone(ToneGenerator.TONE_PROP_BEEP2, 150)
                Thread.sleep(190L)
                if (!isShutdown) {
                    tg.startTone(ToneGenerator.TONE_SUP_PIP, 180)
                }
            } else {
                tg.startTone(ToneGenerator.TONE_PROP_BEEP, 140)
            }
            true
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun releaseToneGenerator() {
        synchronized(lock) {
            try {
                toneGenerator?.release()
            } catch (_: Exception) {
                // Best-effort audio teardown.
            } finally {
                toneGenerator = null
            }
        }
    }
}
