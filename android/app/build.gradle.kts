plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.nigraantv.audiobox"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

// Release signing — PERMANENT key (created 15 Nov 2026). The keystore
    // is stored ENCRYPTED in the repo (android/app/release.keystore.enc)
    // and decrypted in CI with the KEYSTORE_PASSPHRASE repo secret; the
    // same passphrase is the keystore password AND the key password.
    // Every release build is signed with the SAME key, so installed apps
    // update without uninstalling. Never commit the plaintext
    // release.keystore — it is gitignored and backed up outside the repo.
    val keystoreFile = System.getenv("KEYSTORE_FILE")
    val keystorePassword = System.getenv("KEYSTORE_PASSWORD")
    val keyAlias = System.getenv("KEY_ALIAS")
    val keyPassword = System.getenv("KEY_PASSWORD")
    defaultConfig {
        // FIXED FOREVER: com.nigraantv.audiobox. Never change this.
        applicationId = "com.nigraantv.audiobox"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystoreFile != null) {
                storeFile = rootProject.file(keystoreFile)
                storePassword = keystorePassword
                this.keyAlias = keyAlias
                this.keyPassword = keyPassword
            }
        }
    }

    buildTypes {
        release {
            // Signed with the permanent key when the env vars are set
            // (CI); plain debug key only for local development builds.
            signingConfig = if (keystoreFile != null) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

// TinyASR JNI lib (v1.0.30): the prebuilt arm64 .so is committed as
// base64 text (android/app/tinyasr/libtinyasrjni.so.b64, sha256 of the
// decoded .so: 0280a9e70f0e621e65980db88ffb771defe6f4d0f8d566c3fed4ba668ad9cc4c)
// because the repo push route cannot carry binary files. Decode it
// into jniLibs before any JNI merge/strip task so CI needs no Rust/NDK
// step. Rebuild recipe: tools/build-tinyasr-jni.sh, then re-encode.
val decodeTinyAsrJni = tasks.register("decodeTinyAsrJni") {
    val encoded = file("tinyasr/libtinyasrjni.so.b64")
    val decoded = file("src/main/jniLibs/arm64-v8a/libtinyasrjni.so")
    inputs.file(encoded)
    outputs.file(decoded)
    doLast {
        val bytes = java.util.Base64.getMimeDecoder()
            .decode(encoded.readText())
        decoded.parentFile.mkdirs()
        decoded.writeBytes(bytes)
    }
}
// Every task that can consume jniLibs must depend on the decode,
// otherwise Gradle 9 fails the build on the implicit dependency
// (merge/strip/extract-native-symbol tasks all read jniLibs).
tasks.matching {
    it.name != "decodeTinyAsrJni" &&
        (it.name.contains("Jni") || it.name.contains("Native") ||
            it.name.contains("StripDebugSymbols"))
}.configureEach { dependsOn(decodeTinyAsrJni) }

// TEMP diagnostic (remove after CI green): CI log is not readable
// from here, so surface each task name as a workflow annotation;
// the last one before failure names the failing task.
tasks.configureEach {
    doFirst { println("::warning::TASK-START " + name) }
}
