import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.chaquo.python")
}

val chaquopyBuildPython = providers.gradleProperty("chaquopy.buildPython")
    .orElse(providers.environmentVariable("CHAQUOPY_BUILD_PYTHON"))
    .orElse("python")

val releaseSigningFile = rootProject.file("../.release/signing.properties")
val releaseSigning = Properties().apply {
    if (releaseSigningFile.exists()) releaseSigningFile.inputStream().use { load(it) }
}
if (gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) } && !releaseSigningFile.exists()) {
    throw GradleException("Release signing is missing. Run tool/prepare_release_signing.py first.")
}

android {
    namespace = "com.example.nazzelha"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.nazzelha"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        ndk {
            // flutter run passes the connected device's architecture. Keep
            // Flutter, Chaquopy, QuickJS and FFmpeg on that same ABI.
            val targets = mapOf("android-arm64" to "arm64-v8a",
                "android-arm" to "armeabi-v7a", "android-x64" to "x86_64")
            val requested = providers.gradleProperty("target-platform").orNull
                ?.split(",") ?: targets.keys
            abiFilters.clear()
            abiFilters.addAll(requested.map { targets.getValue(it) })
        }
    }

    signingConfigs {
        if (releaseSigningFile.exists()) create("release") {
            storeFile = rootProject.file(releaseSigning.getProperty("storeFile"))
            storePassword = releaseSigning.getProperty("storePassword")
            keyAlias = releaseSigning.getProperty("keyAlias")
            keyPassword = releaseSigning.getProperty("keyPassword")
        }
    }
    buildTypes {
        release {
            if (releaseSigningFile.exists()) signingConfig = signingConfigs.getByName("release")
            proguardFiles("proguard-rules.pro")
        }
    }

    packaging {
        // Extract native libraries to nativeLibraryDir at install time instead of
        // loading them directly from the APK. The bundled FFmpeg executables
        // (libffmpeg.so / libffprobe.so) must exist as real executable files on
        // disk so yt-dlp can spawn them for stream merging on Android.
        jniLibs {
            useLegacyPackaging = true
            keepDebugSymbols += "**/libffmpeg.zip.so"
        }
    }
}

chaquopy {
    defaultConfig {
        version = "3.11"
        // Set CHAQUOPY_BUILD_PYTHON or -Pchaquopy.buildPython to a host Python
        // 3.11 executable when it is not available as `python` on PATH.
        buildPython(chaquopyBuildPython.get())
        pip {
            // MUST stay >= 2026.8.19: older releases (e.g. 2026.07.04, which the
            // unpinned spec used to resolve to) fall back to YouTube player
            // clients whose media URLs return HTTP 403 during download
            // ("unable to download video data: HTTP Error 403: Forbidden") for
            // normal videos and Shorts alike. This pin controls the yt-dlp that
            // is ACTUALLY executed inside the APK via Chaquopy - the Windows
            // .venv requirements.txt pin does not affect Android.
            install("yt-dlp==2026.10.26")
            // Must match the exact EJS version required by the yt-dlp pin.
            // The Android QuickJS CLI is built by tool/prepare_android_javascript.py.
            install("yt-dlp-ejs==0.8.0")
            // certifi is a pure-Python package that ships a complete Mozilla CA
            // bundle and is the ONE dependency yt-dlp prefers to use for TLS
            // verification. Chaquopy's embedded CPython does not inherit the
            // desktop/system CA store the way Windows Python does, and without a
            // reliable CA store every HTTPS request from the app can fail with an
            // SSL error - which surfaces as a generic "could not extract" for ANY
            // site (YouTube, TikTok...) while Windows works. certifi guarantees a
            // working CA bundle on-device regardless of the Android image.
            install("certifi")
            // NOTE: curl-cffi is NOT installed on Android. Chaquopy ships only a
            // pure-Python shim with NO Android native libs (staging tree has zero
            // arm64-v8a/armeabi-v7a .so files), so `import curl_cffi` fails at
            // runtime and yt-dlp's chrome impersonator (required by the TikTok
            // extractor here) cannot be used. The TikTok fallback cascade
            // detects this at runtime and falls back to a desktop-browser User-Agent
            // strategy (no impersonation) so extraction still has a chance.
        }
        pyc {
            src = false
        }
    }
    // Share extraction, URL validation and playlist parsing with desktop.
    sourceSets.getByName("main").apply {
        srcDir("../../python_backend")
        // Exclude desktop/server tools, tests and Vercel's Linux binary.
        include("android_backend.py", "android_javascript.py", "media_core.py")
    }
}

flutter {
    source = "../.."
}

// Flutter can leave debug-only plugins in the shared Java registrant even
// though Gradle correctly omits their dependencies from the release variant.
// Compile a release-only copy, leaving the original intact for hot reload/tests.
val flutterRegistrant = file("src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java")
val releaseSource = layout.buildDirectory.dir("generated/releaseRegistrant")
val releaseRegistrant = tasks.register<Copy>("prepareReleasePluginRegistrant") {
    from(flutterRegistrant)
    into(releaseSource.map { it.dir("io/flutter/plugins") })
    filter { line: String ->
        if (line.contains("new dev.flutter.plugins.integration_test.") ||
            line.contains("new net.jonhanson.flutter_native_splash.")) "" else line
    }
}
android.sourceSets.getByName("release").java.srcDir(releaseSource)
tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(releaseRegistrant)
}
tasks.withType<JavaCompile>().configureEach {
    if (name == "compileReleaseJavaWithJavac") {
        exclude { it.file == flutterRegistrant }
    }
}

dependencies {
    // Native OkHttp stack used by the TikTok Android extraction adapter so the
    // web request goes over the device's own TLS provider instead of relying on
    // Python's (absent) impersonation support. OkHttp 4.x pulls okio + a
    // Kotlin stdlib; it needs no native .so so all ABIs remain supported.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
}
