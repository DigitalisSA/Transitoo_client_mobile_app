// android/app/src/main/kotlin/com/example/client_app/ForegroundNotificationService.kt
// Download-scoped foreground service. Runs ONLY while an update APK is
// downloading, so Android keeps the process alive in the background and
// the progress notification stays live in the status bar.
package com.example.client_app

import android.app.Notification
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.ServiceCompat

class ForegroundNotificationService : Service() {

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val notification: Notification? =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent?.getParcelableExtra("notification", Notification::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent?.getParcelableExtra("notification")
            }

        if (notification != null) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ServiceCompat.startForeground(
                    this,
                    ForegroundServicePlugin.PROGRESS_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
                )
            } else {
                ServiceCompat.startForeground(
                    this,
                    ForegroundServicePlugin.PROGRESS_ID,
                    notification,
                    0
                )
            }
        } else {
            stopSelf()
        }

        // If the OS kills us, Dart is gone too — the .part file persists and
        // the download resumes on the next app launch. No sticky restart
        // with a stale notification.
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    // Android 15+ dataSync time limit (6 h) — stop cleanly if reached.
    override fun onTimeout(startId: Int) {
        stopSelf()
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        stopSelf()
    }

    override fun onDestroy() {
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }
}