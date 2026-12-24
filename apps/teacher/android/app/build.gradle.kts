import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing reads android/key.properties (never committed). There is no
// fallback to debug signing: a release build without it fails.
val keyPropertiesFile = rootProject.file("key.properties")
val keyProperties = Properties().apply {
    if (keyPropertiesFile.exists()) keyPropertiesFile.inputStream().use { load(it) }
}

// The plugins bring native code for every kind of processor, the Flutter engine only for the kinds this build is for
// (`--target-platform`). With the rest left in, an Intel phone would install the app and it would stop at its first screen.
val processors = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a", "android-x64" to "x86_64", "android-x86" to "x86")
val builtFor = (project.findProperty("target-platform") as String?)?.split(",")?.mapNotNull { processors[it.trim()] }

android {
    namespace = "online.mudarris.teacher"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs core library desugaring.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "online.mudarris.teacher"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keyPropertiesFile.exists()) {
                keyAlias = keyProperties.getProperty("keyAlias")
                keyPassword = keyProperties.getProperty("keyPassword")
                storeFile = keyProperties.getProperty("storeFile")?.let { file(it) }
                storePassword = keyProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
    }

    packaging {
        jniLibs {
            // The APK is downloaded from our own site, where no store packs it: with its native libraries compressed, one file
            // with both the 32 and the 64 bit code is about the size the 64 bit one alone was.
            useLegacyPackaging = true
            if (builtFor != null) excludes += (processors.values - builtFor.toSet()).map { "lib/$it/**" }
        }
    }
}

// Fail any release task when the signing file is missing (checked at execution
// time so debug builds and `flutter test` never need it).
tasks.configureEach {
    if (name.contains("Release")) {
        doFirst {
            if (!keyPropertiesFile.exists()) {
                throw GradleException("android/key.properties missing: see docs/RUNBOOK.md#android-signing")
            }
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
