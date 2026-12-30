package com.nigraantv.audiobox

import android.content.ComponentName
import android.content.ContentValues
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// TTS Studio share entry (v1.0.10): the ACTION_SEND intent-filter in
/// AndroidManifest.xml lets other apps share text into this app. The
/// shared text is stashed here (launch + new intent while running)
/// and served one-shot over the `nigraan.tts/share` MethodChannel —
/// Dart reads it via SharedTextService.takeSharedText() and pre-fills
/// the TTS Studio text box. Nothing else in the activity changes.
///
/// Share & Earn (v1.0.14): the https App Link
/// (nigraantv.xyz/apps/?ref=CODE) and the `audiobox://ref/CODE`
/// scheme are stashed the same way and served over the second
/// `audio_box/referral` MethodChannel (onLink push + getInitialLink);
/// the existing share channel is untouched.
class MainActivity : FlutterActivity() {
    private var sharedText: String? = null
    private var referralLink: String? = null
    private var referralMethodChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_SEND &&
            intent.type?.startsWith("text/") == true
        ) {
            sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        }
        // Referral deep link (v1.0.14): https App Link
        // nigraantv.xyz/apps/?ref=CODE or audiobox://ref/CODE.
        // ACTION_VIEW with a ref code is stashed and pushed to Dart;
        // anything else is ignored (e.g. a plain /apps/ visit).
        if (intent?.action == Intent.ACTION_VIEW) {
            val uri = intent.data
            val ref = uri?.getQueryParameter("ref")
                ?: if (uri?.scheme == "audiobox" && uri.host == "ref") {
                    uri.pathSegments.firstOrNull()
                } else {
                    null
                }
            if (!ref.isNullOrEmpty()) {
                val link = uri.toString()
                // If Dart is already listening, push it live;
                // otherwise stash it for getInitialLink.
                if (referralMethodChannel != null) {
                    referralMethodChannel?.invokeMethod("onLink", link)
                } else {
                    referralLink = link
                }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nigraan.tts/share",
        ).setMethodCallHandler { call, result ->
            if (call.method == "getSharedText") {
                result.success(sharedText)
                sharedText = null
            } else {
                result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nigraan.launcher_icon",
        ).setMethodCallHandler { call, result ->
            if (call.method == "setLauncherIcon") {
                val icon = call.argument<String>("icon") ?: "default"
                result.success(setLauncherIcon(icon))
            } else {
                result.notImplemented()
            }
        }
        // Referral deep links (v1.0.14) — second channel; the
        // nigraan.tts/share channel above is untouched.
        // getInstallReferrer is NOT implemented natively (same as
        // Jaani Studio): Dart treats it as "no referrer".
        referralMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "audio_box/referral",
        )
        referralMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialLink" -> {
                    result.success(referralLink)
                    referralLink = null
                }
                else -> result.notImplemented()
            }
        }
        // Gallery save (v1.0.24): copy a rendered clip into the
        // public Movies/MagicBox collection so it shows in the
        // gallery (app-specific folders are never scanned).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "audio_box/gallery",
        ).setMethodCallHandler { call, result ->
            if (call.method == "saveVideo") {
                val path = call.argument<String>("path")
                result.success(path != null && saveVideoToGallery(path))
            } else {
                result.notImplemented()
            }
        }
        // Animation Clips encoder (v1.0.23): hardware AVC +
        // MediaMuxer, frames streamed from Dart as YUV420.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "audio_box/animation_encoder",
        ).setMethodCallHandler(AnimationEncoder())
        // TinyASR Urdu captions (v1.0.30): session-mode native
        // transcription over libtinyasrjni.so (arm64 only; Dart
        // checks the ABI and falls back before ever calling).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "audio_box/tinyasr",
        ).setMethodCallHandler(TinyAsrChannel())
    }

    /// Copy [path] into Movies/MagicBox via MediaStore
    /// (Android 10+: no permission; older: public Movies folder
    /// + media scan). Never throws.
    private fun saveVideoToGallery(path: String): Boolean {
        return try {
            val src = File(path)
            if (!src.exists() || src.length() == 0L) return false
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val values = ContentValues().apply {
                    put(MediaStore.Video.Media.DISPLAY_NAME, src.name)
                    put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                    put(
                        MediaStore.Video.Media.RELATIVE_PATH,
                        Environment.DIRECTORY_MOVIES + "/MagicBox",
                    )
                    put(MediaStore.Video.Media.IS_PENDING, 1)
                }
                val uri: Uri = contentResolver.insert(
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                    values,
                ) ?: return false
                contentResolver.openOutputStream(uri)?.use { out ->
                    src.inputStream().use { it.copyTo(out) }
                } ?: return false
                values.clear()
                values.put(MediaStore.Video.Media.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                true
            } else {
                @Suppress("DEPRECATION")
                val dir = File(
                    Environment.getExternalStoragePublicDirectory(
                        Environment.DIRECTORY_MOVIES,
                    ),
                    "MagicBox",
                )
                if (!dir.exists()) dir.mkdirs()
                val dest = File(dir, src.name)
                src.inputStream().use { input ->
                    dest.outputStream().use { input.copyTo(it) }
                }
                MediaScannerConnection.scanFile(
                    this,
                    arrayOf(dest.absolutePath),
                    arrayOf("video/mp4"),
                    null,
                )
                true
            }
        } catch (_: Exception) {
            false
        }
    }

    /// Launcher icon switch (v1.0.13). "classic" = the red-speaker
    /// alias, anything else = the default icon. Exactly one launcher
    /// component is enabled at all times; DONT_KILL_APP so the
    /// running app is not restarted by the switch — the launcher
    /// picks the new icon up. Never throws.
    private fun setLauncherIcon(icon: String): Boolean {
        return try {
            val pm = packageManager
            val main = ComponentName(this, MainActivity::class.java)
            val classic =
                ComponentName(this, "com.nigraantv.audiobox.LauncherClassic")
            if (icon == "classic") {
                pm.setComponentEnabledSetting(
                    classic,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP,
                )
                pm.setComponentEnabledSetting(
                    main,
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            } else {
                pm.setComponentEnabledSetting(
                    main,
                    PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
                    PackageManager.DONT_KILL_APP,
                )
                pm.setComponentEnabledSetting(
                    classic,
                    PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
            }
            true
        } catch (_: Exception) {
            false
        }
    }
}
