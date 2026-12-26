package com.markun.tmhb

import android.Manifest
import android.app.PictureInPictureParams
import android.app.UiModeManager
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ComponentName
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioTrack
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.StatFs
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.Settings
import android.util.Rational
import android.view.WindowManager
import android.system.ErrnoException
import android.system.Os
import android.system.OsConstants
import android.system.StructPollfd
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileDescriptor
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.IOException
import java.net.InetAddress
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.sin

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null
    private var multicastLockRefCount = 0
    private var akeEventSink: EventChannel.EventSink? = null
    private val akeConnections = mutableMapOf<Int, AkeSocketConnection>()
    private val akeExecutor = Executors.newCachedThreadPool()
    private val akeSendExecutor = Executors.newSingleThreadExecutor()
    private val soundExecutor = Executors.newSingleThreadExecutor()
    private val soundGeneration = AtomicInteger(0)
    private val antennaToneExecutor = Executors.newSingleThreadExecutor()
    private val antennaToneGeneration = AtomicInteger(0)
    @Volatile
    private var antennaToneActive = false
    @Volatile
    private var antennaToneTargetHz = 440.0
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingStoragePermissionResult: MethodChannel.Result? = null
    private var pendingNotificationPermissionResult: MethodChannel.Result? = null
    private var pendingLaunchRoute: String? = null
    private var pendingLogExportFiles: List<Map<String, Any>>? = null
    private var pendingLogExportResult: MethodChannel.Result? = null
    private var pipMethodChannel: MethodChannel? = null
    private var pipEventSink: EventChannel.EventSink? = null
    private var autoPipEnabled = false
    private var inPipMode = false
    private var activityStopped = false
    private var pipDismissDispatched = false
    private var exitedPipAtMs = 0L
    @Volatile
    private var fireTvBannerSynced = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        syncFireTvLauncherBannerAsync()
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MULTICAST_LOCK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "acquire" -> {
                        acquireMulticastLock()
                        result.success(null)
                    }
                    "release" -> {
                        releaseMulticastLock()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, WAKELOCK_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setKeepAwake" -> {
                        val keepAwake = call.argument<Boolean>("keepAwake") ?: false
                        if (keepAwake) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        }
                        result.success(isKeepAwakeSet())
                    }
                    "getKeepAwake" -> result.success(isKeepAwakeSet())
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AKE_SOCKET_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val id = call.argument<Int>("id")!!
                        val host = call.argument<String>("host")!!
                        val port = call.argument<Int>("port")!!
                        val connection = AkeSocketConnection(
                            id = id,
                            emit = { event -> emitAkeEvent(event) },
                            onClosed = { connId ->
                                synchronized(akeConnections) { akeConnections.remove(connId) }
                            },
                        )
                        synchronized(akeConnections) { akeConnections[id] = connection }
                        akeExecutor.execute {
                            try {
                                connection.connect(host, port, 10_000)
                                mainHandler.post { result.success(null) }
                            } catch (e: Exception) {
                                synchronized(akeConnections) { akeConnections.remove(id) }
                                mainHandler.post {
                                    result.error("connect_failed", e.message, null)
                                }
                            }
                        }
                    }
                    "send" -> {
                        val id = call.argument<Int>("id")!!
                        val data = call.argument<ByteArray>("data")!!
                        val connection = synchronized(akeConnections) { akeConnections[id] }
                        if (connection != null) {
                            akeSendExecutor.execute { connection.send(data) }
                        }
                        result.success(null)
                    }
                    "close" -> {
                        val id = call.argument<Int>("id")!!
                        val connection = synchronized(akeConnections) { akeConnections.remove(id) }
                        connection?.close()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SHARE_FILES_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shareFiles" -> {
                        val paths = call.argument<List<String>>("paths") ?: emptyList()
                        try {
                            shareLogFiles(paths)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("share_failed", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FIRETV_HELPER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setMediaVolumeMax" -> result.success(setMediaVolumeMax())
                    "isTvDevice" -> result.success(isTvDevice())
                    "isVpnActive" -> result.success(isVpnActive())
                    "isTailscaleInstalled" -> result.success(isTailscaleInstalled())
                    "tryConnectTailscale" -> result.success(tryConnectTailscale())
                    "launchTailscale" -> result.success(launchTailscale())
                    "hasStoragePermission" -> result.success(hasStoragePermission())
                    "requestStoragePermission" -> requestStoragePermission(result)
                    "getAppFilesDirPath" -> result.success(getExternalFilesDir(null)?.absolutePath)
                    "getAndroidSdkInt" -> result.success(Build.VERSION.SDK_INT)
                    "getCacheAvailableBytes" -> {
                        val avail = try {
                            StatFs(cacheDir.absolutePath).availableBytes
                        } catch (_: Exception) {
                            null
                        }
                        result.success(avail)
                    }
                    "listCredentialCandidateFiles" -> {
                        akeExecutor.execute {
                            val list = listCredentialCandidateFiles()
                            mainHandler.post { result.success(list) }
                        }
                    }
                    "readFileBytes" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.success(null)
                        } else {
                            akeExecutor.execute {
                                val bytes = readCandidateFileBytes(path)
                                mainHandler.post { result.success(bytes) }
                            }
                        }
                    }
                    "playAribBuiltinSound" -> {
                        val soundId = call.argument<Int>("soundId") ?: 0
                        val urgent = call.argument<Boolean>("urgent") ?: false
                        val gen = soundGeneration.incrementAndGet()
                        soundExecutor.execute { playAribBuiltinSound(soundId, urgent, gen) }
                        result.success(true)
                    }
                    "setAntennaTone" -> {
                        val freq = call.argument<Number>("frequencyHz")?.toDouble() ?: 0.0
                        setAntennaTone(freq)
                        result.success(true)
                    }
                    "stopAntennaTone" -> {
                        stopAntennaTone()
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, APP_ICON_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setIcon" -> result.success(setLauncherIcon(call.arguments as? String))
                    "getIconState" -> result.success(launcherIconState())
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AKE_SOCKET_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    akeEventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    akeEventSink = null
                }
            })
        pipMethodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PIP_CHANNEL)
        pipMethodChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSupported" -> result.success(isPipSupported())
                    "enterPip" -> {
                        val width = call.argument<Int>("aspectWidth") ?: 16
                        val height = call.argument<Int>("aspectHeight") ?: 9
                        result.success(enterPipMode(width, height))
                    }
                    "exitPip" -> result.success(false)
                    "setAutoPipEnabled" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        autoPipEnabled = enabled
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && isPipSupported()) {
                            try {
                                setPictureInPictureParams(buildPipParams(16, 9, autoEnter = enabled))
                            } catch (_: Exception) {
                            }
                        }
                        result.success(true)
                    }
                    "isInPipMode" -> result.success(inPipMode)
                    else -> result.notImplemented()
                }
            }
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, PIP_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    pipEventSink = events
                    if (inPipMode) {
                        events?.success(true)
                    }
                }

                override fun onCancel(arguments: Any?) {
                    pipEventSink = null
                }
            })
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, EXTERNAL_BROWSER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openUrl" -> result.success(openUrlInBrowser(call.arguments as? String))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LOG_EXPORT_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "exportLogsToDownloads" -> startLogExport(call, result)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, NASNE_HEALTH_MONITOR_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "syncSchedule" -> {
                        NasneMonitorScheduler.sync(applicationContext)
                        result.success(null)
                    }
                    "hasNotificationPermission" -> {
                        result.success(NasneHealthMonitorRunner.hasNotificationPermission(applicationContext))
                    }
                    "requestNotificationPermission" -> requestNotificationPermission(result)
                    "isIgnoringBatteryOptimizations" -> result.success(isIgnoringBatteryOptimizations())
                    "openBatteryOptimizationSettings" -> {
                        openBatteryOptimizationSettings()
                        result.success(null)
                    }
                    "isMonitorNetworkConditionMet" -> {
                        val condition = call.argument<String>("condition") ?: "wifiOrVpnOnly"
                        result.success(
                            NasneHealthMonitorRunner.isNetworkConditionMet(applicationContext, condition),
                        )
                    }
                    "showNotification" -> {
                        val title = call.argument<String>("title") ?: "nasne 監視"
                        val body = call.argument<String>("body") ?: ""
                        val kind = call.argument<String>("kind") ?: "info"
                        val host = call.argument<String>("host") ?: ""
                        NasneHealthMonitorRunner.showNotification(
                            applicationContext,
                            title = title,
                            body = body,
                            kind = kind,
                            host = host,
                        )
                        result.success(null)
                    }
                    "showTestNotification" -> {
                        val kind = call.argument<String>("kind") ?: "ok"
                        NasneHealthMonitorRunner.showTestNotification(applicationContext, kind)
                        result.success(null)
                    }
                    "openNotificationSettings" -> {
                        NasneHealthMonitorRunner.ensureNotificationChannels(applicationContext)
                        openNotificationSettings()
                        result.success(null)
                    }
                    "consumePendingLaunchRoute" -> {
                        val route = pendingLaunchRoute
                        pendingLaunchRoute = null
                        result.success(route)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        captureLaunchRoute(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        captureLaunchRoute(intent)
    }

    private fun captureLaunchRoute(intent: Intent?) {
        val route = intent?.getStringExtra(NasneMonitorConstants.EXTRA_OPEN_ROUTE)
        if (!route.isNullOrBlank()) {
            pendingLaunchRoute = route
        }
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (NasneHealthMonitorRunner.hasNotificationPermission(applicationContext)) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(true)
            return
        }
        pendingNotificationPermissionResult?.success(false)
        pendingNotificationPermissionResult = result
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
            NOTIFICATION_PERMISSION_REQUEST_CODE,
        )
    }

    private fun isIgnoringBatteryOptimizations(): Boolean =
        try {
            val pm = applicationContext.getSystemService(Context.POWER_SERVICE) as? PowerManager
            pm?.isIgnoringBatteryOptimizations(packageName) ?: true
        } catch (_: Exception) {
            true
        }

    @Suppress("BatteryLife")
    private fun openBatteryOptimizationSettings() {
        try {
            val intent = Intent(
                Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS,
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
        } catch (_: Exception) {
            try {
                val fallback = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(fallback)
            } catch (_: Exception) {
            }
        }
    }

    private fun openNotificationSettings() {
        try {
            val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            } else {
                Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
        } catch (_: Exception) {
            try {
                val fallback = Intent(
                    Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(fallback)
            } catch (_: Exception) {
            }
        }
    }

    private fun openUrlInBrowser(url: String?): Boolean {
        if (url.isNullOrBlank()) return false
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW, Uri.parse(url))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    private fun startLogExport(call: MethodCall, result: MethodChannel.Result) {
        @Suppress("UNCHECKED_CAST")
        val files = call.argument<List<Map<String, Any>>>("files") ?: emptyList()
        if (files.isEmpty()) {
            result.error("export_failed", "no files to export", null)
            return
        }
        if (Build.VERSION.SDK_INT >= 29) {
            runLogExportMediaStore(files, result)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            if (pendingLogExportResult != null) {
                result.error(
                    "export_failed",
                    "a log export is already waiting for permission",
                    null,
                )
                return
            }
            pendingLogExportFiles = files
            pendingLogExportResult = result
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                LOG_EXPORT_PERMISSION_REQUEST_CODE,
            )
            return
        }
        runLogExportLegacy(files, result)
    }

    @Suppress("DEPRECATION")
    private fun runLogExportLegacy(
        files: List<Map<String, Any>>,
        result: MethodChannel.Result,
    ) {
        try {
            val downloads = Environment.getExternalStoragePublicDirectory(
                Environment.DIRECTORY_DOWNLOADS
            )
            val dir = File(downloads, LOG_EXPORT_DIRECTORY_NAME)
            if (!dir.isDirectory && !dir.mkdirs() && !dir.isDirectory) {
                throw SecurityException("cannot create ${dir.absolutePath}")
            }
            for (file in files) {
                val name = file["name"] as String
                val bytes = file["bytes"] as ByteArray
                File(dir, name).writeBytes(bytes)
            }
            result.success(dir.absolutePath)
        } catch (e: SecurityException) {
            result.error("permission_denied", e.message, null)
        } catch (e: Exception) {
            result.error("export_failed", e.message, null)
        }
    }

    private fun runLogExportMediaStore(
        files: List<Map<String, Any>>,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT < 29) {
            runLogExportLegacy(files, result)
            return
        }
        try {
            val collection = MediaStore.Downloads.EXTERNAL_CONTENT_URI
            val relativePath =
                Environment.DIRECTORY_DOWNLOADS + "/" + LOG_EXPORT_DIRECTORY_NAME
            for (file in files) {
                val name = file["name"] as String
                val bytes = file["bytes"] as ByteArray
                val values = ContentValues().apply {
                    put(MediaStore.Downloads.DISPLAY_NAME, name)
                    put(MediaStore.Downloads.MIME_TYPE, "text/plain")
                    put(MediaStore.Downloads.RELATIVE_PATH, relativePath)
                }
                val uri = contentResolver.insert(collection, values)
                    ?: throw IOException("MediaStore insert returned no URI for $name")
                val stream = contentResolver.openOutputStream(uri)
                    ?: throw IOException("MediaStore opened no stream for $name")
                stream.use { it.write(bytes) }
            }
            result.success(relativePath)
        } catch (e: SecurityException) {
            result.error("permission_denied", e.message, null)
        } catch (e: Exception) {
            result.error("export_failed", e.message, null)
        }
    }

    override fun onStart() {
        super.onStart()
        activityStopped = false
        pipDismissDispatched = false
    }

    override fun onPause() {
        stopAntennaTone()
        super.onPause()
    }

    override fun onStop() {
        super.onStop()
        activityStopped = true
        val exitedPipRecently =
            exitedPipAtMs > 0L &&
                (SystemClock.elapsedRealtime() - exitedPipAtMs) < 1500L
        if (inPipMode || exitedPipRecently) {
            notifyPipClosedInBackground()
        }
    }

    override fun onDestroy() {
        stopAntennaTone()
        antennaToneExecutor.shutdownNow()
        val snapshot = synchronized(akeConnections) {
            val copy = akeConnections.values.toList()
            akeConnections.clear()
            copy
        }
        for (connection in snapshot) {
            connection.close()
        }
        akeExecutor.shutdownNow()
        akeSendExecutor.shutdownNow()
        soundGeneration.incrementAndGet()
        soundExecutor.shutdownNow()
        while (multicastLockRefCount > 0 && multicastLock?.isHeld == true) {
            multicastLockRefCount--
            try {
                multicastLock?.release()
            } catch (_: RuntimeException) {
                break
            }
        }
        if (multicastLock?.isHeld == true) {
            try {
                multicastLock?.release()
            } catch (_: RuntimeException) {
            }
        }
        multicastLockRefCount = 0
        multicastLock = null
        super.onDestroy()
    }

    private fun emitAkeEvent(event: Map<String, Any?>) {
        mainHandler.post { akeEventSink?.success(event) }
    }

    // SSDP M-SEARCH responses arrive as Wi-Fi multicast; without this
    // lock the driver may filter them out (plan 17).
    private fun acquireMulticastLock() {
        val lock = multicastLock ?: run {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                ?: return
            wifi.createMulticastLock("torne-mobile-hb-ssdp").apply {
                setReferenceCounted(true)
            }.also { multicastLock = it }
        }
        try {
            lock.acquire()
            multicastLockRefCount++
        } catch (_: RuntimeException) {
        }
    }

    private fun releaseMulticastLock() {
        val lock = multicastLock ?: return
        if (multicastLockRefCount > 0) {
            multicastLockRefCount--
        }
        if (lock.isHeld) {
            try {
                lock.release()
            } catch (_: RuntimeException) {
            }
        }
    }

    // Sleep suppression during playback (plan 35): the Dart side
    // gets the flag read back after every set, so the debug log
    // proves whether the setting actually stuck. Method channel
    // handlers run on the main thread, so touching the window
    // here is safe.
    private fun isKeepAwakeSet(): Boolean =
        window.attributes.flags and
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON != 0

    // Debug log sharing (plan 46): hands the staged log copies in
    // the cache dir to the system share sheet. Raw file:// URIs
    // are rejected since API 24, so the files go out as
    // FileProvider content URIs; the provider's paths file exposes
    // only the staging subdirectory of the cache dir. The ClipData
    // carries the read grants through the chooser to the target
    // app.
    private fun shareLogFiles(paths: List<String>) {
        require(paths.isNotEmpty()) { "no files to share" }
        val uris = ArrayList<Uri>()
        for (path in paths) {
            uris.add(FileProvider.getUriForFile(this, "$packageName.fileprovider", File(path)))
        }
        val intent = Intent(Intent.ACTION_SEND_MULTIPLE).apply {
            type = "text/plain"
            putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            clipData = ClipData.newUri(contentResolver, "debug logs", uris[0]).apply {
                for (i in 1 until uris.size) {
                    addItem(ClipData.Item(uris[i]))
                }
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, "デバッグログを共有"))
    }

    private fun isTvDevice(): Boolean =
        try {
            val uiMode = applicationContext.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
        } catch (_: Exception) {
            false
        }

    private fun setMediaVolumeMax(): Boolean =
        try {
            val audio = applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
                ?: return false
            val maxVolume = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
            audio.setStreamVolume(AudioManager.STREAM_MUSIC, maxVolume, 0)
            true
        } catch (_: Exception) {
            false
        }

    @Suppress("DEPRECATION")
    private fun isVpnActive(): Boolean =
        try {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            val activeCaps = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            if (activeCaps?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true) {
                return true
            }
            cm.allNetworks.any { network ->
                cm.getNetworkCapabilities(network)
                    ?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) == true
            }
        } catch (_: Exception) {
            false
        }

    private fun tailscaleLaunchIntent(): Intent? =
        packageManager.getLeanbackLaunchIntentForPackage(TAILSCALE_PACKAGE)
            ?: packageManager.getLaunchIntentForPackage(TAILSCALE_PACKAGE)

    private fun isTailscaleInstalled(): Boolean =
        try {
            tailscaleLaunchIntent() != null
        } catch (_: Exception) {
            false
        }

    private fun tryConnectTailscale(): Boolean =
        try {
            val intent = Intent("com.tailscale.ipn.CONNECT_VPN").apply {
                setClassName(TAILSCALE_PACKAGE, "com.tailscale.ipn.IPNReceiver")
                addFlags(
                    Intent.FLAG_INCLUDE_STOPPED_PACKAGES or
                        Intent.FLAG_RECEIVER_FOREGROUND,
                )
            }
            sendBroadcast(intent)
            true
        } catch (_: Exception) {
            false
        }

    private fun isPipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            try {
                packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)
            } catch (_: Exception) {
                false
            }

    private fun buildPipParams(width: Int, height: Int, autoEnter: Boolean? = null): PictureInPictureParams {
        val safeWidth = if (width > 0 && height > 0) width else 16
        val safeHeight = if (width > 0 && height > 0) height else 9
        val ratio = (safeWidth.toDouble() / safeHeight.toDouble()).coerceIn(0.42, 2.38)
        val rational = Rational((ratio * 100).toInt().coerceAtLeast(42), 100)
        val builder = PictureInPictureParams.Builder().setAspectRatio(rational)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && autoEnter != null) {
            builder.setAutoEnterEnabled(autoEnter)
        }
        return builder.build()
    }

    private fun enterPipMode(width: Int, height: Int): Boolean {
        if (!isPipSupported()) return false
        return try {
            enterPictureInPictureMode(buildPipParams(width, height, autoEnter = autoPipEnabled))
        } catch (_: Exception) {
            false
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (autoPipEnabled &&
            !inPipMode &&
            isPipSupported() &&
            Build.VERSION.SDK_INT < Build.VERSION_CODES.S
        ) {
            enterPipMode(16, 9)
        }
    }

    @Suppress("OVERRIDE_DEPRECATION")
    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        val wasInPip = inPipMode
        inPipMode = isInPictureInPictureMode
        mainHandler.post { pipEventSink?.success(isInPictureInPictureMode) }
        if (isInPictureInPictureMode) {
            pipDismissDispatched = false
            exitedPipAtMs = 0L
        } else if (wasInPip) {
            exitedPipAtMs = SystemClock.elapsedRealtime()
            if (activityStopped || lifecycle.currentState == Lifecycle.State.CREATED) {
                notifyPipClosedInBackground()
            }
        }
    }

    private fun notifyPipClosedInBackground() {
        if (pipDismissDispatched) return
        pipDismissDispatched = true
        exitedPipAtMs = 0L
        mainHandler.post {
            pipMethodChannel?.invokeMethod("onPipClosedInBackground", null)
        }
    }

    private fun launchTailscale(): Boolean =
        try {
            val intent = tailscaleLaunchIntent() ?: return false
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }

    private fun hasStoragePermission(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return Environment.isExternalStorageManager()
        }
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.READ_EXTERNAL_STORAGE,
        ) == PackageManager.PERMISSION_GRANTED
    }

    @Suppress("DEPRECATION")
    private fun requestStoragePermission(result: MethodChannel.Result) {
        if (hasStoragePermission()) {
            result.success(true)
            return
        }
        pendingStoragePermissionResult?.success(false)
        pendingStoragePermissionResult = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val intent = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName"),
                )
                startActivityForResult(intent, MANAGE_STORAGE_REQUEST_CODE)
            } catch (_: Exception) {
                try {
                    val fallback = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.parse("package:$packageName"),
                    )
                    startActivityForResult(fallback, MANAGE_STORAGE_REQUEST_CODE)
                } catch (_: Exception) {
                    val pending = pendingStoragePermissionResult
                    pendingStoragePermissionResult = null
                    pending?.success(false)
                }
            }
            return
        }
        ActivityCompat.requestPermissions(
            this,
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE),
            STORAGE_PERMISSION_REQUEST_CODE,
        )
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == MANAGE_STORAGE_REQUEST_CODE) {
            val granted = hasStoragePermission()
            if (granted) {
                syncFireTvLauncherBannerAsync()
            }
            val pending = pendingStoragePermissionResult
            pendingStoragePermissionResult = null
            pending?.success(granted)
        }
    }

    override fun onResume() {
        super.onResume()
        activityStopped = false
        pipDismissDispatched = false
        exitedPipAtMs = 0L
        NasneHealthMonitorRunner.cancelAlertNotifications(this)
        syncFireTvLauncherBannerAsync()
    }

    // Fire OS 8 (API 29+) saves sideloaded launcher tiles as a 16:9 PNG at
    // /sdcard/Documents/<packageName> on first install and never regenerates
    // that file on overwrite updates (PACKAGE_REPLACED). When the file already
    // exists and storage access is granted, keep it synced with our bundled
    // 16:9 TV banner so both fresh installs and updates render the full banner.
    @Suppress("DEPRECATION")
    private fun syncFireTvLauncherBannerAsync() {
        if (fireTvBannerSynced) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        if (!hasStoragePermission()) return
        akeExecutor.execute {
            try {
                val docsDir = Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_DOCUMENTS,
                )
                val targetFile = File(docsDir, packageName)
                if (!targetFile.exists() || !targetFile.isFile) {
                    return@execute
                }
                val desiredBytes = resources.openRawResource(R.raw.firetv_banner).use {
                    it.readBytes()
                }
                if (desiredBytes.isEmpty()) return@execute
                val alreadySynced = targetFile.length() == desiredBytes.size.toLong() &&
                    try {
                        targetFile.readBytes().contentEquals(desiredBytes)
                    } catch (_: Exception) {
                        false
                    }
                if (!alreadySynced) {
                    FileOutputStream(targetFile, false).use { out ->
                        out.write(desiredBytes)
                        out.flush()
                        try {
                            out.fd.sync()
                        } catch (_: Exception) {
                        }
                    }
                }
                fireTvBannerSynced = true
            } catch (_: Exception) {
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == STORAGE_PERMISSION_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pending = pendingStoragePermissionResult
            pendingStoragePermissionResult = null
            pending?.success(granted)
        } else if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            val pending = pendingNotificationPermissionResult
            pendingNotificationPermissionResult = null
            pending?.success(granted)
        } else if (requestCode == LOG_EXPORT_PERMISSION_REQUEST_CODE) {
            val pending = pendingLogExportResult
            val files = pendingLogExportFiles ?: emptyList()
            pendingLogExportResult = null
            pendingLogExportFiles = null
            if (pending != null) {
                if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                    runLogExportLegacy(files, pending)
                } else {
                    pending.error("permission_denied", "WRITE_EXTERNAL_STORAGE was not granted", null)
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun listCredentialCandidateFiles(): List<Map<String, Any>> {
        val roots = listOf(
            Triple(getExternalFilesDir(null), "アプリ専用フォルダ", 2),
            Triple(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                "Download",
                2,
            ),
            Triple(
                File(Environment.getExternalStorageDirectory(), "Downloads"),
                "Downloads",
                2,
            ),
            Triple(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS),
                "Documents",
                2,
            ),
            Triple(Environment.getExternalStorageDirectory(), "内部ストレージ", 1),
        )
        val allowedExts = setOf("env", "txt", "cert", "key", "pem", "bin")
        val seenPaths = HashSet<String>()
        val results = ArrayList<Map<String, Any>>()

        fun scanDir(dir: File, folderLabel: String, depthRemaining: Int) {
            val children = try {
                dir.listFiles()
            } catch (_: Exception) {
                null
            } ?: return
            for (child in children) {
                if (results.size >= MAX_CREDENTIAL_CANDIDATES) return
                val name = child.name
                if (name.startsWith(".")) continue
                if (child.isDirectory) {
                    if (depthRemaining > 1) {
                        scanDir(child, "$folderLabel/$name", depthRemaining - 1)
                    }
                    continue
                }
                if (!child.isFile || !child.canRead()) continue
                val size = child.length()
                if (size !in 1L..MAX_CREDENTIAL_FILE_BYTES) continue
                val ext = child.extension.lowercase()
                val lowerName = name.lowercase()
                if (ext !in allowedExts && !lowerName.contains("credential")) continue
                val canonical = try {
                    child.canonicalPath
                } catch (_: Exception) {
                    child.absolutePath
                }
                if (!seenPaths.add(canonical)) continue
                results.add(
                    mapOf(
                        "path" to child.absolutePath,
                        "name" to name,
                        "folder" to folderLabel,
                        "size" to size,
                    ),
                )
            }
        }

        for ((root, label, depth) in roots) {
            if (root != null && root.exists() && root.isDirectory) {
                scanDir(root, label, depth)
            }
        }

        results.sortWith(
            compareByDescending<Map<String, Any>> {
                val name = (it["name"] as String).lowercase()
                name.endsWith(".env") || name.contains("credential")
            }.thenBy { it["folder"] as String }
                .thenBy { (it["name"] as String).lowercase() },
        )
        return results
    }

    private fun readCandidateFileBytes(path: String): ByteArray? =
        try {
            val file = File(path)
            if (!file.exists() || !file.isFile || !file.canRead()) {
                null
            } else {
                val size = file.length()
                if (size !in 1L..MAX_CREDENTIAL_FILE_BYTES) null else file.readBytes()
            }
        } catch (_: Exception) {
            null
        }

    private fun playAribBuiltinSound(soundId: Int, urgent: Boolean, gen: Int) {
        if (gen != soundGeneration.get()) return
        val sampleRate = 44100
        val pcm: ShortArray
        val totalMs: Long

        if (urgent) {
            totalMs = 4600L
            val totalSamples = ((sampleRate * totalMs) / 1000L).toInt()
            val mix = DoubleArray(totalSamples)
            val strikeTimesMs = intArrayOf(0, 980, 1960, 2940)
            val tailSamples = (sampleRate * 1660) / 1000
            val attackSamples = 350
            for (strikeMs in strikeTimesMs) {
                val startSample = (sampleRate * strikeMs) / 1000
                for (i in 0 until tailSamples) {
                    val idx = startSample + i
                    if (idx >= totalSamples) break
                    val t = i.toDouble() / sampleRate
                    val envAttack = if (i < attackSamples) i.toDouble() / attackSamples else 1.0
                    val s = envAttack * (
                        sin(2.0 * PI * 523.25 * t) * exp(-2.35 * t) * 1.00 +
                            sin(2.0 * PI * 1046.50 * t) * exp(-4.2 * t) * 0.14 +
                            sin(2.0 * PI * 2616.25 * t) * exp(-5.0 * t) * 0.22 +
                            sin(2.0 * PI * 3662.75 * t) * exp(-5.5 * t) * 0.28 +
                            sin(2.0 * PI * 5232.50 * t) * exp(-6.2 * t) * 0.32 +
                            sin(2.0 * PI * 5755.75 * t) * exp(-6.5 * t) * 0.30 +
                            sin(2.0 * PI * 6279.00 * t) * exp(-6.8 * t) * 0.26
                        )
                    mix[idx] += s
                }
            }
            pcm = ShortArray(totalSamples)
            val gain = 0.48
            for (i in 0 until totalSamples) {
                val scaled = (mix[i] * gain * Short.MAX_VALUE)
                    .toInt()
                    .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                pcm[i] = scaled.toShort()
            }
        } else if (soundId in 0..4) {
            totalMs = 1900L
            val totalSamples = ((sampleRate * totalMs) / 1000L).toInt()
            val mix = DoubleArray(totalSamples)
            val strikeTimesMs = intArrayOf(0, 200, 400, 600, 800, 1000)
            val strikeFreqs = doubleArrayOf(
                1046.50,
                1567.98,
                2637.02,
                1046.50,
                1567.98,
                2637.02,
            )
            val tailSamples = (sampleRate * 850) / 1000
            val attackSamples = (sampleRate * 8) / 1000
            for (n in strikeTimesMs.indices) {
                val startSample = (sampleRate * strikeTimesMs[n]) / 1000
                val freq = strikeFreqs[n]
                for (i in 0 until tailSamples) {
                    val idx = startSample + i
                    if (idx >= totalSamples) break
                    val t = i.toDouble() / sampleRate
                    val envAttack = if (i < attackSamples) i.toDouble() / attackSamples else 1.0
                    val s = envAttack * exp(-2.8 * t) * (
                        sin(2.0 * PI * freq * t) +
                            0.08 * sin(2.0 * PI * (3.0 * freq) * t)
                        )
                    mix[idx] += s
                }
            }
            pcm = ShortArray(totalSamples)
            val gain = 0.34
            for (i in 0 until totalSamples) {
                val scaled = (mix[i] * gain * Short.MAX_VALUE)
                    .toInt()
                    .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                pcm[i] = scaled.toShort()
            }
        } else {
            data class ToneSeg(val freqs: DoubleArray, val durationMs: Int, val gain: Double)

            val segments: List<ToneSeg> = when {
                soundId == 13 -> listOf(
                    ToneSeg(doubleArrayOf(880.0), 180, 0.40),
                    ToneSeg(doubleArrayOf(659.25), 220, 0.40),
                    ToneSeg(doubleArrayOf(880.0), 180, 0.40),
                    ToneSeg(doubleArrayOf(659.25), 240, 0.40),
                )
                else -> listOf(
                    ToneSeg(doubleArrayOf(880.0), 180, 0.24),
                )
            }

            val totalSamples = segments.sumOf { (sampleRate * it.durationMs) / 1000 }
            if (totalSamples <= 0) return
            pcm = ShortArray(totalSamples)
            var offset = 0
            for (seg in segments) {
                val count = (sampleRate * seg.durationMs) / 1000
                val attackSamples = (sampleRate * 8) / 1000
                for (i in 0 until count) {
                    val t = i.toDouble() / sampleRate
                    var sum = 0.0
                    for (f in seg.freqs) {
                        sum += sin(2.0 * PI * f * t)
                    }
                    val avg = sum / seg.freqs.size
                    val envAttack = if (i < attackSamples) i.toDouble() / attackSamples else 1.0
                    val envDecay = exp(-3.5 * i.toDouble() / count)
                    val sample = (avg * envAttack * envDecay * seg.gain * Short.MAX_VALUE)
                        .toInt()
                        .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                    pcm[offset + i] = sample.toShort()
                }
                offset += count
            }
            totalMs = segments.sumOf { it.durationMs }.toLong()
        }

        if (gen != soundGeneration.get()) return
        var track: AudioTrack? = null
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val format = AudioFormat.Builder()
                .setSampleRate(sampleRate)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build()
            track = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setBufferSizeInBytes(pcm.size * 2)
                .setTransferMode(AudioTrack.MODE_STATIC)
                .build()
            track.write(pcm, 0, pcm.size)
            track.play()
            val deadline = System.currentTimeMillis() + totalMs + 60L
            while (gen == soundGeneration.get() && System.currentTimeMillis() < deadline) {
                Thread.sleep(50L)
            }
        } catch (_: Exception) {
        } finally {
            try {
                track?.stop()
            } catch (_: Exception) {
            }
            try {
                track?.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun setAntennaTone(frequencyHz: Double) {
        if (!frequencyHz.isFinite() || frequencyHz <= 0.0) {
            stopAntennaTone()
            return
        }
        val clamped = frequencyHz.coerceIn(120.0, 3000.0)
        antennaToneTargetHz = clamped
        if (!antennaToneActive) {
            antennaToneActive = true
            val gen = antennaToneGeneration.incrementAndGet()
            antennaToneExecutor.execute { runAntennaToneLoop(gen, clamped) }
        }
    }

    private fun stopAntennaTone() {
        antennaToneActive = false
        antennaToneGeneration.incrementAndGet()
    }

    private fun runAntennaToneLoop(gen: Int, initialHz: Double) {
        val sampleRate = 44100
        val chunkSamples = 882 // 20 ms
        val minBuf = AudioTrack.getMinBufferSize(
            sampleRate,
            AudioFormat.CHANNEL_OUT_MONO,
            AudioFormat.ENCODING_PCM_16BIT,
        )
        val bufferBytes = maxOf(minBuf, chunkSamples * 2 * 3)
        var track: AudioTrack? = null
        try {
            val attrs = AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                .build()
            val format = AudioFormat.Builder()
                .setSampleRate(sampleRate)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build()
            track = AudioTrack.Builder()
                .setAudioAttributes(attrs)
                .setAudioFormat(format)
                .setBufferSizeInBytes(bufferBytes)
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
            track.play()

            val chunk = ShortArray(chunkSamples)
            val twoPi = 2.0 * PI
            val maxAmplitude = 0.20 * Short.MAX_VALUE
            var currentFreq = initialHz
            var phase = 0.0
            var envelope = 0.0
            val envStep = 1.0 / (sampleRate * 0.020) // 20 ms smooth fade-in / fade-out
            val glideAlpha = 0.00055 // smooth portamento across level jumps

            while (true) {
                val keepPlaying = antennaToneActive && gen == antennaToneGeneration.get()
                val targetFreq = antennaToneTargetHz
                var anyAudible = false
                for (i in 0 until chunkSamples) {
                    currentFreq += (targetFreq - currentFreq) * glideAlpha
                    if (keepPlaying) {
                        if (envelope < 1.0) {
                            envelope = (envelope + envStep).coerceAtMost(1.0)
                        }
                    } else {
                        if (envelope > 0.0) {
                            envelope = (envelope - envStep).coerceAtLeast(0.0)
                        }
                    }
                    if (envelope > 0.0) anyAudible = true
                    phase += twoPi * currentFreq / sampleRate
                    if (phase >= twoPi) phase -= twoPi
                    val sample = (sin(phase) * envelope * maxAmplitude)
                        .toInt()
                        .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                    chunk[i] = sample.toShort()
                }
                val written = track.write(chunk, 0, chunkSamples)
                if (written < 0) break
                if (!keepPlaying && !anyAudible) break
            }
        } catch (_: Exception) {
        } finally {
            try {
                track?.stop()
            } catch (_: Exception) {
            }
            try {
                track?.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun launcherIconAliases(): Map<String, String> = mapOf(
        "katte" to "com.markun.tmhb.IconKatte",
        "new" to "com.markun.tmhb.IconNew",
        "illustration" to "com.markun.tmhb.IconIllustration",
        "legacy" to "com.markun.tmhb.IconLegacy",
    )

    private fun launcherIconState(): List<String> {
        if (isTvDevice()) return listOf("katte")
        return launcherIconAliases().entries.mapNotNull { (id, className) ->
            val setting = packageManager.getComponentEnabledSetting(
                ComponentName(packageName, className),
            )
            val enabled = when (setting) {
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT -> id == "katte"
                else -> false
            }
            if (enabled) id else null
        }
    }

    private fun setLauncherIcon(iconId: String?): Boolean {
        if (isTvDevice()) return false
        val aliases = launcherIconAliases()
        val target = aliases[iconId] ?: return false
        return try {
            // Enable the target first so an interrupted switch cannot leave
            // the app without any launcher entry, then disable the others.
            packageManager.setComponentEnabledSetting(
                ComponentName(packageName, target),
                PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                PackageManager.DONT_KILL_APP,
            )
            for ((_, className) in aliases) {
                if (className == target) continue
                packageManager.setComponentEnabledSetting(
                    ComponentName(packageName, className),
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
            launcherIconState() == listOf(iconId)
        } catch (_: Exception) {
            false
        }
    }

    companion object {
        private const val MULTICAST_LOCK_CHANNEL = "com.markun.tmhb/multicast_lock"
        private const val WAKELOCK_CHANNEL = "com.markun.tmhb/wakelock"
        private const val SHARE_FILES_CHANNEL = "com.markun.tmhb/share_files"
        private const val AKE_SOCKET_CHANNEL = "com.markun.tmhb/ake_socket"
        private const val AKE_SOCKET_EVENTS_CHANNEL = "com.markun.tmhb/ake_socket_events"
        private const val FIRETV_HELPER_CHANNEL = "com.markun.tmhb/firetv_helper"
        private const val PIP_CHANNEL = "com.markun.tmhb/pip"
        private const val PIP_EVENTS_CHANNEL = "com.markun.tmhb/pip_events"
        private const val EXTERNAL_BROWSER_CHANNEL = "com.markun.tmhb/external_browser"
        private const val LOG_EXPORT_CHANNEL = "com.markun.tmhb/log_export"
        private const val APP_ICON_CHANNEL = "com.markun.tmhb/app_icon"
        private const val NASNE_HEALTH_MONITOR_CHANNEL = "com.markun.tmhb/nasne_health_monitor"
        private const val TAILSCALE_PACKAGE = "com.tailscale.ipn"
        private const val STORAGE_PERMISSION_REQUEST_CODE = 1001
        private const val MANAGE_STORAGE_REQUEST_CODE = 1002
        private const val LOG_EXPORT_PERMISSION_REQUEST_CODE = 1003
        private const val NOTIFICATION_PERMISSION_REQUEST_CODE = 1004
        private const val LOG_EXPORT_DIRECTORY_NAME = "tmhb-log"
        private const val MAX_CREDENTIAL_FILE_BYTES = 1_048_576L
        private const val MAX_CREDENTIAL_CANDIDATES = 100
    }
}

/// fcntl(2) via JNI (libtmhb_fcntl). android.system.Os.fcntlInt only
/// exists on API 30+, and calling it on an older device kills the
/// calling thread with NoSuchMethodError — the AKE socket connects on
/// a worker thread at the start of playback, so playback crashed on
/// API 29 (and on every API below 30) devices. The native call has
/// the exact semantics of Os.fcntlInt on every API level, so there is
/// a single code path: it returns the fcntl(2) result, or -errno on
/// failure, which is converted to ErrnoException here just like Os.
private object FcntlCompat {
    init {
        System.loadLibrary("tmhb_fcntl")
    }

    private external fun nativeFcntlInt(fd: FileDescriptor, cmd: Int, arg: Int): Int
    private external fun nativeSetsockoptInt(
        fd: FileDescriptor,
        level: Int,
        option: Int,
        value: Int,
    ): Int

    fun fcntlInt(fd: FileDescriptor, cmd: Int, arg: Int): Int {
        val result = nativeFcntlInt(fd, cmd, arg)
        if (result < 0) throw ErrnoException("fcntl", -result)
        return result
    }

    fun setsockoptInt(fd: FileDescriptor, level: Int, option: Int, value: Int) {
        val result = nativeSetsockoptInt(fd, level, option, value)
        if (result < 0) throw ErrnoException("setsockopt", -result)
    }
}

/// One native AKE socket (plan 28): a BSD socket with IP TTL 3 and
/// TCP_NODELAY set via setsockopt before connect (the DTCP-IP
/// proximity requirement the reference client implements), with
/// blocking I/O on worker threads afterwards.
private class AkeSocketConnection(
    private val id: Int,
    private val emit: (Map<String, Any?>) -> Unit,
    private val onClosed: (Int) -> Unit,
) {
    private val closeLock = Any()
    private var fd: FileDescriptor? = null
    private var input: FileInputStream? = null
    private var output: FileOutputStream? = null

    @Volatile
    private var closed = false

    fun connect(host: String, port: Int, timeoutMs: Int) {
        val descriptor = Os.socket(OsConstants.AF_INET, OsConstants.SOCK_STREAM, 0)
        try {
            FcntlCompat.setsockoptInt(descriptor, OsConstants.IPPROTO_IP, OsConstants.IP_TTL, 3)
            FcntlCompat.setsockoptInt(descriptor, OsConstants.IPPROTO_TCP, OsConstants.TCP_NODELAY, 1)
            val address = InetAddress.getByName(host)
            val flags = FcntlCompat.fcntlInt(descriptor, OsConstants.F_GETFL, 0)
            FcntlCompat.fcntlInt(descriptor, OsConstants.F_SETFL, flags or OsConstants.O_NONBLOCK)
            var inProgress = false
            try {
                Os.connect(descriptor, address, port)
            } catch (e: ErrnoException) {
                if (e.errno != OsConstants.EINPROGRESS) throw e
                inProgress = true
            }
            if (inProgress) {
                val pollFd = StructPollfd().apply {
                    fd = descriptor
                    events = OsConstants.POLLOUT.toShort()
                }
                val ready = Os.poll(arrayOf(pollFd), timeoutMs)
                if (ready <= 0) {
                    throw ErrnoException("connect", OsConstants.ETIMEDOUT)
                }
                // A failed connect also reports writable; confirm
                // the peer exists (throws ENOTCONN otherwise).
                // (android.system.Os has no public getsockoptInt in
                // the SDK stubs, hence getpeername.)
                Os.getpeername(descriptor)
            }
            FcntlCompat.fcntlInt(descriptor, OsConstants.F_SETFL, flags)
        } catch (e: Exception) {
            try {
                Os.close(descriptor)
            } catch (_: Exception) {
            }
            throw e
        }
        fd = descriptor
        input = FileInputStream(descriptor)
        output = FileOutputStream(descriptor)
        Thread { readLoop() }.apply { isDaemon = true }.start()
    }

    private fun readLoop() {
        val buffer = ByteArray(16384)
        try {
            while (!closed) {
                val count = input?.read(buffer) ?: -1
                if (count > 0) {
                    emit(
                        mapOf(
                            "id" to id,
                            "kind" to "data",
                            "data" to buffer.copyOf(count),
                        ),
                    )
                } else if (count < 0) {
                    if (!closed) emit(mapOf("id" to id, "kind" to "done"))
                    return
                }
            }
        } catch (e: Exception) {
            if (!closed) {
                emit(
                    mapOf(
                        "id" to id,
                        "kind" to "error",
                        "message" to (e.message ?: "socket error"),
                    ),
                )
            }
        } finally {
            onClosed(id)
            close()
        }
    }

    fun send(data: ByteArray) {
        if (closed) return
        val out = output ?: return
        synchronized(out) {
            if (closed) return
            try {
                out.write(data)
                out.flush()
            } catch (e: Exception) {
                if (!closed) {
                    emit(
                        mapOf(
                            "id" to id,
                            "kind" to "error",
                            "message" to (e.message ?: "send failed"),
                        ),
                    )
                }
            }
        }
    }

    fun close() {
        val inStream: FileInputStream?
        val outStream: FileOutputStream?
        val descriptor: FileDescriptor?
        synchronized(closeLock) {
            closed = true
            inStream = input
            outStream = output
            descriptor = fd
            input = null
            output = null
            fd = null
        }
        // Close streams & OS fd idempotently so peer FIN never leaves
        // the DTCP-IP AKE socket sitting in CLOSE-WAIT.
        try {
            inStream?.close()
        } catch (_: Exception) {
        }
        try {
            outStream?.close()
        } catch (_: Exception) {
        }
        if (descriptor != null) {
            try {
                Os.shutdown(descriptor, OsConstants.SHUT_RDWR)
            } catch (_: Exception) {
            }
            try {
                Os.close(descriptor)
            } catch (_: Exception) {
            }
        }
    }
}
