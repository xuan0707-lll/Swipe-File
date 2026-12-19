import java.io.File
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release key lives outside the repo. INSPIRATION_KEY_PROPERTIES points to a
// key.properties (storeFile, storePassword, keyAlias, keyPassword); storeFile
// may be relative to that file. Without it, release falls back to debug keys.
val releaseKey: Pair<Properties, File>? = System.getenv("INSPIRATION_KEY_PROPERTIES")
    ?.let { File(it) }?.takeIf { it.isFile }
    ?.let { source ->
        Properties().apply { source.inputStream().use { load(it) } } to source.absoluteFile.parentFile
    }

if (System.getenv("SWIPE_DISTRIBUTION_BUILD") == "1") {
    require(releaseKey != null) { "Distribution APKs require an explicit release signing key." }
}

android {
    namespace = "com.inspirationinbox.inspiration_next"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.inspirationinbox.inspiration_next"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (releaseKey != null) {
            create("release") {
                val (keys, folder) = releaseKey
                storeFile = folder.resolve(keys.getProperty("storeFile"))
                storePassword = keys.getProperty("storePassword")
                keyAlias = keys.getProperty("keyAlias")
                keyPassword = keys.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseKey != null) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    // FileProvider for in-app updates. Same version Flutter already pulls in.
    implementation("androidx.core:core:1.13.1")
    testImplementation("junit:junit:4.13.2")
    // android.jar only has stubs; JVM tests parse output with the real library.
    testImplementation("org.json:json:20250517")
}
