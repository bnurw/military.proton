package com.military.proton

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import java.io.File

/**
 * Tamper event queue: append-only local file (one JSON line per event,
 * see TamperEvent in PureLogic). Dart drains it via getTamperEvents and
 * syncs each event to daily_logs.bypass_attempts, then calls
 * clearTamperEvents. Events are recorded whether or not a contract is
 * active only when a signed policy exists — before signing there is
 * nothing to tamper with.
 */
object TamperQueue {
    private fun queueFile(context: Context) = File(context.filesDir, "tamper_events.jsonl")
    private fun heartbeatFile(context: Context) = File(context.filesDir, "last_alive.txt")

    @Synchronized
    fun record(context: Context, kind: String, detail: String) {
        if (PolicyStore.load(context)?.signed != true) return
        val event = TamperEvent(kind, System.currentTimeMillis(), detail)
        try {
            queueFile(context).appendText(event.toJsonLine() + "\n")
        } catch (_: Exception) {
            // Queue write failure must never crash enforcement.
        }
    }

    @Synchronized
    fun drain(context: Context): List<TamperEvent> {
        val file = queueFile(context)
        if (!file.exists()) return emptyList()
        return try {
            file.readLines().mapNotNull { TamperEvent.parseLine(it.trim()) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    @Synchronized
    fun clear(context: Context) {
        try {
            queueFile(context).delete()
        } catch (_: Exception) {
            // Best effort; Dart re-sync is idempotent server-side by count.
        }
    }

    /** Heartbeat written by services/worker; a long gap + process restart
     *  with a signed contract suggests force-stop or long power-off. */
    fun touchHeartbeat(context: Context) {
        try {
            heartbeatFile(context).writeText(System.currentTimeMillis().toString())
        } catch (_: Exception) {
            // Best effort.
        }
    }

    /**
     * Called on app/service start. If the last heartbeat is older than
     * [gapThresholdMs] and the device has not simply rebooted (boot time
     * after heartbeat explains the gap), record force_stop_suspected.
     * Heuristic, labelled "suspected" — never used to punish, only logged.
     */
    fun checkForceStop(context: Context, gapThresholdMs: Long = 6L * 60 * 60 * 1000) {
        val file = heartbeatFile(context)
        val lastAlive = try {
            if (file.exists()) file.readText().trim().toLongOrNull() else null
        } catch (_: Exception) {
            null
        }
        val now = System.currentTimeMillis()
        if (lastAlive != null && now - lastAlive > gapThresholdMs) {
            val bootAt = now - android.os.SystemClock.elapsedRealtime()
            if (bootAt < lastAlive) {
                record(
                    context, TamperKind.FORCE_STOP_SUSPECTED,
                    "heartbeat gap ${(now - lastAlive) / 60000} min without reboot",
                )
            }
        }
        touchHeartbeat(context)
    }
}

/**
 * Clock / timezone change receiver. Changing the device clock does not
 * unlock anything (windows are minutes-of-day in the contract timezone
 * and the server re-derives time), but the attempt is logged.
 * TIME_SET is not delivered to manifest receivers on modern Android for
 * all OEMs; the worker also compares timezone/clock drift periodically.
 */
class TamperReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        when (intent?.action) {
            Intent.ACTION_TIME_CHANGED -> TamperQueue.record(
                context, TamperKind.CLOCK_TAMPER, "device clock changed",
            )
            Intent.ACTION_TIMEZONE_CHANGED -> TamperQueue.record(
                context, TamperKind.TIMEZONE_CHANGE,
                "timezone changed to ${java.util.TimeZone.getDefault().id}",
            )
        }
        WindowAlarmScheduler.reschedule(context)
    }
}
