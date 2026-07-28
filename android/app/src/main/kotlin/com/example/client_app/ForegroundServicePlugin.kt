// android/app/src/main/kotlin/com/example/client_app/ForegroundServicePlugin.kt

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

class ForegroundServicePlugin(
    private val context: Context,
    private val channel: MethodChannel
) : MethodChannel.MethodCallHandler {

    private var notificationManager: NotificationManager? = null

    companion object {
        private const val NOTIFICATION_ID = 7744
        fun registerWith(flutterEngine: FlutterEngine, context: Context) {
            val channel = MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "com.transitoo/foreground_service"
            )
            channel.setMethodCallHandler(ForegroundServicePlugin(context, channel))
        }
    }

    init {
        notificationManager =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "startService" -> {
                val title = call.argument<String>("title") ?: "Transitoo"
                val body = call.argument<String>("body") ?: "Connected"
                val channelId = call.argument<String>("channelId") ?: "transitoo_service"
                val channelName = call.argument<String>("channelName") ?: "Background Service"

                startForegroundService(title, body, channelId, channelName)
                result.success("started")
            }
            "stopService" -> {
                stopForegroundService()
                result.success("stopped")
            }
            else -> result.notImplemented()
        }
    }

    private fun startForegroundService(
        title: String,
        body: String,
        channelId: String,
        channelName: String
    ) {
        // Create low-importance channel (silent, no popup)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                channelName,
                NotificationManager.IMPORTANCE_LOW // Silent — no sound, no popup
            ).apply {
                description = "Keeps Transitoo connected for real-time order updates"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_SECRET
            }
            notificationManager?.createNotificationChannel(channel)
        }

        // Build the persistent notification
        val notificationIntent = context.packageManager
            .getLaunchIntentForPackage(context.packageName)

        val pendingIntent = PendingIntent.getActivity(
            context,
            0,
            notificationIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(context, channelId)
            .setContentTitle(title)
            .setContentText(body)
            .setSmallIcon(android.R.drawable.ic_popup_sync)
            .setContentIntent(pendingIntent)
            .setOngoing(true)              // Can't be swiped away
            .setSilent(true)               // No sound
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_SECRET) // Hidden from lock screen
            .build()

        // Start as foreground service
        val serviceIntent = android.content.Intent(
            context,
            ForegroundNotificationService::class.java
        )
        serviceIntent.putExtra("notification", notification)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.startForegroundService(serviceIntent)
        } else {
            context.startService(serviceIntent)
        }
    }

    private fun stopForegroundService() {
        val serviceIntent = android.content.Intent(
            context,
            ForegroundNotificationService::class.java
        )
        context.stopService(serviceIntent)
    }
}