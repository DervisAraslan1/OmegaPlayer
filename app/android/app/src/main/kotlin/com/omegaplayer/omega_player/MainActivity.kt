package com.omegaplayer.omega_player

import android.app.PictureInPictureParams
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.util.Rational
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// Resim içinde resim (Netflix gibi): video oynarken ana ekrana çıkınca yüzen pencere.
/// Flutter tarafı lib/pip.dart: "enable" ile açılıp kapanır, değişiklik "changed" ile bildirilir.
class MainActivity : FlutterActivity() {
    private var pipEnabled = false
    private var channel: MethodChannel? = null
    private var folders: FolderAccess? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        folders = FolderAccess(this, flutterEngine.dartExecutor.binaryMessenger)
        // Telefonu TV'ye paylaşım: ön plan hizmeti (ShareService) uygulamayı ve Wi-Fi'ı uyanık tutar.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omega/share").setMethodCallHandler { call, result ->
            val i = Intent(this, ShareService::class.java)
            when (call.method) {
                "start" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= 33 &&
                            checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                            requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 4712)
                        }
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "stop" -> {
                    stopService(i)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "omega/pip").also {
            it.setMethodCallHandler { call, result ->
                when (call.method) {
                    "isTv" -> result.success(packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK))
                    "enable" -> {
                        pipEnabled = call.arguments == true
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun pipSupported(): Boolean =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE) &&
            // TV'de (Mi Stick) ana ekrana çıkınca yüzen pencere istenmez.
            !packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)

    @Deprecated("FolderAccess, klasör seçici için startActivityForResult kullanıyor")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (folders?.onResult(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        if (pipEnabled && pipSupported() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            try {
                enterPictureInPictureMode(PictureInPictureParams.Builder().setAspectRatio(Rational(16, 9)).build())
            } catch (_: Exception) {
            }
        }
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        channel?.invokeMethod("changed", isInPictureInPictureMode)
    }
}
