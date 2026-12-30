package com.tursinalabs.dailylah.notify

import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.widget.Toast

/**
 * "Don't show this again" on an alert. Leaves a mark in the app's own preferences (the file and the
 * "flutter." prefix shared_preferences uses), which the app and its background check read, without
 * starting the app. Not exported: only our own notifications can send it.
 */
class AlertOffReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // commit, not apply: the process may end right after this returns.
        intent.getStringExtra(KEY)?.let {
            context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                .edit().putBoolean("flutter.$it", true).commit()
        }
        val id = intent.getIntExtra(ID, 0)
        if (id != 0) context.getSystemService(NotificationManager::class.java)?.cancel(id)
        intent.getStringExtra(DONE)?.let { Toast.makeText(context, it, Toast.LENGTH_LONG).show() }
    }

    companion object {
        private const val KEY = "key"
        private const val ID = "id"
        private const val DONE = "done"

        /** One per notification [id], so two alerts on screen keep their own kind. */
        fun intent(ctx: Context, id: Int, key: String?, done: String): PendingIntent =
            PendingIntent.getBroadcast(
                ctx,
                id,
                Intent(ctx, AlertOffReceiver::class.java).putExtra(KEY, key).putExtra(ID, id).putExtra(DONE, done),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
    }
}
