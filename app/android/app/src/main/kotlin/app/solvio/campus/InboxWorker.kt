package app.solvio.campus

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/**
 * The every-15-minutes "anything new?" check, done in plain Android code.
 *
 * It used to run Dart in a second, hidden Flutter engine. Starting that engine while the app was open
 * stopped the app's own screen from drawing (a white screen until the app was closed), so the check
 * no longer touches Flutter at all. It reads the signed-in account's token from the app's saved
 * settings each time, so switching between institution and personal spaces needs no rescheduling.
 */
class InboxWorker(context: Context, params: WorkerParameters) : Worker(context, params) {

    override fun doWork(): Result {
        val ctx = applicationContext
        val flutterPrefs = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        val own = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val token: String
        val account: String
        try {
            val session = JSONObject(flutterPrefs.getString("flutter.session_v2", null) ?: return Result.success())
            token = session.getString("token")
            account = session.optJSONObject("user")?.opt("id")?.toString() ?: ""
        } catch (e: Exception) {
            return Result.success()
        }
        // What was already shown is remembered per account, so switching between the institution and
        // personal spaces (or signing back in) never repeats a notification.
        val lastKey = "$KEY_LAST:$account"
        val shownKey = "$KEY_SHOWN:$account"
        val server = (own.getString(KEY_SERVER, null) ?: return Result.success()).trimEnd('/')
        if (server.isEmpty()) return Result.success()

        val after = own.getLong(lastKey, System.currentTimeMillis() - TimeUnit.HOURS.toMillis(6))
        val items: JSONArray
        try {
            val conn = URL("$server/api/v1/me/notifications/new?after=$after").openConnection() as HttpURLConnection
            conn.connectTimeout = 20_000
            conn.readTimeout = 20_000
            conn.setRequestProperty("Authorization", "Bearer $token")
            try {
                val code = conn.responseCode
                if (code != 200) return if (code == 401) Result.success() else Result.retry()
                items = JSONArray(conn.inputStream.bufferedReader().use { it.readText() })
            } finally {
                conn.disconnect()
            }
        } catch (e: IOException) {
            return Result.retry() // offline: try again later
        } catch (e: Exception) {
            return Result.success()
        }
        if (items.length() == 0) return Result.success()

        val shown = (own.getString(shownKey, "") ?: "").split(',').filter { it.isNotEmpty() }.toMutableList()
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        ensureChannel(manager)
        val open = PendingIntent.getActivity(
            ctx, 0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        var newest = after
        for (i in items.length() - 1 downTo 0) {
            val n = items.optJSONObject(i) ?: continue
            val id = n.optString("id")
            val at = parseTime(n.optString("createdAt")) ?: after
            if (at > newest) newest = at
            if (id.isEmpty() || shown.contains(id)) continue
            shown.add(id)
            val title = n.optString("title").ifEmpty { "Solvio" }
            val body = n.optString("body")
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                android.app.Notification.Builder(ctx, CHANNEL)
            } else {
                @Suppress("DEPRECATION")
                android.app.Notification.Builder(ctx).setPriority(android.app.Notification.PRIORITY_HIGH)
            }
            val notification = builder
                .setSmallIcon(R.drawable.ic_stat_solvio)
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(android.app.Notification.BigTextStyle().bigText(body))
                .setCategory(android.app.Notification.CATEGORY_MESSAGE)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            try {
                manager.notify(id.hashCode() and 0x7fffffff, notification)
            } catch (e: SecurityException) {
                // Notifications are turned off for the app; nothing to show.
            }
        }
        own.edit()
            .putLong(lastKey, newest)
            .putString(shownKey, shown.takeLast(200).joinToString(","))
            .apply()
        return Result.success()
    }

    private fun ensureChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || manager.getNotificationChannel(CHANNEL) != null) return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "Updates", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "Announcements, messages and changes from your institution"
            },
        )
    }

    // java.time works on every Android version here (the app turns on core library desugaring).
    private fun parseTime(s: String): Long? = try {
        java.time.OffsetDateTime.parse(s).toInstant().toEpochMilli()
    } catch (e: Exception) {
        try {
            java.time.LocalDateTime.parse(s).atZone(java.time.ZoneId.systemDefault()).toInstant().toEpochMilli()
        } catch (e2: Exception) {
            null
        }
    }

    companion object {
        private const val PREFS = "solvio_inbox"
        private const val KEY_SERVER = "server"
        private const val KEY_LAST = "last_shown_ms"
        private const val KEY_SHOWN = "shown_ids"
        private const val CHANNEL = "inbox"
        private const val WORK = "solvio-inbox-native"
        private const val OLD_WORK = "solvio-inbox-check" // the Flutter-engine version, from older installs

        fun start(context: Context, server: String) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY_SERVER, server).apply()
            val wm = WorkManager.getInstance(context)
            wm.cancelUniqueWork(OLD_WORK)
            val request = PeriodicWorkRequestBuilder<InboxWorker>(15, TimeUnit.MINUTES)
                .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
                .build()
            wm.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun stop(context: Context) {
            val wm = WorkManager.getInstance(context)
            wm.cancelUniqueWork(WORK)
            wm.cancelUniqueWork(OLD_WORK)
        }
    }
}
