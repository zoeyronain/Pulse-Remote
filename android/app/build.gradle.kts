import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The installed app's ID. Override it without editing this file: set
// pulse.applicationId in android/pulse.local.properties (not committed), pass
// -Ppulse.applicationId=..., or set PULSE_APPLICATION_ID. The Kotlin package
// (namespace) stays the same either way.
val pulseLocalProperties = Properties().apply {
    // Not local.properties: Flutter rewrites that file on every build.
    val file = rootProject.file("pulse.local.properties")
    if (file.exists()) file.reader().use { load(it) }
}
val pulseApplicationId: String =
    (project.findProperty("pulse.applicationId") as String?)
        ?: System.getenv("PULSE_APPLICATION_ID")
        ?: pulseLocalProperties.getProperty("pulse.applicationId")
        ?: "dev.pulseremote.pulse_remote"

android {
    namespace = "dev.pulseremote.pulse_remote"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = pulseApplicationId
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

    // Two installs side by side: "prod" is the normal app, "dev" gets its own
    // ID, name and data so you can test without touching your real setup.
    //   flutter build apk --flavor prod --release   (default, see pubspec.yaml)
    //   flutter run --flavor dev
    buildFeatures {
        resValues = true // the per-flavor app name below
        aidl = true // iAdb (com/iadb) and the Lovense file service
        buildConfig = true // version code for the iAdb file service
    }
    flavorDimensions += "env"
    productFlavors {
        create("prod") {
            dimension = "env"
            resValue("string", "app_name", "Pulse Remote")
        }
        create("dev") {
            dimension = "env"
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
            resValue("string", "app_name", "Pulse Remote Dev")
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            proguardFiles("proguard-rules.pro")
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
    // iAdb-api sources (com/iadb) use these annotations.
    implementation("androidx.annotation:annotation:1.9.1")
    // Shizuku client API (Apache-2.0): also works with Shizuku-Next and other forks.
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
}
