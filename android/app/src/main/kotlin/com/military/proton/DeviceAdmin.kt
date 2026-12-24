package com.military.proton

import android.app.admin.DeviceAdminReceiver
import android.app.admin.DevicePolicyManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent

/**
 * Uninstall deterrent via Device Admin.
 *
 * Honest limit: without Device Owner (enterprise provisioning, not
 * available to a Play Store consumer app), the user can deactivate the
 * admin in Settings and then uninstall. This raises the friction of an
 * impulsive uninstall — deactivation shows our warning text — it does
 * not make uninstall impossible. Emergency functionality is untouched:
 * the whitelist always wins and admin policies here are minimal
 * (no camera/password/wipe policies requested).
 */
class MilitaryProtonDeviceAdmin : DeviceAdminReceiver() {
    override fun onEnabled(context: Context, intent: Intent) {
        TamperQueue.touchHeartbeat(context)
    }

    override fun onDisabled(context: Context, intent: Intent) {
        TamperQueue.record(
            context, TamperKind.PERMISSION_REVOKED, "device admin deactivated",
        )
    }

    override fun onDisableRequested(context: Context, intent: Intent): CharSequence =
        "Deactivating removes the uninstall guard on your signed 90-day " +
            "contract. The contract itself stays active on the server."
}

object DeviceAdminHelper {
    fun component(context: Context): ComponentName =
        ComponentName(context, MilitaryProtonDeviceAdmin::class.java)

    fun isActive(context: Context): Boolean {
        val dpm = context.getSystemService(Context.DEVICE_POLICY_SERVICE)
            as DevicePolicyManager
        return dpm.isAdminActive(component(context))
    }

    fun requestIntent(context: Context): Intent =
        Intent(DevicePolicyManager.ACTION_ADD_DEVICE_ADMIN).apply {
            putExtra(DevicePolicyManager.EXTRA_DEVICE_ADMIN, component(context))
            putExtra(
                DevicePolicyManager.EXTRA_ADD_EXPLANATION,
                "Military Proton uses device admin only as an uninstall " +
                    "deterrent for your signed 90-day contract. It does not " +
                    "wipe, lock or read your device.",
            )
        }
}
