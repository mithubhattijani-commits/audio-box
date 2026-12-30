package com.nigraantv.audiobox

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/// TinyASR Urdu captions bridge (v1.0.30).
///
/// Native side: `libtinyasrjni.so` (arm64-v8a only, in jniLibs) —
/// our own JNI wrapper (cpp/tinyasr_jni.c) around the dkaraush/
/// tinyasr Rust library (Apache-2.0). The pub.dev tinyasr_flutter
/// package is GPL and is deliberately NOT used.
///
/// SESSION mode only: file mode dropped a real voice note with
/// long silence whole (2026-12-30 A/B test), session mode did
/// not. Dart pushes 16 kHz mono float chunks and gets back the
/// engine's JSON events (commit words with timings); partial /
/// eou events are ignored on the Dart side.
///
/// All native calls run on one background thread: inference must
/// never block the UI thread, and the JNI session state is
/// single-session by design (Dart serializes transcriptions).
object TinyAsrNative {
    init {
        System.loadLibrary("tinyasrjni")
    }

    external fun nativeLoad(asrPath: String, vadPath: String): String
    external fun nativeSessionStart(): String
    external fun nativePush(pcm: FloatArray): String
    external fun nativeFinish(): String
}

class TinyAsrChannel : MethodChannel.MethodCallHandler {
    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        // Loading the library can fail on a non-arm64 phone; Dart
        // checks the ABI first and never calls here there, but a
        // failure must surface as an error (fallback), not a crash.
        executor.execute {
            try {
                val out: String = when (call.method) {
                    "load" -> TinyAsrNative.nativeLoad(
                        call.argument<String>("modelPath") ?: "",
                        call.argument<String>("vadPath") ?: "",
                    )
                    "sessionStart" -> TinyAsrNative.nativeSessionStart()
                    "push" -> TinyAsrNative.nativePush(
                        call.argument<FloatArray>("pcm") ?: FloatArray(0),
                    )
                    "finish" -> TinyAsrNative.nativeFinish()
                    else -> {
                        mainHandler.post { result.notImplemented() }
                        return@execute
                    }
                }
                mainHandler.post { result.success(out) }
            } catch (e: Throwable) {
                mainHandler.post {
                    result.error("tinyasr_native", e.message, null)
                }
            }
        }
    }
}
