package com.inspirationinbox.inspiration_next

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.PersistableBundle
import android.provider.Settings
import androidx.core.app.NotificationCompat
import java.util.concurrent.Executors

/** The short in-app confirmation is independent of this optional notification. */
internal object CaptureAlerts {
    private const val channel = "capture.progress"
    private const val ttl = 15 * 60_000L

    fun status(context: Context): String {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !context.getSharedPreferences("capture", Context.MODE_PRIVATE).getBoolean("askedAlerts", false)) {
            return "ask"
        }
        if (!manager.areNotificationsEnabled()) return "settings"
        if (Build.VERSION.SDK_INT >= 26 &&
            manager.getNotificationChannel(channel)?.importance == NotificationManager.IMPORTANCE_NONE) return "settings"
        return "ready"
    }

    fun request(activity: Activity) {
        when (status(activity)) {
            "ask" -> if (Build.VERSION.SDK_INT >= 33) {
                activity.getSharedPreferences("capture", Context.MODE_PRIVATE).edit().putBoolean("askedAlerts", true).apply()
                activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 0x524b)
            }
            "settings" -> activity.startActivity(
                if (Build.VERSION.SDK_INT >= 26) Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                    .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
                else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    android.net.Uri.parse("package:" + activity.packageName))
            )
        }
    }

    fun label(message: String): String = when (message) {
        OneTap.noText -> "请先复制作品分享链接"
        "已入库，正在排队" -> "已入库，等待电脑转写"
        "已入库，请查看“待处理”" -> "转写未完成，请查看“待处理”"
        else -> message
    }

    fun pending(message: String) = message == "已入库，正在排队" ||
        message == "已入库，正在转写" || message == "已入库，等待重试"

    fun show(context: Context, id: String, message: String, refresh: Boolean = false, untilMs: Long = 0L) {
        if (status(context) != "ready") return
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(channel, "收藏和转写", NotificationManager.IMPORTANCE_DEFAULT)
                    .apply { setSound(null, null) })
        }
        val open = PendingIntent.getActivity(context, 0, Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val remaining = if (refresh && untilMs > 0L) {
            (untilMs - System.currentTimeMillis()).coerceAtLeast(1_000L)
        } else {
            ttl
        }
        val notification = NotificationCompat.Builder(context, channel)
            .setSmallIcon(R.drawable.ic_collect)
            .setContentTitle("灵感库")
            .setContentText(label(message))
            .setContentIntent(open)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setTimeoutAfter(remaining)
            .setSilent(true)
            .build()
        manager.notify(id, 1, notification)
        if (!refresh && pending(message)) {
            val extra = PersistableBundle().apply {
                putString("receipt", id)
                putLong("until", System.currentTimeMillis() + ttl)
            }
            val job = JobInfo.Builder(id.hashCode() and Int.MAX_VALUE, ComponentName(context, CaptureStatusJob::class.java))
                .setExtras(extra)
                .setMinimumLatency(4_000)
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED)
                .setBackoffCriteria(10_000, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                .build()
            context.getSystemService(JobScheduler::class.java).schedule(job)
        }
    }
}

/** Only a receipt ID is scheduled. Stop on dismissal, expiry or a terminal result. */
class CaptureStatusJob : JobService() {
    private val worker = Executors.newFixedThreadPool(2)
    private val main = Handler(android.os.Looper.getMainLooper())
    private val active = mutableMapOf<Int, Runnable>()

    override fun onStartJob(params: JobParameters): Boolean {
        val id = params.extras.getString("receipt") ?: return false
        val manager = getSystemService(NotificationManager::class.java)
        fun watching() = params.extras.getLong("until") > System.currentTimeMillis() &&
            manager.activeNotifications.any { it.tag == id && it.id == 1 }
        if (!watching()) return false
        // Android may batch fresh jobs for minutes. Keep the first few reads
        // in this job, then hand long tasks back to the system for backoff.
        val delays = longArrayOf(6_000, 12_000, 22_000)
        var next = 0
        val task = object : Runnable {
            fun finish(retry: Boolean) {
                active.remove(params.jobId)
                jobFinished(params, retry)
            }

            override fun run() {
                if (!watching()) return finish(false)
                worker.execute {
                    val result = runCatching {
                        val credential = DeviceCredential(noBackupFilesDir).read() ?: return@runCatching null
                        PendingSync.status(credential, id)
                    }
                    main.post {
                        if (active[params.jobId] !== this) return@post
                        if (!watching()) return@post finish(false)
                        if (result.isFailure) {
                            val err = result.exceptionOrNull()
                            val permanent = err is PendingSync.Failed && (
                                err.failure == PendingSync.Failure.Rejected ||
                                err.failure == PendingSync.Failure.ChangedIdentity ||
                                err.failure == PendingSync.Failure.InvalidDevice
                            )
                            return@post finish(!permanent)
                        }
                        val message = result.getOrNull()
                        if (message == null) {
                            manager.cancel(id, 1)
                            return@post finish(false)
                        }
                        runCatching {
                            CaptureAlerts.show(
                                this@CaptureStatusJob,
                                id,
                                message,
                                refresh = true,
                                untilMs = params.extras.getLong("until"),
                            )
                        }
                        if (!CaptureAlerts.pending(message)) return@post finish(false)
                        if (next >= delays.size) return@post finish(true)
                        main.postDelayed(this, delays[next++])
                    }
                }
            }
        }
        active[params.jobId] = task
        main.post(task)
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        active.remove(params.jobId)?.let { main.removeCallbacks(it) }
        return params.extras.getLong("until") > System.currentTimeMillis()
    }

    override fun onDestroy() {
        active.clear()
        main.removeCallbacksAndMessages(null)
        worker.shutdownNow()
        super.onDestroy()
    }
}
