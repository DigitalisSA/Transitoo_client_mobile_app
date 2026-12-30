// android/app/src/main/kotlin/com/example/client_app/ForegroundServicePlugin.kt
// Repurposed: NO more permanent "Connected" keep-alive notification.
// This plugin now drives a DOWNLOAD-SCOPED foreground service + a live
// progress notification in the status bar, and result notifications
// ("Update ready to install" / "Download paused — tap to resume").
package com.example.client_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class ForegroundServicePlugin(private val context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val PROGRESS_ID = 7744
        const val RESULT_ID = 7745
        const val PROGRESS_CHANNEL = "transitoo_updates_progress"
        const val ALERT_CHANNEL = "transitoo_updates_alerts"

        fun registerWith(flutterEngine: FlutterEngine, context: Context) {
            val channel = MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "com.transitoo/foreground_service"
            )
            channel.setMethodCallHandler(
                ForegroundServicePlugin(context.applicationContext)
            )
        }
    }

    private val nm =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    private var running = false

    init {
        createChannels()
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Silent progress channel — no sound, no heads-up, no badge.
            val progress = NotificationChannel(
                PROGRESS_CHANNEL,
                "Update download",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Progress while a Transitoo update downloads"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(null, null)
                enableVibration(false)
            }
            // Result channel — normal alert once (ready / paused).
            val alerts = NotificationChannel(
                ALERT_CHANNEL,
                "Update status",
                NotificationManager.IMPORTANCE_DEFAULT
            ).apply {
                description = "Update ready to install / download issues"
                setShowBadge(true)
            }
            nm.createNotificationChannel(progress)
            nm.createNotificationChannel(alerts)
        }
    }

    private fun launchIntent(): PendingIntent {
        val intent = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?: Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setPackage(context.packageName)
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(
            context,
            1001,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun progressNotification(
        title: String,
        body: String,
        progress: Int
    ): Notification {
        val builder = NotificationCompat.Builder(context, PROGRESS_CHANNEL)
            .setSmallIcon(R.drawable.ic_stat_update)
            .setContentTitle(title)
            .setContentText(body)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(launchIntent())
        if (progress < 0) {
            builder.setProgress(100, 0, true)   // indeterminate
        } else {
            builder.setProgress(100, progress.coerceIn(0, 100), false)
        }
        return builder.build()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startDownload" -> {
                val title = call.argument<String>("title") ?: "Transitoo"
                val body = call.argument<String>("body") ?: ""
                val progress = call.argument<Int>("progress") ?: -1
                val notification = progressNotification(title, body, progress)
                val serviceIntent = Intent(
                    context, ForegroundNotificationService::class.java
                ).putExtra("notification", notification)
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        context.startForegroundService(serviceIntent)
                    } else {
                        context.startService(serviceIntent)
                    }
                } catch (e: Exception) {
                    // Android 12+ can refuse a background FGS start (e.g. an
                    // auto-retry fired while backgrounded). Degrade gracefully:
                    // still show a regular progress notification; the Dart
                    // download keeps running while the process is alive.
                    nm.notify(PROGRESS_ID, notification)
                }
                running = true
                result.success("started")
            }

            "updateDownload" -> {
                val title = call.argument<String>("title") ?: "Transitoo"
                val body = call.argument<String>("body") ?: ""
                val progress = call.argument<Int>("progress") ?: -1
                // Notifying the SAME id live-updates the foreground
                // service notification — no service round-trip needed.
                nm.notify(PROGRESS_ID, progressNotification(title, body, progress))
                result.success("updated")
            }

            "finishDownload" -> {
                val showResult = call.argument<Boolean>("showResult") ?: false
                val success = call.argument<Boolean>("success") ?: true
                val title = call.argument<String>("title") ?: "Transitoo"
                val body = call.argument<String>("body") ?: ""
                stopDownloadService()
                if (showResult) {
                    val notification = NotificationCompat.Builder(context, ALERT_CHANNEL)
                        .setSmallIcon(R.drawable.ic_stat_update)
                        .setContentTitle(title)
                        .setContentText(body)
                        .setStyle(NotificationCompat.BigTextStyle().bigText(body))
                        .setAutoCancel(true)
                        .setContentIntent(launchIntent())
                        .setPriority(
                            if (success) NotificationCompat.PRIORITY_DEFAULT
                            else NotificationCompat.PRIORITY_HIGH
                        )
                        .build()
                    nm.notify(RESULT_ID, notification)
                }
                result.success("finished")
            }

            "cancelDownload" -> {
                stopDownloadService()
                nm.cancel(RESULT_ID)
                result.success("cancelled")
            }

            else -> result.notImplemented()
        }
    }

    private fun stopDownloadService() {
        running = false
        context.stopService(
            Intent(context, ForegroundNotificationService::class.java)
        )
        nm.cancel(PROGRESS_ID)
    }
}