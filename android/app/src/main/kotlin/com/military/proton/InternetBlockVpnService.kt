package com.military.proton

import android.content.Context
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor

/**
 * Internet block for blocked apps (idea adapted from Mindful's
 * local-VPN internet blocking; original code): a local VPN
 * tunnel that ONLY the contract's blocked/gaming apps are routed
 * into, and nothing is forwarded — their traffic goes nowhere,
 * so they have no internet. Every other app, including this
 * app, emergency and whitelist apps, never enters the tunnel
 * and keeps normal internet.
 *
 * No packet is read, inspected, stored or sent anywhere; the
 * tunnel interface is established and its traffic is dropped
 * by simply never forwarding it. The user must accept the
 * system VPN consent dialog (VpnService.prepare) and can stop
 * it any time from Blocker or system VPN settings. Android
 * allows one VPN at a time, so starting this replaces any
 * other VPN the user runs — the UI says so.
 */
class InternetBlockVpnService : VpnService() {

    private var tunnel: ParcelFileDescriptor? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int,
    ): Int {
        if (intent?.action == ACTION_STOP) {
            stopTunnel()
            stopSelf()
            return START_NOT_STICKY
        }
        val policy = PolicyStore.load(this)
        val targets = if (policy == null || !policy.signed) {
            emptySet()
        } else {
            (policy.blockedPackages + policy.gamingPackages)
                .filter { pkg ->
                    pkg != packageName &&
                        !ProtectedPackages.isProtected(pkg) &&
                        pkg !in policy.whitelistPackages
                }
                .toSet()
        }
        if (targets.isEmpty()) {
            stopTunnel()
            stopSelf()
            return START_NOT_STICKY
        }
        stopTunnel()
        val builder = Builder()
            .setSession("Military Proton internet block")
            .addAddress("10.7.7.2", 32)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("10.7.7.1")
        if (Build.VERSION.SDK_INT >= 29) {
            builder.setBlocking(true)
        }
        for (pkg in targets) {
            try {
                builder.addAllowedApplication(pkg)
            } catch (_: Exception) {
                // App uninstalled since signing: skip it, the
                // rest still get no internet.
            }
        }
        tunnel = try {
            builder.establish()
        } catch (_: Exception) {
            null
        }
        if (tunnel == null) {
            running = false
            stopSelf()
            return START_NOT_STICKY
        }
        running = true
        return START_STICKY
    }

    override fun onRevoke() {
        stopTunnel()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopTunnel()
        super.onDestroy()
    }

    private fun stopTunnel() {
        running = false
        try {
            tunnel?.close()
        } catch (_: Exception) {
        }
        tunnel = null
    }

    companion object {
        const val ACTION_STOP: String =
            "com.military.proton.STOP_INTERNET_BLOCK"

        @Volatile
        var running: Boolean = false
            private set

        fun start(context: Context) {
            context.startService(
                Intent(context, InternetBlockVpnService::class.java),
            )
        }

        fun stop(context: Context) {
            context.startService(
                Intent(context, InternetBlockVpnService::class.java)
                    .setAction(ACTION_STOP),
            )
        }
    }
}
