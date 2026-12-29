import java.time.Instant
import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

// Ключ подписи хранит владелец, в git его нет. Обновление ставится поверх старой версии, только если ключ тот же
val signing = rootProject.file("signing.properties").takeIf { it.exists() }?.let { file -> Properties().apply { file.inputStream().use(::load) } }

android {
    namespace = "com.samvel.cloudmusicplayer"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.samvel.cloudmusicplayer"
        minSdk = 26
        targetSdk = 37
        versionCode = 6
        versionName = "1.1.1"
        // День выпуска. Часы на устройстве показывают раньше — значит, сбились
        buildConfigField("long", "RELEASED", "${Instant.parse("2026-12-29T00:00:00Z").toEpochMilli()}L")
        // Адрес сервера аккаунтов — тот же, что `Account.SERVER`: его ссылки открываются в приложении
        manifestPlaceholders["server"] = "cloudplayer-sync.netlify.app"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        if (signing != null) create("own") {
            storeFile = file(signing.getProperty("file"))
            storePassword = signing.getProperty("password")
            keyAlias = signing.getProperty("alias")
            keyPassword = signing.getProperty("password")
            enableV3Signing = true
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            // Без ключа владельца сборка годится только для проверки
            signingConfig = signingConfigs.findByName("own") ?: signingConfigs.getByName("debug")
        }
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    // Звук для проверок один и тот же — и на компьютере, и на эмуляторе
    sourceSets {
        // Экраны и плеер — общие с программой для компьютера (`desktop`). Исполнитель JavaScript — один файл с проверками core, только библиотека здесь для Android
        named("main") { kotlin.directories.add("../common/kotlin"); kotlin.directories.add("../core/src/engine/kotlin") }
        named("test") { for (folder in listOf("../common/stand/kotlin", "../common/test/kotlin", "../core/src/stand/kotlin")) kotlin.directories.add(folder) }
        named("androidTest") { kotlin.directories.add("../common/stand/kotlin") }
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
        unitTests.all {
            it.maxHeapSize = "2g"
            it.forkEvery = 1
            it.maxParallelForks = 2
        }
    }

    lint {
        lintConfig = file("lint.xml")
        abortOnError = true
        // Новые версии библиотек проверяются руками: обновление плеера без проверки на телефоне опаснее старой версии
        disable += setOf("GradleDependency", "NewerVersionAvailable", "AndroidGradlePluginVersion", "OldTargetApi")
    }
}

dependencies {
    implementation(project(":core"))
    implementation(libs.kotlinx.coroutines.android)
    implementation(platform(libs.compose.bom))
    implementation(libs.compose.ui)
    implementation(libs.compose.foundation)
    implementation(libs.compose.material3)
    implementation(libs.compose.animation)
    implementation(libs.activity.compose)
    implementation(libs.core.ktx)
    implementation(libs.core.splashscreen)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.media3.exoplayer)
    implementation(libs.media3.exoplayer.hls)
    implementation(libs.media3.session)
    implementation(libs.media3.datasource.okhttp)
    implementation(libs.quickjs.android)
    implementation(libs.qrcode)
    implementation(libs.kotlinx.coroutines.guava)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    testImplementation(libs.test.robolectric)
    testImplementation(libs.junit)
    androidTestImplementation(libs.test.runner)
    androidTestImplementation(libs.test.junit)
    androidTestImplementation(libs.test.uiautomator)
}
