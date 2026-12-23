import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")

    id("com.google.gms.google-services")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

val storeFilePath = keystoreProperties.getProperty("storeFile")?.trim().orEmpty()
val storePasswordProp = keystoreProperties.getProperty("storePassword")?.trim().orEmpty()
val keyAliasProp = keystoreProperties.getProperty("keyAlias")?.trim().orEmpty()
val keyPasswordProp = keystoreProperties.getProperty("keyPassword")?.trim().orEmpty()
val resolvedKeystoreFile = if (storeFilePath.isNotEmpty()) file(storeFilePath) else null

val hasReleaseKeystore =
    keystorePropertiesFile.exists() &&
        storeFilePath.isNotEmpty() &&
        storePasswordProp.isNotEmpty() &&
        keyAliasProp.isNotEmpty() &&
        keyPasswordProp.isNotEmpty() &&
        resolvedKeystoreFile?.exists() == true

val isReleaseTaskRequested = gradle.startParameter.taskNames.any {
    it.contains("Release", ignoreCase = true)
}
if (isReleaseTaskRequested && !hasReleaseKeystore) {
    throw GradleException(
        "Release build (*Release) membutuhkan mobile/android/key.properties dan release keystore (.jks). Salin dari mobile/android/key.properties.example."
    )
}

android {
    namespace = "com.ecommerceumk.app"
    compileSdk = maxOf(flutter.compileSdkVersion, 35)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.ecommerceumk.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = maxOf(flutter.targetSdkVersion, 35)
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = keyAliasProp
                keyPassword = keyPasswordProp
                storeFile = resolvedKeystoreFile
                storePassword = storePasswordProp
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
