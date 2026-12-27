package com.samvel.cloudmusicplayer.core

import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonElement

/** Строка текста с временем начала (секунды от начала песни) */
@Serializable
data class LyricLine(val time: Double, val text: String)

/** Текст песни: построчно с таймкодами и/или обычным текстом */
@Serializable
data class Lyrics(
    val lines: List<LyricLine> = emptyList(),
    val plain: String? = null,
    val isInstrumental: Boolean = false,
    /** Длина записи, под которую расставлены таймкоды */
    val seconds: Double? = null,
) {
    val hasContent: Boolean get() = isInstrumental || lines.isNotEmpty() || !plain.isNullOrEmpty()

    /** Какая строка звучит в этот момент; -1 — ещё ни одна. Подсвечиваем чуть заранее: глаз успевает к началу пения */
    fun index(at: Double): Int {
        val found = lines.binarySearchBy(at + 0.12) { it.time }
        return if (found >= 0) found else -found - 2
    }
}

/** Тексты песен из открытой базы LRCLIB (lrclib.net): без ключа, с таймкодами */
object LyricsFinder {
    private const val BASE = "https://lrclib.net/api"
    private val agent = mapOf("User-Agent" to "Music player (lyrics via LRCLIB)")
    private val memory = ConcurrentHashMap<String, Lyrics>()
    private val misses = ConcurrentHashMap<String, Long>()

    /** `seconds` — длина звучащей записи: по ней выбираем версию текста (альбомная, клип со вступлением, концерт — у всех разные) */
    suspend fun find(song: Song, seconds: Double): Lyrics? {
        val key = key(song).ifEmpty { return null }
        val known = memory[key] ?: Core.files.read(file(key), cache = true)?.let { runCatching { json.decodeFromString(Lyrics.serializer(), it) }.getOrNull() }
        if (known != null) {
            memory[key] = known
            if (fits(known, seconds)) return known
        } else if (Core.now() - (misses[key] ?: 0) < 600_000) return null
        val found = fetch(song, seconds)?.takeIf { it.hasContent }
        if (found == null) {
            // Другой версии не нашлось — лучше уже известный текст, чем ничего
            if (known == null) misses[key] = Core.now()
            return known
        }
        if (memory.size > 200) memory.clear()
        memory[key] = found
        Core.files.write(file(key), json.encodeToString(Lyrics.serializer(), found), cache = true)
        return found
    }

    private fun key(song: Song): String {
        val title = NameMatching.normalized(SongText.cleanTitle(song.title)).ifEmpty { return "" }
        return title + "_" + NameMatching.normalized(SongText.primaryArtist(song.artist))
    }

    private fun file(key: String) = "lyrics-" + java.util.UUID.nameUUIDFromBytes(key.toByteArray()) + ".json"

    private fun fits(lyrics: Lyrics, seconds: Double): Boolean =
        seconds <= 0 || lyrics.lines.isEmpty() || lyrics.seconds?.let { abs(it - seconds) <= 3 } == true

    private class Record(node: JsonElement) {
        val title = node["trackName"].str ?: ""
        val artist = node["artistName"].str ?: ""
        val seconds = node["duration"].double
        val isInstrumental = node["instrumental"].bool ?: false
        val plain = node["plainLyrics"].str?.ifEmpty { null }
        val synced = node["syncedLyrics"].str?.ifEmpty { null }
        fun gap(from: Double) = if (from > 0 && seconds != null) abs(seconds - from) else 30.0
        val lyrics: Lyrics get() = Lyrics(parse(synced ?: ""), plain, isInstrumental, seconds)
    }

    private suspend fun fetch(song: Song, seconds: Double): Lyrics? {
        val title = SongText.cleanTitle(song.title)
        val artist = SongText.primaryArtist(song.artist)
        if (seconds > 0) {
            val address = "$BASE/get?track_name=${title.urlEncoded()}&artist_name=${artist.urlEncoded()}&duration=${Math.round(seconds)}" +
                (song.album?.takeIf { it.isNotEmpty() }?.let { "&album_name=${it.urlEncoded()}" } ?: "")
            val exact = Http.get(address, agent).takeIf { it.isOk }?.json?.let(::Record)
            if (exact?.synced != null && exact.gap(seconds) <= 3 && isSame(exact, song, seconds)) return exact.lyrics
        }
        // В выдаче бывают другие песни того же исполнителя и одноимённые песни других — берём только ту же песню
        var found = search("track_name=${title.urlEncoded()}&artist_name=${artist.urlEncoded()}").filter { isSame(it, song, seconds) }
        if (pick(found, seconds)?.let { it.gap(seconds) > 3 } != false) {
            found = found + search("q=${"$artist $title".urlEncoded()}").filter { isSame(it, song, seconds) }
        }
        return pick(found, seconds)?.lyrics
    }

    private suspend fun search(query: String): List<Record> = Http.get("$BASE/search?$query", agent).takeIf { it.isOk }?.json.list.map(::Record)

    /**
     * Название совпадает (без «feat.» и скобок), и совпадает исполнитель или длина записи. У одного исполнителя бывают разные
     * песни с одним названием: длина отличается сильнее 25 с — другая песня; сильнее 8 с и в тексте нет приглашённых — тоже
     */
    private fun isSame(record: Record, song: Song, seconds: Double): Boolean {
        val wanted = titles(song.title)
        if (wanted.isEmpty() || titles(record.title).none { it in wanted }) return false
        if (seconds > 0 && record.seconds != null) {
            val gap = record.gap(seconds)
            if (gap > 25) return false
            val guests = guests(song)
            if (gap > 8 && guests.isNotEmpty()) {
                val text = NameMatching.normalized(record.artist + " " + record.title)
                if (guests.none { it in text }) return false
            }
        }
        val artist = NameMatching.normalized(SongText.primaryArtist(song.artist))
        val other = NameMatching.normalized(record.artist)
        if (artist.isNotEmpty() && other.isNotEmpty() && (artist in other || NameMatching.normalized(SongText.primaryArtist(record.artist)) in artist)) return true
        return NameMatching.mentions(record.artist, SongText.primaryArtist(song.artist)) || record.gap(seconds) <= 3
    }

    private val guestMark = rx("""\b(?:feat|ft|featuring)\b\.?\s*([^)\]]+)""")

    private fun guests(song: Song): List<String> {
        val main = NameMatching.normalized(SongText.primaryArtist(song.artist))
        val inTitle = guestMark.find(song.title)?.groupValues?.get(1)?.split(',', '&').orEmpty()
        return (inTitle + song.artist.split(',', '&').drop(1)).map(NameMatching::normalized).filter { it.length >= 2 && it != main }
    }

    private fun titles(title: String): Set<String> {
        val clean = SongText.cleanTitle(title)
        val dash = listOf(" - ", " – ", " — ").mapNotNull { mark -> clean.indexOf(mark).takeIf { it > 0 } }.minOrNull()
        return setOfNotNull(NameMatching.normalized(clean), dash?.let { NameMatching.normalized(clean.substring(0, it)) }).filter { it.isNotEmpty() }.toSet()
    }

    /** С таймкодами и ближайшая по длине; таймкоды есть только у другой версии — ближайшая из всех */
    private fun pick(records: List<Record>, seconds: Double): Record? {
        val usable = records.filter { it.isInstrumental || it.synced != null || it.plain != null }
        val synced = usable.filter { it.synced != null }.minByOrNull { it.gap(seconds) }
        if (synced != null && (seconds <= 0 || synced.gap(seconds) <= 8)) return synced
        val closest = usable.minByOrNull { it.gap(seconds) }
        return if (synced != null && closest != null && synced.gap(seconds) <= closest.gap(seconds) + 5) synced else closest
    }

    private val stamp = Regex("""\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)]""")

    /** «[01:23.45] строка» → строки с временем (в строке может быть несколько меток) */
    fun parse(text: String): List<LyricLine> = text.lines().flatMap { raw ->
        val line = stamp.replace(raw, "").replace(Regex("""^\[[a-z]+:.*]$"""), "").trim()
        stamp.findAll(raw).map { LyricLine(it.groupValues[1].toInt() * 60 + it.groupValues[2].replace(':', '.').toDouble(), line) }
    }.sortedBy { it.time }
}
