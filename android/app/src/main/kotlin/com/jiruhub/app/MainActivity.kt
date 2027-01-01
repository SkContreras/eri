package com.jiruhub.app

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateFiles : FileProvider()

class MainActivity : FlutterActivity() {
    private var pending: Pair<String, MethodChannel.Result>? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (packageName.endsWith(".tv")) return
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eri/android_updates")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "unmetered" -> result.success(
                        !(getSystemService(CONNECTIVITY_SERVICE) as ConnectivityManager).isActiveNetworkMetered
                    )
                    "install" -> {
                        val version = call.arguments as? String
                        if (version == null || pending != null) {
                            result.error("busy", null, null)
                        } else if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
                            pending = version to result
                            try {
                                startActivityForResult(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")), 21804)
                            } catch (_: Exception) {
                                pending = null
                                result.error("permission", null, null)
                            }
                        } else install(version, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("FlutterActivity activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 21804) return
        val (version, result) = pending ?: return
        pending = null
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            result.error("permission", null, null)
        } else install(version, result)
    }

    @Suppress("DEPRECATION")
    private fun verify(file: File, version: String): Boolean {
        val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                    else PackageManager.GET_SIGNATURES
        val current = packageManager.getPackageInfo(packageName, flags)
        val next = packageManager.getPackageArchiveInfo(file.path, flags) ?: return false
        fun code(p: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) p.longVersionCode else p.versionCode.toLong()
        fun signers(p: PackageInfo) = if (Build.VERSION.SDK_INT >= 28)
            p.signingInfo?.apkContentsSigners?.toSet() else p.signatures?.toSet()
        val expected = signers(current)
        return next.packageName == packageName && next.versionName == version &&
            code(next) > code(current) && !expected.isNullOrEmpty() && signers(next) == expected
    }

    private fun install(version: String, result: MethodChannel.Result) {
        val file = File(cacheDir, "eri-update/update.apk")
        Thread {
            val verified = runCatching { verify(file, version) }.getOrDefault(false)
            runOnUiThread {
                if (!verified || isFinishing || isDestroyed) {
                    result.error("invalid", null, null)
                } else try {
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    startActivity(Intent(Intent.ACTION_INSTALL_PACKAGE, uri)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    result.success(null)
                } catch (_: Exception) {
                    result.error("installer", null, null)
                }
            }
        }.start()
    }
}
