import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
    id("com.google.devtools.ksp")
}

// The Firebase config is gitignored: a clone without it still builds and
// runs, with analytics off. The plugin validates the file and fails the
// build when it is missing, so it is only applied when the file is there.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// The hosted AI provider: the app talks to our own OpenAI-compatible proxy,
// which holds the provider key. Empty by default - set it in
// gradle.properties (or -PaiDraftEndpoint=...) after the proxy is deployed.
val aiDraftEndpoint = (project.findProperty("aiDraftEndpoint") as String?)?.trim().orEmpty()
val aiReflectionEndpoint = (project.findProperty("aiReflectionEndpoint") as String?)?.trim().orEmpty()

// Release signing: the four properties (releaseStoreFile, releaseStorePassword,
// releaseKeyAlias, releaseKeyPassword) point at a keystore that stays out of
// the repo. Without them the release build produces an unsigned APK.

// RevenueCat public SDK key. Not a secret (the same key ships inside the
// app), but it is per-project, so it stays in gradle.properties and can be
// overridden with -PrevenueCatApiKey=... An empty key leaves the SDK
// unconfigured: the paywall then reports "unavailable" instead of crashing.
val revenueCatApiKey = (project.findProperty("revenueCatApiKey") as String?)?.trim().orEmpty()

// The release signing key stays out of the repo: the four properties point at
// a keystore the developer owns. Without them the release build produces an
// unsigned APK, which is what CI wants.
val releaseStoreFile = providers.gradleProperty("releaseStoreFile").orNull

android {
    namespace = "com.mn.android"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.mn.android"
        // Swift's android SDK generates JNI wrappers at javaSourceLevel 17+,
        // which sets the floor for the whole app.
        minSdk = 28
        targetSdk = 36
        versionCode = 5
        versionName = "1.1.0"
        // Without this AGP emits the legacy `android.test.InstrumentationTestRunner`,
        // which knows nothing about JUnit4 — the whole instrumented suite was
        // discovered as "0 tests" and reported green.
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"

        buildConfigField("String", "AI_DRAFT_ENDPOINT", "\"$aiDraftEndpoint\"")
        buildConfigField("String", "REFLECTION_ENDPOINT", "\"$aiReflectionEndpoint\"")
        buildConfigField("String", "REVENUECAT_API_KEY", "\"$revenueCatApiKey\"")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    signingConfigs {
        if (releaseStoreFile != null) {
            create("release") {
                storeFile = file(releaseStoreFile)
                storePassword = providers.gradleProperty("releaseStorePassword").orNull
                keyAlias = providers.gradleProperty("releaseKeyAlias").orNull
                keyPassword = providers.gradleProperty("releaseKeyPassword").orNull
            }
        }
    }

    buildTypes {
        getByName("release") {
            if (releaseStoreFile != null) {
                signingConfig = signingConfigs.getByName("release")
            }
            // Output APK as MeditateAndNote.apk (instead of app-release.apk)
            // so shared GitHub release link downloads with the right name.
            outputFileName = "MeditateAndNote.apk"
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    // jextract output from Scripts/build-android.sh --jextract. Not under
    // src/, so it has to be pointed at explicitly; without this the Kotlin side
    // cannot see com.mn.core at all.
    sourceSets {
        getByName("main") {
            java.srcDir("../../Packages/MeditateAndNoteCore/.generated/java")
        }
        getByName("test").java.srcDir("src/sharedTest/java")
        getByName("androidTest").java.srcDir("src/sharedTest/java")
    }
}

/**
 * Rebuilds the Swift core into src/main/jniLibs before AGP packages it.
 *
 * Without this the APK happily ships whatever .so was there last, so a Swift
 * edit shows up as "my change did nothing" rather than as a build failure. The
 * task is up-to-date-checked on the Swift sources and the build script, so an
 * ordinary Kotlin/Compose edit does not pay for a Swift rebuild.
 */
val swiftCoreDir = file("$rootDir/../Packages/MeditateAndNoteCore/Sources/MeditateAndNoteCore")
// The .so is built from the CoreJNI target; without this input, edits to
// KotlinStreakActivityStore.swift / SessionRecorder.swift left a stale .so.
val swiftCoreJniDir = file("$rootDir/../Packages/MeditateAndNoteCoreJNI/Sources/MeditateAndNoteCoreJNI")
val buildScript = rootProject.file("../Scripts/build-android.sh")
val swiftJavaHomeFile = swiftJavaHome()

val swiftCore by tasks.registering(Exec::class) {
    group = "build"
    description = "Compiles MeditateAndNoteCore for Android into src/main/jniLibs"

    workingDir = rootProject.projectDir.parentFile
    commandLine(buildScript.absolutePath)

    environment("SWIFT_JAVA_HOME", swiftJavaHomeFile.absolutePath)
    // swift-build's android SwiftSDK locates the NDK via ANDROID_NDK_HOME
    // (its own ANDROID_NDK-style standard-location search finds nothing when
    // the SDK is under ~/Library/Android/sdk/ndk/<version>).
    environment(
        "ANDROID_NDK_HOME",
        System.getenv("ANDROID_NDK_HOME")
            ?: "${System.getProperty("user.home")}/Library/Android/sdk/ndk/30.0.16248370"
    )

    inputs.dir(swiftCoreDir).withPathSensitivity(PathSensitivity.RELATIVE)
    inputs.dir(swiftCoreJniDir).withPathSensitivity(PathSensitivity.RELATIVE)
    inputs.file(buildScript)
    inputs.property("swiftJavaHome", swiftJavaHomeFile.absolutePath)
    outputs.dir(file("src/main/jniLibs"))
    outputs.dir("$rootDir/../Packages/MeditateAndNoteCore/.generated/java")

    // jextract's warnings about un-annotated properties and unimplemented types
    // are its own gaps in coverage, not failures of this build; a nonzero exit
    // is what matters.
    isIgnoreExitValue = false
}

tasks.named("preBuild") {
    dependsOn(swiftCore)
}

dependencies {
    // Built by the swift-java checkout. Not on Maven Central under a stable
    // coordinate yet, so it is referenced as a local jar for now.
    implementation(files(swiftKitCoreJar()))

    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.8.7")
    implementation("androidx.compose.ui:ui:1.7.6")
    debugImplementation("androidx.compose.ui:ui-tooling-preview:1.7.6")
    implementation("androidx.compose.material3:material3:1.3.1")
    implementation("androidx.navigation:navigation-compose:2.8.4")
    // Onboarding slides mirror the SF Symbols placeholders in OnboardingPage
    // (leaf / note.text / flame). None of those are in the core icon set, and
    // R8 shrinks the rest away.
    implementation("androidx.compose.material:material-icons-extended:1.7.6")

    implementation("androidx.room:room-runtime:2.6.1")
    implementation("androidx.room:room-ktx:2.6.1")
    ksp("androidx.room:room-compiler:2.6.1")
    // RevenueCat wraps Google Play Billing, so the Play Billing client
    // itself is not a separate dependency. purchases-ui is deliberately not
    // added: the paywall is our own Compose screen, not a RevenueCat-hosted
    // one (same decision as iOS, which uses a custom SwiftUI paywall).
    implementation("com.revenuecat.purchases:purchases:10.15.1")

    implementation(platform("com.google.firebase:firebase-bom:34.8.0"))
    implementation("com.google.firebase:firebase-analytics")
    implementation("com.google.firebase:firebase-auth")
    // Testing dependencies
    androidTestImplementation("junit:junit:4.13.2")
    // The test stack has to know the newest platform: Espresso reaches into
    // android.hardware.input.InputManager by reflection, and API 37 changed
    // that method — the old runner fails with NoSuchMethodException there.
    androidTestImplementation("androidx.test:core:1.7.0")
    androidTestImplementation("androidx.test:runner:1.7.0")
    androidTestImplementation("androidx.test.ext:junit:1.3.0")
    androidTestImplementation("androidx.test.espresso:espresso-core:3.8.0-alpha03")
    androidTestImplementation("androidx.room:room-testing:2.6.1")
    androidTestImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.7.3")
    // Compose UI tests: the reader screen is the most wiring-heavy screen, and
    // a smoke test catches a broken composition that compiles fine.
    androidTestImplementation("androidx.compose.ui:ui-test-junit4:1.7.6")
    debugImplementation("androidx.compose.ui:ui-test-manifest:1.7.6")
    // Compose UI tests: the reader screen is the most wiring-heavy screen, and
    // a smoke test catches a broken composition that compiles fine.
    androidTestImplementation("androidx.compose.ui:ui-test-junit4:1.7.6")
    debugImplementation("androidx.compose.ui:ui-test-manifest:1.7.6")
    // Compose UI tests: the reader screen is the most wiring-heavy screen, and
    // a smoke test catches a broken composition that compiles fine.
    androidTestImplementation("androidx.compose.ui:ui-test-junit4:1.7.6")
    debugImplementation("androidx.compose.ui:ui-test-manifest:1.7.6")
    // Compose UI tests: the reader screen is the most wiring-heavy screen, and
    // a smoke test catches a broken composition that compiles fine.
    androidTestImplementation("androidx.compose.ui:ui-test-junit4:1.7.6")
    debugImplementation("androidx.compose.ui:ui-test-manifest:1.7.6")
    testImplementation("junit:junit:4.13.2")
    testImplementation("androidx.test:core:1.7.0")
    testImplementation("androidx.test.ext:junit:1.3.0")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.7.3")

    // The Compose UI test (1.7.x) pins concurrent-futures to 1.1.0, the newer
    // Espresso needs 1.2.0 for the newest platforms. The strict pin wins over
    // a plain version request, so it has to be forced.
    configurations.configureEach {
        resolutionStrategy.force("androidx.concurrent:concurrent-futures:1.2.0")
    }
}

/**
 * Resolves the swiftkit-core jar built by the swift-java checkout.
 *
 * Order: -PswiftJavaPath, then SWIFT_JAVA_PATH, then ~/Developer/swift-java.
 * A default exists because this runs during configuration, and demanding a flag
 * made even `gradle wrapper` fail. build-android.sh resolves the checkout the
 * same way, so the two cannot silently disagree about which SwiftArena API the
 * app compiles against.
 */
fun swiftJavaHome(): File {
    val fromProp = (project.findProperty("swiftJavaPath") as String?)
    val fromEnv = System.getenv("SWIFT_JAVA_PATH")
    val home = File(
        when {
            fromProp != null -> fromProp
            fromEnv != null -> fromEnv
            else -> "${System.getProperty("user.home")}/Developer/swift-java"
        }
    )
    check(home.isDirectory) {
        "swift-java checkout not found at $home. Set -PswiftJavaPath=/path/to/swift-java " +
            "or SWIFT_JAVA_PATH."
    }
    return home
}

fun swiftKitCoreJar(): File {
    val root = swiftJavaHome()
    val jar = File(root, "SwiftKitCore/build/libs/swiftkit-core-d6ff36c.jar")
    check(jar.exists()) {
        "swiftkit-core jar not built. Run: cd $root && ./gradlew :SwiftKitCore:jar"
    }
    return jar
}