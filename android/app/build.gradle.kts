import java.util.Base64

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

// TinyASR JNI lib (v1.0.30): prebuilt arm64 .so committed as base64
// text (android/app/tinyasr/libtinyasrjni.so.b64, decoded sha256
// 0280a9e70f0e621e65980db88ffb771defe6f4d0f8d566c3fed4ba668ad9cc4c)
// because the repo push route cannot carry binary files, and the
// workflow file cannot be edited (GitHub App has no Workflows
// permission), so CI cannot decode it in a workflow step either.
// Decode into a GENERATED dir registered as a jniLibs srcDir, and
// make every other task depend on the decode so merge/strip/native
// tasks never read it before it exists. NOTE: `java.util.Base64`
// does NOT compile in a Gradle Kotlin DSL script (`java` is the
// script accessor) — that unresolved reference failed CI #125-#131;
// the import at the top of this file is required.
val tinyAsrEncoded = file("tinyasr/libtinyasrjni.so.b64")
val tinyAsrJniDir = layout.buildDirectory.dir("generated/tinyasrJniLibs")
val decodeTinyAsrJni = tasks.register("decodeTinyAsrJni") {
    val encoded = tinyAsrEncoded
    val outDir = tinyAsrJniDir
    inputs.file(encoded)
    outputs.dir(outDir)
    doLast {
        val dest = outDir.get().asFile.resolve("arm64-v8a/libtinyasrjni.so")
        dest.parentFile.mkdirs()
        dest.writeBytes(Base64.getMimeDecoder().decode(encoded.readText()))
    }
}
android {
    sourceSets {
        getByName("main") {
            jniLibs.srcDir(tinyAsrJniDir.get().asFile)
        }
    }
}
tasks.configureEach {
    if (name != "decodeTinyAsrJni" && name != "clean") {
        dependsOn(decodeTinyAsrJni)
    }
}
