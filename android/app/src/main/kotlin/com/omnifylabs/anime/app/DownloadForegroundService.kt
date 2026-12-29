package com.omnifylabs.anime.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.ResultReceiver
import androidx.core.content.IntentCompat

/**
 * Lightweight Android Foreground Service (`dataSync`) that keeps the Flutter
 * process, CPU wake lock, and Wi-Fi radio alive while offline episode downloads
 * are running in the background or with the screen turned off.
 *
 * Automatically stops itself when all downloads finish/pause or if the user
 * swipe-kills the app from Recents (`onTaskRemoved`).
 */
class DownloadForegroundService : Service() {
    companion object {
        const val ACTION_START_OR_UPDATE = "com.omnifylabs.anime.app.DOWNLOAD_FGS_START"
        const val ACTION_STOP = "com.omnifylabs.anime.app.DOWNLOAD_FGS_STOP"
        const val EXTRA_ACTIVE_COUNT = "active_count"
        const val EXTRA_CURRENT_TITLE = "current_title"

        private const val CHANNEL_ID = "omnime_downloads_live"
        private const val CHANNEL_NAME = "Unduhan Episode Omnime"
        private const val CHANNEL_DESC = "Progres unduhan episode offline secara langsung."
        private const val SERVICE_NOTIF_ID = 2999
        private const val EXTRA_START_RESULT = "download_start_result"
        private const val START_ACK_TIMEOUT_MS = 5_000L

        @Volatile
        private var activeInstance: DownloadForegroundService? = null

        @Volatile
        private var currentForegroundId: Int = SERVICE_NOTIF_ID

        /**
         * Promotes the rich Live Update progress notification directly as the
         * Foreground Service notification so Android displays only a single
         * notification card (replacing the temporary anchor).
         */
        fun promoteNotification(notifId: Int, notification: Notification): Boolean {
            val svc = activeInstance ?: return false
            return svc.promoteOnService(notifId, notification)
        }

        fun onNotificationCancelled(notifId: Int) {
            if (currentForegroundId == notifId) {
                currentForegroundId = SERVICE_NOTIF_ID
            }
        }

        fun start(context: Context, activeCount: Int, currentTitle: String?, onResult: (Boolean) -> Unit) {
            val handler = Handler(Looper.getMainLooper())
            var answered = false
            lateinit var timeout: Runnable
            fun answer(promoted: Boolean) {
                if (answered) return
                answered = true
                handler.removeCallbacks(timeout)
                onResult(promoted)
            }
            val receiver = object : ResultReceiver(handler) {
                override fun onReceiveResult(resultCode: Int, resultData: Bundle?) {
                    answer(resultCode == 1)
                }
            }
            timeout = Runnable { answer(false) }
            handler.postDelayed(timeout, START_ACK_TIMEOUT_MS)

            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_START_OR_UPDATE
                putExtra(EXTRA_ACTIVE_COUNT, activeCount.coerceAtLeast(1))
                putExtra(EXTRA_CURRENT_TITLE, currentTitle?.trim())
                putExtra(EXTRA_START_RESULT, receiver)
            }
            try {
                val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
                if (started == null) answer(false)
            } catch (_: Exception) {
                answer(false)
            }
        }

        fun stop(context: Context): Boolean = try {
            val intent = Intent(context, DownloadForegroundService::class.java).apply {
                action = ACTION_STOP
            }
            context.stopService(intent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private val lockHandler = Handler(Looper.getMainLooper())
    private val cpuRenewal = DownloadWakeLockRenewal(
        acquire = ::acquireCpuLock,
        schedule = { task, delay -> lockHandler.postDelayed(task, delay) },
        cancel = lockHandler::removeCallbacks,
    )

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            activeInstance = null
            currentForegroundId = SERVICE_NOTIF_ID
            releaseLocks()
            stopForegroundCompat()
            stopSelf()
            return START_NOT_STICKY
        }

        val receiver = intent?.let {
            IntentCompat.getParcelableExtra(it, EXTRA_START_RESULT, ResultReceiver::class.java)
        }
        val activeCount = (intent?.getIntExtra(EXTRA_ACTIVE_COUNT, 1) ?: 1).coerceAtLeast(1)
        val currentTitle = intent?.getStringExtra(EXTRA_CURRENT_TITLE)?.trim().orEmpty()

        // If a rich Live Update progress notification is already promoted as our
        // foreground notification, only refresh locks without replacing it.
        if (currentForegroundId == SERVICE_NOTIF_ID) {
            ensureChannel()
            val notification = buildAnchorNotification(activeCount, currentTitle)
            if (!startForegroundCompat(SERVICE_NOTIF_ID, notification)) {
                activeInstance = null
                receiver?.send(0, null)
                stopSelf()
                return START_NOT_STICKY
            }
        }

        activeInstance = this
        cpuRenewal.start()
        acquireWifiLock()
        receiver?.send(1, null)
        return START_NOT_STICKY
    }

    private fun promoteOnService(notifId: Int, notification: Notification): Boolean {
        if (!startForegroundCompat(notifId, notification)) {
            return false
        }
        val previousId = currentForegroundId
        currentForegroundId = notifId
        if (previousId == SERVICE_NOTIF_ID && previousId != notifId) {
            try {
                val manager = getSystemService(NotificationManager::class.java)
                manager?.cancel(SERVICE_NOTIF_ID)
            } catch (_: Throwable) {
            }
        }
        return true
    }

    private fun startForegroundCompat(notifId: Int, notification: Notification): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    notifId,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                startForeground(notifId, notification)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        // Required on Android 15+ (API 35+) when a dataSync FGS hits the OS time cap.
        activeInstance = null
        currentForegroundId = SERVICE_NOTIF_ID
        releaseLocks()
        stopForegroundCompat()
        stopSelf(startId)
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // User explicitly swipe-killed the app from Recents: release locks & stop cleanly.
        activeInstance = null
        currentForegroundId = SERVICE_NOTIF_ID
        releaseLocks()
        stopForegroundCompat()
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        activeInstance = null
        currentForegroundId = SERVICE_NOTIF_ID
        releaseLocks()
        super.onDestroy()
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) == null) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = CHANNEL_DESC
                setSound(null, null)
                enableVibration(false)
            }
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildAnchorNotification(activeCount: Int, currentTitle: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("omnime_route", "/downloads")
            putExtra("omnime_internal_token", MainActivity.internalIntentToken)
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0
        val contentIntent = PendingIntent.getActivity(this, SERVICE_NOTIF_ID, launchIntent, piFlags)

        val title = if (activeCount > 1) {
            "Mengunduh $activeCount episode di latar"
        } else {
            "Unduhan latar aktif"
        }
        val text = if (currentTitle.isNotEmpty()) {
            "$currentTitle · Tetap berjalan saat keluar aplikasi"
        } else {
            "Unduhan offline tetap berjalan saat aplikasi diminimalkan"
        }

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_omnime)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setVisibility(Notification.VISIBILITY_PUBLIC)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    private fun acquireCpuLock(timeoutMs: Long) {
        try {
            val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
            if (pm != null) {
                val wl = wakeLock ?: pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "omnime:download_fgs"
                ).apply {
                    setReferenceCounted(false)
                    wakeLock = this
                }
                wl.acquire(timeoutMs)
            }
        } catch (_: Throwable) {
            // Non-fatal if device denies wake lock.
        }
    }

    private fun acquireWifiLock() {
        try {
            val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
            if (wm != null) {
                val lockMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                } else {
                    @Suppress("DEPRECATION")
                    WifiManager.WIFI_MODE_FULL_HIGH_PERF
                }
                val wifi = wifiLock ?: wm.createWifiLock(lockMode, "omnime:download_wifi").apply {
                    setReferenceCounted(false)
                    wifiLock = this
                }
                if (!wifi.isHeld) {
                    wifi.acquire()
                }
            }
        } catch (_: Throwable) {
            // Non-fatal if Wi-Fi lock unavailable.
        }
    }

    private fun releaseLocks() {
        cpuRenewal.stop()
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        } finally {
            wakeLock = null
        }
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (_: Throwable) {
        } finally {
            wifiLock = null
        }
    }

    private fun stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE)
            } else {
                @Suppress("DEPRECATION")
                stopForeground(true)
            }
        } catch (_: Throwable) {
        }
    }
}
