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
        // OS-17: episode dedupe for every kind — repeats of the same
        // kind+detail within 6 h are one episode, recorded once.
        val prefs = context.getSharedPreferences(
            "military_proton_state", Context.MODE_PRIVATE,
        )
        val now = System.currentTimeMillis()
        if (!shouldRecordTamper(
                prefs.getString("tamper_last_kind", null),
                prefs.getString("tamper_last_detail", null),
                prefs.getLong("tamper_last_at", 0L),
                kind, detail, now,
            )
        ) return
        prefs.edit()
            .putString("tamper_last_kind", kind)
            .putString("tamper_last_detail", detail)
            .putLong("tamper_last_at", now)
            .apply()
        recordForce(context, kind, detail)
    }

    /**
     * Append without the signed-policy check. For callers that already
     * know a signed contract exists (corrupt-policy path in PolicyStore,
     * where load() itself is the failing operation — checking again
     * would recurse).
     */
    @Synchronized
    fun recordForce(context: Context, kind: String, detail: String) {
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
        // Drained by Dart: reset episode state so a NEW occurrence of
        // the same tamper records again.
        context.getSharedPreferences("military_proton_state", Context.MODE_PRIVATE)
            .edit()
            .remove("tamper_last_kind")
            .remove("tamper_last_detail")
            .remove("tamper_last_at")
            .apply()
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
 * unlock anything: enforcement time comes only from the server-time
 * anchor + monotonic clock (OS-01), never the wall clock. The attempt
 * is still logged.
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
            // OS-06: shade quick-settings cannot be blocked, but an
            // airplane-mode toggle during a contract is detected and
            // logged. Authoritative time means it unlocks nothing.
            Intent.ACTION_AIRPLANE_MODE_CHANGED -> TamperQueue.record(
                context, TamperKind.PERMISSION_REVOKED,
                "airplane mode toggled during contract",
            )
        }
        WindowAlarmScheduler.reschedule(context)
    }
}
