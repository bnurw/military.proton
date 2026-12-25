package com.military.proton

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews

/** Home widget: contract day + tap opens app. Original. */
class ProtonWidget : AppWidgetProvider() {
    override fun onUpdate(
        context: Context, manager: AppWidgetManager, ids: IntArray,
    ) {
        val policy = PolicyStore.load(context)
        val day = policy?.contractDay
        val label = when {
            policy == null || !policy.signed -> "Military Proton\nNo contract yet"
            day != null && day in 1..90 -> "Military Proton\nDay $day of 90"
            else -> "Military Proton\nContract ended"
        }
        for (id in ids) {
            val views = RemoteViews(context.packageName, R.layout.proton_widget)
            views.setTextViewText(R.id.widget_text, label)
            val intent = Intent(context, MainActivity::class.java)
            val pending = PendingIntent.getActivity(
                context, 0, intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            views.setOnClickPendingIntent(R.id.widget_text, pending)
            manager.updateAppWidget(id, views)
        }
    }
}
