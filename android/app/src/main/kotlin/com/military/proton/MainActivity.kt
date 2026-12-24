package com.military.proton

import android.app.AlarmManager
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Platform channel `com.military.proton/policy` — the single typed
 * contract defined in Dart `lib/foundation/constants.dart`
 * (PolicyMethod) with payload shapes from `lib/data/policy_adapter.dart`.
 *
 *  - savePolicy {json, signed, nativeJson}: full contract JSON (restart
 *    restore) + native projection (enforcement), stored together.
 *  - syncPolicy {json}: native projection only (blocker re-sync).
 *  - loadPolicy -> full contract JSON string or null.
 *  - clearDraftOnly: refuses to clear a signed contract.
 *  - getStatus -> status map with the Dart BlockerStatus keys
 *    (accessibilityEnabled, notificationAccessEnabled, usageAccessEnabled,
 *    policySynced, blockingActive) plus overlay/exactAlarm/notifications.
 *  - requestAccessibility / requestNotificationAccess /
 *    requestUsageAccess / requestOverlay: open system settings.
 */
class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
                    else -> result.notImplemented()
                }
            }
    }

    private fun status(): Map<String, Boolean> {
        val enabledServices = Settings.Secure.getString(
            contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES,
        ).orEmpty()
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val policy = PolicyStore.load(this)
        return mapOf(
            // Keys the Dart BlockerStatus.fromMap reads.
            "accessibilityEnabled" to enabledServices.contains("$packageName/"),
            "notificationAccessEnabled" to Settings.Secure.getString(
                contentResolver, "enabled_notification_listeners",
            ).orEmpty().contains(packageName),
            "usageAccessEnabled" to UsageStatsHelper.hasUsageAccess(this),
            "policySynced" to (policy?.signed == true),
            "blockingActive" to (policy?.blockingActive(this) == true),
            // Extras surfaced on the Blocker screen.
            "overlay" to Settings.canDrawOverlays(this),
            "exactAlarm" to (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
                alarmManager.canScheduleExactAlarms()),
            "notifications" to (getSystemService(Context.NOTIFICATION_SERVICE)
                as NotificationManager).areNotificationsEnabled(),
        )
    }

    companion object {
        const val CHANNEL = "com.military.proton/policy"
    }
}
