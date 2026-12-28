// Логика без Android: поиск, радио, подбор звука, чат. Собирается и проверяется на обычной Java.
plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.serialization)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

kotlin {
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
    }
    // Исполнитель JavaScript у проверок тот же, что у приложения, а сервер аккаунтов нужен и проверкам экранов
    sourceSets.named("test") { kotlin.srcDir("src/engine/kotlin"); kotlin.srcDir("src/stand/kotlin") }
}

dependencies {
    api(libs.kotlinx.coroutines.core)
    api(libs.kotlinx.serialization.json)
    api(libs.okhttp)
    testImplementation(libs.junit)
    testImplementation(libs.quickjs.jvm)
}

tasks.test {
    // Проверки на настоящих ответах сервисов: ./gradlew :core:test -Plive
    systemProperty("live", if (providers.gradleProperty("live").isPresent) "1" else "")
    providers.gradleProperty("only").orNull?.let { systemProperty("only", it) }
    testLogging { showStandardStreams = true; exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
    outputs.upToDateWhen { false }
    // Русские имена проверок не годятся в имена файлов отчёта
    reports.html.required.set(false)
}
