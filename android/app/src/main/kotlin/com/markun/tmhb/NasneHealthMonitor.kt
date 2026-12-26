package com.markun.tmhb

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.UiModeManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.media.AudioAttributes
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.Base64
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger

internal object NasneMonitorConstants {
    const val ACTION_CHECK = "com.markun.tmhb.ACTION_NASNE_HEALTH_CHECK"
    const val CONFIG_FILE_NAME = "nasne_monitor_config.json"
    const val STATE_FILE_NAME = "nasne_monitor_state.json"
    const val LEGACY_CHANNEL_ID = "nasne_health_monitor"
    const val LEGACY_ALERT_CHANNEL_ID_V2 = "nasne_health_monitor_alert_v2"
    const val LEGACY_RECOVERY_CHANNEL_ID_V2 = "nasne_health_monitor_recovery_v2"
    const val ALERT_CHANNEL_ID = "nasne_health_monitor_alert_v3"
    const val RECOVERY_CHANNEL_ID = "nasne_health_monitor_recovery_v3"
    const val STATUS_CHANNEL_ID = "nasne_health_monitor_status"
    const val STATUS_NOTIFICATION_ID = 4299
    const val EXTRA_OPEN_ROUTE = "open_route"
    const val ROUTE_ANTENNA_MONITOR = "antenna_monitor"
    const val ROUTE_HEALTH_MONITOR = "health_monitor"
}

class NasneMonitorReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED) {
            NasneMonitorScheduler.sync(context.applicationContext)
            return
        }
        if (action != NasneMonitorConstants.ACTION_CHECK) return

        val pendingResult = goAsync()
        executor.execute {
            val appCtx = context.applicationContext
            try {
                NasneHealthMonitorRunner.runOnce(appCtx)
            } catch (_: Throwable) {
            } finally {
                try {
                    NasneMonitorScheduler.sync(appCtx)
                } catch (_: Throwable) {
                }
                pendingResult.finish()
            }
        }
    }

    companion object {
        private val executor = Executors.newSingleThreadExecutor()
    }
}

object NasneMonitorScheduler {
    private const val REQUEST_CODE = 4201

    private fun buildPendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, NasneMonitorReceiver::class.java).apply {
            action = NasneMonitorConstants.ACTION_CHECK
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
    }

    internal fun isTvDevice(context: Context): Boolean = try {
        val uiMode = context.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        uiMode?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
    } catch (_: Exception) {
        false
    }

    fun sync(context: Context) {
        val am = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager ?: return
        val pi = buildPendingIntent(context)
        if (isTvDevice(context)) {
            am.cancel(pi)
            NasneHealthMonitorRunner.cancelAlertNotifications(context)
            NasneHealthMonitorRunner.syncOngoingStatusNotification(context)
            return
        }
        NasneHealthMonitorRunner.ensureNotificationChannels(context)
        val config = NasneHealthMonitorRunner.readConfig(context)
        if (config == null || !config.optBoolean("enabled", false)) {
            am.cancel(pi)
            NasneHealthMonitorRunner.cancelAlertNotifications(context)
            NasneHealthMonitorRunner.syncOngoingStatusNotification(context)
            return
        }
        val intervalMinutes = config.optInt("intervalMinutes", 15).coerceIn(5, 60)
        val triggerAt = SystemClock.elapsedRealtime() + intervalMinutes * 60_000L
        am.setAndAllowWhileIdle(AlarmManager.ELAPSED_REALTIME_WAKEUP, triggerAt, pi)
        NasneHealthMonitorRunner.syncOngoingStatusNotification(context)
    }
}

object NasneHealthMonitorRunner {
    private val notificationIdSeq = AtomicInteger(5000)
    private val postedAlertNotificationIds = java.util.concurrent.ConcurrentHashMap.newKeySet<Int>()

    /// Cancels all posted health-monitor alert/recovery notifications while
    /// keeping the silent ongoing status notification intact, so launcher
    /// badges do not linger after opening the app or disabling monitoring.
    fun cancelAlertNotifications(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            try {
                for (sbn in nm.activeNotifications) {
                    if (sbn.id == NasneMonitorConstants.STATUS_NOTIFICATION_ID) continue
                    val channelId = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        sbn.notification.channelId
                    } else {
                        null
                    }
                    val isMonitorChannel = channelId == null ||
                        channelId == NasneMonitorConstants.ALERT_CHANNEL_ID ||
                        channelId == NasneMonitorConstants.RECOVERY_CHANNEL_ID
                    if (isMonitorChannel) {
                        nm.cancel(sbn.tag, sbn.id)
                    }
                }
            } catch (_: Exception) {
            }
        }
        for (id in postedAlertNotificationIds.toList()) {
            nm.cancel(id)
            postedAlertNotificationIds.remove(id)
        }
    }

    private fun flutterStoreDir(context: Context): File =
        context.getDir("flutter", Context.MODE_PRIVATE)

    fun readConfig(context: Context): JSONObject? {
        return try {
            val file = File(flutterStoreDir(context), NasneMonitorConstants.CONFIG_FILE_NAME)
            if (!file.exists()) return null
            val text = file.readText(Charsets.UTF_8).trim()
            if (text.isEmpty()) return null
            JSONObject(text)
        } catch (_: Exception) {
            null
        }
    }

    private fun readState(context: Context): JSONObject {
        return try {
            val file = File(flutterStoreDir(context), NasneMonitorConstants.STATE_FILE_NAME)
            if (!file.exists()) return JSONObject()
            val text = file.readText(Charsets.UTF_8).trim()
            if (text.isEmpty()) return JSONObject()
            JSONObject(text)
        } catch (_: Exception) {
            JSONObject()
        }
    }

    private fun writeStateAtomically(context: Context, state: JSONObject) {
        try {
            val dir = flutterStoreDir(context)
            if (!dir.exists()) dir.mkdirs()
            val target = File(dir, NasneMonitorConstants.STATE_FILE_NAME)
            val tmp = File(dir, "${NasneMonitorConstants.STATE_FILE_NAME}.tmp")
            tmp.writeText(state.toString(), Charsets.UTF_8)
            tmp.renameTo(target)
        } catch (_: Exception) {
        }
    }

    private fun formatIsoUtc(millis: Long): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(Date(millis))
    }

    @Suppress("DEPRECATION")
    fun isNetworkConditionMet(context: Context, condition: String): Boolean {
        if (condition == "always") return true
        return try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return false
            val active = cm.activeNetwork?.let { cm.getNetworkCapabilities(it) }
            if (active != null && (
                    active.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        active.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                        active.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                    )
            ) {
                return true
            }
            cm.allNetworks.any { network ->
                val caps = cm.getNetworkCapabilities(network)
                caps != null && (
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                        caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN)
                    )
            }
        } catch (_: Exception) {
            false
        }
    }

    fun hasNotificationPermission(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun iconResForKind(kind: String): Int = when (kind) {
        "offline" -> R.drawable.ic_stat_nasne_offline
        "signal_poor", "warn" -> R.drawable.ic_stat_nasne_warn
        "online", "signal_good", "ok" -> R.drawable.ic_stat_nasne_ok
        else -> R.drawable.ic_stat_nasne_idle
    }

    private fun accentColorForKind(kind: String): Int? = when (kind) {
        "offline" -> 0xFFC62828.toInt()
        "signal_poor", "warn" -> 0xFFE65100.toInt()
        else -> null // Normal/idle/recovery uses Android system default monochrome white.
    }

    private fun isAlertKind(kind: String): Boolean =
        kind == "offline" || kind == "signal_poor" || kind == "warn"

    private fun soundUriForKind(context: Context, kind: String): Uri {
        val resId = if (isAlertKind(kind)) {
            R.raw.nasne_alert_warning
        } else {
            R.raw.nasne_alert_recovery
        }
        return Uri.parse("android.resource://${context.packageName}/$resId")
    }

    private fun notificationAudioAttributes(): AudioAttributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    fun ensureNotificationChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        nm.deleteNotificationChannel(NasneMonitorConstants.LEGACY_CHANNEL_ID)
        nm.deleteNotificationChannel(NasneMonitorConstants.LEGACY_ALERT_CHANNEL_ID_V2)
        nm.deleteNotificationChannel(NasneMonitorConstants.LEGACY_RECOVERY_CHANNEL_ID_V2)
        val audioAttrs = notificationAudioAttributes()

        if (nm.getNotificationChannel(NasneMonitorConstants.ALERT_CHANNEL_ID) == null) {
            val alertCh = NotificationChannel(
                NasneMonitorConstants.ALERT_CHANNEL_ID,
                "nasne 異常・警告（切断・電波低下）",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "nasne の切断やアンテナ受信低下を検知したときに警告音で通知します"
                setSound(soundUriForKind(context, "warn"), audioAttrs)
                enableVibration(true)
                vibrationPattern = longArrayOf(0L, 220L, 120L, 260L)
                setShowBadge(false)
            }
            nm.createNotificationChannel(alertCh)
        }

        if (nm.getNotificationChannel(NasneMonitorConstants.RECOVERY_CHANNEL_ID) == null) {
            val recoveryCh = NotificationChannel(
                NasneMonitorConstants.RECOVERY_CHANNEL_ID,
                "nasne 復帰・正常",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "nasne の接続復帰や受信回復を通知します"
                setSound(soundUriForKind(context, "ok"), audioAttrs)
                enableVibration(true)
                vibrationPattern = longArrayOf(0L, 120L)
                setShowBadge(false)
            }
            nm.createNotificationChannel(recoveryCh)
        }
    }

    fun showNotification(
        context: Context,
        title: String,
        body: String,
        kind: String = "info",
        host: String = "",
    ) {
        if (!hasNotificationPermission(context)) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        ensureNotificationChannels(context)
        val isAlert = isAlertKind(kind)
        val channelId = if (isAlert) {
            NasneMonitorConstants.ALERT_CHANNEL_ID
        } else {
            NasneMonitorConstants.RECOVERY_CHANNEL_ID
        }

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(NasneMonitorConstants.EXTRA_OPEN_ROUTE, NasneMonitorConstants.ROUTE_ANTENNA_MONITOR)
            if (host.isNotEmpty()) {
                putExtra("host", host)
            }
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val contentIntent = PendingIntent.getActivity(context, 4202, launchIntent, piFlags)

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, channelId)
        } else {
            Notification.Builder(context).apply {
                setSound(soundUriForKind(context, kind), notificationAudioAttributes())
                setPriority(Notification.PRIORITY_HIGH)
                setVibrate(
                    if (isAlert) longArrayOf(0L, 220L, 120L, 260L) else longArrayOf(0L, 120L),
                )
            }
        }
        builder
            .setSmallIcon(iconResForKind(kind))
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(contentIntent)
        accentColorForKind(kind)?.let { builder.setColor(it) }

        val stableId = if (host.isNotEmpty()) {
            (host.hashCode() xor kind.hashCode()) and 0x7fffffff
        } else {
            notificationIdSeq.incrementAndGet()
        }
        // When emitting a recovery notification for a host, clear any prior
        // alert notification for the same host so stale alerts do not stack.
        if (!isAlert && host.isNotEmpty()) {
            for (alertKind in listOf("offline", "warn", "poor", "alert")) {
                val oldId = (host.hashCode() xor alertKind.hashCode()) and 0x7fffffff
                nm.cancel(oldId)
                postedAlertNotificationIds.remove(oldId)
            }
        }
        postedAlertNotificationIds.add(stableId)
        nm.notify(stableId, builder.build())
    }

    fun syncOngoingStatusNotification(context: Context) {
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return
        val config = readConfig(context)
        if (NasneMonitorScheduler.isTvDevice(context) ||
            config == null ||
            !config.optBoolean("enabled", false) ||
            !config.optBoolean("showOngoingStatusNotification", true) ||
            !hasNotificationPermission(context)
        ) {
            nm.cancel(NasneMonitorConstants.STATUS_NOTIFICATION_ID)
            return
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val existing = nm.getNotificationChannel(NasneMonitorConstants.STATUS_CHANNEL_ID)
            if (existing == null) {
                val ch = NotificationChannel(
                    NasneMonitorConstants.STATUS_CHANNEL_ID,
                    "nasne 監視ステータス（常駐）",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply {
                    description = "定期監視が有効であることをステータスバーにサイレント表示します"
                    setShowBadge(false)
                }
                nm.createNotificationChannel(ch)
            }
        }

        val interval = config.optInt("intervalMinutes", 15).coerceIn(5, 60)
        val state = readState(context)
        val hosts = state.optJSONArray("hosts") ?: JSONArray()
        var anyOffline = false
        var anySignalPoor = false
        var anyOnline = false
        var onlineCount = 0
        var totalHosts = 0
        for (i in 0 until hosts.length()) {
            val h = hosts.optJSONObject(i) ?: continue
            totalHosts++
            when (h.optString("networkStatus", "unknown")) {
                "offline" -> anyOffline = true
                "online" -> {
                    anyOnline = true
                    onlineCount++
                }
            }
            if (h.optString("signalStatus", "unknown") == "poor") {
                anySignalPoor = true
            }
        }

        val skippedReason = state.optString("lastSkippedReason", "").trim()
        val lastRunIso = state.optString("lastRunAt", "").trim()
        val lastTimeLabel = parseIsoTimestampMs(lastRunIso)?.let { ms ->
            SimpleDateFormat("HH:mm", Locale.getDefault()).format(Date(ms))
        }

        val kind: String
        val title: String
        val statusLabel: String
        when {
            anyOffline -> {
                kind = "offline"
                title = "nasne 監視中（切断あり）"
                statusLabel = "切断検知"
            }
            anySignalPoor -> {
                kind = "warn"
                title = "nasne 監視中（電波低下）"
                statusLabel = "受信レベル低下"
            }
            anyOnline -> {
                kind = "ok"
                title = "nasne 監視中（正常）"
                statusLabel = if (totalHosts > 1) "$onlineCount/${totalHosts}台 接続中" else "接続中"
            }
            else -> {
                kind = "idle"
                title = "nasne 監視中"
                statusLabel = if (skippedReason.isNotEmpty()) skippedReason else "初回確認待ち"
            }
        }

        val parts = mutableListOf("${interval}分間隔", statusLabel)
        if (lastTimeLabel != null) {
            parts.add("${lastTimeLabel}確認")
        }
        val body = parts.joinToString("・")

        val launchIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(NasneMonitorConstants.EXTRA_OPEN_ROUTE, NasneMonitorConstants.ROUTE_HEALTH_MONITOR)
        }
        val piFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val contentIntent = PendingIntent.getActivity(context, 4203, launchIntent, piFlags)

        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(context, NasneMonitorConstants.STATUS_CHANNEL_ID)
        } else {
            Notification.Builder(context)
        }
        builder
            .setSmallIcon(iconResForKind(kind))
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setContentIntent(contentIntent)
        accentColorForKind(kind)?.let { builder.setColor(it) }

        nm.notify(NasneMonitorConstants.STATUS_NOTIFICATION_ID, builder.build())
    }

    fun showTestNotification(context: Context, kind: String = "ok") {
        if (isAlertKind(kind)) {
            showNotification(
                context = context,
                title = "nasne 定期監視テスト（警告）",
                body = "切断・受信低下時の警告通知は正常に動作しています。",
                kind = "warn",
                host = "test_warn",
            )
        } else {
            showNotification(
                context = context,
                title = "nasne 定期監視テスト（正常）",
                body = "接続復帰・受信回復時の通知は正常に動作しています。",
                kind = "ok",
                host = "test_ok",
            )
        }
    }

    fun runOnce(context: Context) {
        val config = readConfig(context) ?: return
        if (!config.optBoolean("enabled", false)) return

        val nowMs = System.currentTimeMillis()
        val nowIso = formatIsoUtc(nowMs)
        val prevState = readState(context)

        val condition = config.optString("networkCondition", "wifiOrVpnOnly")
        if (!isNetworkConditionMet(context, condition)) {
            prevState.put("lastRunAt", nowIso)
            prevState.put("lastSkippedReason", "Wi-Fi / VPN 未接続のためスキップ")
            writeStateAtomically(context, prevState)
            syncOngoingStatusNotification(context)
            return
        }

        val monitorNetwork = config.optBoolean("monitorNetwork", true)
        val failureThreshold = config.optInt("failureThreshold", 2).coerceIn(1, 5)
        val notifyOnRecovery = config.optBoolean("notifyOnRecovery", true)
        val monitorSignal = config.optBoolean("monitorSignal", false)
        val signalBType = config.optInt("signalBroadcastingType", 2)
        val signalPhysVal = config.optString("signalPhysicalValue", "").trim()
        val signalPhysLabel = config.optString("signalPhysicalLabel", "").trim()
        val signalMinLevel = config.optInt("signalMinLevel", if (signalBType == 2) 38 else 25)
        val targets = config.optJSONArray("targets") ?: JSONArray()

        val prevHostMap = mutableMapOf<String, JSONObject>()
        val prevHostsArr = prevState.optJSONArray("hosts") ?: JSONArray()
        for (i in 0 until prevHostsArr.length()) {
            val h = prevHostsArr.optJSONObject(i) ?: continue
            val host = h.optString("host", "")
            if (host.isNotEmpty()) prevHostMap[host] = h
        }

        val nextHosts = JSONArray()
        val newEvents = mutableListOf<JSONObject>()

        fun emitAlert(host: String, name: String, kind: String, title: String, body: String) {
            showNotification(context, title, body, kind = kind, host = host)
            newEvents.add(
                JSONObject().apply {
                    put("at", nowIso)
                    put("host", host)
                    put("friendlyName", name)
                    put("kind", kind)
                    put("title", title)
                    put("body", body)
                },
            )
        }

        for (i in 0 until targets.length()) {
            val target = targets.optJSONObject(i) ?: continue
            if (!target.optBoolean("enabled", true)) continue
            val host = target.optString("host", "").trim()
            if (host.isEmpty()) continue
            val friendlyName = target.optString("friendlyName", host)
            val macAddr = target.optString("macAddr", "")
            val prev = prevHostMap[host] ?: JSONObject()

            val prevNetStatus = prev.optString("networkStatus", "unknown")
            val prevFailures = prev.optInt("consecutiveFailures", 0)
            val prevSignalStatus = prev.optString("signalStatus", "unknown")

            val t0 = SystemClock.elapsedRealtime()
            val boxStatus = httpGetJson("http://$host:64210/status/boxStatusListGet", 4000)
            val rttMs = (SystemClock.elapsedRealtime() - t0).toInt()

            if (boxStatus == null) {
                val nextFailures = prevFailures + 1
                var nextNetStatus = prevNetStatus
                if (monitorNetwork && nextFailures >= failureThreshold && prevNetStatus != "offline") {
                    nextNetStatus = "offline"
                    emitAlert(
                        host,
                        friendlyName,
                        "offline",
                        "$friendlyName と切断されました",
                        "$host への応答がありません（${nextFailures}回連続失敗）",
                    )
                }
                nextHosts.put(
                    JSONObject().apply {
                        put("host", host)
                        put("friendlyName", friendlyName)
                        put("networkStatus", nextNetStatus)
                        put("consecutiveFailures", nextFailures)
                        if (prev.has("lastRttMs") && !prev.isNull("lastRttMs")) {
                            put("lastRttMs", prev.optInt("lastRttMs"))
                        }
                        put("signalStatus", prevSignalStatus)
                        if (prev.has("lastAntennaLevel") && !prev.isNull("lastAntennaLevel")) {
                            put("lastAntennaLevel", prev.optInt("lastAntennaLevel"))
                        }
                        if (prev.has("lastDbuv") && !prev.isNull("lastDbuv")) {
                            put("lastDbuv", prev.optDouble("lastDbuv"))
                        }
                        if (prev.has("lastBer") && !prev.isNull("lastBer")) {
                            put("lastBer", prev.optDouble("lastBer"))
                        }
                        if (monitorSignal) put("lastSkipReason", "通信不可のためスキップ")
                        put("lastCheckedAt", nowIso)
                    },
                )
                continue
            }

            var nextNetStatus = prevNetStatus
            if (monitorNetwork) {
                if (prevNetStatus == "offline" && notifyOnRecovery) {
                    emitAlert(
                        host,
                        friendlyName,
                        "online",
                        "$friendlyName の接続が復帰しました",
                        "$host との通信が回復しました（応答 ${rttMs}ms）",
                    )
                }
                nextNetStatus = "online"
            }

            var nextSignalStatus = prevSignalStatus
            var nextLevel: Int? = if (prev.has("lastAntennaLevel") && !prev.isNull("lastAntennaLevel")) {
                prev.optInt("lastAntennaLevel")
            } else {
                null
            }
            var nextDbuv: Double? = if (prev.has("lastDbuv") && !prev.isNull("lastDbuv")) {
                prev.optDouble("lastDbuv")
            } else {
                null
            }
            var nextBer: Double? = if (prev.has("lastBer") && !prev.isNull("lastBer")) {
                prev.optDouble("lastBer")
            } else {
                null
            }
            var skipReason: String? = null

            val pin = derivePin(macAddr)
            if (monitorSignal && signalPhysVal.isNotEmpty() && pin != null) {
                val guardReason = checkSpotGuard(host, boxStatus, nowMs)
                if (guardReason != null) {
                    nextSignalStatus = "skipped"
                    skipReason = guardReason
                } else {
                    val reading = runSpotSignal(host, pin, signalBType, signalPhysVal)
                    if (reading == null) {
                        nextSignalStatus = "skipped"
                        skipReason = "受信レベル取得失敗"
                    } else {
                        nextLevel = reading.level
                        nextDbuv = reading.strength?.let { (it / 100.0) + 108.75 }
                        nextBer = reading.ber
                        val berVal = reading.ber
                        val isPoor = reading.level <= signalMinLevel || (berVal != null && berVal >= 1e-3)
                        val label = signalPhysLabel.ifEmpty {
                            if (signalBType == 2) "UHF $signalPhysVal"
                            else "${if (signalBType == 3) "BS" else "CS"} TP $signalPhysVal"
                        }
                        val dbuvText = nextDbuv?.let { String.format(Locale.US, " / 約%.1fdBμV", it) } ?: ""
                        val berText = berVal?.let {
                            if (it <= 0.0) " / BER 0.00E+0"
                            else " / BER ${String.format(Locale.US, "%.2E", it)}"
                        } ?: ""

                        if (isPoor) {
                            if (prevSignalStatus != "poor") {
                                emitAlert(
                                    host,
                                    friendlyName,
                                    "signal_poor",
                                    "$friendlyName のアンテナ受信が低下",
                                    "$label: Lv ${reading.level}$dbuvText$berText",
                                )
                            }
                            nextSignalStatus = "poor"
                        } else {
                            if (prevSignalStatus == "poor" && notifyOnRecovery) {
                                emitAlert(
                                    host,
                                    friendlyName,
                                    "signal_good",
                                    "$friendlyName のアンテナ受信が回復",
                                    "$label: Lv ${reading.level}$dbuvText$berText",
                                )
                            }
                            nextSignalStatus = "good"
                        }
                    }
                }
            }

            nextHosts.put(
                JSONObject().apply {
                    put("host", host)
                    put("friendlyName", friendlyName)
                    put("networkStatus", nextNetStatus)
                    put("consecutiveFailures", 0)
                    put("lastRttMs", rttMs)
                    put("signalStatus", nextSignalStatus)
                    if (nextLevel != null) put("lastAntennaLevel", nextLevel)
                    if (nextDbuv != null) put("lastDbuv", nextDbuv)
                    if (nextBer != null) put("lastBer", nextBer)
                    if (skipReason != null) put("lastSkipReason", skipReason)
                    put("lastCheckedAt", nowIso)
                },
            )
        }

        val mergedEvents = JSONArray()
        for (ev in newEvents) {
            mergedEvents.put(ev)
        }
        val oldEvents = prevState.optJSONArray("events") ?: JSONArray()
        for (i in 0 until oldEvents.length()) {
            if (mergedEvents.length() >= 30) break
            val item = oldEvents.optJSONObject(i) ?: continue
            mergedEvents.put(item)
        }

        val nextState = JSONObject().apply {
            put("hosts", nextHosts)
            put("events", mergedEvents)
            put("lastRunAt", nowIso)
            put("lastSkippedReason", JSONObject.NULL)
        }
        writeStateAtomically(context, nextState)
        syncOngoingStatusNotification(context)
    }

    private fun checkSpotGuard(host: String, boxStatus: JSONObject, nowMs: Long): String? {
        val bcas = boxStatus.optJSONObject("BCASCardInsertStatus")
        if (bcas != null && bcas.has("status") && bcas.optInt("status", 1) != 1) {
            return "B-CASカード未認識"
        }
        val timer = boxStatus.optJSONObject("tvTimerInfoStatus")
        if (timer != null) {
            val nowId = timer.optString("nowId", "").trim()
            if (nowId.isNotEmpty()) return "録画中のためスキップ"
        }
        val clients = httpGetJson("http://$host:64210/status/dtcpipClientListGet", 3000)
        if (clients != null && clients.optInt("number", 0) > 0) {
            return "他端末視聴中のためスキップ"
        }
        val nextId = timer?.optString("nextId", "")?.trim().orEmpty()
        if (nextId.isNotEmpty()) {
            val soonestStartMs = fetchEarliestScheduleStartMs(host)
            if (soonestStartMs != null) {
                val diff = soonestStartMs - nowMs
                if (diff in -30_000L..180_000L) {
                    return "録画予約開始直前のためスキップ"
                }
            }
        }
        return null
    }

    private fun fetchEarliestScheduleStartMs(host: String): Long? {
        return try {
            val soapBody = """<?xml version="1.0" encoding="utf-8"?>
<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
  <s:Body>
    <u:X_GetRecordScheduleList xmlns:u="urn:schemas-xsrs-org:service:X_ScheduledRecording:2">
      <SearchCriteria></SearchCriteria>
      <Filter>*</Filter>
      <StartingIndex>0</StartingIndex>
      <RequestedCount>5</RequestedCount>
      <SortCriteria></SortCriteria>
    </u:X_GetRecordScheduleList>
  </s:Body>
</s:Envelope>"""
            val conn = (URL("http://$host:64230/XSRS").openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 3000
                readTimeout = 3000
                doOutput = true
                setRequestProperty("Content-Type", "text/xml; charset=\"utf-8\"")
                setRequestProperty(
                    "SOAPAction",
                    "\"urn:schemas-xsrs-org:service:X_ScheduledRecording:2#X_GetRecordScheduleList\"",
                )
            }
            conn.outputStream.use { it.write(soapBody.toByteArray(Charsets.UTF_8)) }
            if (conn.responseCode != 200) {
                conn.disconnect()
                return null
            }
            val xml = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            conn.disconnect()
            val decoded = xml
                .replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&amp;", "&")
            val regex = Regex("<scheduledStartDateTime>([^<]+)</scheduledStartDateTime>")
            var earliest: Long? = null
            for (m in regex.findAll(decoded)) {
                val ms = parseIsoTimestampMs(m.groupValues[1].trim()) ?: continue
                if (earliest == null || ms < earliest) earliest = ms
            }
            earliest
        } catch (_: Exception) {
            null
        }
    }

    private fun parseIsoTimestampMs(iso: String): Long? {
        val m = Regex(
            """^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:Z|([+-])(\d{2}):(\d{2}))?$""",
        ).matchEntire(iso) ?: return null
        val cal = Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        cal.clear()
        cal.set(
            m.groupValues[1].toInt(),
            m.groupValues[2].toInt() - 1,
            m.groupValues[3].toInt(),
            m.groupValues[4].toInt(),
            m.groupValues[5].toInt(),
            m.groupValues[6].toInt(),
        )
        var utcMs = cal.timeInMillis
        val sign = m.groupValues[7]
        if (sign.isNotEmpty()) {
            val offH = m.groupValues[8].toInt()
            val offM = m.groupValues[9].toInt()
            val offMs = ((offH * 60) + offM) * 60_000L
            utcMs += if (sign == "+") -offMs else offMs
        }
        return utcMs
    }

    private data class SpotReading(val level: Int, val ber: Double?, val strength: Int?)

    private fun runSpotSignal(
        host: String,
        pin: String,
        bType: Int,
        physicalValue: String,
    ): SpotReading? {
        val paramKey = if (bType == 2) "freqChannelNo" else "tp"
        val encodedVal = URLEncoder.encode(physicalValue, "UTF-8")
        val formBody = "broadcastingType=$bType&$paramKey=$encodedVal"
        var started = false
        return try {
            val startRes = httpPostAuthedJson(
                "http://$host:64210/status/channelPhysicalInfoGetStart",
                "/status/channelPhysicalInfoGetStart",
                formBody,
                pin,
            )
            if (startRes == null || startRes.optInt("errorcode", -1) != 0) {
                return null
            }
            started = true
            Thread.sleep(900)
            val info = httpGetJson(
                "http://$host:64210/status/channelPhysicalInfoGet?$formBody",
                4000,
            ) ?: return null
            if (info.optInt("errorcode", -1) != 0 || !info.has("antennaLevel")) {
                return null
            }
            val level = info.optInt("antennaLevel", -1)
            if (level < 0) return null
            val ber = if (info.has("BER") && !info.isNull("BER")) info.optDouble("BER") else null
            val strength = if (info.has("strength") && !info.isNull("strength")) {
                info.optInt("strength")
            } else {
                null
            }
            SpotReading(level, ber, strength)
        } catch (_: Exception) {
            null
        } finally {
            if (started) {
                try {
                    httpPostAuthedJson(
                        "http://$host:64210/status/channelPhysicalInfoGetStop",
                        "/status/channelPhysicalInfoGetStop",
                        formBody,
                        pin,
                    )
                } catch (_: Exception) {
                }
            }
        }
    }

    private fun derivePin(macAddr: String): String? {
        val stripped = macAddr.replace(":", "").trim()
        if (stripped.length < 12) return null
        return stripped.substring(6)
    }

    private fun computeToken(pin: String, path: String, body: String): String {
        val head = if (body.length > 256) body.substring(0, 256) else body
        val digest = MessageDigest.getInstance("SHA-1")
            .digest((pin + path + head).toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(digest, Base64.NO_WRAP)
    }

    private fun httpGetJson(urlStr: String, timeoutMs: Int): JSONObject? {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = timeoutMs
                readTimeout = timeoutMs
            }
            if (conn.responseCode != 200) return null
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val json = JSONObject(text)
            if (json.has("errorcode") && json.optInt("errorcode", 0) != 0) return null
            json
        } catch (_: Exception) {
            null
        } finally {
            conn?.disconnect()
        }
    }

    private fun httpPostAuthedJson(
        urlStr: String,
        path: String,
        body: String,
        pin: String,
    ): JSONObject? {
        var conn: HttpURLConnection? = null
        return try {
            conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
                requestMethod = "POST"
                connectTimeout = 4000
                readTimeout = 4000
                doOutput = true
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                setRequestProperty("X-DTVToken", computeToken(pin, path, body))
            }
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            if (conn.responseCode != 200) return null
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            JSONObject(text)
        } catch (_: Exception) {
            null
        } finally {
            conn?.disconnect()
        }
    }
}
