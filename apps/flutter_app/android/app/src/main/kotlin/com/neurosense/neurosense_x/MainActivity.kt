package com.neurosense.neurosense_x

import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.KeyEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var hardwareKeysChannel: MethodChannel? = null
    private var sosChannel: MethodChannel? = null
    private var depthChannel: MethodChannel? = null
    private var depthHandler: MidasDepthChannel? = null
    private var metricDepthChannel: MethodChannel? = null
    private var metricDepthHandler: MetricDepthChannel? = null
    private var yamnetChannel: MethodChannel? = null
    private var yamnetHandler: YamnetAudioChannel? = null
    private var mobileClipChannel: MethodChannel? = null
    private var mobileClipHandler: MobileClipChannel? = null
    private var obstacleAlertChannel: MethodChannel? = null
    private var obstacleAlertHandler: ObstacleAlertChannel? = null
    private var ocrChannel: MethodChannel? = null
    private var ocrHandler: TextOcrChannel? = null
    private var videoKeyframeChannel: MethodChannel? = null
    private var videoKeyframeHandler: VideoKeyframeChannel? = null
    private var receiver: BroadcastReceiver? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var activeVolumeKeyCode: Int? = null
    private var volumeHoldTriggered: Boolean = false
    private val volumeHoldRunnable = Runnable {
        if (activeVolumeKeyCode != null && !volumeHoldTriggered) {
            volumeHoldTriggered = true
            hardwareKeysChannel?.invokeMethod("onVolumeHold", null)
        }
    }

    companion object {
        var isForeground: Boolean = false
            private set
        private const val CHANNEL = "com.neurosense.neurosense_x/shake"
        private const val HARDWARE_KEYS_CHANNEL = "com.neurosense.neurosense_x/hardware_keys"
        private const val CAREGIVER_SOS_CHANNEL = "com.neurosense.neurosense_x/caregiver_sos"
        private const val VOLUME_HOLD_MS = 550L
        private const val TAG = "MainActivity"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result -> handle(call, result) }

        hardwareKeysChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            HARDWARE_KEYS_CHANNEL
        )
        sosChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CAREGIVER_SOS_CHANNEL
        )
        sosChannel?.setMethodCallHandler { call, result -> handleSos(call, result) }

        val midas = MidasDepthChannel(applicationContext)
        depthHandler = midas
        depthChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MidasDepthChannel.CHANNEL)
        depthChannel?.setMethodCallHandler(midas)

        val metricDepth = MetricDepthChannel(applicationContext)
        metricDepthHandler = metricDepth
        metricDepthChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MetricDepthChannel.CHANNEL)
        metricDepthChannel?.setMethodCallHandler(metricDepth)

        val yamnet = YamnetAudioChannel(applicationContext)
        yamnetHandler = yamnet
        yamnetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, YamnetAudioChannel.CHANNEL)
        yamnetChannel?.setMethodCallHandler(yamnet)

        val mobileClip = MobileClipChannel(applicationContext)
        mobileClipHandler = mobileClip
        mobileClipChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MobileClipChannel.CHANNEL)
        mobileClipChannel?.setMethodCallHandler(mobileClip)

        val obstacleAlert = ObstacleAlertChannel(applicationContext)
        obstacleAlertHandler = obstacleAlert
        obstacleAlertChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ObstacleAlertChannel.CHANNEL)
        obstacleAlertChannel?.setMethodCallHandler(obstacleAlert)

        val ocr = TextOcrChannel(applicationContext)
        ocrHandler = ocr
        ocrChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, TextOcrChannel.CHANNEL)
        ocrChannel?.setMethodCallHandler(ocr)

        val videoKeyframes = VideoKeyframeChannel()
        videoKeyframeHandler = videoKeyframes
        videoKeyframeChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            VideoKeyframeChannel.CHANNEL,
        )
        videoKeyframeChannel?.setMethodCallHandler(videoKeyframes)

        receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context?, intent: Intent?) {
                channel?.invokeMethod("shakeDetected", null)
            }
        }
        val filter = IntentFilter(ShakeForegroundService.ACTION_SHAKE)
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(receiver, filter)
            }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to register shake receiver", e)
        }
        dispatchLaunchShakeIfPresent(intent, delayMs = 450L)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        dispatchLaunchShakeIfPresent(intent, delayMs = 0L)
    }

    private fun dispatchLaunchShakeIfPresent(targetIntent: Intent?, delayMs: Long) {
        if (targetIntent?.getBooleanExtra(ShakeForegroundService.EXTRA_SHAKE_TRIGGERED, false) != true) {
            return
        }
        targetIntent.removeExtra(ShakeForegroundService.EXTRA_SHAKE_TRIGGERED)
        if (delayMs > 0L) {
            mainHandler.postDelayed({ channel?.invokeMethod("shakeDetected", null) }, delayMs)
        } else {
            channel?.invokeMethod("shakeDetected", null)
        }
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startService" -> {
                try {
                    val intent = Intent(this, ShakeForegroundService::class.java)
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startForegroundService(intent)
                    } else {
                        startService(intent)
                    }
                    result.success(true)
                } catch (e: SecurityException) {
                    Log.e(TAG, "Permission denied starting shake service", e)
                    result.error("SECURITY_EXCEPTION", e.message, null)
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to start shake service", e)
                    result.error("START_FAILED", e.message, null)
                }
            }
            "stopService" -> {
                try {
                    stopService(Intent(this, ShakeForegroundService::class.java))
                    result.success(true)
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to stop shake service", e)
                    result.error("STOP_FAILED", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val code = event.keyCode
        if (code == KeyEvent.KEYCODE_VOLUME_UP || code == KeyEvent.KEYCODE_VOLUME_DOWN) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                if (activeVolumeKeyCode != code) {
                    mainHandler.removeCallbacks(volumeHoldRunnable)
                    activeVolumeKeyCode = code
                    volumeHoldTriggered = false
                }
                if (event.repeatCount == 0 && !volumeHoldTriggered) {
                    mainHandler.postDelayed(volumeHoldRunnable, VOLUME_HOLD_MS)
                }
                if (!volumeHoldTriggered &&
                    (event.repeatCount >= 1 ||
                        event.isLongPress ||
                        (event.eventTime - event.downTime) >= VOLUME_HOLD_MS)
                ) {
                    volumeHoldTriggered = true
                    mainHandler.removeCallbacks(volumeHoldRunnable)
                    hardwareKeysChannel?.invokeMethod("onVolumeHold", null)
                    return true
                }
                if (volumeHoldTriggered) {
                    return true
                }
            } else if (event.action == KeyEvent.ACTION_UP) {
                mainHandler.removeCallbacks(volumeHoldRunnable)
                val wasTriggered = volumeHoldTriggered
                activeVolumeKeyCode = null
                volumeHoldTriggered = false
                if (wasTriggered) {
                    super.dispatchKeyEvent(event)
                    return true
                }
            }
        }
        return super.dispatchKeyEvent(event)
    }

    private fun handleSos(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "openDialer" -> {
                val phone = call.argument<String>("phone")?.trim().orEmpty()
                if (phone.isEmpty()) {
                    result.success(false)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_DIAL, Uri.parse("tel:$phone"))
                    if (intent.resolveActivity(packageManager) != null) {
                        startActivity(intent)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                } catch (e: ActivityNotFoundException) {
                    Log.w(TAG, "No dialer app available", e)
                    result.success(false)
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to open dialer", e)
                    result.error("DIAL_FAILED", e.message, null)
                }
            }
            "openSms" -> {
                val phone = call.argument<String>("phone")?.trim().orEmpty()
                val message = call.argument<String>("message").orEmpty()
                if (phone.isEmpty()) {
                    result.success(false)
                    return
                }
                try {
                    val intent = Intent(Intent.ACTION_SENDTO, Uri.parse("smsto:$phone"))
                        .putExtra("sms_body", message)
                    if (intent.resolveActivity(packageManager) != null) {
                        startActivity(intent)
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                } catch (e: ActivityNotFoundException) {
                    Log.w(TAG, "No SMS app available", e)
                    result.success(false)
                } catch (e: Exception) {
                    Log.e(TAG, "Failed to open SMS composer", e)
                    result.error("SMS_FAILED", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    override fun onResume() {
        super.onResume()
        isForeground = true
    }

    override fun onPause() {
        isForeground = false
        mainHandler.removeCallbacks(volumeHoldRunnable)
        activeVolumeKeyCode = null
        volumeHoldTriggered = false
        super.onPause()
    }

    override fun onDestroy() {
        receiver?.let {
            try {
                unregisterReceiver(it)
            } catch (e: IllegalArgumentException) {
                Log.w(TAG, "Shake receiver already unregistered", e)
            }
        }
        receiver = null
        channel?.setMethodCallHandler(null)
        channel = null
        hardwareKeysChannel = null
        sosChannel?.setMethodCallHandler(null)
        sosChannel = null
        activeVolumeKeyCode = null
        volumeHoldTriggered = false
        depthChannel?.setMethodCallHandler(null)
        depthChannel = null
        depthHandler?.shutdown()
        depthHandler = null
        metricDepthChannel?.setMethodCallHandler(null)
        metricDepthChannel = null
        metricDepthHandler?.shutdown()
        metricDepthHandler = null
        yamnetChannel?.setMethodCallHandler(null)
        yamnetChannel = null
        yamnetHandler?.shutdown()
        yamnetHandler = null
        mobileClipChannel?.setMethodCallHandler(null)
        mobileClipChannel = null
        mobileClipHandler?.shutdown()
        mobileClipHandler = null
        obstacleAlertChannel?.setMethodCallHandler(null)
        obstacleAlertChannel = null
        obstacleAlertHandler?.shutdown()
        obstacleAlertHandler = null
        ocrChannel?.setMethodCallHandler(null)
        ocrChannel = null
        ocrHandler?.shutdown()
        ocrHandler = null
        mainHandler.removeCallbacksAndMessages(null)
        super.onDestroy()
    }
}
