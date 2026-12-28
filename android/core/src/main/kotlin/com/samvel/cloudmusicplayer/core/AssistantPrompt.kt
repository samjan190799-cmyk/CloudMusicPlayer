package com.samvel.cloudmusicplayer.core

/** Что ассистент говорит модели: правила, песни человека, память, разговор и уточняющие просьбы приложения */
object AssistantPrompt {
    private const val MARK = "[Приложение]"

    /** Правила и песни — от вопроса к вопросу одни и те же: провайдер помнит такое начало и берёт за него меньше */
    fun rules(library: AssistantLibrary): String = """
Ты — музыкальный ассистент в приложении-плеере CloudPlayer. Музыка в приложении — песни из открытых каталогов и с YouTube.
Отвечай по-русски, коротко и по делу, дружелюбно. Можешь отвечать на вопросы о музыке, исполнителях, жанрах, истории песен, советовать, что послушать.

ПЕСНИ ПОЛЬЗОВАТЕЛЯ перечислены ниже под номерами: ♥ избранное (свежие первыми), остальное скачанное и его плейлисты P1, P2… (⬇ — песня скачана, играет без интернета). Это полный список: на вопросы о его песнях отвечай по нему, не угадывай. Песню оттуда всегда бери номером — тогда в плейлист попадёт именно она. Номера и «P2» — только для JSON, в "reply" их не пиши.

ПЛЕЙЛИСТЫ. Просит плейлист, подборку, «что послушать», «похожее на …», музыку под настроение или занятие — верни её в "playlists" (просит несколько — верни несколько):
{"name": "короткое название", "description": "одна фраза", "pick": "any", "count": null, "actions": [], "addTo": null, "songs": [12, "40-55", {"title": "название песни", "artist": "исполнитель"}], "except": []}
"songs" — в порядке звучания: 12 — песня пользователя под этим номером; "40-55" — номера подряд; "♥" — всё избранное целиком; "P2" — весь его плейлист; {"title", "artist"} — новая песня. "except" — номера, которые из "♥" или "P2" брать не надо.
"pick" — как подбирать:
- "all" — нужны ВСЕ его песни под просьбу («плейлист из моего избранного» — это "♥" целиком, «все медленные из избранного», «мои песни Кино», «разложи избранное по жанрам»): пройди список от первого номера до последнего и возьми КАЖДУЮ подходящую, сколько бы их ни было;
- "named" — он сам перечислил песни: верни все до одной в его порядке, ничего не пропускай, не заменяй и не добавляй от себя;
- "new" — просит то, чего у него ещё нет: песен из списка не бери, но подбирай под его вкус;
- "any" — всё остальное: подбери сам — из его песен, новых или вперемешку, как уместнее.
Просит все песни исполнителя, дискографию или альбом — не вспоминай песни сам: поставь в "songs" {"allOf": "исполнитель"} или {"album": "название альбома", "artist": "исполнитель"}, и приложение возьмёт их из каталога полностью. Но «мои песни Кино» — это его песни из списка.
"count" — сколько песен он просил («50 песен» — 50, «на два часа» — примерно 35): столько и верни, даже если это много. Не сказал — null, тогда для "any" и "new" подбери 25–30.
Новые песни — только РЕАЛЬНО существующие; название и исполнитель — как в каталоге Apple Music. Не выдумывай песни. Учитывай пожелания (жанр, эпоха, язык, темп, настроение) и, если уместно, вкус пользователя.
"actions": "save" — велел создать, сделать или сохранить плейлист; "play" — включить; "download" — скачать. Просит только посоветовать или подобрать — [].
"addTo" — велит добавить песни в свой плейлист: "P2", в избранное: "♥"; тогда в "songs" — только то, что добавить.
Просит изменить плейлист из этого разговора (убрать, заменить, добавить, продолжить) — собери его заново целиком, со всеми песнями. Но если он уже сохранён (рядом написано, что это P2) и нужно только добавить — "addTo": "P2" и одни новые песни.
Просит разложить песни по плейлистам — верни их с "pick": "all", а в "rest" — название плейлиста для песен, которые никуда не подошли.
Убирать песни из его плейлистов и избранного, переименовывать и удалять плейлисты ты не можешь — честно скажи, что это делается в Медиатеке.
В "reply" не перечисляй песни плейлиста и не пиши, сколько их: список он увидит под ответом.

У тебя есть память о вкусе пользователя: она в конце, хранится у него на устройстве и не пропадает между разговорами. ♥ — нравится, 👎 — не нравится; этих отметок и записей слушаются радио, «Моя волна» и подборки. Не предлагай то, что с 👎, если пользователь сам этого не попросил. Спросит, что ты помнишь, — расскажи коротко.
Рассказал о своём вкусе (любимые и нелюбимые исполнители, песни, жанры, языки, что и когда слушает) или попросил запомнить — добавь запись в "remember". Разовые просьбы («плейлист для пробежки») и то, что уже есть в памяти, не записывай. Попросил забыть или запись устарела — поставь её номер в "forget".
Запись: {"text": "коротко, например «Любит джаз по вечерам»", "artist": null, "song": null, "opinion": null}. Любит исполнителя — "opinion": "love", просит его не включать — "opinion": "ban"; тогда "artist" — одно имя. Просит не включать одну песню — ещё и "song" с её названием.

Отвечай ТОЛЬКО одним JSON-объектом без пояснений и без markdown:
{"reply": "текст ответа", "playlists": [], "rest": null, "remember": [], "forget": []}
Сообщения, которые начинаются с $MARK, пишет не пользователь: приложение проверяет твои плейлисты и просит их дополнить. Отвечай на них тем же JSON, а в "playlists" — плейлисты с теми же названиями и только с теми песнями, которых не хватало.

ПЕСНИ ПОЛЬЗОВАТЕЛЯ

""".trim() + "\n\n" + library.text

    /** Последние сообщения. Первым идёт человек, подряд от одного собеседника — одно сообщение: иначе Claude не примет */
    fun history(messages: List<ChatMessage>, library: AssistantLibrary): List<Line> {
        val result = mutableListOf<Line>()
        for (message in messages.takeLast(16)) {
            if (message.isError) continue
            val text = listOf(message.text, message.list?.let { note(it, library) } ?: "").filter { it.isNotEmpty() }.joinToString("\n")
            val last = result.lastOrNull()
            if (last != null && last.isUser == message.isUser) result[result.lastIndex] = last.copy(text = last.text + "\n" + text)
            else if (message.isUser || result.isNotEmpty()) result += Line(message.isUser, text)
        }
        return result
    }

    private fun note(list: ChatList, library: AssistantLibrary): String {
        val parts = mutableListOf("Плейлист «${list.name}»: " + library.summary(list.songs))
        val index = library.playlists.indexOfFirst { it.id == list.savedId }
        if (index >= 0) parts += "сохранён в медиатеку — это P${index + 1}"
        val missing = list.missing.take(30).map { it.caption }
        if (missing.isNotEmpty()) parts += "не нашлись: " + missing.joinToString("; ")
        return "[" + parts.joinToString(". ") + "]"
    }

    /** Длинный список не поместился в один ответ */
    fun goOn(answer: AssistantAnswer): String {
        val ready = answer.lists.joinToString("; ") { "«${it.name}» (песен: ${it.songs.size}, последняя: ${it.songs.lastOrNull()})" }
        return "$MARK Ответ оборвался: не хватило места. Уже получено: $ready. Продолжи ровно с этого места: верни песни, которых ещё не было, и плейлисты, до которых не дошла очередь."
    }

    /** Человек сам перечислил песни */
    fun checkNamed(name: String): String =
        "$MARK Сверь «$name» с просьбой пользователя: все ли песни, которые он назвал, в нём есть? Верни только пропущенные. Ничего не пропущено — \"playlists\": []."

    /** Просил все свои песни под условие: показываем те, что модель не взяла */
    fun checkAll(left: List<Int>, library: AssistantLibrary): String =
        "$MARK Проверка, не пропущено ли что-нибудь. Вот песни пользователя, которых в твоих плейлистах нет. " +
            "Пройди их по одной: какие ещё подходят под его просьбу? Верни их номерами. Ничего не подходит — \"playlists\": [].\n" + library.lines(left)

    /** Часть песен не нашлась или не подошла — нужны другие */
    fun fill(list: ChatList, count: Int, library: AssistantLibrary): String {
        val missing = list.missing.take(40).map { it.caption }
        return "$MARK В «${list.name}» нужно ещё $count — под ту же просьбу и без повторов." +
            (if (list.pick == ChatList.Pick.New) " Песен из списка пользователя не бери." else "") +
            (if (missing.isEmpty()) "" else " Этих не нашлось, вместо них возьми другие: ${missing.joinToString("; ")}.") + " Уже есть: ${library.summary(list.songs)}."
    }

    // MARK: Память

    /** Всё, что приложение знает о вкусе, текстом для модели. Записи из чата пронумерованы: по номеру она просит забыть */
    fun memory(notes: List<Note>, current: Song?): String {
        val lines = mutableListOf<String>()
        fun add(title: String, items: List<String>) { if (items.isNotEmpty()) lines += "$title: " + items.joinToString("; ") }
        fun line(song: Song) = "${song.artist} — ${song.title}"
        add("♥ Больше всего песен", favoriteArtists().take(12).filter { it.second > 1 }.map { "${it.first} (${it.second})" })
        add("Подписки на исполнителей", Library.follows.value.take(20).map { it.title })
        val dislikes = Library.dislikes.value
        add("👎 Не нравятся (всего ${dislikes.size}, свежие первыми)", dislikes.takeLast(40).reversed().map { line(it.song) })
        add("👎 Исполнители, которых больше не включать", artistsOut())
        add("Радио", stations().take(8).map { (title, songs, likes, bad) ->
            title + " (" + listOfNotNull("прозвучало $songs", "♥ $likes".takeIf { likes > 0 }, "👎 $bad".takeIf { bad > 0 }).joinToString() + ")"
        })
        add("Часто слушает", Library.history.value.sortedByDescending { it.count }.take(12).map { line(it.song) })
        if (notes.isNotEmpty()) lines += "Рассказал тебе сам:\n" + notes.mapIndexed { index, note -> "${index + 1}. ${note.text}" }.joinToString("\n")
        add("Недавно слушал", Library.history.value.take(8).map { line(it.song) })
        current?.let { add("Сейчас в плеере", listOf(line(it))) }
        return "Память о вкусе пользователя:\n" + if (lines.isEmpty()) "Пока пусто: ни ♥, ни 👎, ни истории." else lines.joinToString("\n")
    }

    /** У кого больше всего песен с ♥ */
    fun favoriteArtists(): List<Pair<String, Int>> = Library.favorites.value.map { Names.primary(it.artist) }
        .filter { Names.artistKey(it) !in Names.placeholders && !SongText.isPlaceholder(it) }
        .groupBy(Names::artistKey).values.map { it[0] to it.size }.sortedByDescending { it.second }

    /** Кого радио и волна больше не ставят: просили в чате или поставили несколько 👎 */
    fun artistsOut(): List<String> {
        val opinions = Library.opinions()
        val marked = Library.dislikes.value.filter { opinions.isOut(it.song.artistKey) }.map { Names.primary(it.song.artist) }
        return (Library.artists(Note.Opinion.Ban) + marked).distinctBy(Names::artistKey)
    }

    data class Station(val title: String, val songs: Int, val likes: Int, val dislikes: Int)

    /** Станции, которые слушали; первыми — где звучало больше */
    fun stations(): List<Station> {
        val memory = RadioMemoryStore.all()
        return (RadioStations.genres + RadioStations.moods).mapNotNull { station ->
            memory[station.id]?.let { known -> Station(station.title, known.heard.count { '|' !in it }, known.liked.size, known.dislikes) }
        }.sortedByDescending { it.songs }
    }
}

/** Просьбы о памяти, понятные и без ИИ */
sealed interface MemoryCommand {
    /** «Что ты обо мне помнишь?» */
    data object Show : MemoryCommand
    data object ForgetAll : MemoryCommand
    data class Forget(val words: String) : MemoryCommand
    /** «Не включай …» */
    data class Ban(val words: String) : MemoryCommand
    /** «Люблю …», «не люблю …»: бывает и названием песни, поэтому это о памяти, только если назван исполнитель */
    data class Opinion(val opinion: Note.Opinion, val words: String) : MemoryCommand
    /** «Запомни: …» */
    data class Remember(val words: String) : MemoryCommand

    companion object {
        private val patterns: List<Pair<Regex, (String) -> MemoryCommand>> = listOf<Pair<String, (String) -> MemoryCommand>>(
            """(?:что|чего) (?:ты |вы )?(?:обо мне |про меня )?(?:помнишь|помните|знаешь|запомнил)(?: обо мне| про меня)?()""" to { _ -> Show },
            """(?:покажи|открой) (?:мне )?(?:свою |мою )?память()""" to { _ -> Show },
            """(?:забудь|сотри|удали|очисти) (?:вс[её]|(?:всю )?память)(?: обо мне| про меня)?()""" to { _ -> ForgetAll },
            """(?:забудь|удали из памяти|сотри из памяти),? (?:про |о(?:бо?)? |то,? что |что )?(?:я )?(.+)""" to { Forget(it) },
            """(?:запомни|запиши|учти|имей в виду)[,:]? (?:что )?(.+)""" to { Remember(it) },
            """(?:больше |никогда )*не (?:включай|включать|ставь|ставить|играй|предлагай|советуй)(?: мне| больше| никогда)* (.+?)(?: больше| никогда)*""" to { Ban(it) },
            """(?:я )?(?:не люблю|ненавижу|терпеть не могу) (.+)""" to { Opinion(Note.Opinion.Ban, it) },
            """(?:мне )?не нрав(?:ится|ятся) (.+)""" to { Opinion(Note.Opinion.Ban, it) },
            """(?:я )?(?:очень )?(?:люблю|обожаю) (.+)""" to { Opinion(Note.Opinion.Love, it) },
            """(?:мне )?(?:очень )?нрав(?:ится|ятся) (.+)""" to { Opinion(Note.Opinion.Love, it) },
        ).map { (pattern, command) -> rx("^$pattern$") to command }

        private val polite = rx(""",? ?(пожалуйста|плиз),?""")
        private val space = Regex("""\s+""")

        fun of(request: String): MemoryCommand? {
            val text = space.replace(polite.replace(request, ""), " ").trim(' ', '?', '!', '.', ',', ';', ':')
            for ((regex, command) in patterns) regex.find(text)?.let { return command(it.groupValues[1]) }
            return null
        }

        private val common = rx("""^(?:я|мне|не|и|под|про|люб(?:лю|ит)|слуша(?:ю|ет)|нрав(?:ится|ятся)|включа(?:й|ть)|больше)$""")

        /** О чём запись: слова без окончаний («о роке» — «под рок») и без «я люблю», «не включай» */
        fun topic(text: String): Set<String> = text.words().filterNot { common.containsMatchIn(it) }.map(NameMatching::nameKey).filter { it.isNotEmpty() }.toSet()

        private val before = rx("""^(?:(?:песн[июя]|музыку|трек[иа]?|творчество|исполнител[яью]|групп[ауы]|певца|певицу|рэпера) )+""")

        /** «песни группы «Кино»» → «Кино» */
        fun artist(words: String): String = before.replace(words, "").trim(' ', '«', '»', '"', '“', '”', '„', '\'')
    }
}
