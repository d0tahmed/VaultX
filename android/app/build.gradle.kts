import java.util.Properties

plugins {
    id("com.android.application")
    // Must come after the Android plugin.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from android/key.properties, which is not in git.
// See key.properties.example.
val signing = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

android {
    namespace = "io.github.d0tahmed.vaultx"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Overridable so that vaults of version 3, which was published as
        // com.example.vaultx, can be updated in place. See docs/UPGRADING.md.
        applicationId = providers.gradleProperty("vaultx.applicationId")
            .getOrElse("io.github.d0tahmed.vaultx")
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (!signing.isEmpty) {
            create("release") {
                keyAlias = signing.getProperty("keyAlias")
                keyPassword = signing.getProperty("keyPassword")
                storeFile = file(signing.getProperty("storeFile"))
                storePassword = signing.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Without a key the APK stays unsigned, and Android refuses to
            // install it. The debug key is public: anyone could sign an
            // "update" with it.
            signingConfig = signingConfigs.findByName("release")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            // The same source should give the same APK, wherever it is built.
            vcsInfo.include = false
        }
    }

    // This block is encrypted to Google's key, so nobody else can read what it
    // says. It has no place in an app people build for themselves.
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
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
    implementation("androidx.biometric:biometric:1.1.0")
}
