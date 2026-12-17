package org.anthorum.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import android.os.PowerManager

class SyncForegroundService : Service() {
    companion object {
        private const val CHANNEL_ID = "anthorum_sync"
        private const val NOTIFICATION_ID = 4816
        private const val EXTRA_DETAIL = "detail"
        private const val MAX_WAKE_MILLIS = 6 * 60 * 60 * 1000L
        @Volatile private var active: SyncForegroundService? = null

        fun start(context: Context, detail: String?) {
            val intent = Intent(context, SyncForegroundService::class.java).apply {
                putExtra(EXTRA_DETAIL, detail)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, SyncForegroundService::class.java))
        }

        fun update(detail: String?) {
            active?.updateNotification(detail)
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
        active = this
        wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
            .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:sync")
            .apply {
                setReferenceCounted(false)
                acquire(MAX_WAKE_MILLIS)
            }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        startForeground(
            NOTIFICATION_ID,
            notification(intent?.getStringExtra(EXTRA_DETAIL)),
        )
        return START_NOT_STICKY
    }

    // Android 15 caps dataSync foreground services; stop instead of being
    // killed with an ANR.
    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
    }

    override fun onDestroy() {
        if (active === this) active = null
        wakeLock?.takeIf { it.isHeld }?.release()
        wakeLock = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                "Anthorum sync",
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = "Shows while Anthorum syncs a vault with Nextcloud or your other devices"
                setShowBadge(false)
            },
        )
    }

    private fun notification(detail: String?): Notification {
        val openApp = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_SINGLE_TOP
            },
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        // "Archive · Syncing 40/113" also fills the progress bar.
        Regex("""Syncing (\d+)/(\d+)""").find(detail ?: "")?.let { match ->
            val done = match.groupValues[1].toIntOrNull()
            val total = match.groupValues[2].toIntOrNull()
            if (done != null && total != null && total > 0) {
                builder.setProgress(total, done.coerceAtMost(total), false)
            }
        }
        return builder
            .setSmallIcon(android.R.drawable.stat_sys_upload)
            .setContentTitle("Anthorum is syncing")
            .setContentText(detail?.take(120) ?: "Sync in progress")
            .setContentIntent(openApp)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .build()
    }

    private fun updateNotification(detail: String?) {
        (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).notify(
            NOTIFICATION_ID,
            notification(detail),
        )
    }
}
