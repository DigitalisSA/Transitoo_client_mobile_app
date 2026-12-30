package com.example.client_app

import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

class AppUpdatePlugin(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        fun registerWith(flutterEngine: FlutterEngine, context: Context) {
            val channel = MethodChannel(
                flutterEngine.dartExecutor.binaryMessenger,
                "com.transitoo/app_update"
            )
            channel.setMethodCallHandler(AppUpdatePlugin(context))
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAndroidId" -> {
                val id = Settings.Secure.getString(
                    context.contentResolver, Settings.Secure.ANDROID_ID
                ) ?: ""
                result.success(id)
            }

            "canRequestInstalls" -> {
                val can = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                    context.packageManager.canRequestPackageInstalls()
                else true
                result.success(can)
            }

            "openInstallSettings" -> {
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        val intent = Intent(
                            Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + context.packageName)
                        ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        context.startActivity(intent)
                    } else {
                        context.startActivity(
                            Intent(Settings.ACTION_SECURITY_SETTINGS)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        )
                    }
                    result.success(true)
                } catch (e: Exception) {
                    result.error("SETTINGS_FAILED", e.message, null)
                }
            }

            // NEW — pre-flight: verify package, signature and versionCode
            // BEFORE opening the system installer. Prevents the cryptic
            // "package conflicts with an existing package" dialog when the
            // APK was signed with a different key (debug vs release).
            "verifyApk" -> {
                val path = call.argument<String>("path")
                if (path == null || !File(path).exists()) {
                    result.success(mapOf("ok" to false, "reason" to "parse"))
                    return
                }
                try {
                    val pm = context.packageManager
                    val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                        PackageManager.GET_SIGNING_CERTIFICATES
                    else
                        @Suppress("DEPRECATION") PackageManager.GET_SIGNATURES

                    val apk = pm.getPackageArchiveInfo(path, flags)
                    if (apk == null) {
                        result.success(mapOf("ok" to false, "reason" to "parse"))
                        return
                    }
                    val installed = pm.getPackageInfo(context.packageName, flags)

                    val apkVc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                        apk.longVersionCode else apk.versionCode.toLong()
                    val instVc = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P)
                        installed.longVersionCode else installed.versionCode.toLong()

                    val pkgOk = apk.packageName == context.packageName
                    val a = signatureDigests(apk)
                    val b = signatureDigests(installed)
                    // Fail-open if either side exposes no certs (OEM quirks).
                    val sigOk = a.isEmpty() || b.isEmpty() || a.intersect(b).isNotEmpty()

                    val reason = when {
                        !pkgOk -> "package"
                        !sigOk -> "signature"
                        apkVc <= instVc -> "version"
                        else -> ""
                    }
                    result.success(
                        mapOf(
                            "ok" to reason.isEmpty(),
                            "reason" to reason,
                            "apkVersionCode" to apkVc,
                            "apkPackageName" to (apk.packageName ?: "")
                        )
                    )
                } catch (e: Exception) {
                    // Fail-open: let the system installer decide.
                    result.success(mapOf("ok" to true, "reason" to ""))
                }
            }

            "installApk" -> {
                val path = call.argument<String>("path")
                if (path == null) { result.error("NO_PATH", "Missing APK path", null); return }
                val file = File(path)
                if (!file.exists()) { result.error("NO_FILE", "APK not found", null); return }
                try {
                    val uri = FileProvider.getUriForFile(
                        context, context.packageName + ".updateprovider", file
                    )
                    val intent = Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
                    }
                    context.startActivity(intent)
                    result.success(true)
                } catch (e: Exception) {
                    result.error("INSTALL_FAILED", e.message, null)
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun signatureDigests(info: PackageInfo): Set<String> {
        val sigs: Array<Signature> = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val si = info.signingInfo ?: return emptySet()
            if (si.hasMultipleSigners()) si.apkContentsSigners
            else si.signingCertificateHistory
        } else {
            @Suppress("DEPRECATION")
            info.signatures ?: return emptySet()
        }
        val md = MessageDigest.getInstance("SHA-256")
        return sigs.map {
            md.digest(it.toByteArray()).joinToString("") { b -> "%02x".format(b) }
        }.toSet()
    }
}