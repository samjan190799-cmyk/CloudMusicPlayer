package com.samvel.cloudmusicplayer.core

import java.util.concurrent.Callable
import java.util.concurrent.Executors
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * «У меня работает, а у других — то да, то нет»: радио и волна там, где часть сервисов закрыта сетью, страной или VPN.
 * Приложение делаем не для одного телефона, поэтому музыка обязана начаться и не замолкать в каждом случае (`OtherPhone`)
 */
class OutageTest {
    /** Чистое приложение со своими `Core`, `Http` и памятью: случаи идут все сразу и друг другу не мешают */
    private class Fresh : ClassLoader(OutageTest::class.java.classLoader) {
        override fun loadClass(name: String, resolve: Boolean): Class<*> = synchronized(getClassLoadingLock(name)) {
            if (!name.startsWith("com.samvel.")) return super.loadClass(name, resolve)
            findLoadedClass(name) ?: parent.getResourceAsStream(name.replace('.', '/') + ".class")!!.use { it.readBytes() }.let { defineClass(name, it, 0, it.size) }
        }
    }

    private fun run(kind: String) {
        val threads = Executors.newCachedThreadPool()
        val answers = OtherPhone.names.filter { it.startsWith(kind) }.map { case ->
            threads.submit(Callable {
                val phone = Fresh().loadClass(OtherPhone::class.java.name)
                @Suppress("UNCHECKED_CAST")
                phone.getMethod("run", String::class.java).invoke(phone.getDeclaredConstructor().newInstance(), case) as Array<String>
            })
        }.map { it.get() }
        threads.shutdown()
        println(answers.joinToString("\n") { it.drop(1).joinToString("\n") })
        assertEquals("Не прошло проверок", 0, answers.sumOf { it[0].toInt() })
    }

    @Test fun radio() = run("Радио")
    @Test fun wave() = run("Волна")
    @Test fun sound() = run("Звук")
}
