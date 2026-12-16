import java.net.URLClassLoader
import java.util.Properties

plugins {
    id("com.android.application")

    id("org.jetbrains.kotlin.plugin.compose")
}

// The OCaml core .so is produced by scripts/build-android-native.sh; it
// takes minutes (and needs the OCaml cross toolchain), so Gradle calls it
// at most once per ABI unless the script is re-run.
val repoRoot = rootDir.parentFile
val appVersion = Properties().apply {
    File(repoRoot, "version.xcconfig").reader().use { load(it) }
}.getProperty("MARKETING_VERSION")
val buildRevision = providers.exec {
    workingDir(repoRoot)
    commandLine("git", "rev-parse", "--short=8", "HEAD")
}.standardOutput.asText.map(String::trim)
val androidAbi = providers.gradleProperty("logseqAndroidAbi")
    .orElse(providers.environmentVariable("LOGSEQ_ANDROID_ABI"))
    .getOrElse("arm64-v8a")
val nativeLibrary = layout.projectDirectory.file("src/main/jniLibs/$androidAbi/liblogseq_core.so")

val buildAndroidNativeCore = tasks.register("buildAndroidNativeCore") {
    group = "build"
    description = "Builds liblogseq_core.so for $androidAbi via scripts/build-android-native.sh"
    inputs.property("androidAbi", androidAbi)
    inputs.files(
        "src/main/cpp/CMakeLists.txt",
        "src/main/cpp/logseq_jni.c",
    )
    inputs.dir(File(repoRoot, "shared"))
    inputs.files(
        File(repoRoot, "scripts/build-android-native.sh"),
        File(repoRoot, "scripts/build-android-sqlite.sh"),
    )
    outputs.file(nativeLibrary)
    doLast {
        val output = providers.exec {
            workingDir(repoRoot)
            environment("LOGSEQ_ANDROID_ABI", androidAbi)
            commandLine("bash", "scripts/build-android-native.sh")
        }
        output.result.get().assertNormalExitValue()
    }
}

// The native .so is only required when assembling an APK to run on a
// device/emulator; JVM unit tests and lint must work without it. Allow
// developers (and CI running `test`) to skip it.
val nativeCoreRequired =
    providers.gradleProperty("logseqRequireNativeCore").map(String::toBoolean).orElse(true)
android {
    namespace = "com.logseq.logseq"
    // The in-app language choice must work without Play language downloads.
    bundle { language { enableSplit = false } }
    testBuildType = providers.gradleProperty("logseqTestBuildType").getOrElse("debug")
    compileSdk { version = release(37) { minorApiLevel = 0 } }
    ndkVersion = "27.0.12077973"

    defaultConfig {
        applicationId = providers.gradleProperty("logseqApplicationId").getOrElse("rocks.pkb.deltos")
        minSdk = 28
        targetSdk = 36
        versionCode = providers.gradleProperty("logseqVersionCode")
            .orElse(providers.environmentVariable("LOGSEQ_ANDROID_VERSION_CODE"))
            .map { value ->
                value.toInt().also { require(it in 1..2_100_000_000) { "Invalid Android version code: $value" } }
            }.getOrElse(1)
        versionName = appVersion
        buildConfigField("String", "GIT_REVISION", "\"${buildRevision.get()}\"")
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        val firebaseResources = mapOf(
            "google_app_id" to "LOGSEQ_ANDROID_FIREBASE_APP_ID",
            "google_api_key" to "LOGSEQ_ANDROID_FIREBASE_API_KEY",
            "gcm_defaultSenderId" to "LOGSEQ_ANDROID_FIREBASE_SENDER_ID",
            "project_id" to "LOGSEQ_ANDROID_FIREBASE_PROJECT_ID",
        ).mapValues { (_, variable) -> providers.environmentVariable(variable).getOrElse("") }
        if (firebaseResources.values.any(String::isNotEmpty)) {
            check(firebaseResources.values.all(String::isNotEmpty)) { "Provide all four Firebase app configuration values" }
            firebaseResources.forEach { (key, value) -> resValue("string", key, value) }
        }
        // The JNI shim and prebuilt OCaml core must use the same ABI. Shipping
        // a shim for an unbuilt ABI lets installation succeed but startup fail.
        ndk {
            abiFilters += androidAbi
        }
    }

    buildTypes {
        release {
            proguardFiles("proguard-rules.pro")
            optimization {
                enable = true
            }
        }
        // Release code without R8, so :baselineprofile records unobfuscated
        // names for src/main/baseline-prof.txt.
        create("benchmark") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
            optimization {
                enable = false
            }
        }
        // E2E variant: debuggable like the previous profile APK the Maestro
        // flows install via scripts/test-android-e2e.sh.
        create("profile") {
            initWith(getByName("debug"))
            matchingFallbacks += "debug"
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
        resValues = true
    }

    packaging {
        jniLibs {
            // The JNI shim dlopen()s liblogseq_core.so by soname, so
            // native libraries must be extracted onto the device fs.
            useLegacyPackaging = true
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
        }
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            isReturnDefaultValues = true
        }
    }

    sourceSets["main"].jniLibs.directories.add("src/main/jniLibs")
}

tasks.named("preBuild") {
    if (nativeCoreRequired.get()) {
        dependsOn(buildAndroidNativeCore)
    }
}

fun verifyGitRuntimeArtifacts(directory: File, extension: String) {
    val artifacts = directory.listFiles().orEmpty().filter { it.isFile && it.extension == extension }
    check(artifacts.isNotEmpty()) { "No release $extension artifacts to verify in $directory" }
    providers.exec {
        commandLine("python3", File(repoRoot, "scripts/verify_android_git_runtime.py").path,
            *artifacts.map { it.path }.toTypedArray())
    }.result.get().assertNormalExitValue()
}

val verifyReleaseGitApk = tasks.register("verifyReleaseGitApk") {
    dependsOn("packageRelease")
    doLast { verifyGitRuntimeArtifacts(layout.buildDirectory.dir("outputs/apk/release").get().asFile, "apk") }
}
tasks.matching { it.name == "assembleRelease" }.configureEach { dependsOn(verifyReleaseGitApk) }
val verifyReleaseGitBundle = tasks.register("verifyReleaseGitBundle") {
    doLast { verifyGitRuntimeArtifacts(layout.buildDirectory.dir("outputs/bundle/release").get().asFile, "aab") }
}
tasks.matching { it.name == "bundleRelease" }.configureEach { finalizedBy(verifyReleaseGitBundle) }



dependencies {
    // The real Kotlin LUI backend, included from
    // ../lui/platform/android/lui — see settings.gradle.kts.
    implementation(project(":lui"))

    // Compose 1.12 and the current Material expressive components require SDK 37.0.
    implementation(platform("androidx.compose:compose-bom:2026.09.00"))
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.foundation:foundation")
    implementation("androidx.compose.foundation:foundation-layout")
    implementation("androidx.compose.material3:material3:1.5.0-beta01")
    implementation("androidx.compose.material:material-icons-extended")
    implementation("androidx.compose.runtime:runtime")
    implementation("androidx.compose.ui:ui-tooling-preview")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    implementation("androidx.lifecycle:lifecycle-runtime-compose")
    implementation("androidx.pdf:pdf-compose:1.0.0-beta01")
    implementation("androidx.pdf:pdf-document-service:1.0.0-beta01")
    implementation("com.google.mlkit:genai-speech-recognition:1.0.0-alpha1")
    implementation("com.google.firebase:firebase-messaging:25.0.1")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.11.0")
    // Installs src/main/baseline-prof.txt on sideloaded and Play installs.
    implementation("androidx.profileinstaller:profileinstaller:1.4.1")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // This security-patched Java 8 release supports our Android 9+ local writer.
    // JGit 7.8.1 reads config through InputStream.readNBytes (Android API 33).
    implementation("org.eclipse.jgit:org.eclipse.jgit:5.13.5.202508271544-r")
    runtimeOnly("org.slf4j:slf4j-nop:1.7.30")
    implementation("ru.noties:jlatexmath-android:0.2.0")
    implementation("dev.chrisbanes.haze:haze:2.1.0")
    implementation("dev.chrisbanes.haze:haze-glass:2.1.0")

    // Android provides org.json; only host JVM tests need the separate library.
    testImplementation("org.json:json:20260814")
    testImplementation("junit:junit:4.13.2")

    androidTestImplementation(platform("androidx.compose:compose-bom:2026.09.00"))
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test:rules:1.7.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.7.0")
    androidTestImplementation("androidx.compose.ui:ui-test-junit4")
    debugImplementation("androidx.compose.ui:ui-test-manifest")
}


