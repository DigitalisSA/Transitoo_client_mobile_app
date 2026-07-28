// android/app/src/main/kotlin/com/example/client_app/ForegroundNotificationService.kt

package com.example.client_app

import android.app.Notification
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder

class ForegroundNotificationService : Service() {

    companion object {
        private const val NOTIFICATION_ID = 7744
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent?.getParcelableExtra("notification", Notification::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent?.getParcelableExtra("notification")
        }

        if (notification != null) {
            startForeground(NOTIFICATION_ID, notification)
        }

        // START_STICKY = Android will restart this service if killed
        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        super.onDestroy()
        stopForeground(STOP_FOREGROUND_REMOVE)
    }
}