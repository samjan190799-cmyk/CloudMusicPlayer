package com.samvel.cloudmusicplayer

import android.content.Intent
import android.net.Uri
import android.view.inputmethod.EditorInfo
import com.samvel.cloudmusicplayer.core.Account
import com.samvel.cloudmusicplayer.core.Library
import com.samvel.cloudmusicplayer.core.LocalServer
import com.samvel.cloudmusicplayer.core.bool
import com.samvel.cloudmusicplayer.core.get
import com.samvel.cloudmusicplayer.core.str
import com.samvel.cloudmusicplayer.ui.Appearance
import com.samvel.cloudmusicplayer.ui.LibraryState
import com.samvel.cloudmusicplayer.ui.Nav
import com.samvel.cloudmusicplayer.ui.Page
import com.samvel.cloudmusicplayer.ui.Sheet
import com.samvel.cloudmusicplayer.ui.Tab
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Before
import org.junit.Test
import org.robolectric.annotation.Config

/** Вход и общие песни через сам экран. Сервер — настоящий, из папки `server`, запущен рядом */
abstract class Entrance : Shots() {
    protected var server: LocalServer? = null
    protected val car = """{"name":"Магнитола","kind":"car","key":"проверка: машина"}"""

    @Before
    fun connect() {
        server = LocalServer.start()
        assumeTrue(server != null)
        Account.server = server!!.address
    }

    @After
    fun disconnect() { server?.stop() }

    /** Сеть и сверка идут своим временем, поэтому ждём по настоящим часам */
    protected fun until(what: String, isReady: () -> Boolean) {
        val end = System.nanoTime() + 25_000_000_000L
        while (!isReady()) { assertTrue("Не дождались: $what", System.nanoTime() < end); live(100) }
        live(300)
    }

    protected fun type(hint: String, text: String) {
        tap(hint)
        field(view, EditorInfo())!!.commitText(text, 1)
        live(200)
    }

    protected fun enter(login: String, password: String, isNew: Boolean) {
        tap(if (isNew) "Создать аккаунт" else "Войти")
        type("Логин", login)
        type(if (isNew) "Пароль, от 8 символов" else "Пароль", password)
        tap(if (isNew) "Создать аккаунт" else "Войти", isLast = true)
    }
}

class EntranceTest : Entrance() {
    @Test
    fun entrance() {
        val server = server!!
        val own = Library.favorites.value.size
        // Адрес сервера записан дважды: в коде и в манифесте. QR-код с экрана машины должен открывать приложение
        val page = Intent(Intent.ACTION_VIEW, Uri.parse("${Account.SERVER}/connect?code=12345678")).setPackage(app.packageName)
        assertEquals(listOf(MainActivity::class.java.name), app.packageManager.queryIntentActivities(page, 0).map { it.activityInfo.name })
        screen.newIntent(page); live(300)
        assertEquals("Ещё не вошли: код подождёт", "12345678" to listOf<Page>(Page.Account), Nav.code to Nav.pages.toList())
        shot("account-code-waits", 300)
        Nav.code = null; Nav.back()
        Nav.select(Tab.Settings); shot("account-settings-out")
        Nav.open(Page.Account); shot("account-out")
        enter("samvel", "неверный пароль", isNew = false)
        until("отказ") { "Логин или пароль не подходят" in words() }
        shot("account-wrong", 300)
        // Тот же логин и пароль уже набраны: меняем только кнопку
        tap("Создать аккаунт"); tap("Создать аккаунт", isLast = true)
        until("вход") { Account.isIn }
        until("первая сверка") { Account.state.value.at > 0 && !Account.state.value.isBusy }
        shot("account-in")
        assertEquals("samvel", Account.state.value.login)

        // Магнитола показала код, его навели камерой телефона: ссылка открывает подтверждение
        val asked = server.ask("link/start", """{"device":$car}""")
        val code = asked["code"].str!!
        val button = Intent(Intent.ACTION_VIEW, Uri.parse("cloudplayer-link://connect?code=$code")).setPackage(app.packageName)
        assertEquals(listOf(MainActivity::class.java.name), app.packageManager.queryIntentActivities(button, 0).map { it.activityInfo.name })
        // Своими ссылками чужой сайт воспользоваться не может
        assertEquals(0, app.packageManager.queryIntentActivities(Intent(Intent.ACTION_VIEW, Uri.parse("cloudplayer://wave")).setPackage(app.packageName), 0).size)
        screen.newIntent(button)
        until("чьё это устройство") { "Подключить «Магнитола»?" in words() }
        shot("connect-ask", 300)
        assertEquals("Пока не разрешили, машина ждёт", false, server.ask("link/claim", """{"code":"$code","secret":"${asked["secret"].str}"}""")["isReady"].bool)
        tap("Подключить")
        until("разрешение") { "Готово" in words() }
        shot("connect-done", 300)
        val token = server.ask("link/claim", """{"code":"$code","secret":"${asked["secret"].str}"}""")["token"].str!!

        // В машине поставили ♥ и скачали три песни — на телефоне это видно
        fun wire(n: Int) = """{"video":"mashina%04d","title":"Песня из машины $n","artist":"Zivert","seconds":200,"at":${System.currentTimeMillis()}}""".format(n)
        val changes = """{"favorites":{"add":[${wire(1)}]},"songs":{"add":[${wire(1)},${wire(2)},${wire(3)}]}}"""
        assertTrue(server.ask("sync", """{"have":"","now":${System.currentTimeMillis()},"changes":$changes}""", token)["etag"].str != null)
        Nav.back(); live(300)
        assertEquals(Page.Account, Nav.pages.last())
        tap("Синхронизировать сейчас")
        until("♥ из машины") { Library.favorites.value.size == own + 1 }
        assertEquals("Песня из машины 1", Library.favorites.value.first().title)
        shot("account-devices", 500)
        Appearance.current = Appearance.Dark; shot("account-devices-dark"); Appearance.current = Appearance.Light
        val other = Account.state.value.elsewhere.single()
        assertEquals("Магнитола" to 3, other.device.name to other.songs.size)
        Nav.open(Page.Elsewhere(other.device.id)); shot("account-elsewhere"); Nav.back()

        // Плейлист Apple Music сохранили на iPhone: здесь его песни приходят с сервера
        val list = """{"id":"pl.tikho","kind":"playlist","title":"Тихий вечер","artist":"Apple Music","count":2,"at":5,"songs":[${wire(4)},${wire(5)}]}"""
        server.ask("sync", """{"have":"","now":${System.currentTimeMillis()},"changes":{"albums":{"add":[$list]}}}""", token)
        kotlinx.coroutines.runBlocking { assertTrue(Account.sync()) }
        val saved = Library.albums.value.single()
        assertEquals("Тихий вечер" to 2, saved.title to saved.count)
        Nav.open(saved); shot("account-shared-list")
        assertEquals(Page.Shared(saved), Nav.pages.last())
        assertTrue("Песня из машины 5" in words())
        Nav.back()
        Nav.select(Tab.Library); LibraryState.kind = LibraryState.Kind.Downloaded; shot("account-library")
        Nav.select(Tab.Settings)

        // Выйти и убрать песни. Потом — войти по коду, который разрешила машина: всё на месте
        while ("Удалить аккаунт" !in words()) { swipe(0.7f, 0.3f); live(300) }
        shot("account-bottom", 300)
        tap("Выйти")
        (Nav.sheet as Sheet.Menu).rows[1].onClick(); Nav.sheet = null
        until("выход") { !Account.isIn && Library.favorites.value.isEmpty() && Library.playlists.value.isEmpty() }
        Nav.select(Tab.Home); shot("account-empty-home", 2_000)
        Nav.select(Tab.Settings); live(300)
        tap("Войти по коду")
        until("код") { words().any { Regex("\\d{4}\u00A0\\d{4}") matches it } }
        shot("account-code", 300)
        val shown = words().first { Regex("\\d{4}\u00A0\\d{4}") matches it }.filter(Char::isDigit)
        server.ask("link/confirm", """{"code":"$shown"}""", token)
        until("вход по коду") { Account.isIn }
        until("песни вернулись") { Library.favorites.value.size == own + 1 && Library.playlists.value.size == 2 }

        // Машину отключили с телефона — её пропуск больше не действует
        val device = Account.state.value.devices.single { it.kind == "car" }
        kotlinx.coroutines.runBlocking { Account.remove(device) }
        assertEquals("signed_out", server.ask("me", token = token)["error"].str)
        kotlinx.coroutines.runBlocking { assertEquals(null, Account.delete(keeps = true)) }
        live(500)
        assertFalse(Account.isIn)
        assertEquals("Аккаунт удалён, песни на телефоне остались", own + 1, Library.favorites.value.size)
        shot("account-deleted", 500)
    }
}

/** На iPhone вошли через Apple: у такого аккаунта нет логина, а на Android он открывается кодом */
class EntranceAppleTest : Entrance() {
    @Test
    fun apple() {
        val server = server!!
        val iPhone = server.enterWithApple("человек")
        Nav.select(Tab.Settings); live(500)
        tap("Вход"); shot("apple-out")
        tap("Войти по коду")
        until("код") { words().any { Regex("\\d{4}\u00A0\\d{4}") matches it } }
        server.ask("link/confirm", """{"code":"${words().first { Regex("\\d{4}\u00A0\\d{4}") matches it }.filter(Char::isDigit)}"}""", iPhone)
        until("вход") { Account.isIn && Account.state.value.at > 0 && !Account.state.value.isBusy }
        assertTrue("Вход с Apple" in words())
        shot("apple-in", 500)
        while ("Удалить аккаунт" !in words()) { swipe(0.7f, 0.3f); live(300) }
        assertFalse("Менять ещё нечего", "Сменить пароль" in words())
        shot("apple-bottom", 300)

        // Листы — отдельные окна, нажать в них отсюда нельзя
        tap("Задать логин и пароль"); shot("apple-login")
        (Nav.sheet as Sheet.Name).onDone("samvel"); shot("apple-password")
        (Nav.sheet as Sheet.Name).onDone("очень тайный пароль"); Nav.sheet = null
        until("логин") { Account.state.value.login == "samvel" }
        assertTrue("Теперь это обычный пароль", "Сменить пароль" in words() && "Задать логин и пароль" !in words())
        Nav.back(); live(300)
        assertTrue("Аккаунт · samvel" in words())
        val other = server.ask("signin", """{"login":"samvel","password":"очень тайный пароль","device":$car}""")
        assertTrue("С логином вошли в машине", other["token"].str != null)
    }
}

/** Магнитола: сразу код, набирать ничего не нужно */
@Config(qualifiers = "ru-rRU-w1024dp-h600dp-land-mdpi")
class EntranceCarShots : Entrance() {
    @Test
    fun car() {
        Nav.open(Page.Account)
        until("код") { words().any { Regex("\\d{4}\u00A0\\d{4}") matches it } }
        shot("car-account-code", 500)
        Appearance.current = Appearance.Dark; shot("car-account-code-dark"); Appearance.current = Appearance.Light
        enter("samvel", "очень тайный пароль", isNew = true)
        until("вход") { Account.isIn && Account.state.value.at > 0 }
        shot("car-account-in")
        Nav.select(Tab.Settings); shot("car-account-settings")
    }
}

/** Самый маленький экран */
@Config(qualifiers = "ru-rRU-w360dp-h640dp-xhdpi")
class EntranceSmallShots : Entrance() {
    @Test
    fun small() {
        Nav.open(Page.Account); shot("small-account")
        tap("Создать аккаунт"); shot("small-account-new")
        enter("samvel", "очень тайный пароль", isNew = true)
        until("вход") { Account.isIn && Account.state.value.at > 0 }
        shot("small-account-in")
        Nav.open(Page.Connect); shot("small-connect")
    }
}
