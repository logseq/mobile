package com.logseq.logseq

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import androidx.core.app.NotificationCompat
import java.time.LocalDate
import java.time.ZoneId
import org.json.JSONArray
import org.json.JSONObject

class TaskReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        TaskReminderAlarms.resume(context, deliverDue = intent.action == TaskReminderAlarms.ALARM)
    }
}

internal object TaskReminderAlarms {
    const val ALARM = "com.logseq.logseq.TASK_REMINDER_ALARM"
    const val OPEN = "com.logseq.logseq.OPEN_TASK_REMINDER"
    const val CHANNEL = "task-reminders"
    private const val TAG_PREFIX = "task-reminder/"
    private const val AUTOMATIC = "com.logseq.logseq.AUTOMATIC_TASK_REMINDER"

    private data class Reminder(
        val graph: String,
        val task: String,
        val title: String?,
        val timestampMs: Long,
        val localDay: Int?,
        val automatic: Boolean,
    ) {
        val tag: String get() = "$TAG_PREFIX$graph/$task"
        val timestamp: Long
            get() = localDay?.let { day ->
                LocalDate.of(day / 10_000, day / 100 % 100, day % 100)
                    .atTime(9, 0).atZone(ZoneId.systemDefault()).toInstant().toEpochMilli()
            } ?: timestampMs
    }

    private fun preferences(context: Context) =
        context.getSharedPreferences("logseq.taskReminders", Context.MODE_PRIVATE)

    private fun read(context: Context): List<Reminder> {
        val json = JSONArray(preferences(context).getString("schedule", "[]"))
        return List(json.length()) { index ->
            val entry = json.getJSONObject(index)
            Reminder(entry.getString("graph"), entry.getString("task"), (entry.opt("title") as? String)?.takeIf { it.isNotBlank() },
                entry.getLong("timestamp"),
                entry.optInt("localDay").takeIf { it != 0 }, entry.optBoolean("automatic"))
        }
    }

    private fun alarmIntent(context: Context) = PendingIntent.getBroadcast(
        context, 0, Intent(context, TaskReminderReceiver::class.java).setAction(ALARM),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    fun canScheduleExactly(context: Context): Boolean = Build.VERSION.SDK_INT < 31 ||
        context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()

    fun notificationsAllowed(context: Context): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() &&
            manager.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    @Synchronized
    fun reconcile(context: Context, graph: String, tasks: JSONArray, automatic: Boolean) {
        val reminders = buildList {
            for (i in 0 until tasks.length()) {
                val task = tasks.getJSONObject(i)
                val manual = task.getBoolean("manual")
                if (!automatic && !manual) continue
                val temporal = task.getJSONObject("temporal")
                val uuid = task.getString("uuid")
                val title = (task.opt("title") as? String)?.takeIf { it.isNotBlank() }
                when (temporal.getString("kind")) {
                    "date" -> add(Reminder(graph, uuid, title, 0, temporal.getInt("day"), !manual))
                    "datetime" -> add(Reminder(graph, uuid, title, temporal.getLong("timestampMs"), null, !manual))
                }
            }
        }
        replaceGraph(context, graph, reminders)
    }

    @Synchronized
    fun disableAutomatic(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        for (entry in manager.activeNotifications) {
            if (entry.tag?.startsWith(TAG_PREFIX) == true && entry.notification.extras.getBoolean(AUTOMATIC)) {
                manager.cancel(entry.tag, entry.id)
            }
        }
        write(context, read(context).filterNot(Reminder::automatic))
    }

    @Synchronized
    fun clear(context: Context, graph: String? = null) {
        if (graph == null) {
            cancelDelivered(context) { true }
            write(context, emptyList())
        } else replaceGraph(context, graph, emptyList())
    }

    private fun replaceGraph(context: Context, graph: String, reminders: List<Reminder>) {
        val desired = reminders.associateBy(Reminder::tag)
        cancelDelivered(context) { tag -> tag.startsWith("$TAG_PREFIX$graph/") && tag !in desired }
        val now = System.currentTimeMillis()
        val remaining = read(context).mapNotNull { old ->
            if (old.graph != graph) old else desired[old.tag]?.takeIf { replacement ->
                old.timestamp <= now && replacement.copy(title = old.title) == old
            }
        }
        write(context, remaining + reminders.filter { it.timestamp > now })
    }

    @Synchronized
    fun resume(context: Context, deliverDue: Boolean) {
        val now = System.currentTimeMillis()
        val (due, future) = read(context).partition { it.timestamp <= now }
        write(context, future)
        if (deliverDue) due.forEach { notify(context, it) }
    }

    private fun write(context: Context, reminders: List<Reminder>) {
        val json = JSONArray()
        reminders.forEach {
            json.put(JSONObject().put("graph", it.graph).put("task", it.task)
                .put("title", it.title)
                .put("timestamp", it.timestampMs).put("localDay", it.localDay).put("automatic", it.automatic))
        }
        if (!preferences(context).edit().putString("schedule", json.toString()).commit()) return
        val manager = context.getSystemService(AlarmManager::class.java)
        val intent = alarmIntent(context)
        val first = reminders.minOfOrNull(Reminder::timestamp)
        if (first == null) {
            manager.cancel(intent)
            return
        }
        if (canScheduleExactly(context)) {
            try {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, first, intent)
                return
            } catch (_: SecurityException) {
                // Special access can change between the check and installing the alarm.
            }
        }
        manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, first, intent)
    }

    private fun cancelDelivered(context: Context, shouldCancel: (String) -> Boolean) {
        val manager = context.getSystemService(NotificationManager::class.java)
        for (notification in manager.activeNotifications) {
            val tag = notification.tag ?: continue
            if (tag.startsWith(TAG_PREFIX) && shouldCancel(tag)) manager.cancel(tag, notification.id)
        }
    }

    private fun notify(context: Context, reminder: Reminder) {
        if (!notificationsAllowed(context)) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val title = context.getString(R.string.task_reminder_title)
        manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_DEFAULT))
        val open = Intent(context, MainActivity::class.java)
            .setAction(OPEN)
            .setData(Uri.Builder().scheme("logseq").authority("task-reminder")
                .appendPath(reminder.graph).appendPath(reminder.task).build())
        val pending = PendingIntent.getActivity(
            context, 0, open, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        manager.notify(reminder.tag, 0, NotificationCompat.Builder(context, CHANNEL)
            .setSmallIcon(R.mipmap.ic_launcher_monochrome)
            .setContentTitle(title)
            .setContentText(reminder.title ?: context.getString(R.string.task_reminder_body))
            .addExtras(Bundle().apply { putBoolean(AUTOMATIC, reminder.automatic) })
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setContentIntent(pending)
            .setAutoCancel(true)
            .build())
    }
}
