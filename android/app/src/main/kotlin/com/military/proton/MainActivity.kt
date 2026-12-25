package com.military.proton

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.provider.Telephony
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.Locale
import java.util.TimeZone

/**
 * Platform channel `com.military.proton/policy` — the single typed
 * contract defined in Dart `lib/foundation/constants.dart`.
 *
 * Policy: savePolicy{json,signed,nativeJson}, syncPolicy{json},
 * loadPolicy, clearDraftOnly (signed contract can never be cleared).
 * Status/permissions: getStatus, requestAccessibility,
 * requestNotificationAccess, requestUsageAccess, requestOverlay,
 * requestDeviceAdmin, requestBatteryExemption, requestExactAlarm,
 * requestNotifications.
 * Data: getLocation (last known coarse + timezone/offset/city, or
 * null), getUsageBreakdown, getBlockedNotificationCountToday,
 * getTamperEvents, clearTamperEvents.
 */
class MainActivity : FlutterActivity() {

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        AppShortcuts.capture(intent)
        AppShortcuts.publish(this)
    }

    override fun onActivityResult(
        requestCode: Int,
        resultCode: Int,
        data: Intent?,
    ) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7101 && resultCode == RESULT_OK) {
            InternetBlockVpnService.start(this)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        AppShortcuts.capture(intent)
        AppShortcuts.publish(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TamperQueue.checkForceStop(this)
        RearmWorker.schedule(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "savePolicy" -> {
                        val json = call.argument<String>("json")
                        val nativeJson = call.argument<String>("nativeJson")
                        val signed = call.argument<Boolean>("signed") ?: false
                        if (json == null || nativeJson == null) {
                            result.error(
                                "BAD_ARGUMENT",
                                "savePolicy requires json, signed and nativeJson",
                                null,
                            )
                        } else if (PolicyStore.save(this, json, nativeJson, signed)) {
                            WindowAlarmScheduler.reschedule(this)
                            RearmWorker.schedule(this)
                            result.success(null)
                        } else {
                            result.error(
                                "POLICY_REJECTED",
                                "native layer refused the policy document",
                                null,
                            )
                        }
                    }
                    "syncPolicy" -> {
                        val json = call.argument<String>("json")
                        if (json == null) {
                            result.error(
                                "BAD_ARGUMENT",
                                "syncPolicy requires the native projection json",
                                null,
                            )
                        } else if (PolicyStore.saveNative(this, json)) {
                            WindowAlarmScheduler.reschedule(this)
                            result.success(null)
                        } else {
                            result.error(
                                "POLICY_REJECTED",
                                "native layer refused the policy document",
                                null,
                            )
                        }
                    }
                    "loadPolicy" -> result.success(PolicyStore.loadJson(this))
                    "clearDraftOnly" -> {
                        if (PolicyStore.clearDraftOnly(this)) {
                            result.success(null)
                        } else {
                            result.error(
                                "CONTRACT_LOCKED",
                                "a signed contract cannot be cleared",
                                null,
                            )
                        }
                    }
                    "consumePendingShortcut" ->
                        result.success(AppShortcuts.consumePending())
                    "getStatus" -> result.success(status())
                    "getInternetBlock" -> result.success(
                        InternetBlockVpnService.running,
                    )
                    "startInternetBlock" -> {
                        val consent = VpnService.prepare(this)
                        if (consent != null) {
                            startActivityForResult(consent, 7101)
                            result.success(false)
                        } else {
                            InternetBlockVpnService.start(this)
                            result.success(true)
                        }
                    }
                    "stopInternetBlock" -> {
                        InternetBlockVpnService.stop(this)
                        result.success(null)
                    }
                    "requestAccessibility" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
                    "openAppInfo" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                                Uri.parse("package:$packageName"),
                            )
                        )
                        result.success(null)
                    }
                    "saveRestrictedSettingsConfirmed" -> result.success(
                        PolicyStore.saveBlob(
                            this, "restricted_settings",
                            call.argument<String>("json").orEmpty(),
                        )
                    )
                    "loadRestrictedSettingsConfirmed" -> result.success(
                        PolicyStore.loadBlob(this, "restricted_settings")
                    )
                    "requestNotificationAccess" -> {
                        startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                        result.success(null)
                    }
                    "requestUsageAccess" -> {
                        startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        result.success(null)
                    }
                    "requestOverlay" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                                Uri.parse("package:$packageName"),
                            )
                        )
                        result.success(null)
                    }
                    "requestDeviceAdmin" -> {
                        startActivity(DeviceAdminHelper.requestIntent(this))
                        result.success(null)
                    }
                    "requestBatteryExemption" -> {
                        startActivity(
                            Intent(
                                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:$packageName"),
                            )
                        )
                        result.success(null)
                    }
                    "requestExactAlarm" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val alarmManager = getSystemService(
                                Context.ALARM_SERVICE,
                            ) as AlarmManager
                            if (!alarmManager.canScheduleExactAlarms()) {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                                        Uri.parse("package:$packageName"),
                                    )
                                )
                            }
                        }
                        result.success(null)
                    }
                    "requestNotifications" -> {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(
                                Manifest.permission.POST_NOTIFICATIONS,
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            requestPermissions(
                                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                                REQUEST_NOTIFICATIONS,
                            )
                        } else {
                            startActivity(
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                    .putExtra(
                                        Settings.EXTRA_APP_PACKAGE, packageName,
                                    )
                            )
                        }
                        result.success(null)
                    }
                    "getLocation" -> fetchLocation(result)
                    "getInstalledApps" -> {
                        // Icon loading is heavy: off the main thread,
                        // reply back on it.
                        Thread {
                            val apps = installedApps()
                            Handler(Looper.getMainLooper()).post {
                                result.success(apps)
                            }
                        }.start()
                    }
                    "getUsageBreakdown" -> result.success(usageBreakdown())
                    "getBlockedNotificationCountToday" -> result.success(
                        BlockedNotificationCounter.todayCount(
                            this, PolicyStore.load(this),
                        )
                    )
                    "getScrollStats" -> result.success(
                        ScrollPlanState.stats(this, PolicyStore.load(this))
                    )
                    "getWalkedAwayStats" -> result.success(
                        DelayState.walkedAwayStats(
                            this, PolicyStore.load(this),
                        )
                    )
                    "shareText" -> {
                        // Rules export: system share sheet, plain
                        // text only. The user picks where it goes;
                        // nothing is sent by the app itself.
                        val text = call.argument<String>("text").orEmpty()
                        val title = call.argument<String>("title")
                            ?: "My rules"
                        if (text.isBlank()) {
                            result.success(false)
                        } else {
                            try {
                                val send = Intent(Intent.ACTION_SEND)
                                    .apply {
                                        type = "text/plain"
                                        putExtra(Intent.EXTRA_SUBJECT, title)
                                        putExtra(Intent.EXTRA_TEXT, text)
                                    }
                                startActivity(
                                    Intent.createChooser(send, title),
                                )
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "getReelsScrolled" -> result.success(
                        ReelScrollCounter.summary(
                            this, PolicyStore.load(this),
                        )
                    )
                    "getNotificationInbox" -> result.success(
                        NotificationInboxStore.list(this)
                    )
                    "setNotificationKept" -> result.success(
                        NotificationInboxStore.setKept(
                            this,
                            call.argument<String>("id").orEmpty(),
                            call.argument<Boolean>("kept") ?: false,
                        )
                    )
                    "deleteNotificationInboxEntry" -> result.success(
                        NotificationInboxStore.delete(
                            this, call.argument<String>("id").orEmpty(),
                        )
                    )
                    "clearNotificationInbox" -> {
                        NotificationInboxStore.clearUnkept(this)
                        result.success(null)
                    }
                    "getUsageHistoryDays" -> {
                        // 50 daily UsageStats queries: off main thread.
                        val days = (call.argument<Int>("days") ?: 50)
                            .coerceIn(1, 90)
                        Thread {
                            val history = UsageStatsHelper.usageHistoryDays(
                                this, PolicyStore.load(this), days,
                            )
                            Handler(Looper.getMainLooper()).post {
                                result.success(history)
                            }
                        }.start()
                    }
                    "getTamperEvents" -> result.success(
                        TamperQueue.drain(this).map {
                            mapOf(
                                "kind" to it.kind,
                                "detectedAtEpochMs" to it.detectedAtEpochMs,
                                "detail" to it.detail,
                            )
                        }
                    )
                    "clearTamperEvents" -> {
                        TamperQueue.clear(this)
                        result.success(null)
                    }
                    "openDialer" -> {
                        val phone = call.argument<String>("phone").orEmpty()
                        val uri = if (phone.isBlank()) Uri.parse("tel:")
                            else Uri.parse("tel:" + Uri.encode(phone))
                        startActivity(Intent(Intent.ACTION_DIAL, uri))
                        result.success(null)
                    }
                    "saveSession" -> result.success(
                        PolicyStore.saveBlob(this, "session",
                            call.argument<String>("json").orEmpty()))
                    "loadSession" -> result.success(
                        PolicyStore.loadBlob(this, "session"))
                    "clearSession" -> result.success(
                        PolicyStore.deleteBlob(this, "session"))
                    "saveDayRecords" -> result.success(
                        PolicyStore.saveBlob(this, "day_records",
                            call.argument<String>("json").orEmpty()))
                    "loadDayRecords" -> result.success(
                        PolicyStore.loadBlob(this, "day_records"))
                    "saveSyncQueue" -> result.success(
                        PolicyStore.saveBlob(this, "sync_queue",
                            call.argument<String>("json").orEmpty()))
                    "loadSyncQueue" -> result.success(
                        PolicyStore.loadBlob(this, "sync_queue"))
                    "saveUsageHistory" -> result.success(
                        PolicyStore.saveBlob(this, "usage_history",
                            call.argument<String>("json").orEmpty()))
                    "loadUsageHistory" -> result.success(
                        PolicyStore.loadBlob(this, "usage_history"))
                    "saveCustomLock" -> result.success(
                        PolicyStore.saveBlob(this, "custom_lock",
                            call.argument<String>("json").orEmpty()))
                    "loadCustomLock" -> result.success(
                        PolicyStore.loadBlob(this, "custom_lock"))
                    "saveStudyMode" -> result.success(
                        PolicyStore.saveBlob(this, "study_mode",
                            call.argument<String>("json").orEmpty()))
                    "loadStudyMode" -> result.success(
                        PolicyStore.loadBlob(this, "study_mode"))
                    "saveFocus" -> result.success(
                        PolicyStore.saveBlob(this, "focus_sessions",
                            call.argument<String>("json").orEmpty()))
                    "loadFocus" -> result.success(
                        PolicyStore.loadBlob(this, "focus_sessions"))
                    "loadEmergencyKeys" -> {
                        val policy = PolicyStore.load(this)
                        result.success(
                            if (policy == null) null
                            else EmergencyKeys.mergedState(this, policy)
                                .toJson()
                        )
                    }
                    "useEmergencyKey" -> {
                        val policy = PolicyStore.load(this)
                        val contractId =
                            call.argument<String>("contractId").orEmpty()
                        val lockEnd = (call.argument<Number>(
                            "lockEndEpochMs",
                        )?.toLong()) ?: 0L
                        result.success(
                            if (policy == null ||
                                policy.contractId != contractId
                            ) {
                                null
                            } else {
                                EmergencyKeys.consume(
                                    this, policy, lockEnd,
                                )?.toJson()
                            }
                        )
                    }
                    "saveDeviceId" -> result.success(
                        PolicyStore.saveBlob(this, "device_id",
                            call.argument<String>("json").orEmpty()))
                    "loadDeviceId" -> result.success(
                        PolicyStore.loadBlob(this, "device_id"))
                    // OS-01: Dart pairs this monotonic reading with
                    // verified server time in serverTimeAnchor.
                    "getMonotonicMillis" -> result.success(
                        AuthoritativeTime.monotonicNowMs())
                    // OS-05/UI-04: distinguish no-contract from
                    // signed-but-unreadable (restore gate).
                    "getPolicyState" -> {
                        val state = PolicyStore.policyState(this)
                        result.success(mapOf(
                            "signedPolicyPresent" to state.signedPolicyPresent,
                            "policyCorrupt" to state.policyCorrupt,
                            "restoreRequired" to state.restoreRequired,
                        ))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun status(): Map<String, Boolean> {
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
        val policy = PolicyStore.load(this)
        val state = PolicyStore.policyState(this)
        return mapOf(
            "policyCorrupt" to state.policyCorrupt,
            "restoreRequired" to state.restoreRequired,
            "signedPolicyPresent" to state.signedPolicyPresent,
            "timeFailClosed" to (policy?.timeFailClosed(this) == true),
            "accessibilityEnabled" to PermissionChecks.accessibilityEnabled(this),
            "notificationAccessEnabled" to
                PermissionChecks.notificationAccessEnabled(this),
            "usageAccessEnabled" to UsageStatsHelper.hasUsageAccess(this),
            "policySynced" to (policy?.signed == true),
            "blockingActive" to (policy?.blockingActive(this) == true),
            "overlay" to Settings.canDrawOverlays(this),
            "exactAlarm" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                alarmManager.canScheduleExactAlarms()),
            "notifications" to (getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager).areNotificationsEnabled(),
            "deviceAdmin" to DeviceAdminHelper.isActive(this),
            "batteryExempt" to powerManager.isIgnoringBatteryOptimizations(packageName),
        )
    }

    /**
     * Last known coarse location for anchor calculation, or null.
     * Requests ACCESS_COARSE_LOCATION if not granted; Dart falls back to
     * manual city entry when this returns null.
     *
     * On success also returns the device IANA timezone, its UTC offset
     * at this instant (DST included), and a best-effort city name, so
     * onboarding can auto-fill every location field from one tap.
     * Geocoding never blocks or fails the location result.
     */
    /**
     * One-shot location for onboarding auto-fill. Always replies:
     * payload map on success, or mapOf("error" to reason) where reason
     * is "permission" (not granted yet; system dialog requested),
     * "location_off" (phone Location/GPS switched off), or
     * "unavailable" (no fix within the timeout). Falls back from
     * last-known to a live single update so a cold device still fills.
     */
    private fun fetchLocation(result: MethodChannel.Result) {
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION),
                REQUEST_LOCATION,
            )
            result.success(mapOf("error" to "permission"))
            return
        }
        val manager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val providers = listOf(
            LocationManager.NETWORK_PROVIDER,
            LocationManager.GPS_PROVIDER,
            LocationManager.PASSIVE_PROVIDER,
        )
        val enabled = providers.filter { provider ->
            try {
                manager.isProviderEnabled(provider)
            } catch (_: Exception) {
                false
            }
        }
        if (enabled.isEmpty()) {
            result.success(mapOf("error" to "location_off"))
            return
        }
        for (provider in enabled) {
            try {
                val location = manager.getLastKnownLocation(provider)
                if (location != null) {
                    result.success(locationPayload(location))
                    return
                }
            } catch (_: SecurityException) {
                result.success(mapOf("error" to "permission"))
                return
            } catch (_: IllegalArgumentException) {
                // Provider absent on this device; try the next.
            }
        }
        // No last-known fix: request one live update, 10s timeout.
        var replied = false
        val handler = Handler(Looper.getMainLooper())
        lateinit var listener: LocationListener
        fun reply(value: Map<String, Any?>) {
            if (replied) return
            replied = true
            handler.removeCallbacksAndMessages(null)
            try {
                manager.removeUpdates(listener)
            } catch (_: Exception) {
            }
            result.success(value)
        }
        listener = object : LocationListener {
            override fun onLocationChanged(location: Location) {
                reply(locationPayload(location))
            }

            @Deprecated("Deprecated in API 29")
            override fun onStatusChanged(
                provider: String?,
                status: Int,
                extras: android.os.Bundle?,
            ) {
            }

            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }
        var requested = false
        for (provider in enabled) {
            if (provider == LocationManager.PASSIVE_PROVIDER) continue
            try {
                manager.requestLocationUpdates(
                    provider,
                    0L,
                    0f,
                    listener,
                    Looper.getMainLooper(),
                )
                requested = true
            } catch (_: Exception) {
                // Try the next provider.
            }
        }
        if (!requested) {
            reply(mapOf("error" to "unavailable"))
            return
        }
        handler.postDelayed({ reply(mapOf("error" to "unavailable")) }, 10_000)
    }

    private fun locationPayload(location: Location): Map<String, Any?> {
        val timeZone = TimeZone.getDefault()
        return mapOf(
            "latitude" to location.latitude,
            "longitude" to location.longitude,
            "timezoneId" to timeZone.id,
            "utcOffsetMinutes" to
                timeZone.getOffset(System.currentTimeMillis()) / 60_000,
            "city" to cityName(location),
        )
    }

    /** Best-effort locality name; null on any failure. */
    @Suppress("DEPRECATION")
    private fun cityName(location: Location): String? {
        return try {
            if (!Geocoder.isPresent()) {
                return null
            }
            val addresses = Geocoder(this, Locale.getDefault())
                .getFromLocation(location.latitude, location.longitude, 1)
            val address = addresses?.firstOrNull() ?: return null
            address.locality ?: address.subAdminArea ?: address.adminArea
        } catch (_: Exception) {
            // No network, no backend, timeout — city stays manual.
            null
        }
    }

    /**
     * Launchable apps for the onboarding picker: label + package +
     * the app's real icon (small PNG, base64), sorted by label, own
     * package excluded, duplicates removed. Visibility comes from
     * the manifest <queries> MAIN/LAUNCHER declaration — no
     * QUERY_ALL_PACKAGES, no runtime permission. Icons are capped
     * (first [MAX_ICON_APPS] apps) and each one is guarded, so a
     * broken drawable or low memory never breaks the list; that
     * app simply arrives without an icon.
     */
    private fun installedApps(): List<Map<String, String?>> {
        return try {
            val intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
            val seen = HashSet<String>()
            // System essentials never show in the picker (Nur):
            // resolved dialer / default SMS / launcher on this
            // phone, beside the known protected set. Browsers
            // stay: they can show and be blocked.
            val resolvedEssentials = setOfNotNull(
                try {
                    Telephony.Sms.getDefaultSmsPackage(this)
                } catch (_: Exception) {
                    null
                },
                try {
                    packageManager.resolveActivity(
                        Intent(Intent.ACTION_DIAL), 0,
                    )?.activityInfo?.packageName
                } catch (_: Exception) {
                    null
                },
                try {
                    packageManager.resolveActivity(
                        Intent(Intent.ACTION_MAIN)
                            .addCategory(Intent.CATEGORY_HOME), 0,
                    )?.activityInfo?.packageName
                } catch (_: Exception) {
                    null
                },
            )
            packageManager.queryIntentActivities(intent, 0)
                .asSequence()
                .map { it.activityInfo }
                .filter { it.packageName != packageName }
                .filter { !ProtectedPackages.isProtected(it.packageName) }
                .filter { it.packageName !in resolvedEssentials }
                // Disabled/stub packages (e.g. a Messenger stub the
                // user never installed) are not apps on this phone.
                .filter { it.enabled && it.applicationInfo.enabled }
                .filter { seen.add(it.packageName) }
                .map { info ->
                    info to info.loadLabel(packageManager).toString()
                }
                .filter { it.second.isNotBlank() }
                .sortedBy { it.second.lowercase() }
                .mapIndexed { index, (info, label) ->
                    mapOf(
                        "label" to label,
                        "packageName" to info.packageName,
                        "icon" to if (index < MAX_ICON_APPS) {
                            iconBase64(info.packageName)
                        } else {
                            null
                        },
                    )
                }
                .toList()
        } catch (_: Exception) {
            emptyList()
        }
    }

    /** One app icon as base64 PNG at [ICON_PX] px, or null. */
    private fun iconBase64(targetPackage: String): String? {
        return try {
            val drawable: Drawable =
                packageManager.getApplicationIcon(targetPackage)
            val bitmap: Bitmap = if (drawable is BitmapDrawable &&
                drawable.bitmap != null
            ) {
                Bitmap.createScaledBitmap(
                    drawable.bitmap, ICON_PX, ICON_PX, true,
                )
            } else {
                // Adaptive/vector icons: draw onto a small canvas.
                val created = Bitmap.createBitmap(
                    ICON_PX, ICON_PX, Bitmap.Config.ARGB_8888,
                )
                val canvas = Canvas(created)
                drawable.setBounds(0, 0, ICON_PX, ICON_PX)
                drawable.draw(canvas)
                created
            }
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
            if (bitmap !== (drawable as? BitmapDrawable)?.bitmap) {
                bitmap.recycle()
            }
            Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
        } catch (_: Exception) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    private fun usageBreakdown(): List<Map<String, Any>> {
        val policy = PolicyStore.load(this)
        return UsageStatsHelper.usageBreakdown(this, policy).map {
            mapOf(
                "packageName" to it.packageName,
                "minutesToday" to it.minutesToday,
                "minutesWeek" to it.minutesWeek,
                "isGaming" to it.isGaming,
            )
        }
    }

    companion object {
        const val CHANNEL = "com.military.proton/policy"
        private const val REQUEST_LOCATION = 4101
        const val REQUEST_NOTIFICATIONS = 4102

        // Picker icons: small enough to stay light over the
        // channel, big enough to recognise the app.
        private const val ICON_PX = 72
        private const val MAX_ICON_APPS = 250
    }
}
