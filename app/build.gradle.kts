import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.apollo)
}

// Zugang zum Upload-Schlüssel für den Play Store. Die Datei steht in .gitignore, ohne sie bleibt der Release unsigniert.
val uploadSigning = rootProject.file("keystore.properties").takeIf { it.exists() }?.let { file ->
    Properties().apply { file.inputStream().use(::load) }
}

android {
    namespace = "io.github.phil1998n.raidboard"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "io.github.phil1998n.raidboard"
        minSdk = 26
        targetSdk = 36
        versionCode = 13
        versionName = "1.2.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Ein hängender Test soll scheitern und nicht den ganzen Lauf aufhalten.
        testInstrumentationRunnerArguments["timeout_msec"] = "120000"
    }

    signingConfigs {
        uploadSigning?.let { upload ->
            create("upload") {
                storeFile = rootProject.file(upload.getProperty("storeFile"))
                storePassword = upload.getProperty("storePassword")
                keyAlias = upload.getProperty("keyAlias")
                keyPassword = upload.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        debug {
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
        }
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("upload")
        }
        // Zum Ausprobieren am eigenen Server: wie release, aber mit dem Testschlüssel signiert und nicht debuggable.
        create("preview") {
            initWith(getByName("release"))
            applicationIdSuffix = ".preview"
            versionNameSuffix = "-preview"
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += "release"
        }
    }

    sourceSets {
        // Der nachgestellte Server dient den lokalen Tests und denen auf dem Gerät.
        listOf("test", "androidTest").forEach { getByName(it).kotlin.directories.add("src/sharedTest/kotlin") }
    }
    packaging.resources.excludes += "/META-INF/{AL2.0,LGPL2.1,versions/9/OSGI-INF/MANIFEST.MF,DEPENDENCIES}"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures {
        compose = true
        buildConfig = true
    }
    androidResources {
        localeFilters += listOf("en", "de", "es")
        generateLocaleConfig = true
    }
    // Sonst lädt der Play Store nur die Systemsprache, und die Sprachauswahl in der App liefe ins Leere.
    bundle.language.enableSplit = false
    testOptions.unitTests {
        isIncludeAndroidResources = true
        all { it.maxParallelForks = 2 }
    }
    lint {
        warningsAsErrors = false
        abortOnError = true
    }
}

apollo {
    service("unraid") {
        packageName.set("io.github.phil1998n.raidboard.graphql")
        mapScalar("PrefixedID", "kotlin.String", "com.apollographql.apollo.api.StringAdapter")
        mapScalar("DateTime", "kotlin.String", "com.apollographql.apollo.api.StringAdapter")
        // Die API schickt BigInt je nach Version als Zahl oder als Text.
        mapScalar(
            "BigInt",
            "kotlin.Long",
            "io.github.phil1998n.raidboard.data.api.BigIntAdapter",
        )
        mapScalar("JSON", "kotlin.Any", "com.apollographql.apollo.api.AnyAdapter")
    }
}

dependencies {
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.ui.tooling.preview)
    implementation(libs.compose.material3)
    implementation(libs.navigation.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.lifecycle.viewmodel.compose)
    implementation(libs.lifecycle.process)
    implementation(libs.activity.compose)
    implementation(libs.core.ktx)
    implementation(libs.biometric)
    implementation(libs.browser)
    implementation(libs.webkit)
    implementation(libs.apollo.runtime)
    implementation(libs.okhttp)
    implementation(libs.jsch)
    implementation(libs.termlib)
    implementation(libs.coroutines.android)
    implementation(libs.serialization.json)
    debugImplementation(libs.compose.ui.tooling)
    debugImplementation(libs.compose.ui.test.manifest)

    testImplementation(platform(libs.compose.bom))
    testImplementation(libs.junit)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.junit)
    testImplementation(libs.compose.ui.test.junit4)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.okhttp.mockwebserver)
    testImplementation(libs.okhttp.tls)
    testImplementation(libs.sshd.core)

    androidTestImplementation(platform(libs.compose.bom))
    androidTestImplementation(libs.androidx.test.junit)
    androidTestImplementation(libs.androidx.test.runner)
    androidTestImplementation(libs.compose.ui.test.junit4)
    androidTestImplementation(libs.okhttp.mockwebserver)
    androidTestImplementation(libs.sshd.core)
    androidTestImplementation(libs.okhttp.tls)
}
