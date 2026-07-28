// android/app/src/main/kotlin/com/example/client_app/MainActivity.kt

package com.example.client_app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ForegroundServicePlugin.registerWith(flutterEngine, this)
    }
}