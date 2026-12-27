package com.samvel.cloudmusicplayer.core

import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put

/** Плейлист, который собрал ассистент: что просили и какие песни нашлись */
@Serializable
data class ChatList(
    val name: String,
    val description: String = "",
    val wishes: List<Wish> = emptyList(),
    /** Найденные песни, в том же порядке */
    val songs: List<Song> = emptyList(),
    /** Поиск песен закончен */
    val isResolved: Boolean = false,
    /** Сохранённый плейлист в медиатеке */
    val savedId: String? = null,
    val pick: Pick = Pick.Any,
    /** Сколько песен должно получиться; не хватает — ассистент добирает */
    val wanted: Int? = null,
    /** Что ещё предстоит сделать, когда песни найдутся */
    val actions: List<Action> = emptyList(),
    /** Плейлист человека, в который просили добавить песни (null — создаётся новый) */
    val target: String? = null,
) {
    /** Как подбирать: на усмотрение ассистента, только новое, все свои под просьбу, перечисленные человеком */
    @Serializable
    enum class Pick { Any, New, All, Named }

    @Serializable
    enum class Action { Save, Play, Download }

    /** Песни подбирал ассистент: неподходящую можно заменить другой */
    val isFree: Boolean get() = pick == Pick.Any || pick == Pick.New
    /** Что искали и не нашли */
    val missing: List<Wish> get() = wishes.filter { it.songId == null && it.isAbsent != null }

    /** Чего не хватает и почему — показываем под плейлистом: молча ничего не пропадает */
    val gaps: List<Pair<String, List<String>>>
        get() {
            if (!isResolved) return emptyList()
            val gaps = mutableListOf<Pair<String, List<String>>>()
            if (wanted != null && isFree && songs.isNotEmpty() && songs.size < wanted) gaps += "Набралось ${songs.size} из $wanted" to emptyList()
            val (silent, absent) = missing.partition { it.isAbsent == false }
            if (silent.isNotEmpty()) gaps += "Нет связи — ещё не искал (${silent.size})" to silent.map { it.caption }
            if (absent.isNotEmpty()) gaps += "Не нашлись (${absent.size})" to absent.map { it.caption }
            return gaps
        }

    /** Песни, которые остались в `wishes`, — по порядку и без повторов */
    fun arranged(known: List<Song>): ChatList {
        val byId = known.associateBy { it.id }
        return copy(songs = wishes.mapNotNull { it.songId }.distinct().mapNotNull(byId::get))
    }

    fun filled(found: Map<Int, Song>, absent: Map<Int, Boolean>): ChatList =
        copy(wishes = wishes.mapIndexed { index, wish -> wish.copy(songId = found[index]?.id ?: wish.songId, isAbsent = absent[index] ?: wish.isAbsent) }).arranged(songs + found.values)

    fun without(unwanted: Collection<Song>): ChatList {
        val ids = unwanted.map { it.id }.toSet()
        return copy(wishes = wishes.filterNot { it.songId in ids && it.songId != null }).arranged(songs)
    }
}

@Serializable
data class ChatMessage(
    val id: String = java.util.UUID.randomUUID().toString(),
    val isUser: Boolean,
    /** Пустой — если плейлистов в ответе несколько: у второго и следующих только карточка */
    val text: String,
    val list: ChatList? = null,
    /** Что ассистент запомнил или забыл с этим ответом */
    val memoryNote: String? = null,
    val isError: Boolean = false,
    val at: Long = Core.now(),
)

/**
 * Музыкальный ассистент: отвечает на вопросы, собирает плейлисты и помнит вкус. Знает все песни человека по номерам
 * (`AssistantLibrary`), поэтому свои песни не ищет заново и не теряет. Модель — та, что выбрана в Настройках → ИИ.
 * Без ключа — простой режим: поиск по каталогу и просьбы о памяти. Состояние — на главном потоке (`scope`)
 */
class Assistant(private val scope: CoroutineScope, private val phone: Phone) {
    interface Phone {
        val current: Song?
        val downloaded: List<Song>
        fun play(songs: List<Song>)
        fun download(songs: List<Song>)
        fun toast(text: String)
    }

    private val chat = MutableStateFlow<List<ChatMessage>>(emptyList())
    private val thinking = MutableStateFlow<String?>(null)
    private val steps = MutableStateFlow<Map<String, String>>(emptyMap())
    val messages: StateFlow<List<ChatMessage>> = chat.asStateFlow()
    /** Чем занят; null — ничем */
    val status: StateFlow<String?> = thinking.asStateFlow()
    /** «Ищу песни: 12 из 30» по id сообщения */
    val progress: StateFlow<Map<String, String>> = steps.asStateFlow()

    private var answering: Job? = null
    private val inWork = HashSet<String>()
    private var isSaveScheduled = false

    fun load() {
        val saved = Core.files.read(FILE)?.let { runCatching { json.decodeFromString(ListSerializer(ChatMessage.serializer()), it) }.getOrNull() } ?: return
        chat.value = if (saved.lastOrNull()?.isUser == true) saved + ChatMessage(isUser = false, text = "Приложение закрыли раньше, чем пришёл ответ.", isError = true) else saved
        // Приложение закрыли, пока искались песни, — продолжаем
        for (message in saved) if (message.list?.isResolved == false) scope.launch { finish(message.id, null) }
    }

    // MARK: Отправка

    fun send(text: String) {
        val question = text.trim()
        if (question.isEmpty() || thinking.value != null) return
        chat.value += ChatMessage(isUser = true, text = question)
        thinking.value = "Думаю"
        save()
        answering = scope.launch {
            var talk: Talk? = null
            val command = if (AI.isReady) null else MemoryCommand.of(question)
            val answers = when {
                AI.isReady -> ask(question).also { talk = it.second }.first
                command != null -> listOf(perform(command) ?: simpleAnswer(question))
                else -> listOf(simpleAnswer(question))
            }
            thinking.value = null
            chat.value += answers
            save()
            for (answer in answers) if (answer.list != null) finish(answer.id, talk)
        }
    }

    fun clear() {
        answering?.cancel()
        thinking.value = null
        chat.value = emptyList()
        steps.value = emptyMap()
        save()
    }

    /** Повторить последний вопрос, на который пришла ошибка */
    fun retry() {
        val question = chat.value.lastOrNull { it.isUser }?.text ?: return
        if (thinking.value != null || chat.value.lastOrNull()?.isError != true) return
        chat.value = chat.value.dropLast(1).let { if (it.lastOrNull()?.isUser == true) it.dropLast(1) else it }
        send(question)
    }

    // MARK: Ответ ИИ

    /** Один вопрос к модели. Правила и песни не меняются и в уточняющих запросах: провайдер узнаёт начало и не читает его заново */
    private data class Talk(val notes: List<Note>, val library: AssistantLibrary, val rules: String, val memory: String, val history: List<Line>)

    private suspend fun talk(): Talk {
        val notes = Library.notes.value
        val messages = chat.value
        val current = phone.current
        val downloaded = phone.downloaded
        return withContext(Dispatchers.Default) {
            val library = AssistantLibrary(Library.favorites.value, downloaded, Library.playlists.value, messages.mapNotNull { it.list }.takeLast(10).flatMap { it.songs })
            Talk(notes, library, AssistantPrompt.rules(library), AssistantPrompt.memory(notes, current), AssistantPrompt.history(messages, library))
        }
    }

    /** Спросить модель; `adding` — просьба приложения дополнить её предыдущий ответ */
    private suspend fun ask(talk: Talk, adding: String? = null): Pair<AssistantAnswer, Talk> {
        val history = talk.history + listOfNotNull(adding?.let { Line(true, it) })
        // Длинный список модель пишет минутами, а ответ приходит целиком — ждём дольше обычного
        val raw = AI.complete(talk.rules, history, talk.memory, timeoutMs = 280_000)
        return withContext(Dispatchers.Default) { AssistantAnswer(raw) } to talk.copy(history = history + Line(false, raw))
    }

    private suspend fun tryAsk(talk: Talk, adding: String): Pair<AssistantAnswer, Talk>? = try { ask(talk, adding) } catch (_: AI.Failure) { null }

    private suspend fun ask(question: String): Pair<List<ChatMessage>, Talk?> = try {
        var (answer, talk) = ask(talk())
        // Длинный список, который оборвался, модель дописывает с того же места
        var attempt = 0
        while (answer.isCut && answer.lists.isNotEmpty() && attempt < 6) {
            attempt += 1
            thinking.value = "Список длинный — дописываю"
            val before = answer.songCount
            val next = tryAsk(talk, AssistantPrompt.goOn(answer)) ?: break
            if (next.first.isBroken) break
            talk = next.second
            answer.resume(next.first)
            if (answer.songCount == before) break
        }
        if (answer.isBroken) throw AI.Failure("ответ оборвался на середине")
        val isIncomplete = answer.isCut
        check(answer, question, talk)
        val lists = answer.lists.mapNotNull { makeList(it, talk.library) }
        val text = answer.reply.ifEmpty { "Готово!" } + if (isIncomplete) "\n\nСписок оборвался — напишите «продолжи», и он будет дописан." else ""
        val first = ChatMessage(isUser = false, text = text, list = lists.firstOrNull(), memoryNote = updateMemory(answer, talk.notes, question))
        (listOf(first) + lists.drop(1).map { ChatMessage(isUser = false, text = "", list = it) }) to talk
    } catch (e: AI.Failure) {
        // Запомнить и забыть можно и без ответа модели
        val done = MemoryCommand.of(question)?.let { perform(it) }
        listOf(done ?: ChatMessage(isUser = false, text = AI.explain(e), isError = true)) to null
    }

    // MARK: Ничего не пропущено?

    /** Модели пропускают песни в длинных списках, поэтому то, что должно быть полным, проверяем отдельно */
    private suspend fun check(answer: AssistantAnswer, question: String, talk: Talk) {
        val library = talk.library
        // «Все», «разложи» — значит, полный список, даже если модель так его не пометила
        val wantsAll = everything.containsMatchIn(question)
        for (list in answer.lists) if (wantsAll && list.pick == ChatList.Pick.Any && list.count == null) {
            val picks = library.picks(list.songs)
            if (picks.isNotEmpty() && picks.all { it.song != null }) list.pick = ChatList.Pick.All
        }
        for (list in answer.lists) if (list.pick == ChatList.Pick.Named) {
            val lines = songLines(question)
            if (lines.size >= 3 && answer.lists.size == 1) {
                list.songs = adding(lines, list.songs, library)
            } else if (library.picks(list.songs).size >= 10) {
                thinking.value = "Сверяю список с вашим"
                tryAsk(talk, AssistantPrompt.checkNamed(list.name))?.first?.lists?.forEach { list.songs += it.songs }
            }
        }
        val isPartial = answer.lists.any { it.pick == ChatList.Pick.All && !library.isWhole(it.songs) }
        if (isPartial) for (attempt in 0 until 2) {
            val before = library.numbers(answer).size
            checkAll(answer, question, talk)
            // Нашлось много пропущенного — смотрим ещё раз
            if ((library.numbers(answer).size - before) * 6 <= before) break
        }
        val rest = answer.rest ?: "Остальное".takeIf { isPartial && answer.lists.size > 1 && wantsAll } ?: return
        val left = leftOut(answer, question, library)
        if (left.isNotEmpty() && answer.lists.any { it.pick == ChatList.Pick.All }) answer.lists +=
            AssistantAnswer.Listed(rest, "Всё, что не вошло в другие", ChatList.Pick.All, actions = answer.lists[0].actions, songs = left.map { JsonPrimitive(it) })
    }

    /** Песни, из которых просили выбирать, но которых нет ни в одном плейлисте ответа */
    private fun leftOut(answer: AssistantAnswer, question: String, library: AssistantLibrary): List<Int> {
        val taken = library.numbers(answer)
        val isAboutFavorites = hearts.containsMatchIn(question) && taken.none { it > library.lastFavorite }
        return (1..(if (isAboutFavorites) library.lastFavorite else library.lastOwn)).filter { it !in taken }
    }

    /** Показать модели свои песни, которых она не взяла: какие ещё подходят */
    private suspend fun checkAll(answer: AssistantAnswer, question: String, talk: Talk) {
        val left = leftOut(answer, question, talk.library).ifEmpty { return }
        thinking.value = "Проверяю, не пропущены ли песни"
        for (pair in left.take(2500).chunked(250).chunked(2)) {
            val answers = coroutineScope { pair.map { part -> async { tryAsk(talk, AssistantPrompt.checkAll(part, talk.library))?.first } }.awaitAll() }
            answers.filterNotNull().forEach(answer::fill)
        }
    }

    /** Плейлист чата из ответа модели: свои песни — сразу, новые ещё предстоит найти */
    private fun makeList(source: AssistantAnswer.Listed, library: AssistantLibrary): ChatList? {
        var picks = library.picks(source.songs, source.except)
        val target = source.addTo?.let(library::target)
        val isFree = source.pick == ChatList.Pick.Any || source.pick == ChatList.Pick.New
        if (source.pick == ChatList.Pick.New) {
            // Просили то, чего у него нет. Своих большинство — модель просто не так пометила плейлист
            val fresh = picks.filterNot { pick -> pick.wish.songId?.let(library::number)?.let(library::isOwn) == true }
            if (fresh.size * 2 >= picks.size) picks = fresh
        }
        if (isFree && target == null) {
            val welcome = picks.filter { it.song?.let(Library::isWelcome) != false }
            if (welcome.size * 2 >= picks.size) picks = welcome
        }
        if (isFree && source.count != null) picks = picks.take(source.count)
        if (picks.isEmpty()) return null
        // «Все песни Кино» — сколько их, станет известно позже
        val isCounted = picks.none { it.wish.whole != null }
        return ChatList(
            target?.second ?: source.name.ifEmpty { "Подборка" }, source.description, picks.map { it.wish }, picks.mapNotNull { it.song }, pick = source.pick,
            wanted = if (isFree) source.count ?: picks.size.takeIf { isCounted } else null,
            actions = if (target == null || ChatList.Action.Save in source.actions) source.actions else source.actions + ChatList.Action.Save, target = target?.first,
        )
    }

    // MARK: Песни плейлиста

    private fun current(id: String): ChatList? = chat.value.firstOrNull { it.id == id }?.list

    private fun update(id: String, change: (ChatList) -> ChatList) {
        chat.value = chat.value.map { message -> if (message.id == id && message.list != null) message.copy(list = change(message.list)) else message }
        scheduleSave()
    }

    private fun step(id: String, text: String?) { steps.value = if (text == null) steps.value - id else steps.value + (id to text) }

    /** Найти песни, добрать недостающие и сделать, что просили: сохранить, включить, скачать */
    private suspend fun finish(id: String, talk: Talk?) {
        if (current(id)?.isResolved != false || !inWork.add(id)) return
        try {
            val library = talk?.library ?: talk().library
            find(id, library)
            fillUp(id, talk)
            update(id) { it.copy(isResolved = true) }
        } finally {
            step(id, null)
            inWork -= id
        }
        val message = chat.value.firstOrNull { it.id == id } ?: return
        val list = message.list?.takeIf { it.songs.isNotEmpty() } ?: return
        update(id) { it.copy(actions = emptyList()) }
        if (ChatList.Action.Play in list.actions && Core.now() - message.at < 600_000) phone.play(list.songs)
        if (ChatList.Action.Save in list.actions) store(id)
        if (ChatList.Action.Download in list.actions) phone.download(list.songs)
    }

    /** Найти песни, у которых записи ещё нет: своим поиск не нужен */
    private suspend fun find(id: String, library: AssistantLibrary) {
        openWholeLists(id, library)
        val start = current(id) ?: return
        val pending = start.wishes.indices.filter { start.wishes[it].songId == null && start.wishes[it].isAbsent == null }
        if (search(pending, id)) {
            // Сеть есть, а о каких-то песнях каталог промолчал — спрашиваем о них ещё раз
            val unanswered = pending.filter { current(id)?.wishes?.getOrNull(it)?.isAbsent == false }
            if (unanswered.isNotEmpty()) { delay(3_000); search(unanswered, id) }
        }
        if (!start.isFree || start.target != null) return
        // Подборка без 👎 и без тех, кого просили не включать. Если таких большинство — человек сам их и попросил
        update(id) { list ->
            val unwanted = list.songs.filter { song ->
                val number = library.number(song.title, song.artist)
                (start.pick == ChatList.Pick.New && number != null && library.isOwn(number)) || !Library.isWelcome(song)
            }
            if (unwanted.size * 2 <= list.songs.size) list.without(unwanted) else list
        }
    }

    /** По 4 песни одновременно, карточка обновляется по ходу. false — сети нет или чат очистили: дальше искать незачем */
    private suspend fun search(pending: List<Int>, id: String): Boolean {
        val start = current(id) ?: return false
        var silence = 0
        var position = 0
        for (batch in pending.chunked(4)) {
            step(id, "Ищу песни: $position из ${pending.size}")
            val outcomes = coroutineScope {
                batch.map { index -> async(Dispatchers.Default) { index to findSong(start.wishes[index], isExact = !start.isFree) } }.awaitAll()
            }
            if (current(id) == null) return false
            val found = outcomes.mapNotNull { (index, outcome) -> (outcome as? Catalog.Outcome.Found)?.let { index to it.song } }.toMap()
            val absent = outcomes.filter { it.second !is Catalog.Outcome.Found }.associate { it.first to (it.second is Catalog.Outcome.Missing) }.toMutableMap()
            silence = if (absent.values.count { !it } == batch.size) silence + 1 else 0
            // Ни одного ответа два раза подряд — нет сети: остальные не мучаем, их можно поискать ещё раз
            if (silence == 2) for (index in pending.drop(position + batch.size)) absent[index] = false
            update(id) { it.filled(found, absent) }
            if (silence == 2) return false
            position += batch.size
        }
        return true
    }

    private suspend fun findSong(wish: Wish, isExact: Boolean): Catalog.Outcome {
        val outcome = Catalog.find(wish.title, wish.artist)
        // «Перемен — Кино»: исполнитель и название перепутаны местами
        if (outcome is Catalog.Outcome.Missing && isExact && wish.artist.isNotEmpty()) return Catalog.find(wish.artist, wish.title)
        return outcome
    }

    /** «Все песни Кино» и «альбом целиком» становятся песнями: список даёт каталог, модель по памяти половину забывает */
    private suspend fun openWholeLists(id: String, library: AssistantLibrary) {
        for (wish in current(id)?.wishes.orEmpty()) {
            if (wish.whole == null || wish.isAbsent != null) continue
            val isAlbum = wish.whole == Wish.Whole.Album
            step(id, if (isAlbum) "Открываю альбом «${wish.title}»" else "Собираю все песни: ${wish.artist}")
            val songs = withContext(Dispatchers.Default) { if (isAlbum) Catalog.album(wish.title, wish.artist) else Catalog.everything(wish.artist) }
            update(id) { list ->
                val index = list.wishes.indexOf(wish)
                if (index < 0) return@update list
                if (songs.isNullOrEmpty()) return@update list.copy(wishes = list.wishes.toMutableList().apply { set(index, wish.copy(isAbsent = songs != null)) })
                // Что у человека уже есть — берём его записью. А просил только новое — не берём
                val taken = songs.mapNotNull { song ->
                    val number = library.number(song.title, song.artist)?.takeIf(library::isOwn) ?: return@mapNotNull song
                    if (list.pick == ChatList.Pick.New) null else library.entries[number - 1].song
                }
                val wishes = list.wishes.subList(0, index) + taken.map { Wish(it.title, it.artist, it.id) } + list.wishes.subList(index + 1, list.wishes.size)
                list.copy(wishes = wishes).arranged(list.songs + taken)
            }
        }
    }

    /** Подборка вышла короче, чем просили: часть песен не нашлась или не подошла — модель предлагает другие */
    private suspend fun fillUp(id: String, start: Talk?) {
        var talk = start
        for (attempt in 0 until 3) {
            val list = current(id) ?: return
            val wanted = list.wanted ?: return
            // Каталог молчит — новых песен там сейчас не найти
            if (!AI.isReady || !list.isFree || list.songs.size >= wanted || list.wishes.any { it.isAbsent == false }) break
            val lacking = wanted - list.songs.size
            step(id, "Подбираю ещё $lacking")
            val now = talk ?: talk().also { talk = it }
            // С запасом: и среди новых что-нибудь не найдётся
            val more = tryAsk(now, AssistantPrompt.fill(list, lacking + max(2, lacking / 3), now.library))?.first?.lists?.firstOrNull() ?: break
            val known = list.wishes.mapNotNull { it.songId }.toSet()
            val asked = list.wishes.map { it.key }.toSet()
            val picks = now.library.picks(more.songs).filter { pick ->
                if (pick.song == null) return@filter pick.wish.key !in asked
                pick.song.id !in known && Library.isWelcome(pick.song) && !(list.pick == ChatList.Pick.New && now.library.number(pick.song.id)?.let(now.library::isOwn) == true)
            }
            if (picks.isEmpty()) break
            update(id) { it.copy(wishes = it.wishes + picks.map { pick -> pick.wish }).arranged(it.songs + picks.mapNotNull { pick -> pick.song }) }
            find(id, now.library)
            if ((current(id)?.songs?.size ?: 0) <= list.songs.size) break
        }
        update(id) { list ->
            if (!list.isFree || list.wanted == null || list.songs.size < list.wanted) return@update list
            // Лишнее не нужно, а вместо ненайденных уже есть другие
            val kept = list.songs.take(list.wanted).map { it.id }.toSet()
            list.copy(wishes = list.wishes.filter { it.songId in kept }).arranged(list.songs)
        }
    }

    // MARK: Действия с плейлистом

    fun play(message: ChatMessage, from: Int = 0) { current(message.id)?.songs?.takeIf { it.isNotEmpty() }?.let { phone.play(it.drop(from) + it.take(from)) } }

    /** Поискать ещё раз то, что не нашлось: сеть вернулась или песню выложили */
    fun searchAgain(message: ChatMessage) {
        val before = current(message.id)?.takeIf { it.isResolved } ?: return
        update(message.id) { list -> list.copy(isResolved = false, wishes = list.wishes.map { if (it.songId == null) it.copy(isAbsent = null) else it }) }
        scope.launch {
            finish(message.id, null)
            val list = current(message.id) ?: return@launch
            val more = list.songs.filter { song -> before.songs.none { it.id == song.id } }
            if (more.isEmpty()) phone.toast("Больше ничего не нашлось")
            // Плейлист уже в медиатеке — нашедшееся добавляем и туда
            else if (list.savedId != null) put(more, list.savedId)
        }
    }

    fun isSaved(list: ChatList): Boolean = list.savedId != null && (list.savedId == AssistantLibrary.FAVORITES || Library.playlists.value.any { it.id == list.savedId })

    /** Сохранить в медиатеку: новым плейлистом или в тот, куда просили добавить */
    fun store(id: String) {
        val list = current(id)?.takeIf { it.isResolved && it.songs.isNotEmpty() && !isSaved(it) } ?: return
        val target = list.target?.takeIf { target -> target == AssistantLibrary.FAVORITES || Library.playlists.value.any { it.id == target } }
        if (target != null) {
            val added = put(list.songs, target)
            val repeated = list.songs.size - added
            phone.toast("В «${list.name}» " + (if (added > 0) "добавлено: ${songsCount(added)}" else "ничего не добавлено") + if (repeated > 0) ", уже были: $repeated" else "")
            update(id) { it.copy(savedId = target) }
        } else {
            val playlist = Library.createPlaylist(list.name, list.songs)
            phone.toast("«${playlist.name}»: ${songsCount(playlist.songs.size)} в медиатеке")
            update(id) { it.copy(savedId = playlist.id) }
        }
    }

    private fun put(songs: List<Song>, target: String): Int = if (target == AssistantLibrary.FAVORITES) Library.addFavorites(songs) else Library.addToPlaylist(target, songs)

    // MARK: Память

    /** Запомнить и забыть то, о чём сказала модель. Возвращает подпись под ответом */
    private suspend fun updateMemory(answer: AssistantAnswer, notes: List<Note>, question: String): String? {
        val forgotten = answer.forget.mapNotNull { notes.getOrNull(it - 1) }
        if (forgotten.isNotEmpty()) Library.forget(forgotten)
        var wanted: List<Note> = answer.remember
        // «Запомни…» и «не включай…» выполняем, даже если модель ответила только словами
        val command = MemoryCommand.of(question)
        if (command is MemoryCommand.Remember && wanted.isEmpty() && forgotten.isEmpty()) note(command)?.let { wanted = listOf(it.first) }
        if (command is MemoryCommand.Ban && wanted.none { it.opinion == Note.Opinion.Ban }) note(command)?.let { if (it.second || wanted.isEmpty()) wanted = listOf(it.first) }
        val remembered = wanted.take(5).map { note -> note.copy(artist = note.artist?.let { artistName(it) ?: it }) }.filter(Library::remember)
        return listOf("Запомнил" to remembered, "Забыл" to forgotten).filter { it.second.isNotEmpty() }
            .joinToString("\n") { (title, list) -> "$title: " + list.joinToString("; ") { it.text } }.ifEmpty { null }
    }

    /** Просьба о памяти без ИИ. null — это всё-таки не о памяти: «люблю грозу» — скорее название песни */
    private suspend fun perform(command: MemoryCommand): ChatMessage? {
        val text = when (command) {
            MemoryCommand.Show -> summary()
            MemoryCommand.ForgetAll -> { Library.forget(Library.notes.value); "Всё, что вы рассказали, забыто. ♥, 👎 и историю радио можно поправить в «Памяти» — кнопка вверху." }
            is MemoryCommand.Forget -> {
                val topic = MemoryCommand.topic(MemoryCommand.artist(command.words))
                val found = if (topic.isEmpty()) emptyList() else Library.notes.value.filter { MemoryCommand.topic(it.text).containsAll(topic) }
                Library.forget(found)
                if (found.isEmpty()) "Такой записи нет. Всё, что сохранено, — в «Памяти», кнопка вверху." else "Забыто: " + found.joinToString("; ") { it.text }
            }
            else -> {
                if (command is MemoryCommand.Ban && isCurrent(command.words) && phone.current == null) {
                    "Сейчас ничего не играет. Когда заиграет, нажмите 👎 в плеере или напишите ещё раз."
                } else {
                    val (note, isKnown) = note(command) ?: return null
                    Library.remember(note)
                    val name = note.song ?: note.artist ?: ""
                    when (note.opinion) {
                        Note.Opinion.Ban -> if (isKnown) "Запомнил: «$name» больше не будет ни в радио, ни в «Моей волне», ни в подборках."
                        else "Запомнил: не включать «$name». Исполнителя с таким именем не нашлось — если это он, напишите имя как в каталоге."
                        Note.Opinion.Love -> "Запомнил: $name в радио и «Моей волне» будет чаще."
                        null -> "Запомнил: ${note.text}"
                    }
                }
            }
        }
        return ChatMessage(isUser = false, text = text)
    }

    /** Запись по словам человека; второе значение — такой исполнитель есть. null — непонятно, об исполнителе ли речь */
    private suspend fun note(command: MemoryCommand): Pair<Note, Boolean>? = when (command) {
        is MemoryCommand.Remember -> {
            // «Запомни, что я не люблю Тимати» — это ещё и просьба его не включать
            val inner = MemoryCommand.of(command.words)?.takeIf { it !is MemoryCommand.Remember }?.let { note(it) }?.takeIf { it.second }
            inner ?: (Note(command.words.replaceFirstChar { it.uppercase() }) to true)
        }
        is MemoryCommand.Ban -> {
            val playing = phone.current
            if (isCurrent(command.words) && playing != null) {
                val artist = Names.primary(playing.artist)
                val isAboutSong = !artistWords.containsMatchIn(command.words)
                Note("Не включать: $artist" + if (isAboutSong) " — ${playing.title}" else "", artist, playing.title.takeIf { isAboutSong }, Note.Opinion.Ban) to true
            } else {
                val name = MemoryCommand.artist(command.words)
                val known = artistName(name)
                Note("Не включать: ${known ?: name}", known ?: name, null, Note.Opinion.Ban) to (known != null)
            }
        }
        is MemoryCommand.Opinion -> artistName(MemoryCommand.artist(command.words))?.let { artist ->
            Note((if (command.opinion == Note.Opinion.Ban) "Не включать: " else "Любит: ") + artist, artist, null, command.opinion) to true
        }
        else -> null
    }

    /** Как исполнитель записан у человека или в каталоге: «моргенштерна» → «MORGENSHTERN». null — такого не нашли */
    private suspend fun artistName(typed: String): String? {
        val key = NameMatching.nameKey(typed).ifEmpty { return null }
        val known = (Library.favorites.value.map { it.artist } + Library.history.value.map { it.song.artist } + Library.dislikes.value.map { it.song.artist }).map(Names::primary)
        known.firstOrNull { NameMatching.nameKey(it) == key }?.let { return it }
        return withDeadline(6_000) { Deezer.artists(typed, 6) }?.map { it.title }?.firstOrNull { NameMatching.nameKey(it) == key }
    }

    private fun isCurrent(words: String) = currentWords.containsMatchIn(words)

    /** Коротко обо всём, что помним */
    private fun summary(): String {
        val lines = mutableListOf<String>()
        val favorites = Library.favorites.value.size
        val artists = AssistantPrompt.favoriteArtists().take(4).map { it.first }
        if (favorites > 0) lines += "♥ ${songsCount(favorites)} в избранном" + if (artists.isEmpty()) "" else ", чаще всего — " + artists.joinToString()
        val dislikes = Library.dislikes.value
        if (dislikes.isNotEmpty()) lines += "👎 ${songsCount(dislikes.size)}, последние — " + dislikes.takeLast(3).reversed().joinToString { "«${it.song.title}»" }
        val out = AssistantPrompt.artistsOut()
        if (out.isNotEmpty()) lines += "Не включаю: " + out.take(10).joinToString()
        val stations = AssistantPrompt.stations().take(5).map { it.title }
        if (stations.isNotEmpty()) lines += "Радио: " + stations.joinToString()
        val notes = Library.notes.value.takeLast(10).reversed()
        if (notes.isNotEmpty()) lines += "Вы рассказали: " + notes.joinToString("; ") { it.text }
        if (lines.isEmpty()) return "Пока ничего. Ставьте ♥ и 👎 в плеере или напишите, например: «не включай этого исполнителя», «люблю Кино»."
        return "Вот что сохранено:\n" + lines.joinToString("\n") + "\nВсё это можно поправить в «Памяти» — кнопка вверху."
    }

    // MARK: Простой режим (без ключа ИИ)

    private suspend fun simpleAnswer(question: String): ChatMessage {
        // «Плейлист из избранного» собираем и без ИИ
        val favorites = Library.favorites.value
        if (hearts.containsMatchIn(question) && favorites.isNotEmpty()) {
            val list = ChatList("Моё избранное", "Все песни с ♥", favorites.map { Wish(it.title, it.artist, it.id) }, favorites, pick = ChatList.Pick.All,
                actions = if (makes.containsMatchIn(question)) listOf(ChatList.Action.Save) else emptyList())
            return ChatMessage(isUser = false, text = "Здесь всё ваше избранное. Чтобы подбирать из него по жанру или настроению, добавьте ключ ИИ в Настройках → ИИ.", list = list)
        }
        val songs = withContext(Dispatchers.Default) { Catalog.songs(question) }.orEmpty().take(25)
        if (songs.isEmpty()) return ChatMessage(isUser = false, isError = true,
            text = "По запросу «$question» ничего не нашлось. Попробуйте иначе — или добавьте ключ ИИ в Настройках → ИИ, тогда ассистент поймёт любую просьбу.")
        val list = ChatList(question.take(40).replaceFirstChar { it.uppercase() }, "Песни из каталога по запросу", songs.map { Wish(it.title, it.artist, it.id) }, songs, isResolved = true)
        return ChatMessage(isUser = false, list = list,
            text = "Без ключа ИИ ассистент умеет только искать по каталогу — вот что нашлось. Добавьте ключ в Настройках → ИИ, и он будет собирать плейлисты по любому описанию и отвечать на вопросы.")
    }

    // MARK: Чат на диске

    /** Карточка плейлиста меняется по нескольку раз в секунду, а чат записываем не чаще раза в секунду */
    private fun scheduleSave() {
        if (isSaveScheduled) return
        isSaveScheduled = true
        scope.launch { try { delay(1_000) } finally { isSaveScheduled = false; save() } }
    }

    private fun save() {
        val recent = chat.value.takeLast(120)
        scope.launch(Dispatchers.IO) { Core.files.write(FILE, json.encodeToString(ListSerializer(ChatMessage.serializer()), recent)) }
    }

    companion object {
        private const val FILE = "AssistantChat.json"
        private val everything = rx("""(?:^|[^а-яё])(?:все|всё|всеми|(?<!для )всех|всю|кажд[а-яё]+|целиком|полностью|разлож[а-яё]+|раздели[а-яё]*|рассортир[а-яё]+|распредел[а-яё]+)(?![а-яё])""")
        private val hearts = rx("избранн|любим|лайк|понравивш|♥|❤")
        private val makes = rx("созда|сдела|сохрани")
        private val currentWords = rx("""^эт(?:у|о|от|ого|их)(?: |$)""")
        private val artistWords = rx("исполнител|групп|пев|артист|рэпер")
        private val mark = Regex("""^\s*(?:\d{1,4}\s*[.)]|[-–—•*])\s*""")
        private val separators = listOf(" — ", " – ", " - ")

        /** Песни, которые человек перечислил строками: «1. Кино — Перемен». Вступление («Собери плейлист - вот песни:») — не песня */
        fun songLines(text: String): List<Pair<String, String>> {
            var lines = text.lines().filterNot { it.trim().endsWith(":") }
            val marked = lines.filter { mark.containsMatchIn(it) }
            if (marked.size >= 3) lines = marked
            return lines.mapNotNull { line ->
                val clean = mark.replace(line, "")
                for (separator in separators) {
                    val at = clean.indexOf(separator)
                    if (at < 0) continue
                    val artist = clean.substring(0, at).trim()
                    val title = clean.substring(at + separator.length).trim()
                    if (artist.isNotEmpty() && title.isNotEmpty()) return@mapNotNull artist to title
                }
                null
            }
        }

        /** Дописать в ответ модели строки человека, которых в нём не хватает, — на их места */
        fun adding(lines: List<Pair<String, String>>, songs: List<JsonElement>, library: AssistantLibrary): List<JsonElement> {
            val picks = library.picks(songs)
            if (picks.size >= lines.size) return songs
            val left = picks.map { it.wish }.toMutableList()
            val missing = lines.withIndex().toMutableList()
            // Сначала точные совпадения, потом похожие: модель могла исправить опечатку, порядок слов или убрать пометку
            val checks = listOf<(Wish, Pair<String, String>) -> Boolean>(
                { wish, line -> wish.key == Wish(line.second, line.first).key },
                { wish, line -> NameMatching.normalized(SongText.cleanTitle(wish.title)).let { it.isNotEmpty() && it in NameMatching.normalized(line.first + line.second) } },
                { wish, line -> NameMatching.titlesAlike(wish.title, line.second) || NameMatching.titlesAlike(wish.title, line.first) },
            )
            for (isSame in checks) missing.removeAll { (_, line) ->
                val index = left.indexOfFirst { isSame(it, line) }
                if (index >= 0) left.removeAt(index)
                index >= 0
            }
            val result = picks.map { pick -> pick.wish.songId?.let(library::number)?.let { JsonPrimitive(it) } ?: named(pick.wish.title, pick.wish.artist) }.toMutableList()
            for ((index, line) in missing.take(lines.size - picks.size)) result.add(min(index, result.size), named(line.second, line.first))
            return result
        }

        private fun named(title: String, artist: String): JsonElement = buildJsonObject { put("title", title); put("artist", artist) }
    }
}

/** «Моя волна» с ИИ: модель смотрит на избранное, историю и 👎 и предлагает настоящие песни; каждая ищется в каталоге */
object WaveAI {
    /** null — ключа нет, волна собирается только по каталогу */
    val advisor: WaveAdvisor? get() = if (AI.isReady) ::suggest else null

    private const val RULES = "Ты — музыкальный куратор персональной радиоволны. По вкусу слушателя подбираешь РЕАЛЬНО существующие песни. " +
        "Не выдумывай песни и исполнителей. Отвечай только JSON без пояснений: {\"songs\": [{\"title\": \"название песни\", \"artist\": \"исполнитель\"}]}"

    private suspend fun suggest(style: WaveStyle, taste: Taste, exclude: List<String>, count: Int): List<Song> {
        val favorites = Library.favorites.value.map { "${it.artist} — ${it.title}" }.distinctBy { it.lower() }.take(60)
        val top = taste.seeds.take(15).map { it.name }
        if (favorites.isEmpty() && top.isEmpty()) return emptyList()
        val lines = mutableListOf(
            when (style) {
                WaveStyle.Favorite -> "Подбери $count песен в духе избранного: другие песни этих же исполнителей и очень близких им по звучанию, настроению и языку."
                WaveStyle.Discover -> "Подбери $count песен исполнителей, которых НЕТ в списках ниже, но которые звучат в том же стиле, настроении и на том же языке — чтобы открыть новое."
                WaveStyle.Popular -> "Подбери $count популярных хитов последних лет, которые точно понравятся с таким вкусом (тот же стиль и язык)."
            },
            "Не больше 2 песен одного исполнителя. Не повторяй песни из избранного и из списка «уже было».",
        )
        val rules = listOfNotNull("без нецензурной лексики (без пометки Explicit)".takeIf { ContentFilter.hidesExplicit }, "без сатанинской и оккультной тематики".takeIf { ContentFilter.hidesDark })
        if (rules.isNotEmpty()) lines += "Важно: только песни " + rules.joinToString(" и ") + "."
        if (favorites.isNotEmpty()) lines += "\nИзбранное слушателя (свежие первыми):\n" + favorites.joinToString("\n")
        if (top.isNotEmpty()) lines += "\nЧасто слушает: " + top.joinToString()
        val notes = Library.notes.value.filter { it.opinion != Note.Opinion.Ban }.takeLast(20).map { it.text }
        if (notes.isNotEmpty()) lines += "\nРассказал о своём вкусе (учитывай): " + notes.joinToString("; ")
        val out = (Library.artists(Note.Opinion.Ban) + AssistantPrompt.artistsOut()).distinct().take(40)
        if (out.isNotEmpty()) lines += "\nНе предлагать (не нравится): " + out.joinToString()
        if (exclude.isNotEmpty()) lines += "\nУже было в волне, не повторять:\n" + exclude.takeLast(80).joinToString("\n")

        val raw = try { AI.complete(RULES, listOf(Line(true, lines.joinToString("\n")))) } catch (e: AI.Failure) { Core.log("Волна: ИИ не ответил — ${e.message}"); return emptyList() }
        val wanted = parseJson(raw.substring(raw.indexOf('{').coerceAtLeast(0), raw.lastIndexOf('}') + 1))["songs"].list
            .mapNotNull { node -> node["title"].str?.trim()?.ifEmpty { null }?.let { it to (node["artist"].str?.trim() ?: "") } }
        val found = wanted.chunked(6).flatMap { batch -> coroutineScope { batch.map { (title, artist) -> async(Dispatchers.Default) { Catalog.find(title, artist) } }.awaitAll() } }
        val perArtist = HashMap<String, Int>()
        val songs = RadioSongs.curate(found.mapNotNull { (it as? Catalog.Outcome.Found)?.song }).filter { it.key !in taste.known && it.artistKey !in taste.out && (perArtist.merge(it.artistKey, 1, Int::plus) ?: 1) <= 2 }
        Core.log("Волна: ${style.title} — ИИ предложил ${wanted.size}, нашлось ${songs.size}")
        return songs
    }
}
