allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}
// v1.0.16: some plugin libraries (onnxruntime) are compiled against
// android-33 while their own AndroidX dependencies require compileSdk
// 34 or later, so their checkReleaseAarMetadata task fails the whole
// build. Raise every library project that sits below the app's
// compileSdk (36 — Flutter 3.47.8's default) up to 36. Compile-time
// only: targetSdk, minSdk and runtime behavior are untouched. The hook
// is registered from beforeProject (not a subprojects afterEvaluate):
// Flutter evaluates plugin projects early, and calling afterEvaluate
// on an already evaluated project is an error — beforeProject always
// runs first, so the callback is in place before any project finishes
// evaluating and before AGP reads the value.
// (Same mechanism as Jaani Studio's android/build.gradle.kts, which
// raises libraries to 37 to match its app compileSdk of 37.)
gradle.beforeProject {
    afterEvaluate {
        val libraryExtension =
            extensions.findByType(com.android.build.gradle.LibraryExtension::class.java)
        if (libraryExtension != null && (libraryExtension.compileSdk ?: 0) < 36) {
            libraryExtension.compileSdk = 36
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
