package com.neurosense.neurosense_x

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.hardware.Sensor
import android.hardware.SensorEvent
import android.hardware.SensorEventListener
import android.hardware.SensorManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * Foreground service that watches the accelerometer and opens NeuroSense X
 * when the phone is deliberately shaken. It is opt-in from Settings.
 */
class ShakeForegroundService : Service(), SensorEventListener {
    private var sensorManager: SensorManager? = null
    private var accelerometer: Sensor? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private var lastShake = 0L
    private var lastX = 0f
    private var lastY = 0f
    private var lastZ = 0f
    private var hasSample = false

    override fun onCreate() {
        super.onCreate()
        try {
            startForeground(NOTIFICATION_ID, buildNotification())
        } catch (e: SecurityException) {
            Log.e(TAG, "Permission denied entering foreground for shake service", e)
            stopSelf()
            return
        } catch (e: Exception) {
            Log.e(TAG, "Failed to enter foreground for shake service", e)
            stopSelf()
            return
        }

        sensorManager = getSystemService(Context.SENSOR_SERVICE) as? SensorManager
        accelerometer = sensorManager?.getDefaultSensor(Sensor.TYPE_ACCELEROMETER)
        if (accelerometer == null) {
            Log.w(TAG, "No accelerometer available; stopping shake service")
            stopSelf()
            return
        }
        try {
            val registered = sensorManager?.registerListener(
                this,
                accelerometer,
                SensorManager.SENSOR_DELAY_NORMAL
            ) ?: false
            if (!registered) {
                Log.w(TAG, "Failed to register accelerometer listener; stopping shake service")
                stopSelf()
                return
            }
        } catch (e: SecurityException) {
            Log.e(TAG, "Permission denied registering accelerometer listener", e)
            stopSelf()
            return
        } catch (e: Exception) {
            Log.e(TAG, "Failed to register accelerometer listener", e)
            stopSelf()
            return
        }

        try {
            val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
            wakeLock = powerManager?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "neurosense:shake")
            wakeLock?.setReferenceCounted(false)
            wakeLock?.acquire(MAX_RUN_MS)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to acquire shake wake lock", e)
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onSensorChanged(event: SensorEvent) {
        val x = event.values[0]
        val y = event.values[1]
        val z = event.values[2]
        if (!hasSample) {
            lastX = x; lastY = y; lastZ = z
            hasSample = true
            return
        }
        val delta = kotlin.math.abs(x - lastX) + kotlin.math.abs(y - lastY) + kotlin.math.abs(z - lastZ)
        lastX = x; lastY = y; lastZ = z
        if (delta < SHAKE_THRESHOLD) return
        val now = System.currentTimeMillis()
        if (now - lastShake < COOLDOWN_MS) return
        lastShake = now

        sendBroadcast(Intent(ACTION_SHAKE).setPackage(packageName))
        if (!MainActivity.isForeground) {
            try {
                val launch = Intent(this, MainActivity::class.java)
                launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                startActivity(launch)
            } catch (e: SecurityException) {
                Log.w(TAG, "Background activity launch blocked by OS", e)
            } catch (e: Exception) {
                Log.w(TAG, "Failed to launch MainActivity from background shake", e)
            }
        }
    }

    override fun onAccuracyChanged(sensor: Sensor?, accuracy: Int) {}

    override fun onDestroy() {
        try {
            sensorManager?.unregisterListener(this)
        } catch (e: Exception) {
            Log.w(TAG, "Failed to unregister accelerometer listener", e)
        }
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (e: Exception) {
            Log.w(TAG, "Failed to release shake wake lock", e)
        }
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID, "Shake to open", NotificationManager.IMPORTANCE_LOW
            )
            channel.description = "Listens for a deliberate shake to open NeuroSense X"
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
        val intent = Intent(this, MainActivity::class.java)
        val pending = PendingIntent.getActivity(
            this, 0, intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setSmallIcon(android.R.drawable.ic_menu_compass)
            .setContentTitle("NeuroSense X is listening for a shake")
            .setContentText("Tap to open the app")
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
    }

    companion object {
        const val TAG = "NeurosenseShake"
        const val CHANNEL_ID = "neurosense_shake"
        const val NOTIFICATION_ID = 4242
        const val ACTION_SHAKE = "com.neurosense.neurosense_x.SHAKE"
        const val SHAKE_THRESHOLD = 18f
        const val COOLDOWN_MS = 2000L
        const val MAX_RUN_MS = 12 * 60 * 60 * 1000L
    }
}
