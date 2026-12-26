import java.io.FileInputStream
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// The Google Play build: `flutter build appbundle --dart-define=ANTHORUM_PLAY=true`
// (docs/google-play.md). Flutter hands its dart-defines to Gradle in base64.
val playBuild = (project.findProperty("dart-defines") as? String).orEmpty()
    .split(",")
    .filter { it.isNotEmpty() }
    .any { String(Base64.getDecoder().decode(it)) == "ANTHORUM_PLAY=true" }

// Launcher label per build so test installs are distinguishable from the real app.
androidComponents.onVariants { variant ->
    val test = (project.findProperty("tylogProfileSuffix") == ".profiletest" &&
        variant.buildType != "debug") ||
        (variant.buildType == "debug" && project.findProperty("tylogDebugSuffix") == ".profiletest")
    val label = when {
        test -> "Anthorum Test"
        variant.buildType == "debug" -> "Anthorum Debug"
        else -> "Anthorum"
    }
    variant.manifestPlaceholders.put("appLabel", label)
}

// A launcher shortcut names its package as plain text: Android resolves neither
// a placeholder nor a string resource there. So each build gets its own copy of
// src/main/shortcuts.xml, or a test build's shortcut opens the real app.
abstract class ShortcutsTask : DefaultTask() {
    @get:Input
    abstract val applicationId: Property<String>

    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val template: RegularFileProperty

    @get:OutputDirectory
    abstract val resources: DirectoryProperty

    @TaskAction
    fun write() {
        val text = template.get().asFile.readText()
        val file = resources.get().file("xml/shortcuts.xml").asFile
        file.parentFile.mkdirs()
        file.writeText(text.replace("\${applicationId}", applicationId.get()))
    }
}

androidComponents.onVariants { variant ->
    val shortcuts = tasks.register<ShortcutsTask>("${variant.name}Shortcuts") {
        applicationId.set(variant.applicationId)
        template.set(layout.projectDirectory.file("src/main/shortcuts.xml"))
    }
    variant.sources.res?.addGeneratedSourceDirectory(shortcuts, ShortcutsTask::resources)
}

android {
    namespace = "org.anthorum.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "org.anthorum.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    // Android's default pattern without `<dir>_*`: the tutorial's `_system` and
    // dated `__ym_…__` folders are assets (tool/assert_tutorial_packed.py).
    androidResources {
        ignoreAssetsPattern = "!.svn:!.git:!.ds_store:!*.scc:.*:!CVS:!thumbs.db:!picasa.ini:!*~"
    }

    sourceSets {
        getByName("androidTest") {
            java.srcDirs("src/androidTest/kotlin")
        }
        getByName("debug") {
            java.srcDirs("src/debug/kotlin")
        }
        if (playBuild) {
            getByName("release") {
                manifest.srcFile("src/play/AndroidManifest.xml")
            }
        }
    }

    if (keystorePropertiesFile.exists()) {
        signingConfigs {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        debug {
            val debugSuffix = (project.findProperty("tylogDebugSuffix") as? String)
                ?.takeIf { it.startsWith(".") && it.length > 1 }
                ?: ".debug"
            applicationIdSuffix = debugSuffix
            if (debugSuffix == ".profiletest" && keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        release {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            if (project.findProperty("tylogProfileSuffix") == ".profiletest") {
                applicationIdSuffix = ".profiletest"
                if (!keystorePropertiesFile.exists()) {
                    signingConfig = signingConfigs.getByName("debug")
                }
            }
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
        // Sign profile builds with the release key so a `--profile` build installs
        // over other locally-signed builds (same signature) without an uninstall
        // that would wipe the vault registry — enables on-device profiling.
        // `profile` is created by the Flutter Gradle plugin (no static accessor),
        // so resolve it by name rather than with a `profile { }` block.
        getByName("profile") {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// Set through the variant API: Flutter 3.50 copies the app's `profile` build type into
// plugin library projects, and AGP rejects applicationIdSuffix there.
androidComponents {
    val profileSuffix = (project.findProperty("tylogProfileSuffix") as? String)
        ?.takeIf { it.startsWith(".") && it.length > 1 }
    if (profileSuffix != null) {
        onVariants(selector().withBuildType("profile")) { variant ->
            variant.applicationId.set("org.anthorum.app" + profileSuffix)
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    implementation(libs.androidx.work.runtime.ktx)
    implementation(libs.androidx.annotation)
    // SafBridge.writeAtomic is the one path that can lose a note, and nothing
    // in the Dart suite can exercise it: the "SAF" fake there is an empty
    // LocalVaultStorage subclass, so it uses POSIX rename and overwrites
    // silently. These run it against a provider that de-duplicates like AOSP.
    // Runner only, pinned to what integration_test resolves to strictly.
    // Deliberately not androidx.test.ext:junit — it drags in test activities
    // declared without android:exported, which targetSdk 36 rejects outright.
    androidTestImplementation("androidx.test:runner:1.3.0")
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

// Phones are 64-bit ARM. `--target-platform android-arm64` drops Flutter's own
// other-ABI libraries but not the prebuilt Typst engine, which would ride
// along for x86_64 and 32-bit ARM (+57 MB).
androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.addAll("lib/x86_64/**", "lib/armeabi-v7a/**")
    }
    // iroh's own cdylibs, left in an older .typst_flutter_prebuilt by cargo-ndk;
    // the engine links iroh statically, so nothing loads them.
    onVariants { variant ->
        variant.packaging.jniLibs.excludes.addAll("**/libiroh*.so")
    }
}
