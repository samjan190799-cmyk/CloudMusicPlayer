// Проверка готовой сборки снаружи: отдельное приложение нажимает на экран и смотрит, что получилось
plugins {
    alias(libs.plugins.android.application)
}

android {
    namespace = "com.samvel.cloudmusicplayer.smoke"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        applicationId = "com.samvel.cloudmusicplayer.smoke"
        minSdk = 26
        targetSdk = 37
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

dependencies {
    implementation(libs.test.runner)
    implementation(libs.test.junit)
    implementation(libs.test.uiautomator)
}
