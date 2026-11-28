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
    private var gravityX = 0f
    private var gravityY = 0f
    private var gravityZ = 0f
    private var hasSample = false
    private val burstPeaks = ArrayDeque<Pair<Long, Int>>()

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
            gravityX = x
            gravityY = y
            gravityZ = z
            hasSample = true
            return
        }
        // High-pass filter out gravity so gentle tilts and pickups never trigger.
        gravityX = GRAVITY_ALPHA * gravityX + (1f - GRAVITY_ALPHA) * x
        gravityY = GRAVITY_ALPHA * gravityY + (1f - GRAVITY_ALPHA) * y
        gravityZ = GRAVITY_ALPHA * gravityZ + (1f - GRAVITY_ALPHA) * z
        val lx = x - gravityX
        val ly = y - gravityY
        val lz = z - gravityZ
        val magnitude = kotlin.math.sqrt(lx * lx + ly * ly + lz * lz)
        if (magnitude < SHAKE_THRESHOLD) return

        val now = System.currentTimeMillis()
        if (now - lastShake < COOLDOWN_MS) return

        val dominantSign = dominantSignedAxis(lx, ly, lz)
        while (burstPeaks.isNotEmpty() && now - burstPeaks.first().first > BURST_WINDOW_MS) {
            burstPeaks.removeFirst()
        }
        if (burstPeaks.isEmpty() || burstPeaks.last().second != dominantSign) {
            burstPeaks.addLast(Pair(now, dominantSign))
        }
        if (burstPeaks.size < REQUIRED_REVERSALS) return
        burstPeaks.clear()
        lastShake = now

        sendBroadcast(Intent(ACTION_SHAKE).setPackage(packageName))
        if (!MainActivity.isForeground) {
            try {
                val launch = Intent(this, MainActivity::class.java).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    putExtra(EXTRA_SHAKE_TRIGGERED, true)
                }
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
            .setContentTitle("NeuroSense X Blind Assist ready")
            .setContentText("Shake anytime to open SafePath & Voice Command")
            .setContentIntent(pending)
            .setOngoing(true)
            .build()
    }

    companion object {
        const val TAG = "NeurosenseShake"
        const val CHANNEL_ID = "neurosense_shake"
        const val NOTIFICATION_ID = 4242
        const val ACTION_SHAKE = "com.neurosense.neurosense_x.SHAKE"
        const val EXTRA_SHAKE_TRIGGERED = "neurosense_shake_triggered"
        const val GRAVITY_ALPHA = 0.8f
        const val SHAKE_THRESHOLD = 13.5f
        const val REQUIRED_REVERSALS = 3
        const val BURST_WINDOW_MS = 700L
        const val COOLDOWN_MS = 2500L
        const val MAX_RUN_MS = 12 * 60 * 60 * 1000L

        private fun dominantSignedAxis(x: Float, y: Float, z: Float): Int {
            val ax = kotlin.math.abs(x)
            val ay = kotlin.math.abs(y)
            val az = kotlin.math.abs(z)
            return if (ax >= ay && ax >= az) {
                if (x >= 0f) 1 else -1
            } else if (ay >= ax && ay >= az) {
                if (y >= 0f) 2 else -2
            } else {
                if (z >= 0f) 3 else -3
            }
        }
    }
}
