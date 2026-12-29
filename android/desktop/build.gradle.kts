// CloudPlayer для компьютера (Windows). Экраны и плеер — те же, что у Android (`common`), логика — `core`.
// Установщик собирает `desktop/windows/build.sh`
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneOffset
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream

plugins {
    alias(libs.plugins.kotlin.jvm)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
}

java {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
}

/** Версия для компьютера — та же, что у Android: функции у них общие. День выпуска нужен проверке часов: `Core.released` */
version = "1.1.2"
val day = LocalDate.of(2026, 12, 29).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()

/** Значки и шрифты — те же файлы, что у Android-версии. Числа-имена (`R.drawable.…`) и `BuildConfig` там раздаёт Android, а здесь — эта задача */
abstract class Pictures : DefaultTask() {
    @get:InputFiles @get:PathSensitive(PathSensitivity.NAME_ONLY) abstract val pictures: ConfigurableFileCollection
    @get:Input abstract val number: Property<String>
    @get:Input abstract val released: Property<Long>
    @get:OutputDirectory abstract val code: DirectoryProperty
    @get:OutputDirectory abstract val files: DirectoryProperty

    @TaskAction
    fun write() {
        val all = pictures.files.filter { it.extension == "xml" && !it.name.startsWith("widget_") }.sortedBy { it.name }
        val folder = files.get().asFile.resolve("drawable").apply { deleteRecursively(); mkdirs() }
        for (file in all) file.copyTo(folder.resolve(file.name))
        code.get().asFile.resolve("R.kt").writeText(
            "package com.samvel.cloudmusicplayer\n\n@Suppress(\"ConstPropertyName\", \"ClassName\")\nobject R {\n    object drawable {\n" +
                all.withIndex().joinToString("") { (index, file) -> "        const val ${file.nameWithoutExtension} = $index\n" } +
                "    }\n\n    val names = arrayOf(${all.joinToString { "\"${it.nameWithoutExtension}\"" }})\n}\n",
        )
        code.get().asFile.resolve("BuildConfig.kt").writeText(
            "package com.samvel.cloudmusicplayer\n\nobject BuildConfig {\n    const val VERSION_NAME = \"${number.get()}\"\n    const val RELEASED = ${released.get()}L\n}\n",
        )
    }
}

val pictures = tasks.register<Pictures>("pictures") {
    pictures.from(fileTree("../app/src/main/res/drawable"), fileTree("src/main/drawable"))
    number.set(project.provider { version.toString() })
    released.set(day)
    code.set(layout.buildDirectory.dir("generated/pictures/kotlin"))
    files.set(layout.buildDirectory.dir("generated/pictures/resources"))
}

kotlin {
    compilerOptions { jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17) }
    sourceSets.named("main") {
        kotlin.srcDir("../common/kotlin")
        // Исполнитель JavaScript — один файл с Android и проверками core
        kotlin.srcDir("../core/src/engine/kotlin")
        kotlin.srcDir(pictures.flatMap { it.code })
    }
    // Проверки плеера — тоже общие
    sourceSets.named("test") { for (folder in listOf("../common/stand/kotlin", "../common/test/kotlin", "../core/src/stand/kotlin")) kotlin.srcDir(folder) }
}

sourceSets.named("main") {
    resources.srcDir(pictures.flatMap { it.files })
    resources.srcDir("../app/src/main/res/font")
    resources.srcDir("../app/src/main/assets")
}

dependencies {
    implementation(project(":core"))
    implementation(libs.kotlinx.coroutines.swing)
    implementation(libs.desktop.compose)
    implementation(libs.desktop.material3)
    implementation(libs.coil.compose)
    implementation(libs.coil.okhttp)
    implementation(libs.quickjs.jvm)
    implementation(libs.qrcode)
    // Отсюда — только разбор файлов и раскодирование: ходить в сеть этой библиотеке не даём, для этого у нас `core`
    implementation(libs.desktop.lavaplayer) {
        for (module in listOf("httpclient", "httpcore", "commons-codec", "commons-logging", "jackson-core", "jackson-databind", "jackson-annotations", "jsoup", "rhino", "rhino-engine", "json", "base64")) exclude(module = module)
    }
    testImplementation(libs.junit)
    testImplementation(libs.kotlinx.coroutines.test)
}

/** Что запускать здесь, а что класть в установщик: различаются только файлы для системы */
val linux = configurations.register("linux") { isCanBeConsumed = false; isTransitive = false }
val windows = configurations.register("windows") { isCanBeConsumed = false; isTransitive = false }
// Библиотека рисования приходит с файлами сразу для всех систем — берём только нужную
configurations.configureEach { exclude(group = "org.jetbrains.skiko", module = "skiko-awt-runtime-all") }
dependencies {
    linux(libs.desktop.skiko.linux)
    windows(libs.desktop.skiko.windows)
}
val native = if (System.getProperty("os.name").startsWith("Windows")) windows else linux

tasks.test {
    classpath += files(native)
    // Мост к Windows собирает `windows/build.sh`; где он лежит, говорит `windows.yml`
    providers.environmentVariable("HELPER").orNull?.let { systemProperty("cloudplayer.helper", it) }
    testLogging { showStandardStreams = true; exceptionFormat = org.gradle.api.tasks.testing.logging.TestExceptionFormat.FULL }
    outputs.upToDateWhen { false }
    reports.html.required.set(false)
    maxHeapSize = "1g"
    forkEvery = 1
    maxParallelForks = 2
}

/**
 * Запустить программу прямо отсюда: `./gradlew :desktop:run`. Папка у неё своя, `build/home`: в общей с установленной
 * CloudPlayer она без моста к Windows не прочитала бы `keys.bin` и записала бы поверх него пустой — вход и ключи пропали бы
 */
tasks.register<JavaExec>("run") {
    mainClass.set("com.samvel.cloudmusicplayer.MainKt")
    classpath = sourceSets.main.get().runtimeClasspath + files(native)
    systemProperty("cloudplayer.home", layout.buildDirectory.dir("home").get().asFile.path)
    providers.environmentVariable("HELPER").orNull?.let { systemProperty("cloudplayer.helper", it) }
}

/**
 * Программа для установщика: `app` — библиотеки, `native` — файлы для системы, `app/start.txt` — чем её запускать
 * (по строке на каждое указание для Java). Java и `.exe` добавляет `desktop/windows/build.sh`.
 * Для проверок на этом же компьютере: `./gradlew :desktop:program -Psystem=linux`
 */
abstract class Program : DefaultTask() {
    @get:Classpath abstract val libraries: ConfigurableFileCollection
    @get:InputFile @get:PathSensitive(PathSensitivity.NONE) abstract val options: RegularFileProperty
    @get:Input abstract val forWindows: Property<Boolean>
    @get:OutputDirectory abstract val folder: DirectoryProperty

    @TaskAction
    fun write() {
        val place = folder.get().asFile.apply { deleteRecursively() }
        val app = place.resolve("app").apply { mkdirs() }
        val native = place.resolve("native").apply { mkdirs() }
        // Библиотеки приносят файлы сразу для всех систем: нужные кладём отдельно, чужих не берём
        val ours = if (forWindows.get()) listOf("natives/win-x86-64/", "jni/windows_x64/") else listOf("natives/linux-x86-64/", "jni/linux_x64/")
        val names = mutableListOf<String>()
        for (jar in libraries.files) ZipFile(jar).use { zip ->
            val all = zip.entries().asSequence().filter { !it.isDirectory }.toList()
            val forSystem = all.filter { entry -> ours.any(entry.name::startsWith) || !entry.name.contains('/') && entry.name.substringAfterLast('.') in setOf("dll", "so", "dat") }
            for (entry in forSystem) zip.getInputStream(entry).use { from -> native.resolve(entry.name.substringAfterLast('/')).outputStream().use(from::copyTo) }
            // Пустышка, которая только ссылается на другую библиотеку
            if (all.none { it.name.endsWith(".class") }) return@use
            val name = generateSequence(1) { it + 1 }.map { if (it == 1) jar.name else "${jar.nameWithoutExtension}-$it.jar" }.first { it !in names }
            names += name
            // Без сжатия: установщик сожмёт всё вместе вдвое лучше, а программе не придётся распаковывать при запуске
            ZipOutputStream(app.resolve(name).outputStream().buffered()).use { out ->
                for (entry in all) if (!entry.name.startsWith("jni/") && !entry.name.startsWith("natives/")) {
                    out.putNextEntry(ZipEntry(entry.name).apply { method = ZipEntry.STORED; size = entry.size; crc = entry.crc; timeLocal = LocalDateTime.of(1980, 2, 1, 0, 0) })
                    zip.getInputStream(entry).use { it.copyTo(out) }
                }
            }
        }
        val slash = if (forWindows.get()) "\\" else "/"
        val lines = options.get().asFile.readLines().filter { it.isNotBlank() && !it.startsWith("#") }.map { it.replace("\\", slash) }
        app.resolve("start.txt").writeText((lines + listOf("-cp", names.joinToString(if (forWindows.get()) ";" else ":") { "app$slash$it" }, "com.samvel.cloudmusicplayer.MainKt")).joinToString("\n", postfix = "\n"))
    }
}

tasks.register<Program>("program") {
    val system = if (providers.gradleProperty("system").getOrElse("windows") == "windows") windows else linux
    libraries.from(tasks.jar, configurations.runtimeClasspath, system)
    options.set(file("windows/start.txt"))
    forWindows.set(system.name == "windows")
    folder.set(layout.buildDirectory.dir("program"))
}

/** Строка для запуска без Gradle */
tasks.register("classpath") {
    val all = sourceSets.main.get().runtimeClasspath + files(native)
    dependsOn(all)
    val target = layout.buildDirectory.file("classpath.txt")
    doLast { target.get().asFile.writeText(all.files.joinToString(File.pathSeparator)) }
}
