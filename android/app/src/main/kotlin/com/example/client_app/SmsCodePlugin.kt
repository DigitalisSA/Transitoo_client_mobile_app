// android/app/src/main/kotlin/com/example/client_app/SmsCodePlugin.kt
// SMS auto-read for the OTP screen.
//  - Dynamic BroadcastReceiver for SMS_RECEIVED (no manifest receiver →
//    nothing runs outside the OTP flow).
//  - Only accepts messages containing "Transitoo" + a standalone 6-digit code.
//  - Multipart-safe: parts are assembled per sender before matching.
//  - Hardened: only the SYSTEM can deliver to this receiver
//    (broadcastPermission = BROADCAST_SMS).
package com.example.client_app

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class SmsCodePlugin private constructor(private val context: Context) :
    MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val METHOD_CHANNEL = "com.transitoo/sms_code"
        private const val EVENT_CHANNEL = "com.transitoo/sms_code/events"

        @Volatile
        private var instance: SmsCodePlugin? = null

        fun registerWith(flutterEngine: FlutterEngine, context: Context) {
            val plugin = SmsCodePlugin(context.applicationContext)
            instance = plugin
            MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL
            ).setMethodCallHandler(plugin)
            EventChannel(
                flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL
            ).setStreamHandler(plugin)
        }

        /// Called from MainActivity.onDestroy — the receiver must never
        /// outlive the Flutter engine.
        fun shutdown() {
            instance?.stopListening()
            instance = null
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private var events: EventChannel.EventSink? = null
    private var receiver: BroadcastReceiver? = null

    // ── MethodChannel: start / stop ──
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> { startListening(); result.success(true) }
            "stop" -> { stopListening(); result.success(true) }
            "isListening" -> result.success(receiver != null)
            else -> result.notImplemented()
        }
    }

    // ── EventChannel: code stream ──
    override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
        events = sink
    }

    override fun onCancel(arguments: Any?) {
        events = null
        stopListening()
    }

    private fun startListening() {
        if (receiver != null) return

        val r = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context?, intent: Intent?) {
                if (intent?.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
                val messages =
                    Telephony.Sms.Intents.getMessagesFromIntent(intent) ?: return

                // Assemble multipart SMS per sender (parts arrive in order).
                val bodies = LinkedHashMap<String, StringBuilder>()
                for (m in messages) {
                    val from = m.originatingAddress ?: ""
                    bodies.getOrPut(from) { StringBuilder() }
                        .append(m.messageBody ?: "")
                }

                for (body in bodies.values) {
                    val code = extractTransitooCode(body.toString()) ?: continue
                    mainHandler.post { events?.success(code) }
                    break // one code per broadcast
                }
            }
        }

        val filter = IntentFilter(Telephony.Sms.Intents.SMS_RECEIVED_ACTION)
        try {
            // "android.permission.BROADCAST_SMS" is held ONLY by the system →
            // no other app can spoof an SMS into this receiver.
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(
                    r, filter,
                    "android.permission.BROADCAST_SMS", null,
                    Context.RECEIVER_EXPORTED
                )
            } else {
                context.registerReceiver(
                    r, filter, "android.permission.BROADCAST_SMS", null
                )
            }
            receiver = r
        } catch (e: Exception) {
            // RECEIVE_SMS not granted yet / OEM restriction — fail soft,
            // manual entry keeps working.
        }
    }

    private fun stopListening() {
        receiver?.let {
            try { context.unregisterReceiver(it) } catch (_: Exception) {}
        }
        receiver = null
    }

    /// "Transitoo 483920" · "Transitoo: 483920" · "Your Transitoo code is
    /// 483920" · "483920 is your Transitoo code" — all match.
    /// A 6-digit window inside a longer number (phone numbers…) never matches.
    private fun extractTransitooCode(body: String): String? {
        if (body.isBlank()) return null
        if (!body.contains("transitoo", ignoreCase = true)) return null

        // 1) Prefer the code close to the brand name.
        Regex("""transitoo\D{0,60}?(\d{6})(?!\d)""", RegexOption.IGNORE_CASE)
            .find(body)?.let { return it.groupValues[1] }

        // 2) Fallback: any standalone 6-digit group in a Transitoo message.
        return Regex("""(?<!\d)(\d{6})(?!\d)""")
            .find(body)?.groupValues?.get(1)
    }
}