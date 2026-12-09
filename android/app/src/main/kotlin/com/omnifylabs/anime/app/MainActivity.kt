package com.omnifylabs.anime.app

import android.Manifest
import android.app.AppOpsManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.PictureInPictureParams
import android.app.RemoteAction
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.drawable.Icon
import android.media.AudioManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import android.util.LruCache
import android.util.Rational
import android.view.View
import android.view.WindowManager
import android.widget.RemoteViews
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.security.SecureRandom
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL_NAME = "com.omnifylabs.anime.app/notifications"
        private const val DEVICE_CHANNEL_NAME = "com.omnifylabs.anime.app/device_controls"
        private const val SECURITY_CHANNEL_NAME = "com.omnifylabs.anime.app/network_security"

        private const val NOTIF_CHANNEL_ID = "omnime_episode_releases"
        private const val NOTIF_CHANNEL_NAME = "Rilis Episode & Jadwal Omnime"
        private const val NOTIF_CHANNEL_DESC =
            "Notifikasi saat episode baru atau jadwal tayang anime tersedia."

        private const val DOWNLOAD_CHANNEL_ID = "omnime_downloads_live"
        private const val DOWNLOAD_CHANNEL_NAME = "Unduhan Episode Omnime"
        private const val DOWNLOAD_CHANNEL_DESC =
            "Progres unduhan episode offline secara langsung."

        private const val PIP_CHANNEL_ID = "omnime_pip_playback"
        private const val PIP_CHANNEL_NAME = "Pop-up Layar Omnime"
        private const val PIP_CHANNEL_DESC =
            "Info pemutaran pop-up layar dan kontrol buka/matikan cepat."
        private const val PIP_NOTIF_ID = 3099

        private const val ACTION_DOWNLOAD_TOGGLE_PAUSE =
            "com.omnifylabs.anime.app.ACTION_DOWNLOAD_TOGGLE_PAUSE"
        private const val ACTION_DOWNLOAD_CANCEL =
            "com.omnifylabs.anime.app.ACTION_DOWNLOAD_CANCEL"
        private const val ACTION_PIP_TOGGLE_PLAY =
            "com.omnifylabs.anime.app.ACTION_PIP_TOGGLE_PLAY"
        private const val ACTION_PIP_CLOSE =
            "com.omnifylabs.anime.app.ACTION_PIP_CLOSE"
        private const val EXTRA_DOWNLOAD_ID = "download_id"
        private const val EXTRA_ROUTE = "omnime_route"
        private const val EXTRA_PIP_ACTION = "omnime_pip_action"
        private const val EXTRA_INTERNAL_TOKEN = "omnime_internal_token"

        private const val MAX_BITMAP_BYTES = 5 * 1024 * 1024

        // Process-unique 192-bit nonce preventing third-party apps from forging
        // internal navigation or PiP control Intents to exported MainActivity.
        private val internalIntentToken: String = ByteArray(24)
            .also { SecureRandom().nextBytes(it) }
            .joinToString("") { "%02x".format(it) }

        private const val REQ_CODE_POST_NOTIFICATIONS = 9042
        private const val OMNIME_BLUE = 0xFF0057FF.toInt()
        private const val PAUSED_SLATE = 0xFF64748B.toInt()
    }

    private var methodChannel: MethodChannel? = null
    private var deviceControlsChannel: MethodChannel? = null
    private var securityChannel: MethodChannel? = null
    private var networkSecurityGuard: NetworkSecurityGuard? = null
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var receiverRegistered = false
    private val posterCache = object : LruCache<String, Bitmap>(24) {}
    private val failedPosterAtMs = object : LruCache<String, Long>(48) {}
    private val mainHandler = Handler(Looper.getMainLooper())
    private var awaitingPipExitOutcome = false
    private var pipExitFallbackRunnable: Runnable? = null

    // Active Player / OS PiP state synced from Flutter
    private var pipAutoEnterEnabled = false
    private var pipInAppFloating = false
    private var pipAnimeId = ""
    private var pipAnimeTitle = "Omnime"
    private var pipEpisodeNumber = 1
    private var pipIsPlaying = true
    private var pipPosterUrl: String? = null
    private var pipBannerUrl: String? = null

    private val downloadActionReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val action = intent?.action ?: return
            // Verify per-process nonce on all API levels (protects Android 7-12
            // dynamic receivers registered without RECEIVER_NOT_EXPORTED).
            val token = intent.getStringExtra(EXTRA_INTERNAL_TOKEN)
            if (token.isNullOrEmpty() || token != internalIntentToken) {
                return
            }
            when (action) {
                ACTION_DOWNLOAD_TOGGLE_PAUSE, ACTION_DOWNLOAD_CANCEL -> {
                    val downloadId = intent.getStringExtra(EXTRA_DOWNLOAD_ID) ?: return
                    val actionKey = if (action == ACTION_DOWNLOAD_TOGGLE_PAUSE) {
                        "toggle_pause"
                    } else {
                        "cancel"
                    }
                    runOnUiThread {
                        methodChannel?.invokeMethod(
                            "onDownloadAction",
                            mapOf("action" to actionKey, "downloadId" to downloadId)
                        )
                    }
                }
                ACTION_PIP_TOGGLE_PLAY -> {
                    notifyPipAction("toggle_play")
                }
                ACTION_PIP_CLOSE -> {
                    pipAutoEnterEnabled = false
                    pipInAppFloating = false
                    cancelNotificationById(PIP_NOTIF_ID)
                    notifyPipAction("stop")
                    syncPictureInPictureParams()
                }
            }
        }
    }

    private fun notifyPipAction(action: String) {
        runOnUiThread {
            deviceControlsChannel?.invokeMethod("onPipNotificationAction", action)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureNotificationChannels()
        registerDownloadActionReceiver()

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
        methodChannel = channel

        val controlsChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_CHANNEL_NAME)
        deviceControlsChannel = controlsChannel

        val secChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SECURITY_CHANNEL_NAME)
        securityChannel = secChannel
        val guard = NetworkSecurityGuard(applicationContext)
        networkSecurityGuard = guard
        guard.startMonitoring { status ->
            securityChannel?.invokeMethod("onSecurityStatusChanged", status)
        }
        secChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "checkNetworkSecurity" -> {
                    val status = guard.inspect()
                    result.success(status)
                }
                else -> result.notImplemented()
            }
        }

        controlsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getDeviceState" -> {
                    result.success(readDeviceState())
                }
                "setScreenBrightness" -> {
                    val value = call.argument<Double>("brightness")
                    setWindowScreenBrightness(value)
                    result.success(true)
                }
                "setMediaVolume" -> {
                    val value = call.argument<Double>("volume") ?: 0.8
                    setSystemMediaVolume(value)
                    result.success(true)
                }
                "setPipState" -> {
                    pipAutoEnterEnabled = call.argument<Boolean>("enabled") ?: false
                    pipInAppFloating = call.argument<Boolean>("inAppFloating") ?: false
                    pipAnimeId = call.argument<String>("animeId") ?: pipAnimeId
                    pipAnimeTitle = call.argument<String>("animeTitle") ?: pipAnimeTitle
                    pipEpisodeNumber = call.argument<Int>("episodeNumber") ?: pipEpisodeNumber
                    pipIsPlaying = call.argument<Boolean>("isPlaying") ?: false
                    pipPosterUrl = call.argument<String>("posterUrl") ?: pipPosterUrl
                    pipBannerUrl = call.argument<String>("bannerUrl") ?: pipBannerUrl
                    syncPictureInPictureParams()
                    if (!pipAutoEnterEnabled && !pipInAppFloating) {
                        cancelNotificationById(PIP_NOTIF_ID)
                    }
                    result.success(true)
                }
                "enterSystemPip" -> {
                    val entered = tryEnterSystemPipNow()
                    result.success(entered)
                }
                "exitSystemPip" -> {
                    pipAutoEnterEnabled = false
                    pipInAppFloating = false
                    cancelNotificationById(PIP_NOTIF_ID)
                    syncPictureInPictureParams()
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && isInPictureInPictureMode) {
                        moveTaskToBack(false)
                    }
                    result.success(true)
                }
                "openPipPermissionSettings" -> {
                    openPipPermissionSettingsScreen()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "hasPermission" -> {
                    result.success(hasNotificationPermission())
                }
                "requestPermission" -> {
                    if (hasNotificationPermission()) {
                        result.success(true)
                    } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        pendingPermissionResult?.success(false)
                        pendingPermissionResult = result
                        requestPermissions(
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            REQ_CODE_POST_NOTIFICATIONS
                        )
                    } else {
                        result.success(true)
                    }
                }
                "showNotification" -> {
                    val id = call.argument<Int>("id")
                        ?: (System.currentTimeMillis() % 100000).toInt()
                    val title = call.argument<String>("title") ?: "Omnime"
                    val body = call.argument<String>("body") ?: ""
                    val subText = call.argument<String>("subText")
                    val posterUrl = call.argument<String>("posterUrl")
                    val bannerUrl = call.argument<String>("bannerUrl")
                    val route = call.argument<String>("route")
                    postSystemNotificationAsync(
                        id,
                        title,
                        body,
                        subText,
                        posterUrl,
                        bannerUrl,
                        route,
                        result
                    )
                }
                "showDownloadProgress" -> {
                    val id = call.argument<Int>("id") ?: 2001
                    val downloadId = call.argument<String>("downloadId") ?: ""
                    val animeTitle = call.argument<String>("animeTitle") ?: "Omnime"
                    val episodeNumber = call.argument<Int>("episodeNumber") ?: 1
                    val qualityLabel = call.argument<String>("qualityLabel") ?: "720p HD"
                    val progress = (call.argument<Int>("progress") ?: 0).coerceIn(0, 100)
                    val downloadedMb = call.argument<Int>("downloadedMb") ?: 0
                    val totalMb = call.argument<Int>("totalMb") ?: 0
                    val etaSeconds = call.argument<Int>("etaSeconds") ?: 0
                    val isPaused = call.argument<Boolean>("isPaused") ?: false
                    val posterUrl = call.argument<String>("posterUrl")
                    postDownloadProgressAsync(
                        id = id,
                        downloadId = downloadId,
                        animeTitle = animeTitle,
                        episodeNumber = episodeNumber,
                        qualityLabel = qualityLabel,
                        progress = progress,
                        downloadedMb = downloadedMb,
                        totalMb = totalMb,
                        etaSeconds = etaSeconds,
                        isPaused = isPaused,
                        posterUrl = posterUrl,
                        result = result
                    )
                }
                "cancelNotification" -> {
                    val id = call.argument<Int>("id")
                    if (id != null) {
                        cancelNotificationById(id)
                    }
                    result.success(true)
                }
                "showPipNotification" -> {
                    pipAnimeId = call.argument<String>("animeId") ?: pipAnimeId
                    pipAnimeTitle = call.argument<String>("animeTitle") ?: pipAnimeTitle
                    pipEpisodeNumber = call.argument<Int>("episodeNumber") ?: pipEpisodeNumber
                    pipIsPlaying = call.argument<Boolean>("isPlaying") ?: false
                    pipPosterUrl = call.argument<String>("posterUrl") ?: pipPosterUrl
                    pipBannerUrl = call.argument<String>("bannerUrl") ?: pipBannerUrl
                    postPipNotificationAsync(result)
                }
                "cancelPipNotification" -> {
                    cancelNotificationById(PIP_NOTIF_ID)
                    result.success(true)
                }
                "cancelAll" -> {
                    val manager =
                        getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    manager.cancelAll()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val token = intent.getStringExtra(EXTRA_INTERNAL_TOKEN)
        val isTrustedInternalIntent = !token.isNullOrEmpty() && token == internalIntentToken
        if (!isTrustedInternalIntent) {
            return
        }
        val pipAction = intent.getStringExtra(EXTRA_PIP_ACTION)
        if (!pipAction.isNullOrBlank()) {
            if (pipAction == "open") {
                cancelPendingPipExitCheck()
                cancelNotificationById(PIP_NOTIF_ID)
            }
            notifyPipAction(pipAction)
        }
        val route = intent.getStringExtra(EXTRA_ROUTE)
        if (!route.isNullOrBlank()) {
            methodChannel?.invokeMethod("onOpenRoute", route)
        }
    }

    override fun onResume() {
        super.onResume()
        networkSecurityGuard?.notifyIfChanged(force = false)
        val inPipNow = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (awaitingPipExitOutcome && !inPipNow) {
            cancelPendingPipExitCheck()
            handleSystemPipExpanded()
        }
    }

    override fun onStop() {
        super.onStop()
        val inPipNow = Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && isInPictureInPictureMode
        if (awaitingPipExitOutcome && !inPipNow) {
            cancelPendingPipExitCheck()
            handleSystemPipDismissed()
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            pipAutoEnterEnabled &&
            !isInPictureInPictureMode &&
            hasSystemPipPermission()
        ) {
            tryEnterSystemPipNow()
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        deviceControlsChannel?.invokeMethod("onSystemPipChanged", isInPictureInPictureMode)
        if (isInPictureInPictureMode) {
            cancelPendingPipExitCheck()
            postPipNotificationAsync(null)
        } else {
            cancelPendingPipExitCheck()
            awaitingPipExitOutcome = true
            if (lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)) {
                awaitingPipExitOutcome = false
                handleSystemPipExpanded()
                return
            }
            val fallback = Runnable {
                if (!awaitingPipExitOutcome || isFinishing || isDestroyed) return@Runnable
                awaitingPipExitOutcome = false
                val current = lifecycle.currentState
                if (current.isAtLeast(Lifecycle.State.STARTED)) {
                    handleSystemPipExpanded()
                } else {
                    handleSystemPipDismissed()
                }
            }
            pipExitFallbackRunnable = fallback
            mainHandler.postDelayed(fallback, 650L)
        }
    }

    private fun cancelPendingPipExitCheck() {
        awaitingPipExitOutcome = false
        pipExitFallbackRunnable?.let { mainHandler.removeCallbacks(it) }
        pipExitFallbackRunnable = null
    }

    private fun handleSystemPipExpanded() {
        cancelNotificationById(PIP_NOTIF_ID)
        if (pipInAppFloating) {
            // User expanded from out-of-app System PiP while underlying route was Home/Detail:
            // expand FloatingPipOverlay directly back into StreamPlayerScreen with the live controller!
            pipInAppFloating = false
            notifyPipAction("open")
        }
    }

    private fun handleSystemPipDismissed() {
        pipAutoEnterEnabled = false
        pipInAppFloating = false
        cancelNotificationById(PIP_NOTIF_ID)
        notifyPipAction("stop")
        syncPictureInPictureParams()
    }

    override fun onDestroy() {
        cancelPendingPipExitCheck()
        networkSecurityGuard?.stopMonitoring()
        networkSecurityGuard = null
        posterCache.evictAll()
        failedPosterAtMs.evictAll()
        mainHandler.removeCallbacksAndMessages(null)
        if (receiverRegistered) {
            try {
                unregisterReceiver(downloadActionReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    private fun registerDownloadActionReceiver() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(ACTION_DOWNLOAD_TOGGLE_PAUSE)
            addAction(ACTION_DOWNLOAD_CANCEL)
            addAction(ACTION_PIP_TOGGLE_PLAY)
            addAction(ACTION_PIP_CLOSE)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(downloadActionReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(downloadActionReceiver, filter)
        }
        receiverRegistered = true
    }

    private fun cancelNotificationById(id: Int) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(id)
    }

    private fun readDeviceState(): Map<String, Any> {
        val winBrightness = window.attributes.screenBrightness
        val normalizedBrightness = if (winBrightness >= 0f) {
            winBrightness.toDouble().coerceIn(0.05, 1.0)
        } else {
            val sysRaw = try {
                Settings.System.getInt(contentResolver, Settings.System.SCREEN_BRIGHTNESS, 190)
            } catch (_: Exception) {
                190
            }
            val scale = if (sysRaw > 255) 4095.0 else 255.0
            (sysRaw / scale).coerceIn(0.05, 1.0)
        }

        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val curVol = audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).coerceIn(0, maxVol)
        val normalizedVolume = curVol.toDouble() / maxVol.toDouble()

        return mapOf(
            "brightness" to normalizedBrightness,
            "volume" to normalizedVolume,
            "supportsPip" to supportsSystemPip(),
            "hasPipPermission" to hasSystemPipPermission()
        )
    }

    private fun setWindowScreenBrightness(value: Double?) {
        runOnUiThread {
            val lp = window.attributes
            lp.screenBrightness = if (value == null) {
                WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
            } else {
                value.toFloat().coerceIn(0.02f, 1.0f)
            }
            window.attributes = lp
        }
    }

    private fun setSystemMediaVolume(value: Double) {
        val audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        val maxVol = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val targetIdx = (value.coerceIn(0.0, 1.0) * maxVol).roundToInt().coerceIn(0, maxVol)
        if (audioManager.getStreamVolume(AudioManager.STREAM_MUSIC) != targetIdx) {
            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, targetIdx, 0)
        }
    }

    private fun supportsSystemPip(): Boolean {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
    }

    private fun hasSystemPipPermission(): Boolean {
        if (!supportsSystemPip()) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        return try {
            val appOps = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                appOps.unsafeCheckOpNoThrow(
                    AppOpsManager.OPSTR_PICTURE_IN_PICTURE,
                    Process.myUid(),
                    packageName
                )
            } else {
                @Suppress("DEPRECATION")
                appOps.checkOpNoThrow(
                    AppOpsManager.OPSTR_PICTURE_IN_PICTURE,
                    Process.myUid(),
                    packageName
                )
            }
            mode == AppOpsManager.MODE_ALLOWED || mode == AppOpsManager.MODE_DEFAULT
        } catch (_: Exception) {
            true
        }
    }

    private fun openPipPermissionSettingsScreen() {
        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Intent(
                "android.settings.PICTURE_IN_PICTURE_SETTINGS",
                Uri.parse("package:$packageName")
            )
        } else {
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:$packageName")
            )
        }
        try {
            startActivity(intent)
        } catch (_: Exception) {
            try {
                startActivity(
                    Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName")
                    )
                )
            } catch (_: Exception) {
            }
        }
    }

    private fun buildPipParams(): PictureInPictureParams? {
        if (!supportsSystemPip() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return null
        val builder = PictureInPictureParams.Builder()
            .setAspectRatio(Rational(16, 9))

        val toggleIntent = PendingIntent.getBroadcast(
            this,
            PIP_NOTIF_ID + 11,
            internalBroadcastIntent(ACTION_PIP_TOGGLE_PLAY),
            pendingIntentFlags()
        )
        val iconRes = if (pipIsPlaying) {
            android.R.drawable.ic_media_pause
        } else {
            android.R.drawable.ic_media_play
        }
        val label = if (pipIsPlaying) "Jeda" else "Putar"
        val action = RemoteAction(
            Icon.createWithResource(this, iconRes),
            label,
            label,
            toggleIntent
        )
        builder.setActions(listOf(action))

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            builder.setAutoEnterEnabled(pipAutoEnterEnabled && hasSystemPipPermission())
            builder.setSeamlessResizeEnabled(true)
        }
        return builder.build()
    }

    private fun syncPictureInPictureParams() {
        if (!supportsSystemPip() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val params = buildPipParams() ?: return
        try {
            setPictureInPictureParams(params)
        } catch (_: Exception) {
        }
    }

    private fun tryEnterSystemPipNow(): Boolean {
        if (!supportsSystemPip() || Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return false
        if (!hasSystemPipPermission()) return false
        val params = buildPipParams() ?: return false
        return try {
            enterPictureInPictureMode(params)
            postPipNotificationAsync(null)
            true
        } catch (_: Exception) {
            false
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CODE_POST_NOTIFICATIONS) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    private fun hasNotificationPermission(): Boolean {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (!manager.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            return checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
                PackageManager.PERMISSION_GRANTED
        }
        return true
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (manager.getNotificationChannel(NOTIF_CHANNEL_ID) == null) {
                val releaseChannel = NotificationChannel(
                    NOTIF_CHANNEL_ID,
                    NOTIF_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = NOTIF_CHANNEL_DESC
                    enableLights(true)
                    lightColor = OMNIME_BLUE
                    enableVibration(true)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(releaseChannel)
            }

            if (manager.getNotificationChannel(DOWNLOAD_CHANNEL_ID) == null) {
                val downloadChannel = NotificationChannel(
                    DOWNLOAD_CHANNEL_ID,
                    DOWNLOAD_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = DOWNLOAD_CHANNEL_DESC
                    setSound(null, null)
                    enableVibration(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(downloadChannel)
            }

            if (manager.getNotificationChannel(PIP_CHANNEL_ID) == null) {
                val pipChannel = NotificationChannel(
                    PIP_CHANNEL_ID,
                    PIP_CHANNEL_NAME,
                    NotificationManager.IMPORTANCE_DEFAULT
                ).apply {
                    description = PIP_CHANNEL_DESC
                    setSound(null, null)
                    enableVibration(false)
                    lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                }
                manager.createNotificationChannel(pipChannel)
            }
        }
    }

    private fun downloadBitmap(urlString: String?): Bitmap? {
        if (urlString.isNullOrBlank()) return null
        // Block native notification image fetches whenever VPN/Proxy is active.
        if (networkSecurityGuard?.inspect()?.get("isBlocked") == true) return null
        val parsedUri = try {
            Uri.parse(urlString.trim())
        } catch (_: Exception) {
            return null
        }
        if (!parsedUri.scheme.equals("https", ignoreCase = true) ||
            parsedUri.host.isNullOrBlank()
        ) {
            return null
        }
        return try {
            val conn = (URL(parsedUri.toString()).openConnection(Proxy.NO_PROXY) as HttpURLConnection).apply {
                connectTimeout = 3000
                readTimeout = 3000
                instanceFollowRedirects = false
            }
            conn.connect()
            if (conn.responseCode !in 200..299 ||
                !conn.url.protocol.equals("https", ignoreCase = true)
            ) {
                conn.disconnect()
                return null
            }
            val bytes = conn.inputStream.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(8192)
                var total = 0
                while (true) {
                    val read = input.read(buf)
                    if (read == -1) break
                    total += read
                    if (total > MAX_BITMAP_BYTES) {
                        return null
                    }
                    out.write(buf, 0, read)
                }
                out.toByteArray()
            }
            conn.disconnect()
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
        } catch (_: Exception) {
            null
        }
    }

    private fun cropSquareThumbnail(raw: Bitmap): Bitmap {
        val side = minOf(raw.width, raw.height)
        val x = (raw.width - side) / 2
        val y = ((raw.height - side) * 0.2f).toInt().coerceIn(0, raw.height - side)
        val cropped = Bitmap.createBitmap(raw, x, y, side, side)
        val scaled = Bitmap.createScaledBitmap(cropped, 192, 192, true)
        if (cropped != raw && cropped != scaled) cropped.recycle()
        return scaled
    }

    private fun cropRoundedThumbnail(raw: Bitmap, radiusPx: Float = 28f): Bitmap {
        val square = cropSquareThumbnail(raw)
        val out = Bitmap.createBitmap(square.width, square.height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        val rect = Rect(0, 0, square.width, square.height)
        val rectF = RectF(rect)
        canvas.drawRoundRect(rectF, radiusPx, radiusPx, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        canvas.drawBitmap(square, rect, rect, paint)

        val borderPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3f
            color = 0x26FFFFFF.toInt()
        }
        val borderRect = RectF(1.5f, 1.5f, square.width - 1.5f, square.height - 1.5f)
        canvas.drawRoundRect(borderRect, radiusPx, radiusPx, borderPaint)

        if (square != raw) square.recycle()
        return out
    }

    private fun abbreviateAnimeTitle(title: String, maxChars: Int = 20): String {
        val trimmed = title.trim()
        if (trimmed.length <= maxChars) return trimmed
        return trimmed.substring(0, (maxChars - 1).coerceAtLeast(1)).trimEnd() + "…"
    }

    /// Renders Figcraft 21 `ProgressStyle` segmented bar + moving circular tracker
    /// (`↓`) + verify (`✓`) and ready (`▶`) milestones into a crisp bitmap for
    /// Android < 16 `DecoratedCustomViewStyle`.
    private fun renderProgressStyleTrackerBitmap(
        progress: Int,
        isPaused: Boolean
    ): Bitmap {
        val w = 880f
        val h = 72f
        val bmp = Bitmap.createBitmap(w.toInt(), h.toInt(), Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)
        val cy = h / 2f
        val trackH = 11f
        val trackHalf = trackH / 2f

        val activeColor = if (isPaused) PAUSED_SLATE else OMNIME_BLUE
        val pendingColor = 0xFFD6DEEC.toInt()
        val milestoneBg = 0xFFE4EAF6.toInt()
        val milestoneFg = 0xFF1B1E28.toInt()

        val activePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = activeColor
            style = Paint.Style.FILL
        }
        val pendingPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = pendingColor
            style = Paint.Style.FILL
        }

        // Fixed right-hand milestones matching Figcraft 21 (Verify & Offline Play)
        val badgeSize = 48f
        val badgeHalf = badgeSize / 2f
        val badgeRadius = 15f
        val playCx = w - badgeHalf - 2f
        val verifyCx = playCx - 134f

        // Moving tracker node (clamped neatly left of verify milestone while active)
        val trackerRadius = 29f
        val minTrackerCx = trackerRadius + 2f
        val maxTrackerCx = verifyCx - badgeHalf - trackerRadius - 32f
        val fraction = (progress.coerceIn(0, 100) / 100f)
        val trackerCx = (minTrackerCx + (maxTrackerCx - minTrackerCx) * fraction)

        // 1. Active filled bar on left up to tracker gap
        val activeEnd = (trackerCx - trackerRadius - 12f).coerceAtLeast(0f)
        if (activeEnd > 6f) {
            canvas.drawRoundRect(
                RectF(0f, cy - trackHalf, activeEnd, cy + trackHalf),
                trackHalf,
                trackHalf,
                activePaint
            )
        }

        // 2. Remaining segment between tracker node and Verify milestone
        val rem1Start = trackerCx + trackerRadius + 12f
        val rem1End = verifyCx - badgeHalf - 12f
        if (rem1End - rem1Start > 8f) {
            canvas.drawRoundRect(
                RectF(rem1Start, cy - trackHalf, rem1End, cy + trackHalf),
                trackHalf,
                trackHalf,
                pendingPaint
            )
        }

        // 3. Final segment between Verify milestone and Play milestone
        val rem2Start = verifyCx + badgeHalf + 12f
        val rem2End = playCx - badgeHalf - 12f
        if (rem2End - rem2Start > 8f) {
            canvas.drawRoundRect(
                RectF(rem2Start, cy - trackHalf, rem2End, cy + trackHalf),
                trackHalf,
                trackHalf,
                pendingPaint
            )
        }

        // 4. Verify & Ready Milestone Badges
        val badgePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = milestoneBg
            style = Paint.Style.FILL
        }
        canvas.drawRoundRect(
            RectF(
                verifyCx - badgeHalf,
                cy - badgeHalf,
                verifyCx + badgeHalf,
                cy + badgeHalf
            ),
            badgeRadius,
            badgeRadius,
            badgePaint
        )
        canvas.drawRoundRect(
            RectF(
                playCx - badgeHalf,
                cy - badgeHalf,
                playCx + badgeHalf,
                cy + badgeHalf
            ),
            badgeRadius,
            badgeRadius,
            badgePaint
        )

        // Verify checkmark icon
        val glyphStroke = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = milestoneFg
            style = Paint.Style.STROKE
            strokeWidth = 4.6f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        val checkPath = android.graphics.Path().apply {
            moveTo(verifyCx - 9f, cy + 0.5f)
            lineTo(verifyCx - 2.5f, cy + 7f)
            lineTo(verifyCx + 9.5f, cy - 6.5f)
        }
        canvas.drawPath(checkPath, glyphStroke)

        // Play triangle icon
        val playFill = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = milestoneFg
            style = Paint.Style.FILL
        }
        val playPath = android.graphics.Path().apply {
            moveTo(playCx - 6.5f, cy - 9.5f)
            lineTo(playCx + 9.5f, cy)
            lineTo(playCx - 6.5f, cy + 9.5f)
            close()
        }
        canvas.drawPath(playPath, playFill)

        // 5. Moving Circular Tracker Node with white stroke & icon
        canvas.drawCircle(trackerCx, cy, trackerRadius, activePaint)
        val trackerBorder = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFF6F8FD.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 4.2f
        }
        canvas.drawCircle(trackerCx, cy, trackerRadius - 2.1f, trackerBorder)

        val trackerGlyph = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = 0xFFFFFFFF.toInt()
            style = Paint.Style.STROKE
            strokeWidth = 4.4f
            strokeCap = Paint.Cap.ROUND
            strokeJoin = Paint.Join.ROUND
        }
        if (isPaused) {
            canvas.drawLine(trackerCx - 6f, cy - 8.5f, trackerCx - 6f, cy + 8.5f, trackerGlyph)
            canvas.drawLine(trackerCx + 6f, cy - 8.5f, trackerCx + 6f, cy + 8.5f, trackerGlyph)
        } else {
            val downPath = android.graphics.Path().apply {
                moveTo(trackerCx, cy - 10f)
                lineTo(trackerCx, cy + 9f)
                moveTo(trackerCx - 8.5f, cy + 1.5f)
                lineTo(trackerCx, cy + 10f)
                lineTo(trackerCx + 8.5f, cy + 1.5f)
            }
            canvas.drawPath(downPath, trackerGlyph)
        }

        return bmp
    }

    private fun cropWidescreenBanner(raw: Bitmap): Bitmap {
        val targetW = 800
        val targetH = 450
        val targetAspect = 16f / 9f
        val srcW = raw.width.coerceAtLeast(1)
        val srcH = raw.height.coerceAtLeast(1)
        val srcAspect = srcW.toFloat() / srcH.toFloat()

        if (srcAspect >= 1.15f) {
            val cropW: Int
            val cropH: Int
            val x: Int
            val y: Int
            if (srcAspect > targetAspect) {
                cropH = srcH
                cropW = (srcH * targetAspect).toInt().coerceAtMost(srcW)
                x = (srcW - cropW) / 2
                y = 0
            } else {
                cropW = srcW
                cropH = (srcW / targetAspect).toInt().coerceAtMost(srcH)
                x = 0
                y = ((srcH - cropH) * 0.22f).toInt().coerceIn(0, srcH - cropH)
            }
            val cropped = Bitmap.createBitmap(raw, x, y, cropW, cropH)
            val scaled = Bitmap.createScaledBitmap(cropped, targetW, targetH, true)
            if (cropped != raw && cropped != scaled) cropped.recycle()
            return scaled
        }

        // Portrait poster fallback: build a lush 16:9 blurred backdrop behind centered art.
        val out = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val smallBlur = Bitmap.createScaledBitmap(raw, 40, 23, true)
        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawBitmap(
            smallBlur,
            null,
            Rect(0, 0, targetW, targetH),
            bgPaint
        )
        smallBlur.recycle()

        val dimPaint = Paint().apply {
            color = 0x5A070A12.toInt()
            style = Paint.Style.FILL
        }
        canvas.drawRect(0f, 0f, targetW.toFloat(), targetH.toFloat(), dimPaint)

        val fgH = 404f
        val fgW = (fgH * srcAspect).coerceAtMost(targetW - 80f)
        val left = (targetW - fgW) / 2f
        val top = (targetH - fgH) / 2f
        val fgRect = RectF(left, top, left + fgW, top + fgH)

        val fgBmp = Bitmap.createBitmap(fgW.toInt().coerceAtLeast(1), fgH.toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
        val fgCanvas = Canvas(fgBmp)
        val clipPaint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val localRect = RectF(0f, 0f, fgBmp.width.toFloat(), fgBmp.height.toFloat())
        fgCanvas.drawRoundRect(localRect, 22f, 22f, clipPaint)
        clipPaint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        fgCanvas.drawBitmap(raw, null, localRect, clipPaint)

        canvas.drawBitmap(fgBmp, null, fgRect, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 2.5f
            color = 0x38FFFFFF.toInt()
        }
        canvas.drawRoundRect(fgRect, 22f, 22f, rimPaint)
        fgBmp.recycle()
        return out
    }

    private fun postPipNotificationAsync(result: MethodChannel.Result?) {
        if (!hasNotificationPermission()) {
            result?.success(false)
            return
        }
        ensureNotificationChannels()

        val targetPoster = pipPosterUrl
        val targetBanner = pipBannerUrl
        Thread {
            val rawPoster = downloadBitmap(targetPoster)
            val rawBanner = if (!targetBanner.isNullOrBlank() && targetBanner != targetPoster) {
                downloadBitmap(targetBanner) ?: rawPoster
            } else {
                rawPoster
            }

            val largeIcon = rawPoster?.let { cropRoundedThumbnail(it) }
            val bigPicture = rawBanner?.let { cropWidescreenBanner(it) }

            if (rawBanner != null && rawBanner != rawPoster && rawBanner != bigPicture) {
                rawBanner.recycle()
            }
            if (rawPoster != null && rawPoster != largeIcon && rawPoster != bigPicture) {
                rawPoster.recycle()
            }

            runOnUiThread {
                val posted = postPipNotificationNow(largeIcon, bigPicture)
                result?.success(posted)
            }
        }.start()
    }

    private fun postPipNotificationNow(largeIcon: Bitmap?, bigPicture: Bitmap?): Boolean {
        val openActivityIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
            putExtra(EXTRA_INTERNAL_TOKEN, internalIntentToken)
            putExtra(EXTRA_PIP_ACTION, "open")
        }
        val openIntent = PendingIntent.getActivity(
            this,
            PIP_NOTIF_ID + 1,
            openActivityIntent,
            pendingIntentFlags()
        )
        val toggleIntent = PendingIntent.getBroadcast(
            this,
            PIP_NOTIF_ID + 2,
            internalBroadcastIntent(ACTION_PIP_TOGGLE_PLAY),
            pendingIntentFlags()
        )
        val closeIntent = PendingIntent.getBroadcast(
            this,
            PIP_NOTIF_ID + 3,
            internalBroadcastIntent(ACTION_PIP_CLOSE),
            pendingIntentFlags()
        )

        val statusWord = if (pipIsPlaying) "Sedang diputar" else "Dijeda"
        val titleText = "Pop-up Layar Aktif · EP $pipEpisodeNumber"
        val bodyText = "${abbreviateAnimeTitle(pipAnimeTitle, 32)} · $statusWord"

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, PIP_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
                .setPriority(Notification.PRIORITY_DEFAULT)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_omnime)
            .setColor(if (pipIsPlaying) OMNIME_BLUE else PAUSED_SLATE)
            .setContentTitle(titleText)
            .setContentText(bodyText)
            .setSubText("Mode Pop-up Layar")
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setShowWhen(false)
            .setContentIntent(openIntent)

        if (largeIcon != null) {
            builder.setLargeIcon(largeIcon)
        }
        if (bigPicture != null) {
            val style = Notification.BigPictureStyle()
                .bigPicture(bigPicture)
                .bigLargeIcon(null as Bitmap?)
                .setBigContentTitle(titleText)
                .setSummaryText(bodyText)
            builder.setStyle(style)
        }

        val toggleLabel = if (pipIsPlaying) "Jeda" else "Putar"
        builder.addAction(Notification.Action.Builder(null, toggleLabel, toggleIntent).build())
        builder.addAction(Notification.Action.Builder(null, "Buka", openIntent).build())
        builder.addAction(Notification.Action.Builder(null, "Matikan Pop-up", closeIntent).build())

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(PIP_NOTIF_ID, builder.build())
        return true
    }

    private fun pendingIntentFlags(): Int {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
    }

    private fun buildOpenRoutePendingIntent(requestCode: Int, route: String?): PendingIntent {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_INTERNAL_TOKEN, internalIntentToken)
            if (!route.isNullOrBlank()) {
                putExtra(EXTRA_ROUTE, route)
            }
        }
        return PendingIntent.getActivity(this, requestCode, launchIntent, pendingIntentFlags())
    }

    private fun internalBroadcastIntent(action: String): Intent {
        return Intent(action).apply {
            setPackage(packageName)
            putExtra(EXTRA_INTERNAL_TOKEN, internalIntentToken)
        }
    }

    private fun buildDownloadActionPendingIntent(
        requestCode: Int,
        action: String,
        downloadId: String
    ): PendingIntent {
        val intent = internalBroadcastIntent(action).apply {
            putExtra(EXTRA_DOWNLOAD_ID, downloadId)
        }
        return PendingIntent.getBroadcast(this, requestCode, intent, pendingIntentFlags())
    }

    private fun postDownloadProgressAsync(
        id: Int,
        downloadId: String,
        animeTitle: String,
        episodeNumber: Int,
        qualityLabel: String,
        progress: Int,
        downloadedMb: Int,
        totalMb: Int,
        etaSeconds: Int,
        isPaused: Boolean,
        posterUrl: String?,
        result: MethodChannel.Result
    ) {
        if (!hasNotificationPermission()) {
            result.success(false)
            return
        }
        ensureNotificationChannels()

        val cached = if (!posterUrl.isNullOrBlank()) posterCache.get(posterUrl) else null
        val failedAt = if (!posterUrl.isNullOrBlank()) failedPosterAtMs.get(posterUrl) else null
        val recentlyFailed = failedAt != null && (System.currentTimeMillis() - failedAt) < 30_000L
        if (cached != null || posterUrl.isNullOrBlank() || recentlyFailed) {
            val posted = postDownloadProgressNow(
                id = id,
                downloadId = downloadId,
                animeTitle = animeTitle,
                episodeNumber = episodeNumber,
                qualityLabel = qualityLabel,
                progress = progress,
                downloadedMb = downloadedMb,
                totalMb = totalMb,
                etaSeconds = etaSeconds,
                isPaused = isPaused,
                roundedPoster = cached
            )
            result.success(posted)
            return
        }

        Thread {
            val raw = downloadBitmap(posterUrl)
            val rounded = raw?.let {
                val r = cropRoundedThumbnail(it)
                if (raw != r) raw.recycle()
                failedPosterAtMs.remove(posterUrl)
                posterCache.put(posterUrl, r)
                r
            }
            if (rounded == null) {
                failedPosterAtMs.put(posterUrl, System.currentTimeMillis())
            }
            runOnUiThread {
                val posted = postDownloadProgressNow(
                    id = id,
                    downloadId = downloadId,
                    animeTitle = animeTitle,
                    episodeNumber = episodeNumber,
                    qualityLabel = qualityLabel,
                    progress = progress,
                    downloadedMb = downloadedMb,
                    totalMb = totalMb,
                    etaSeconds = etaSeconds,
                    isPaused = isPaused,
                    roundedPoster = rounded
                )
                result.success(posted)
            }
        }.start()
    }

    private fun postDownloadProgressNow(
        id: Int,
        downloadId: String,
        animeTitle: String,
        episodeNumber: Int,
        qualityLabel: String,
        progress: Int,
        downloadedMb: Int,
        totalMb: Int,
        etaSeconds: Int,
        isPaused: Boolean,
        roundedPoster: Bitmap?
    ): Boolean {
        val contentIntent = buildOpenRoutePendingIntent(id, "/downloads")
        val pauseIntent = buildDownloadActionPendingIntent(
            id + 10000,
            ACTION_DOWNLOAD_TOGGLE_PAUSE,
            downloadId
        )
        val cancelIntent = buildDownloadActionPendingIntent(
            id + 20000,
            ACTION_DOWNLOAD_CANCEL,
            downloadId
        )
        val openListIntent = buildOpenRoutePendingIntent(id + 30000, "/downloads")

        val titleText = if (isPaused) {
            "Unduhan Dijeda ($progress%)"
        } else {
            "Mengunduh Episode ($progress%)"
        }
        val shortQuality = qualityLabel.split(" ").firstOrNull()?.uppercase() ?: "HD"
        val shortTitle = abbreviateAnimeTitle(animeTitle)
        val overlineText = "EP $episodeNumber · $shortQuality · $downloadedMb/$totalMb MB"
        val metaText = if (isPaused) {
            "$shortTitle · Dijeda ($downloadedMb/$totalMb MB)"
        } else {
            val etaPart = if (etaSeconds > 0) " · ~${etaSeconds}d lagi" else ""
            "$shortTitle · 4.8 MB/s$etaPart"
        }
        val collapsedMeta = "$shortTitle · $downloadedMb/$totalMb MB ($progress%)"

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, DOWNLOAD_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
                .setPriority(Notification.PRIORITY_DEFAULT)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_omnime)
            .setColor(if (isPaused) PAUSED_SLATE else OMNIME_BLUE)
            .setContentTitle(titleText)
            .setContentText(metaText)
            .setSubText(if (isPaused) "Dijeda" else "Live Update")
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setOngoing(!isPaused)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setShowWhen(true)
            .setContentIntent(contentIntent)

        val pauseLabel = if (isPaused) "Lanjut" else "Jeda"
        builder.addAction(
            Notification.Action.Builder(null, pauseLabel, pauseIntent).build()
        )
        builder.addAction(
            Notification.Action.Builder(null, "Batal", cancelIntent).build()
        )
        builder.addAction(
            Notification.Action.Builder(null, "Daftar Unduhan", openListIntent).build()
        )

        if (Build.VERSION.SDK_INT >= 36) {
            // Android 16+ (API 36+): Native Live Updates with Notification.ProgressStyle
            val segmentColor = if (isPaused) PAUSED_SLATE else OMNIME_BLUE
            val progressStyle = Notification.ProgressStyle()
                .setStyledByProgress(true)
                .addProgressSegment(
                    Notification.ProgressStyle.Segment(100).setColor(segmentColor)
                )
                .setProgress(progress)
                .setProgressTrackerIcon(
                    Icon.createWithResource(this, R.drawable.ic_stat_download_tracker)
                )

            if (roundedPoster != null) {
                builder.setLargeIcon(roundedPoster)
            }
            builder
                .setStyle(progressStyle)
                .setShortCriticalText(if (isPaused) "Dijeda" else "$progress%")
                .setFlag(Notification.FLAG_PROMOTED_ONGOING, true)
                .addExtras(
                    Bundle().apply {
                        putBoolean("android.requestPromotedOngoing", true)
                    }
                )
        } else {
            // Android < 16 (API 24..35): DecoratedCustomViewStyle with custom RemoteViews
            val collapsed = RemoteViews(packageName, R.layout.notif_download_collapsed).apply {
                setTextViewText(R.id.notif_title, titleText)
                setTextViewText(R.id.notif_meta, collapsedMeta)
                setProgressBar(R.id.notif_progress, 100, progress, false)
                setProgressBar(R.id.notif_progress_paused, 100, progress, false)
                setViewVisibility(
                    R.id.notif_progress,
                    if (isPaused) View.GONE else View.VISIBLE
                )
                setViewVisibility(
                    R.id.notif_progress_paused,
                    if (isPaused) View.VISIBLE else View.GONE
                )
                if (roundedPoster != null) {
                    setImageViewBitmap(R.id.notif_poster, roundedPoster)
                    setViewVisibility(R.id.notif_poster, View.VISIBLE)
                } else {
                    setViewVisibility(R.id.notif_poster, View.GONE)
                }
            }

            val trackerBmp = renderProgressStyleTrackerBitmap(progress, isPaused)
            val expanded = RemoteViews(packageName, R.layout.notif_download_expanded).apply {
                setTextViewText(R.id.notif_overline, overlineText)
                setTextViewText(R.id.notif_title, titleText)
                setTextViewText(R.id.notif_meta, metaText)
                setImageViewBitmap(R.id.notif_progress_tracker, trackerBmp)
                if (roundedPoster != null) {
                    setImageViewBitmap(R.id.notif_poster, roundedPoster)
                    setViewVisibility(R.id.notif_poster, View.VISIBLE)
                } else {
                    setViewVisibility(R.id.notif_poster, View.GONE)
                }
            }

            builder
                .setStyle(Notification.DecoratedCustomViewStyle())
                .setCustomContentView(collapsed)
                .setCustomBigContentView(expanded)
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(id, builder.build())
        return true
    }

    private fun postSystemNotificationAsync(
        id: Int,
        title: String,
        body: String,
        subText: String?,
        posterUrl: String?,
        bannerUrl: String?,
        route: String?,
        result: MethodChannel.Result
    ) {
        if (!hasNotificationPermission()) {
            result.success(false)
            return
        }
        ensureNotificationChannels()

        Thread {
            val rawPoster = downloadBitmap(posterUrl)
            val rawBanner = if (!bannerUrl.isNullOrBlank() && bannerUrl != posterUrl) {
                downloadBitmap(bannerUrl) ?: rawPoster
            } else {
                rawPoster
            }

            val largeIcon = rawPoster?.let { cropSquareThumbnail(it) }
            val bigPicture = rawBanner?.let { cropWidescreenBanner(it) }

            if (rawBanner != null && rawBanner != rawPoster && rawBanner != bigPicture) {
                rawBanner.recycle()
            }
            if (rawPoster != null && rawPoster != largeIcon && rawPoster != bigPicture) {
                rawPoster.recycle()
            }

            runOnUiThread {
                val posted = postNotificationNow(
                    id,
                    title,
                    body,
                    subText,
                    largeIcon,
                    bigPicture,
                    route
                )
                result.success(posted)
            }
        }.start()
    }

    private fun postNotificationNow(
        id: Int,
        title: String,
        body: String,
        subText: String?,
        largeIcon: Bitmap?,
        bigPicture: Bitmap?,
        route: String?
    ): Boolean {
        val contentIntent = buildOpenRoutePendingIntent(id, route)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIF_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
                .setPriority(Notification.PRIORITY_HIGH)
                .setDefaults(Notification.DEFAULT_ALL)
        }

        builder
            .setSmallIcon(R.drawable.ic_stat_omnime)
            .setColor(OMNIME_BLUE)
            .setContentTitle(title)
            .setContentText(body)
            .setCategory(Notification.CATEGORY_RECOMMENDATION)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setShowWhen(true)
            .setContentIntent(contentIntent)

        if (largeIcon != null) {
            builder.setLargeIcon(largeIcon)
        }

        if (bigPicture != null) {
            val style = Notification.BigPictureStyle()
                .bigPicture(bigPicture)
                .bigLargeIcon(null as Bitmap?)
                .setBigContentTitle(title)
                .setSummaryText(body)
            builder.setStyle(style)
        }

        if (!subText.isNullOrBlank()) {
            builder.setSubText(subText)
        }

        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.notify(id, builder.build())
        return true
    }
}
