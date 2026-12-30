package com.example.client_app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ForegroundServicePlugin.registerWith(flutterEngine, this)
        AppUpdatePlugin.registerWith(flutterEngine, this)
        SmsCodePlugin.registerWith(flutterEngine, this) // ← NEW
    }

    override fun onDestroy() {
        // The SMS receiver must never outlive the engine (privacy + leak).
        SmsCodePlugin.shutdown()

        // If the activity is truly finishing (swipe-away / back-exit), the
        // Dart download dies with the engine — stop the download service so
        // no stale progress notification lingers. The .part file survives;
        // the download resumes on next launch.
        if (isFinishing) {
            stopService(Intent(this, ForegroundNotificationService::class.java))
        }
        super.onDestroy()
    }
}