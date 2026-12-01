plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// CI 通过 QBACKUP_TARGET_ABI（或 -PtargetAbi）传入目标 ABI，用于裁剪插件 AAR 自带的其它架构 .so
val targetAbi =
    (System.getenv("QBACKUP_TARGET_ABI") ?: project.findProperty("targetAbi") as String?)
        ?.takeIf { it.isNotBlank() }
println("QBackup targetAbi=$targetAbi")

android {
    namespace = "app.qbackup.qbackup"
    compileSdk = flutter.compileSdkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "app.qbackup.qbackup"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 25
        targetSdk = 34
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        if (targetAbi != null) {
            ndk { abiFilters.add(targetAbi) }
        }
    }

    packaging {
        // abiFilters 不会裁剪依赖 AAR 中的预编译库（如 path_provider_android 的 libdartjni.so），
        // 需在打包阶段按目标 ABI 显式排除其它架构。
        if (targetAbi != null) {
            jniLibs {
                excludes.addAll(
                    listOf("arm64-v8a", "armeabi-v7a", "x86_64", "x86")
                        .filter { it != targetAbi }
                        .map { "lib/$it/**" },
                )
            }
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
