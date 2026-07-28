// android/app/src/main/kotlin/com/example/client_app/BootReceiver.kt

package com.example.client_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) {
            // The app's FCM will be re-registered automatically
            // by Firebase when the app next starts.
            // The foreground service will restart when the user opens the app.
            println("[BootReceiver] Device rebooted — Transitoo FCM will re-register on next app open")
        }
    }
}