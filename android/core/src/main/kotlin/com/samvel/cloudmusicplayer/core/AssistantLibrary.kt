package com.samvel.cloudmusicplayer.core

import kotlin.math.max
import kotlin.math.min
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** Одна просьба из ответа модели: песня, все песни исполнителя или альбом целиком */
@Serializable
data class Wish(
    val title: String,
    val artist: String,
    /** id песни в `ChatList.songs`, если она нашлась */
    val songId: String? = null,
    /** true — такой песни нет, false — каталог не ответил, null — ещё не искали (или нашлась) */
    val isAbsent: Boolean? = null,
    val whole: Whole? = null,
) {
    @Serializable
    enum class Whole { Artist, Album }

    /** «Кино — Перемен» */
    val caption: String
        get() = when (whole) {
            Whole.Artist -> "$artist — все песни"
            Whole.Album -> listOf(artist, "альбом «$title»").filter { it.isNotEmpty() }.joinToString(" — ")
            null -> listOf(artist, title).filter { it.isNotEmpty() }.joinToString(" — ")
        }

    /** Одна и та же просьба, как бы её ни записали */
    val key: String get() = (whole?.name ?: "") + NameMatching.normalized(artist) + "|" + NameMatching.normalized(title)
}

/**
 * Песни человека для ассистента: избранное, скачанное и плейлисты, все под номерами. ИИ видит весь список и отвечает
 * номерами, поэтому в плейлист попадает именно та запись, что есть у человека: она не теряется и не подменяется другой
 */
class AssistantLibrary(favorites: List<Song>, downloaded: List<Song>, own: List<Playlist>, chat: List<Song>) {
    class Entry(val song: Song, val isOnDevice: Boolean)
    class OwnPlaylist(val id: String, val name: String, val numbers: List<Int>)

    /** Песня из ответа ИИ: своя — сразу с записью, новую ещё надо найти */
    class Pick(val wish: Wish, val song: Song?)

    /** Песня номер 1 — `entries[0]`: сначала ♥, потом скачанное, потом то, что есть только в плейлистах, потом найденное в разговоре */
    val entries = mutableListOf<Entry>()
    val lastFavorite: Int
    val lastDownloaded: Int
    val lastOwn: Int
    val playlists: List<OwnPlaylist>

    private val numberById = HashMap<String, Int>()
    private val numberByCaption = HashMap<String, Int>()
    private val numbersByKey = HashMap<String, MutableList<Int>>()

    init {
        val onDevice = SongSet(downloaded)
        val hearts = HashSet<Int>()
        for (song in favorites) hearts += add(song, song in onDevice, hearts)
        lastFavorite = entries.size
        for (song in downloaded) add(song, true, emptySet())
        lastDownloaded = entries.size
        playlists = own.map { playlist ->
            val used = LinkedHashSet<Int>()
            for (song in playlist.songs) used += add(song, song in onDevice, used)
            OwnPlaylist(playlist.id, playlist.name, used.toList())
        }
        lastOwn = entries.size
        for (song in chat) if (song.id !in numberById) {
            val known = caption(song)?.let { numberByCaption[it] }
            if (known != null) numberById[song.id] = known else append(song, false)
        }
    }

    /** Та же песня другой записью получает один номер. Две записи в одном списке (`used` — что в нём уже есть) остаются обе */
    private fun add(song: Song, isOnDevice: Boolean, used: Set<Int>): Int {
        numberById[song.id]?.let { return it }
        val known = caption(song)?.let { numberByCaption[it] }
        if (known != null && known !in used) { numberById[song.id] = known; return known }
        return append(song, isOnDevice)
    }

    private fun append(song: Song, isOnDevice: Boolean): Int {
        entries += Entry(song, isOnDevice)
        val number = entries.size
        numberById[song.id] = number
        caption(song)?.let { numberByCaption.putIfAbsent(it, number) }
        for (key in keys(song.title, song.artist)) numbersByKey.getOrPut(key, ::mutableListOf) += number
        return number
    }

    fun isOwn(number: Int) = number <= lastOwn
    fun number(songId: String): Int? = numberById[songId]

    /** Номер песни, которую назвали словами, если она у человека есть (или уже находилась в этом разговоре) */
    fun number(title: String, artist: String): Int? {
        val candidates = if (artist.isEmpty()) {
            // Исполнителя не назвали: своя песня подходит, только если такая одна
            val key = titleKey(title)
            entries.indices.filter { key.isNotEmpty() && titleKey(entries[it].song.title) == key }.singleOrNull()?.let { listOf(it + 1) } ?: emptyList()
        } else keys(title, artist).flatMap { numbersByKey[it].orEmpty() }.sorted()
        val wanted = NameMatching.normalized(SongText.cleanTitle(title))
        return candidates.firstOrNull { NameMatching.normalized(SongText.cleanTitle(entries[it - 1].song.title)) == wanted } ?: candidates.firstOrNull()
    }

    // MARK: Текст для модели

    val text: String
        get() {
            if (lastOwn == 0) return "Пока ничего: ни избранного, ни скачанного, ни плейлистов."
            val parts = mutableListOf<String>()
            fun section(title: String, first: Int, last: Int) {
                if (last < first) return
                val lines = mutableListOf("$title — ${last - first + 1}:")
                if (first <= LINE_LIMIT) lines += lines((first..min(last, LINE_LIMIT)).toList())
                if (last > LINE_LIMIT) {
                    val hidden = (max(first, LINE_LIMIT + 1)..last).toList()
                    lines += "Ещё ${hidden.size} не поместились, исполнители: ${artists(hidden)}. Их называй словами, а не номером."
                }
                parts += lines.joinToString("\n")
            }
            section("♥ Избранное, свежие первыми", 1, lastFavorite)
            section("Остальное скачанное", lastFavorite + 1, lastDownloaded)
            section("Есть только в плейлистах", lastDownloaded + 1, lastOwn)
            if (playlists.isNotEmpty()) parts += "Плейлисты:\n" + playlists.mapIndexed { index, playlist ->
                "P${index + 1} «${playlist.name}» — ${playlist.numbers.size}: " + if (playlist.numbers.isEmpty()) "пустой" else compact(playlist.numbers)
            }.joinToString("\n")
            return parts.joinToString("\n\n")
        }

    /** «12. Zivert — ЯТЛ (Pop, 2019) ⬇» */
    private fun line(number: Int): String {
        val entry = entries[number - 1]
        val note = listOfNotNull(entry.song.genres.firstOrNull(), entry.song.year?.toString()).joinToString(", ")
        return "$number. ${entry.song.artist} — ${entry.song.title}" + (if (note.isEmpty()) "" else " ($note)") + if (entry.isOnDevice) " ⬇" else ""
    }

    fun lines(numbers: List<Int>): String = numbers.joinToString("\n", transform = ::line)

    private fun artists(numbers: List<Int>): String =
        numbers.groupingBy { Names.primary(entries[it - 1].song.artist) }.eachCount().entries.sortedByDescending { it.value }.take(80).joinToString { "${it.key} (${it.value})" }

    /** Плейлист из этого разговора: свои песни — номерами, найденные в каталоге — ещё и с названием */
    fun summary(songs: List<Song>): String {
        val parts = mutableListOf<String>()
        val own = mutableListOf<Int>()
        fun flush() { if (own.isNotEmpty()) parts += compact(own.toList()); own.clear() }
        var named = 0
        for (song in songs) {
            val number = numberById[song.id]
            if (number != null && (isOwn(number) || named >= 80)) { own += number; continue }
            flush()
            named += 1
            parts += (number?.let { "$it. " } ?: "") + "${song.artist} — ${song.title}"
        }
        flush()
        return parts.joinToString("; ")
    }

    // MARK: Ответ модели

    private sealed interface Decoded {
        class Numbers(val numbers: List<Int>) : Decoded
        class Named(val title: String, val artist: String) : Decoded
        class Whole(val wish: Wish) : Decoded
    }

    /**
     * Песни из ответа по порядку и без повторов: 12, "40-55", "♥", "P2", {"title", "artist"}. Названное словами, но уже
     * имеющееся у человека тоже становится его песней
     */
    fun picks(items: List<JsonElement>, except: List<JsonElement> = emptyList()): List<Pick> {
        val result = mutableListOf<Pick>()
        val used = except.flatMap(::decode).flatMap(::numbers).toMutableSet()
        val named = HashSet<String>()
        fun take(number: Int) {
            if (!used.add(number)) return
            val song = entries[number - 1].song
            result += Pick(Wish(song.title, song.artist, song.id), song)
        }
        for (item in items.flatMap(::decode)) when (item) {
            is Decoded.Numbers -> item.numbers.forEach(::take)
            is Decoded.Named -> {
                val number = number(item.title, item.artist)
                val wish = Wish(item.title, item.artist)
                if (number != null) take(number) else if (named.add(wish.key)) result += Pick(wish, null)
            }
            is Decoded.Whole -> if (named.add(item.wish.key)) result += Pick(item.wish, null)
        }
        return result
    }

    /** Песни человека, о которых в ответе уже сказано: взятые в плейлисты и названные лишними */
    fun numbers(answer: AssistantAnswer): Set<Int> = answer.lists.flatMap { it.songs + it.except }.flatMap(::decode).flatMap(::numbers).toSet()

    private fun numbers(item: Decoded): List<Int> = when (item) {
        is Decoded.Numbers -> item.numbers
        is Decoded.Named -> listOfNotNull(number(item.title, item.artist))
        is Decoded.Whole -> emptyList()
    }

    /** Куда просят добавить песни: «♥», «P2» или название плейлиста. Пустой id — избранное */
    fun target(text: String): Pair<String, String>? {
        if (isHeart(text)) return FAVORITES to "Избранное"
        val name = NameMatching.normalized(text)
        val playlist = playlistIndex(text)?.let { playlists[it] } ?: playlists.firstOrNull { NameMatching.normalized(it.name) == name }
        return playlist?.let { it.id to it.name }
    }

    /** Список взят целиком («♥» или «P2»): искать в нём пропущенное незачем */
    fun isWhole(items: List<JsonElement>): Boolean = items.any { item -> item is JsonPrimitive && item.isString && wholeList(item.content) != null }

    private fun decode(item: JsonElement): List<Decoded> {
        if (item is JsonArray) return item.flatMap(::decode)
        if (item is JsonObject) {
            for (key in listOf("id", "number", "n")) item[key]?.let(::numbersIn)?.let { return listOf(Decoded.Numbers(it)) }
            val title = trimmed(item["title"] ?: item["name"] ?: item["song"])
            val artist = trimmed(item["artist"])
            if (title.isNotEmpty()) return listOf(Decoded.Named(title, artist))
            val everythingOf = trimmed(item["allOf"])
            val album = trimmed(item["album"])
            if (everythingOf.isNotEmpty()) return listOf(Decoded.Whole(Wish("", everythingOf, whole = Wish.Whole.Artist)))
            return if (album.isEmpty()) emptyList() else listOf(Decoded.Whole(Wish(album, artist, whole = Wish.Whole.Album)))
        }
        numbersIn(item)?.let { return listOf(Decoded.Numbers(it)) }
        // «Исполнитель — Название» строкой
        val line = item.str ?: return emptyList()
        for (separator in listOf(" — ", " – ", " - ")) {
            val at = line.indexOf(separator)
            if (at < 0) continue
            val title = line.substring(at + separator.length).trim(*quotes)
            if (title.isNotEmpty()) return listOf(Decoded.Named(title, line.substring(0, at).trim(*quotes)))
        }
        return emptyList()
    }

    private fun trimmed(value: JsonElement?): String = (value.str ?: "").trim(*quotes)

    private val range = Regex("""^(\d{1,6})\s*(?:-|–|—|\.{2,3}|…)\s*(\d{1,6})$""")
    private val listed = Regex("""^(\d{1,6})[.)]\s+\S.* [—–-] .+$""")

    /** null — это не номер; номера, которых нет в списке, пропускаются */
    private fun numbersIn(value: JsonElement): List<Int>? {
        if (value !is JsonPrimitive) return null
        if (!value.isString) return value.int?.let { if (it - 1 in entries.indices) listOf(it) else emptyList() }
        return numbersIn(value.content)
    }

    private fun numbersIn(raw: String): List<Int>? {
        val text = raw.trim(' ', '\n', '\t', '№', '#')
        wholeList(text)?.let { return it }
        text.toIntOrNull()?.let { return if (it - 1 in entries.indices) listOf(it) else emptyList() }
        val parts = text.split(",").map { it.trim() }.filter { it.isNotEmpty() }
        if (parts.size > 1) return parts.map { numbersIn(it) ?: return null }.flatten()
        range.find(text)?.let { match ->
            val (first, last) = match.destructured.toList().map { it.toInt() }
            return (max(min(first, last), 1)..min(max(first, last), entries.size)).toList()
        }
        return listed.find(text)?.groupValues?.get(1)?.toInt()?.takeIf { it - 1 in entries.indices }?.let(::listOf)
    }

    /** «♥» — всё избранное, «P2» — плейлист (и кириллицей: «П2», «Р2») */
    private fun wholeList(raw: String): List<Int>? = if (isHeart(raw)) (1..lastFavorite).toList() else playlistIndex(raw)?.let { playlists[it].numbers }

    private fun isHeart(raw: String) = raw.trim().replace("\uFE0F", "").let { it == "♥" || it == "❤" }
    private fun playlistIndex(text: String): Int? =
        Regex("""^\s*[PpРрПп]\s?(\d{1,4})\s*$""").find(text)?.groupValues?.get(1)?.toInt()?.minus(1)?.takeIf { it in playlists.indices }

    companion object {
        const val FAVORITES = "favorites"
        /** Дальше этого строки не пишем: у библиотек в тысячи песен список съел бы весь запрос */
        private const val LINE_LIMIT = 1500
        private val quotes = charArrayOf(' ', '\n', '\t', '«', '»', '"')
        private val guest = rx("""\s*(?:[(\[]\s*(?:feat|ft|featuring|при уч)[^)\]]*[)\]]|\s(?:feat|ft)\.? .*$)""")

        /** 1, 2, 3, 7 → «1-3, 7» (порядок сохраняется) */
        fun compact(numbers: List<Int>): String {
            val parts = mutableListOf<String>()
            var index = 0
            while (index < numbers.size) {
                var end = index
                while (end + 1 < numbers.size && numbers[end + 1] == numbers[end] + 1) end += 1
                parts += if (end > index + 1) "${numbers[index]}-${numbers[end]}" else numbers.subList(index, end + 1).joinToString()
                index = end + 1
            }
            return parts.joinToString()
        }

        private fun isUnknown(artist: String) = SongText.isPlaceholder(artist) || Names.artistKey(artist) in Names.placeholders

        /** «zivert|ятл». Приглашённых в названии не считаем, остальные пометки (ремикс, концерт) — часть названия */
        private fun caption(song: Song): String? {
            if (isUnknown(song.artist)) return null
            val name = NameMatching.normalized(guest.replace(song.title, ""))
            return if (name.isEmpty()) null else Names.artistKey(song.artist) + "|" + name
        }

        /** По одному на каждого из исполнителей: «Zivert — ЯТЛ» и «Зиверт — ятл» дают один и тот же */
        private fun keys(title: String, artist: String): List<String> {
            if (isUnknown(artist)) return emptyList()
            val song = titleKey(title).ifEmpty { return emptyList() }
            return Names.all(artist).map(NameMatching::nameKey).filter { it.isNotEmpty() }.distinct().map { "$it|$song" }
        }

        private fun titleKey(title: String): String {
            val main = NameMatching.titleParts(title).firstOrNull() ?: return ""
            val key = NameMatching.nameKey(main).ifEmpty { return "" }
            // «Часть 1» и «Часть 11» для `nameKey` одно и то же, поэтому цифры — отдельно
            return (listOf(key + "#" + main.filter { it.isDigit() }) + TrackQuality.recordingMarks(title.replace(main, " ")).sorted()).joinToString("+")
        }
    }
}

/** Ответ модели: что сказать, какие плейлисты собрать, что запомнить и забыть */
class AssistantAnswer(raw: String) {
    class Listed(
        val name: String, val description: String = "", var pick: ChatList.Pick = ChatList.Pick.Any,
        /** Сколько песен просил человек */
        val count: Int? = null, val actions: List<ChatList.Action> = emptyList(),
        /** Куда добавить песни вместо нового плейлиста: «P2» или «♥» */
        val addTo: String? = null, var songs: List<JsonElement> = emptyList(), val except: List<JsonElement> = emptyList(),
    )

    var reply = ""
        private set
    val lists = mutableListOf<Listed>()
    /** Название плейлиста для песен, которые никуда не подошли («разложи избранное по плейлистам») */
    var rest: String? = null
        private set
    val remember = mutableListOf<Note>()
    /** Номера записей памяти с единицы */
    val forget = mutableListOf<Int>()
    /** Ответ оборвался: длинный список не поместился целиком */
    var isCut = false
        private set
    /** Пришёл обломок, который не прочитать, — показывать его человеку незачем */
    var isBroken = false
        private set

    init {
        val text = raw.trim()
        val parsed = parse(text)
        if (parsed == null) {
            isBroken = text.isEmpty() || text.startsWith("{") || text.startsWith("[") || text.startsWith("```") || "\"reply\"" in text
            if (!isBroken) reply = text
        } else {
            val root = parsed.first
            isCut = parsed.second
            reply = text(root["reply"])
            val found = root["playlists"] ?: root["playlist"]
            lists += ((found as? JsonArray) ?: listOfNotNull(found)).mapNotNull { (it as? JsonObject)?.let(::listed) }
            // На просьбу дописать список модель иногда присылает одни песни
            if (lists.isEmpty()) listed(root)?.let { lists += it }
            rest = text(root["rest"]).ifEmpty { null }
            remember += root["remember"].list.mapNotNull(::note)
            forget += root["forget"].list.mapNotNull { it.int }
        }
    }

    val songCount: Int get() = lists.sumOf { it.songs.size }

    /** Продолжение оборванного ответа: песни — в плейлист с тем же названием, а новые плейлисты — следом */
    fun resume(more: AssistantAnswer) {
        for (list in more.lists) (find(list.name) ?: lists.lastOrNull().takeIf { list.name.isEmpty() })?.let { it.songs += list.songs } ?: lists.add(list)
        rest = rest ?: more.rest
        remember += more.remember
        forget += more.forget
        isCut = more.isCut
    }

    /** Пропущенные песни: только в те плейлисты, что уже есть */
    fun fill(more: AssistantAnswer) {
        for (list in more.lists) (find(list.name) ?: lists.singleOrNull())?.let { it.songs += list.songs }
    }

    private fun find(name: String): Listed? {
        val key = NameMatching.normalized(name)
        return if (key.isEmpty()) null else lists.firstOrNull { NameMatching.normalized(it.name) == key }
    }

    companion object {
        private fun text(value: JsonElement?): String = ((value as? JsonPrimitive)?.takeIf { it.isString }?.content ?: "").trim().let { if (it.lowercase() == "null") "" else it }

        private fun listed(node: JsonElement): Listed? {
            val songs = node["songs"].let { (it as? JsonArray) ?: listOfNotNull(it) }
            if (songs.isEmpty()) return null
            val actions = node["actions"].let { (it as? JsonArray) ?: listOfNotNull(it) }.map { text(it).lowercase() }
            return Listed(
                text(node["name"]), text(node["description"]),
                ChatList.Pick.entries.firstOrNull { it.name.lowercase() == text(node["pick"]).lowercase() } ?: ChatList.Pick.Any,
                node["count"].int?.takeIf { it > 0 }?.coerceAtMost(500), ChatList.Action.entries.filter { it.name.lowercase() in actions },
                text(node["addTo"]).ifEmpty { null }, songs, node["except"].list,
            )
        }

        /** Запись от модели; иногда она присылает просто строку */
        private fun note(item: JsonElement): Note? {
            if (item is JsonPrimitive) return if (item.isString) Note(item.content) else null
            val opinion = Note.Opinion.entries.firstOrNull { it.name.lowercase() == text(item["opinion"]).lowercase() }
            return Note(text(item["text"]).ifEmpty { return null }, text(item["artist"]).ifEmpty { null }, text(item["song"]).ifEmpty { null }, opinion)
        }

        /**
         * JSON из ответа (вокруг бывают ``` и слова). Оборванный закрываем сами: всё, что пришло целиком, сохраняется, а
         * недописанная песня отбрасывается. Второе значение — ответ оборван
         */
        private fun parse(text: String): Pair<JsonObject, Boolean>? {
            val start = text.indexOf('{').takeIf { it >= 0 } ?: return null
            val clean = StringBuilder()
            val open = ArrayDeque<Char>()
            var isInString = false
            var isEscaped = false
            var safeLength = -1
            var safeOpen = emptyList<Char>()
            for (character in text.substring(start)) {
                if (isInString) {
                    when {
                        isEscaped -> isEscaped = false
                        character == '\\' -> isEscaped = true
                        character == '"' -> isInString = false
                        // Перенос строки прямо внутри текста: по правилам JSON так нельзя, но модели так пишут
                        character < ' ' -> { clean.append(if (character == '\n') "\\n" else " "); continue }
                    }
                    clean.append(character)
                    continue
                }
                when (character) {
                    '"' -> isInString = true
                    '{' -> open.addLast('}')
                    '[' -> open.addLast(']')
                    '}', ']' -> {
                        if (open.lastOrNull() != character) return null
                        open.removeLast()
                        clean.append(character)
                        if (open.isEmpty()) return strict(clean.toString())?.let { it to false }
                        safeLength = clean.length
                        safeOpen = open.toList()
                        continue
                    }
                    // Между полями песни не режем: осталась бы песня без исполнителя
                    ',' -> if (open.lastOrNull() == ']' || open.size <= 3) { safeLength = clean.length; safeOpen = open.toList() }
                }
                clean.append(character)
            }
            if (safeLength < 0) return null
            return strict(clean.substring(0, safeLength) + safeOpen.reversed().joinToString(""))?.let { it to true }
        }

        /** Лишняя запятая перед закрывающей скобкой не мешает */
        private fun strict(text: String): JsonObject? = parseJson(text) as? JsonObject ?: parseJson(text.replace(Regex(""",\s*([}\]])"""), "$1")) as? JsonObject
    }
}
