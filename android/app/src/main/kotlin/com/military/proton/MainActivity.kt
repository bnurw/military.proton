package com.military.proton

import android.Manifest
import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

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
 * Data: getLocation (last known coarse, or null), getUsageBreakdown,
 * getTamperEvents, clearTamperEvents.
 */
class MainActivity : FlutterActivity() {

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
                    "getStatus" -> result.success(status())
                    "requestAccessibility" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        result.success(null)
                    }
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
                    "getLocation" -> result.success(lastKnownLocation())
                    "getUsageBreakdown" -> result.success(usageBreakdown())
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
     */
    private fun lastKnownLocation(): Map<String, Double>? {
        if (checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION),
                REQUEST_LOCATION,
            )
            return null
        }
        val manager = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        val providers = listOf(
            LocationManager.NETWORK_PROVIDER,
            LocationManager.GPS_PROVIDER,
            LocationManager.PASSIVE_PROVIDER,
        )
        for (provider in providers) {
            try {
                val location = manager.getLastKnownLocation(provider)
                if (location != null) {
                    return mapOf(
                        "latitude" to location.latitude,
                        "longitude" to location.longitude,
                    )
                }
            } catch (_: SecurityException) {
                return null
            } catch (_: IllegalArgumentException) {
                // Provider absent on this device; try the next.
            }
        }
        return null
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
    }
}
