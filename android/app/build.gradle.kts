import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: keystore.properties lives OUTSIDE the repo (never committed).
// See android/keystore.properties.example for the format.
val keystoreProperties = Properties().apply {
    val f = rootProject.file("keystore.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
val hasReleaseKeystore = keystoreProperties.getProperty("storeFile") != null

android {
    namespace = "dev.mikkato.mdview"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.mikkato.mdview"
        // PROGRAM: AOSP 12 (включая HarmonyOS 2–4); дефолт Flutter 24 не берём.
        minSdk = 31
        // compileSdk остаётся дефолтом flutter.compileSdkVersion = 36;
        // 37 запрещён на Flutter 3.47.x (fatal flutter#192111).
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Release keystore when configured; debug otherwise (dev builds).
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Релизный APK: только телефонные ABI. Flutter-плагин перетирает user abiFilters
// своим PLATFORM_ABI_LIST (configureAbiWithoutSplits), поэтому нативные .so
// плагинов (jni/datastore) для x86 вырезаются packaging-исключениями.
// Debug не трогаем — эмуляторы x86_64.
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.add("lib/x86/*")
        variant.packaging.jniLibs.excludes.add("lib/x86_64/*")
    }
}

flutter {
    source = "../.."
}
