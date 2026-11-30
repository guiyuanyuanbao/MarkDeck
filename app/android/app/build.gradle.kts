import java.io.File
import java.io.ByteArrayInputStream
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: key.properties (gitignored, local machine) OR the
// MARKDECK_SIGNING_* env vars (CI decodes the keystore from a secret).
// Neither present → fall back to the debug key so `flutter run --release`
// still works on machines without the release identity. Only the CONFIG
// VALUES resolve at top level — the signingConfig itself is created inside
// the android { signingConfigs { } } block below.
data class ReleaseSigning(val storeFile: File, val storePassword: String, val keyAlias: String, val keyPassword: String)

val releaseSigning: ReleaseSigning? = run {
    val props = Properties()
    val keyPropsFile = rootProject.file("key.properties")
    if (keyPropsFile.exists()) {
        keyPropsFile.inputStream().use { props.load(it) }
        val storeFile = rootProject.file(props.getProperty("storeFile"))
        val storePassword = props.getProperty("storePassword")
        val keyAlias = props.getProperty("keyAlias")
        val keyPassword = props.getProperty("keyPassword")
        if (storeFile.exists() && storePassword != null && keyAlias != null && keyPassword != null) {
            ReleaseSigning(storeFile, storePassword, keyAlias, keyPassword)
        } else {
            null
        }
    } else if (System.getenv("MARKDECK_SIGNING_KEYSTORE_B64") != null) {
        val storeFile = File(rootProject.buildDir, "signing/markdeck-release.keystore")
        storeFile.parentFile.mkdirs()
        ByteArrayInputStream(Base64.getDecoder().decode(System.getenv("MARKDECK_SIGNING_KEYSTORE_B64"))).use { input ->
            storeFile.outputStream().use { output -> input.copyTo(output) }
        }
        ReleaseSigning(
            storeFile,
            System.getenv("MARKDECK_SIGNING_STORE_PASSWORD")!!,
            System.getenv("MARKDECK_SIGNING_KEY_ALIAS") ?: "markdeck",
            System.getenv("MARKDECK_SIGNING_KEY_PASSWORD")!!,
        )
    } else {
        null
    }
}

android {
    namespace = "com.markdeck.markdeck"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    defaultConfig {
        applicationId = "com.markdeck.markdeck"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            signingConfig = releaseSigning?.let { rs ->
                signingConfigs.create("release") {
                    storeFile(rs.storeFile)
                    storePassword(rs.storePassword)
                    keyAlias(rs.keyAlias)
                    keyPassword(rs.keyPassword)
                }
                signingConfigs.getByName("release")
            } ?: signingConfigs.getByName("debug")
        }
    }
}

flutter {
    source = "../.."
}
