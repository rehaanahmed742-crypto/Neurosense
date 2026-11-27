package com.neurosense.neurosense_x

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null
    private var depthChannel: MethodChannel? = null
    private var depthHandler: MidasDepthChannel? = null
    private var yamnetChannel: MethodChannel? = null
    private var yamnetHandler: YamnetAudioChannel? = null
    private var receiver: BroadcastReceiver? = null

    companion object {
        var isForeground: Boolean = false
            private set
        private const val CHANNEL = "com.neurosense.neurosense_x/shake"
        private const val TAG = "MainActivity"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel?.setMethodCallHandler { call, result -> handle(call, result) }

        val midas = MidasDepthChannel(applicationContext)
        depthHandler = midas
        depthChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MidasDepthChannel.CHANNEL)
        depthChannel?.setMethodCallHandler(midas)

        val yamnet = YamnetAudioChannel(applicationContext)
        yamnetHandler = yamnet
        yamnetChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, YamnetAudioChannel.CHANNEL)
        yamnetChannel?.setMethodCallHandler(yamnet)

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

    override fun onResume() {
        super.onResume()
        isForeground = true
    }

    override fun onPause() {
        isForeground = false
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
        channel = null
        depthChannel?.setMethodCallHandler(null)
        depthChannel = null
        depthHandler?.shutdown()
        depthHandler = null
        yamnetChannel?.setMethodCallHandler(null)
        yamnetChannel = null
        yamnetHandler?.shutdown()
        yamnetHandler = null
        super.onDestroy()
    }
}
